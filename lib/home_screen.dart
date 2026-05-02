import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'core/env_bootstrap.dart';
import 'assistant/assistant_orchestrator.dart';
import 'assistant/assistant_brain.dart';
import 'assistant/ai_assistant_controller.dart';
import 'admin/admin_panel_screen.dart';
import 'core/platform_action_capability.dart';
import 'data/local/command_repository.dart';
import 'data/local/hive_store.dart';
import 'models/message_model.dart';
import 'services/contacts_service.dart';
import 'services/device_action_service.dart';
import 'services/auth_service.dart';
import 'services/ai_service.dart';
import 'services/ai_router.dart';
import 'services/learning_engine.dart';
import 'services/memory_service.dart';
import 'services/self_improve_manager.dart';
import 'services/tts_service.dart';
import 'services/voice_service.dart';
import 'vision/vision_navigation_screen.dart';

enum AssistantRuntimeState { idle, listening, processing, speaking }

/// Minimal Scaffold UI + strict single-flight command handling (no double runs).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String _voiceProfilePreferenceKey = 'voice_profile';
  static const Duration _dedupeWindow = Duration(milliseconds: 2800);
  static const Duration _wakeAckCooldown = Duration(milliseconds: 1800);
  static const Duration _hiveTimeout = Duration(seconds: 8);

  final HiveStore _hiveStore = HiveStore();
  late final MemoryService _memoryService = MemoryService();
  late final LearningEngine _learningEngine = LearningEngine(_hiveStore);
  late final CommandRepository _commandRepository = CommandRepository(_hiveStore);
  final SelfImproveManager _selfImproveManager = SelfImproveManager();
  final AuthService _authService = AuthService();
  final AiService _aiService = AiService();
  late final AiRouter _aiRouter = AiRouter(_aiService);
  final VoiceService _voiceService = VoiceService();
  final TtsService _ttsService = TtsService();
  final ContactsService _contactsService = ContactsService();
  final DeviceActionService _deviceActionService = DeviceActionService();
  final PlatformActionCapability _platformCapability = PlatformActionCapability();
  late final AssistantBrain _brain = AssistantBrain(
    memoryService: _memoryService,
    learningEngine: _learningEngine,
    commandRepository: _commandRepository,
    aiRouter: _aiRouter,
  );
  late final AiAssistantController _aiAssistantController = AiAssistantController(
    aiService: _aiService,
    voiceService: _voiceService,
    ttsService: _ttsService,
  );
  late final AssistantOrchestrator _orchestrator = AssistantOrchestrator(
    brain: _brain,
    deviceActionService: _deviceActionService,
    contactsService: _contactsService,
    capability: _platformCapability,
  );

  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<MessageModel> _messages = <MessageModel>[];

  bool _assistantReady = false;
  bool _voiceSupported = false;
  bool _passiveWakeSupported = false;
  String _statusText = 'Loading…';
  String _recognizedText = '';
  Timer? _activeModeTimeout;
  String _lastAssistantSpokenNormalized = '';
  bool _isAdmin = false;
  VoiceSpeedStep _voiceSpeed = VoiceSpeedStep.speed050;
  AssistantRuntimeState _runtimeState = AssistantRuntimeState.idle;
  bool _isUserSpeaking = false;
  DateTime _lastWakeAckAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool _pipelineBusy = false;
  String _lastDedupeFingerprint = '';
  DateTime _lastDedupeAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initAssistant());
    });
  }

  Future<void> _initAssistant() async {
    await loadAppEnv();

    try {
      await _hiveStore.init().timeout(_hiveTimeout);
    } catch (_) {
      _log('Hive init failed or timed out — continuing without storage.');
    }

    try {
      await _commandRepository.initDefaults().timeout(_hiveTimeout);
    } catch (_) {}

    try {
      await _ttsService.initialize().timeout(const Duration(seconds: 6));
    } catch (_) {}

    try {
      await _restoreVoiceProfile();
    } catch (_) {}

    try {
      await _brain.init().timeout(_hiveTimeout);
    } catch (_) {}

    try {
      await _contactsService.initialize().timeout(const Duration(seconds: 6));
    } catch (_) {}

    unawaited(_bootstrapAuth());

    _voiceSupported = _platformCapability.supportsVoiceInput;
    _passiveWakeSupported = _platformCapability.supportsPassiveWakeListening;

    if (!mounted) return;
    setState(() {
      _assistantReady = true;
      _statusText = 'Starting voice…';
    });

    var initialized = false;
    if (_voiceSupported) {
      try {
        initialized = await _voiceService
            .initialize(
              onRecognizedText: (t) => _onRecognizedText(t),
              onError: _onVoiceError,
              onListeningChanged: _onListeningChanged,
              onSpeechDebug: (m) => _log('VOICE: $m'),
              onBargeIn: _onBargeIn,
            )
            .timeout(const Duration(seconds: 15), onTimeout: () => false);
      } catch (_) {
        initialized = false;
      }
    }

    if (!mounted) return;
    setState(() {
      _statusText = !_voiceSupported
          ? 'Type only.'
          : initialized
              ? (_passiveWakeSupported ? 'Wake word on.' : 'Tap mic.')
              : 'Voice off.';
    });

    _addAssistantMessage('Ready. Say hey sentinal or type. Command: open blind mode.');

    if (_voiceSupported && initialized && _passiveWakeSupported) {
      unawaited(_startPassiveListeningAsync());
    }
  }

  Future<void> _bootstrapAuth() async {
    try {
      await _authService.ensureSignedIn().timeout(const Duration(seconds: 8));
      _isAdmin = await _authService.isAdmin();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _restoreVoiceProfile() async {
    final stored = await _memoryService.getPreference(_voiceProfilePreferenceKey);
    final step = VoiceSpeedStep.parse(stored);
    await _ttsService.applyVoiceSpeed(step);
    _voiceSpeed = step;
  }

  Future<void> _cycleVoiceProfile() async {
    final next = _voiceSpeed.next;
    await _ttsService.applyVoiceSpeed(next);
    await _memoryService.setPreference(_voiceProfilePreferenceKey, next.label);
    if (!mounted) return;
    setState(() => _voiceSpeed = next);
    _addAssistantMessage('Voice speed: ${next.label}.');
  }

  Future<void> _startPassiveListeningAsync() async {
    _voiceService.setMode(VoiceListeningMode.passive);
    try {
      await _voiceService.startListening();
      _setRuntimeState(AssistantRuntimeState.listening);
    } catch (_) {
      if (mounted) setState(() => _statusText = 'Mic failed.');
    }
    unawaited(_ttsService.speak('Sentinal ready.'));
  }

  void _openVisionNavigation() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => VisionNavigationScreen(ttsService: _ttsService),
      ),
    );
  }

  Future<void> _openAdminPanel() async {
    if (_isAdmin) {
      _pushAdminPanel();
      return;
    }
    final configuredPin = _adminPanelPin();
    if (configuredPin.isEmpty) {
      _pushAdminPanel();
      return;
    }
    final pinController = TextEditingController();
    final unlocked = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('PIN'),
        content: TextField(
          controller: pinController,
          obscureText: true,
          keyboardType: TextInputType.number,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, pinController.text.trim() == configuredPin),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (unlocked == true) {
      setState(() => _isAdmin = true);
      _pushAdminPanel();
    }
    pinController.dispose();
  }

  void _pushAdminPanel() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdminPanelScreen(
          repository: _commandRepository,
          selfImproveManager: _selfImproveManager,
          aiService: _aiService,
          learningEngine: _learningEngine,
          memoryService: _memoryService,
          currentVoiceProfile: _voiceSpeed.label,
          onVoiceProfileChanged: (value) async {
            final step = VoiceSpeedStep.parse(value);
            await _ttsService.applyVoiceSpeed(step);
            await _memoryService.setPreference(_voiceProfilePreferenceKey, step.label);
            if (mounted) setState(() => _voiceSpeed = step);
          },
          isAdmin: _isAdmin,
        ),
      ),
    );
  }

  Future<void> _onRecognizedText(String text, {bool bypassWakeGate = false}) async {
    if (!mounted || text.trim().isEmpty) return;
    var normalizedHeard = _normalizeVoiceText(text);
    // Avoid dropping non‑Latin / emoji-only input (ASCII-only normalization would be empty).
    if (normalizedHeard.isEmpty && text.trim().isNotEmpty) {
      normalizedHeard = text.trim().toLowerCase();
    }
    if (normalizedHeard.isEmpty) return;

    if (_runtimeState == AssistantRuntimeState.speaking) {
      _isUserSpeaking = true;
      await _ttsService.stop();
      _setRuntimeState(AssistantRuntimeState.listening);
    }

    final wakeUsed = _containsWakeWord(normalizedHeard);
    final stripped = _stripWakeWords(normalizedHeard).trim();
    final hotBlind = _isBlindModeVoiceHotphrase(normalizedHeard);

    if (!_orchestrator.isActiveListeningMode && !wakeUsed && !bypassWakeGate && !hotBlind) {
      return;
    }

    final now = DateTime.now();

    if (wakeUsed && stripped.isEmpty && !_orchestrator.isActiveListeningMode) {
      if (now.difference(_lastWakeAckAt) < _wakeAckCooldown) return;
      _lastWakeAckAt = now;
      _voiceService.setMode(VoiceListeningMode.active);
      _orchestrator.enterActiveMode();
      _pipelineBusy = true;
      try {
        _addAssistantMessage('Listening.');
        await _speakAssistant('Listening.');
      } finally {
        _pipelineBusy = false;
      }
      return;
    }

    if (_isLikelyAssistantEcho(normalizedHeard)) return;

    final fingerprint = stripped.isNotEmpty ? stripped : normalizedHeard;
    if (fingerprint == _lastDedupeFingerprint && now.difference(_lastDedupeAt) < _dedupeWindow) {
      _log('Dedupe skip: $fingerprint');
      return;
    }

    if (_pipelineBusy) {
      _log('Pipeline busy — ignored.');
      return;
    }

    _lastDedupeFingerprint = fingerprint;
    _lastDedupeAt = now;

    _pipelineBusy = true;
    try {
      _setRuntimeState(AssistantRuntimeState.processing);
      setState(() => _recognizedText = text);
      _addUserMessage(text);

      final decision = await _orchestrator.decide(text);

      if (_orchestrator.isActiveListeningMode) {
        _restartActiveModeTimeout();
      }

      _voiceService.setMode(
        _orchestrator.isActiveListeningMode ? VoiceListeningMode.active : VoiceListeningMode.passive,
      );

      if (decision.response.trim().isEmpty) {
        _setRuntimeState(AssistantRuntimeState.listening);
        return;
      }

      final execution = await _orchestrator.execute(decision);
      _log('Once: intent=${decision.intent} action=${decision.action.name}');
      _addAssistantMessage(execution.response);

      final openBlind = decision.intent == 'open_blind_mode';
      if (decision.intent == 'ai_service') {
        await _aiAssistantController.speakFinalResponse(execution.response);
      } else {
        await _speakAssistant(execution.response);
      }

      if (openBlind && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openVisionNavigation();
        });
      }

      await _orchestrator.logOutcome(
        input: text,
        decision: decision,
        actionResult: execution.actionResult,
        confidence: 1.0,
      );
      _setRuntimeState(AssistantRuntimeState.listening);
    } catch (e, st) {
      _log('Pipeline error: $e\n$st');
      if (mounted) {
        _addAssistantMessage('Something went wrong. Please try again.');
        setState(() => _statusText = 'Error — try again');
      }
      _setRuntimeState(AssistantRuntimeState.listening);
    } finally {
      _pipelineBusy = false;
    }
  }

  void _onVoiceError(String errorText) {
    if (!mounted) return;
    setState(() => _statusText = errorText);
    _addAssistantMessage(errorText);
  }

  void _onListeningChanged(bool listening) {
    if (!mounted) return;
    if (listening) {
      _setRuntimeState(AssistantRuntimeState.listening);
    } else if (_runtimeState != AssistantRuntimeState.speaking &&
        _runtimeState != AssistantRuntimeState.processing) {
      _setRuntimeState(AssistantRuntimeState.idle);
    }
    setState(() {
      _statusText = listening ? 'Mic on.' : 'Mic off.';
    });
  }

  void _restartActiveModeTimeout() {
    _activeModeTimeout?.cancel();
    _activeModeTimeout = Timer(const Duration(minutes: 2), () async {
      final timeoutDecision = _orchestrator.onActiveModeTimeout();
      if (!mounted || timeoutDecision.response.trim().isEmpty) return;
      _addAssistantMessage(timeoutDecision.response);
      await _speakAssistant(timeoutDecision.response);
    });
  }

  Future<void> _sendTypedMessage() async {
    final input = _textController.text.trim();
    if (input.isEmpty) return;
    _textController.clear();
    await _onRecognizedText(input, bypassWakeGate: true);
  }

  Future<void> _activateVoiceInput() async {
    if (!_voiceSupported) return;
    final decision = _orchestrator.enterActiveMode();
    _addAssistantMessage(decision.response);
    await _voiceService.stopListening();
    _voiceService.setMode(VoiceListeningMode.active);
    await _voiceService.startListening();
    setState(() => _statusText = 'Active mic.');
  }

  void _addUserMessage(String text) {
    _messages.add(MessageModel(text: text, sender: MessageSender.user, createdAt: DateTime.now()));
    _scrollToBottom();
    setState(() {});
  }

  void _addAssistantMessage(String text) {
    _messages.add(MessageModel(text: text, sender: MessageSender.assistant, createdAt: DateTime.now()));
    _scrollToBottom();
    setState(() {});
  }

  void _log(String message) => debugPrint('[SentinalAssistant] $message');

  String _adminPanelPin() {
    const fromDefine = String.fromEnvironment('ADMIN_PANEL_PIN', defaultValue: '');
    if (fromDefine.trim().isNotEmpty) return fromDefine.trim();
    return dotenv.env['ADMIN_PANEL_PIN']?.trim() ?? '';
  }

  Future<void> _speakAssistant(String response) async {
    _lastAssistantSpokenNormalized = response.toLowerCase().trim();
    _voiceService.suppressRecognitionFor(Duration(milliseconds: 2000 + response.length * 35));
    _voiceService.setMode(
      _orchestrator.isActiveListeningMode ? VoiceListeningMode.active : VoiceListeningMode.passive,
    );
    _setRuntimeState(AssistantRuntimeState.speaking);
    await _voiceService.runDuringTts(() async {
      await _ttsService.speak(response);
    });
    _isUserSpeaking = false;
    _setRuntimeState(AssistantRuntimeState.listening);
  }

  Future<void> _onBargeIn(String text) async {
    _isUserSpeaking = true;
    await _ttsService.stop();
    _setRuntimeState(AssistantRuntimeState.listening);
  }

  void _setRuntimeState(AssistantRuntimeState state) {
    if (_runtimeState == state) return;
    _runtimeState = state;
  }

  String _normalizeVoiceText(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  bool _containsWakeWord(String normalized) {
    return normalized.contains('hey sentinal') ||
        normalized.contains('hey sentinel') ||
        normalized.contains('hi sentinal') ||
        normalized.contains('hi sentinel') ||
        normalized.contains('hello sentinal') ||
        normalized.contains('hello sentinel');
  }

  bool _isBlindModeVoiceHotphrase(String normalized) {
    return normalized.contains('blind mode') ||
        normalized.contains('open blind') ||
        normalized.contains('start blind') ||
        normalized.contains('vision mode');
  }

  String _stripWakeWords(String normalized) {
    return normalized
        .replaceAll('hey sentinal', '')
        .replaceAll('hey sentinel', '')
        .replaceAll('hi sentinal', '')
        .replaceAll('hi sentinel', '')
        .replaceAll('hello sentinal', '')
        .replaceAll('hello sentinel', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  bool _isLikelyAssistantEcho(String heard) {
    if (_lastAssistantSpokenNormalized.isEmpty) return false;
    if (heard == _lastAssistantSpokenNormalized) return true;
    if (_lastAssistantSpokenNormalized.contains(heard) && heard.length > 8) return true;
    if (heard.contains(_lastAssistantSpokenNormalized) && _lastAssistantSpokenNormalized.length > 8) {
      return true;
    }
    return false;
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sentinal'),
        actions: [
          TextButton(onPressed: _cycleVoiceProfile, child: Text(_voiceSpeed.label, style: const TextStyle(fontSize: 12))),
          IconButton(icon: const Icon(Icons.visibility), onPressed: _openVisionNavigation),
          IconButton(icon: const Icon(Icons.settings), onPressed: _openAdminPanel),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '$_statusText · ${_runtimeState.name}'
              '${_assistantReady ? '' : ' · boot'}'
              '${_isUserSpeaking ? ' · barge' : ''}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: _messages.length,
              itemBuilder: (_, i) {
                final m = _messages[i];
                final user = m.sender == MessageSender.user;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Align(
                    alignment: user ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      constraints: const BoxConstraints(maxWidth: 320),
                      color: user ? Colors.grey.shade900 : Colors.grey.shade800,
                      child: Text(m.text, style: const TextStyle(fontSize: 15)),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_recognizedText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('Heard: $_recognizedText', style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: 'Type command',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _sendTypedMessage(),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.mic), onPressed: _voiceSupported ? _activateVoiceInput : null),
                  IconButton(icon: const Icon(Icons.send), onPressed: _sendTypedMessage),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _activeModeTimeout?.cancel();
    _textController.dispose();
    _scrollController.dispose();
    _voiceService.dispose();
    _ttsService.dispose();
    super.dispose();
  }
}
