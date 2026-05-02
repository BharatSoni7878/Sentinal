import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../assistant/sentinal_brain.dart';
import '../data/local/hive_store.dart';
import '../services/ai_router.dart';
import '../services/ai_service.dart';
import '../services/contacts_service.dart';
import '../services/device_action_service.dart';
import '../services/voice_controller.dart';

enum _MsgSender { user, assistant }

class _Msg {
  const _Msg(this.sender, this.text, this.createdAt);
  final _MsgSender sender;
  final String text;
  final DateTime createdAt;
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final VoiceController _voice = VoiceController();
  final SentinalBrain _brain = SentinalBrain();
  final AiService _aiService = AiService();
  late final AiRouter _aiRouter = AiRouter(_aiService);
  final DeviceActionService _deviceActions = DeviceActionService();
  final ContactsService _contacts = ContactsService();
  final HiveStore _hiveStore = HiveStore();
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_Msg> _messages = <_Msg>[];
  Box<Map>? _chatBox;

  bool _busy = false;
  bool _dictating = false;
  bool _initialized = false;
  bool _assistantThinking = false;
  String _lastHeard = '';
  String _debugStatus = '';
  String _lastResponseMode = 'local';
  String? _pendingUserText;
  String _lastAssistantNormalized = '';
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  static const List<String> _quickPrompts = <String>[
    'hello',
    'who are you',
    'what can you do',
    'open whatsapp',
    'open instagram',
  ];
  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    await _hiveStore.init();
    _chatBox = _hiveStore.chatHistoryBox();
    _restoreMessages();
    await _contacts.initialize();
    await _voice.init();
    if (!mounted) return;
    setState(() {
      _initialized = true;
      _debugStatus = _voice.speechInputAvailable ? 'Ready' : 'Voice off (check mic permission)';
    });
    _add(
      _MsgSender.assistant,
      _voice.speechInputAvailable
          ? 'Tap the microphone, speak, then wait a moment—I will send what I heard. '
              'You can also type below. Tap the mic again while listening to cancel.'
          : 'Microphone is not available. Allow permission in Settings and restart the app. '
              'You can still type messages below.',
    );
  }

  Future<void> _handleUserText(
    String text, {
    required bool fromVoice,
  }) async {
    if (_busy) {
      _pendingUserText = text;
      // User priority: stop current speech so latest request can run next.
      await _voice.stopSpeaking();
      return;
    }
    final normalized = _normalize(text);
    if (normalized.isEmpty) return;
    if (fromVoice && normalized == _lastAssistantNormalized) {
      return;
    }

    setState(() {
      _busy = true;
      _assistantThinking = true;
    });
    _add(_MsgSender.user, text);

    try {
      final decision = _brain.process(text);
      await _runAction(decision);
      final response = await _resolveAssistantResponse(text, decision);
      _add(_MsgSender.assistant, response);
      await _voice.speak(response);
    } catch (e, st) {
      debugPrint('[AssistantScreen] Failed to process input: $e');
      debugPrint('$st');
      _add(
        _MsgSender.assistant,
        'Something went wrong while handling that request. Please try again.',
      );
    } finally {
      final pendingUserText = _pendingUserText;
      _pendingUserText = null;
      if (mounted) {
        setState(() {
          _busy = false;
          _assistantThinking = false;
          _debugStatus = _voice.speechInputAvailable ? 'Ready' : 'Voice off';
        });
      }
      if (pendingUserText != null && pendingUserText.trim().isNotEmpty && mounted) {
        _input.clear();
        unawaited(_handleUserText(pendingUserText, fromVoice: false));
      }
    }
  }

  Future<void> _runAction(SentinalDecision decision) async {
    if (decision.action == 'open_whatsapp') {
      await _deviceActions.openAppByName('whatsapp');
      return;
    }
    if (decision.action == 'open_instagram') {
      await _deviceActions.openAppByName('instagram');
      return;
    }
    if (decision.action.startsWith('call:')) {
      final target = decision.action.substring(5).trim();
      if (target.isEmpty) return;
      final phone = _contacts.findPhoneBySpokenName(target);
      if (phone != null && phone.isNotEmpty) {
        await _deviceActions.callPhone(phone);
      }
    }
  }

  Future<String> _resolveAssistantResponse(
    String userText,
    SentinalDecision decision,
  ) async {
    if (decision.action != 'chat') {
      if (mounted) setState(() => _lastResponseMode = 'local:command');
      return decision.response;
    }
    final aiResponse = await _aiRouter.getResponse(userText);
    if (aiResponse.trim().isEmpty ||
        aiResponse.trim().toLowerCase() == AiService.unavailableMessage.toLowerCase()) {
      if (mounted) setState(() => _lastResponseMode = 'local:fallback');
      return decision.response;
    }
    if (mounted) setState(() => _lastResponseMode = 'ai');
    return aiResponse.trim();
  }

  Future<void> _onMicButtonPressed() async {
    if (!_initialized || _busy) return;
    if (!_voice.speechInputAvailable) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Allow microphone access in system Settings, then reopen the app.'),
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }

    if (_dictating) {
      await _voice.cancelDictation();
      if (mounted) {
        setState(() {
          _dictating = false;
          _debugStatus = 'Ready';
        });
      }
      return;
    }

    setState(() {
      _dictating = true;
      _debugStatus = 'Listening… speak now';
    });

    try {
      final text = await _voice.dictateOnce();
      if (!mounted) return;
      if (_voice.lastDictationCancelled) {
        if (mounted) setState(() => _debugStatus = 'Ready');
      } else if (text != null && text.trim().isNotEmpty) {
        setState(() {
          _lastHeard = text;
          _debugStatus = 'Ready';
        });
        await _handleUserText(text.trim(), fromVoice: true);
      } else if (mounted) {
        setState(() => _debugStatus = 'No speech captured—try again or type instead');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Voice input failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _dictating = false);
    }
  }

  Future<void> _submitText() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (_busy) {
      _pendingUserText = text;
      await _voice.stopSpeaking();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Current reply interrupted. Processing your latest message.'),
          duration: Duration(milliseconds: 1200),
        ),
      );
      return;
    }
    _input.clear();
    await _handleUserText(text, fromVoice: false);
  }

  Future<void> _sendQuickPrompt(String prompt) async {
    _input.text = prompt;
    await _submitText();
  }

  void _add(_MsgSender sender, String text) {
    if (!mounted) return;
    if (sender == _MsgSender.assistant) {
      _lastAssistantNormalized = _normalize(text);
    }
    setState(() => _messages.add(_Msg(sender, text, DateTime.now())));
    _persistMessages();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  void _restoreMessages() {
    final raw = _chatBox?.get('messages');
    final list = raw?['items'];
    if (list is! List) return;

    final restored = <_Msg>[];
    for (final item in list) {
      if (item is! Map) continue;
      final senderRaw = (item['sender'] ?? '').toString();
      final text = (item['text'] ?? '').toString();
      final createdAtRaw = (item['createdAt'] ?? '').toString();
      if (text.trim().isEmpty) continue;
      final sender =
          senderRaw == 'assistant' ? _MsgSender.assistant : _MsgSender.user;
      final createdAt =
          DateTime.tryParse(createdAtRaw) ?? DateTime.now();
      restored.add(_Msg(sender, text, createdAt));
    }
    if (!mounted) return;
    setState(() {
      _messages
        ..clear()
        ..addAll(restored);
    });
  }

  Future<void> _persistMessages() async {
    await _chatBox?.put('messages', <String, dynamic>{
      'items': _messages
          .map((m) => <String, dynamic>{
                'sender': m.sender.name,
                'text': m.text,
                'createdAt': m.createdAt.toIso8601String(),
              })
          .toList(),
    });
  }

  String _normalize(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim();

  @override
  void dispose() {
    _voice.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const sidebarBg = Color(0xFF171717);
    const mainBg = Color(0xFF212121);
    const panelBg = Color(0xFF2A2A2A);
    const textPrimary = Colors.white;
    const textSecondary = Colors.white70;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: mainBg,
      drawer: Drawer(
        backgroundColor: sidebarBg,
        child: SafeArea(
          child: _buildDrawerShell(sidebarBg, panelBg, textPrimary, textSecondary),
        ),
      ),
      appBar: AppBar(
        backgroundColor: mainBg,
        elevation: 0,
        foregroundColor: textSecondary,
        title: const Text('Sentinal'),
        leading: IconButton(
          icon: const Icon(Icons.menu),
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: _buildStatusStrip(textSecondary),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _messages.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                "What's on your mind?",
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: MediaQuery.sizeOf(context).shortestSide < 360 ? 22 : 26,
                                  fontWeight: FontWeight.w600,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: _quickPrompts
                                    .map(
                                      (prompt) => ActionChip(
                                        backgroundColor: panelBg,
                                        label: Text(
                                          prompt,
                                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                                        ),
                                        onPressed: _busy ? null : () => _sendQuickPrompt(prompt),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _buildChatList(panelBg, textPrimary),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 6, 16, 8 + MediaQuery.paddingOf(context).bottom * 0.25),
              child: _buildComposer(panelBg, textPrimary, textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerShell(
    Color sidebarBg,
    Color panelBg,
    Color textPrimary,
    Color textSecondary,
  ) {
    return Container(
      color: sidebarBg,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 42,
            decoration: BoxDecoration(
              color: panelBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextButton.icon(
              onPressed: () {
                Navigator.of(context).maybePop();
                setState(() => _messages.clear());
                _persistMessages();
              },
              icon: const Icon(Icons.edit_square, size: 17, color: Colors.white70),
              label: Text(
                'New chat',
                style: TextStyle(color: textPrimary, fontWeight: FontWeight.w500),
              ),
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                foregroundColor: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Chats',
            style: TextStyle(color: textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: <Widget>[
                _chatTile('Sentinal Assistant', selected: true),
                _chatTile('Voice Commands'),
                _chatTile('Project Help'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              const CircleAvatar(radius: 14, child: Icon(Icons.person, size: 16)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Bharat Soni',
                  style: TextStyle(color: textPrimary, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chatTile(String title, {bool selected = false}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFF2A2A2A) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListTile(
        dense: true,
        title: Text(
          title,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white70,
            fontSize: 13.5,
          ),
        ),
        onTap: () {},
      ),
    );
  }

  Widget _buildStatusStrip(Color textSecondary) {
    return Text(
      _dictating
          ? _debugStatus
          : 'Last heard: ${_lastHeard.isEmpty ? "—" : _lastHeard}\n$_debugStatus · $_lastResponseMode',
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: textSecondary, fontSize: 11.5, height: 1.25),
    );
  }

  Widget _buildChatList(Color panelBg, Color textPrimary) {
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      itemCount: _messages.length + (_assistantThinking ? 1 : 0),
      itemBuilder: (_, i) {
        if (_assistantThinking && i == _messages.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: <Widget>[
                _TypingDots(),
                SizedBox(width: 8),
                Text('Thinking...', style: TextStyle(color: Colors.white70)),
              ],
            ),
          );
        }
        final msg = _messages[i];
        final isUser = msg.sender == _MsgSender.user;
        final maxBubble = MediaQuery.sizeOf(context).width * 0.88;
        return Align(
          alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 5),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            constraints: BoxConstraints(maxWidth: maxBubble),
            decoration: BoxDecoration(
              color: isUser ? const Color(0xFF19C37D) : panelBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              msg.text,
              style: TextStyle(color: isUser ? Colors.black : textPrimary, fontSize: 15),
            ),
          ),
        );
      },
    );
  }

  Widget _buildComposer(Color panelBg, Color textPrimary, Color textSecondary) {
    return Container(
      decoration: BoxDecoration(
        color: panelBg,
        borderRadius: BorderRadius.circular(26),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: () => _sendQuickPrompt('hello'),
            icon: const Icon(Icons.add, color: Colors.white70),
          ),
          Expanded(
            child: TextField(
              controller: _input,
              onSubmitted: (_) => _submitText(),
              style: TextStyle(color: textPrimary),
              decoration: InputDecoration(
                hintText: 'Type here or tap the mic to speak',
                hintStyle: TextStyle(color: textSecondary),
                border: InputBorder.none,
              ),
            ),
          ),
          IconButton(
            tooltip: _dictating ? 'Stop listening' : 'Speak',
            onPressed: (_busy || !_initialized) ? null : _onMicButtonPressed,
            icon: Icon(
              _dictating ? Icons.stop_circle : Icons.mic,
              color: _dictating
                  ? Colors.orangeAccent
                  : (_voice.speechInputAvailable ? Colors.greenAccent : Colors.white38),
            ),
          ),
          IconButton(
            onPressed: _busy ? null : _submitText,
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xFF3A3A3A),
            ),
            icon: const Icon(Icons.send, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final value = _controller.value;
        final dot1 = value < 0.33 ? 1.0 : 0.35;
        final dot2 = (value >= 0.33 && value < 0.66) ? 1.0 : 0.35;
        final dot3 = value >= 0.66 ? 1.0 : 0.35;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _dot(dot1),
            const SizedBox(width: 3),
            _dot(dot2),
            const SizedBox(width: 3),
            _dot(dot3),
          ],
        );
      },
    );
  }

  Widget _dot(double opacity) {
    return Opacity(
      opacity: opacity,
      child: Container(
        width: 6,
        height: 6,
        decoration: const BoxDecoration(
          color: Colors.greenAccent,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
