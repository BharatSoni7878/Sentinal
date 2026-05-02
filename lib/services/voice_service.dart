import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

typedef OnRecognizedText = Future<void> Function(String text);
typedef OnVoiceError = void Function(String errorText);
typedef OnListeningChanged = void Function(bool listening);
typedef OnSpeechDebug = void Function(String message);
typedef OnBargeIn = Future<void> Function(String text);

enum VoiceListeningMode { passive, active }

class VoiceService {
  final SpeechToText _speech = SpeechToText();

  OnRecognizedText? _onRecognizedText;
  OnVoiceError? _onError;
  OnListeningChanged? _onListeningChanged;
  OnSpeechDebug? _onSpeechDebug;
  OnBargeIn? _onBargeIn;

  bool _initialized = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _runLoop = false;
  bool _bargeInMonitorActive = false;
  Timer? _resumeTimer;
  DateTime _ignoreUntil = DateTime.fromMillisecondsSinceEpoch(0);
  VoiceListeningMode _mode = VoiceListeningMode.passive;
  DateTime _lastWakeWordAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastAssistantSpeechNormalized = '';

  String _lastText = '';
  DateTime _lastHeardAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const double _minConfidence = 0.40;
  static const double _bargeInMinConfidence = 0.35;
  static const Duration _duplicateWindow = Duration(milliseconds: 2200);
  static const Duration _wakeWordCooldown = Duration(milliseconds: 1200);
  static const Duration _commandDebounceWindow = Duration(milliseconds: 1500);
  static const List<String> _wakeWords = <String>[
    'hey sentinal',
    'hey sentinel',
    'hello sentinal',
    'hello sentinel',
    'hi sentinal',
    'hi sentinel',
    'sentinal',
    'sentinel',
  ];
  DateTime _lastEmitAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastResumeAttemptAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _resumeGuardWindow = Duration(milliseconds: 1800);

  Future<bool> initialize({
    required OnRecognizedText onRecognizedText,
    required OnVoiceError onError,
    required OnListeningChanged onListeningChanged,
    OnSpeechDebug? onSpeechDebug,
    OnBargeIn? onBargeIn,
  }) async {
    _onRecognizedText = onRecognizedText;
    _onError = onError;
    _onListeningChanged = onListeningChanged;
    _onSpeechDebug = onSpeechDebug;
    _onBargeIn = onBargeIn;

    if (_initialized) return true;

    final needsRuntimePermission = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    if (needsRuntimePermission) {
      final micStatus = await Permission.microphone.request();
      if (!micStatus.isGranted) {
        final message = micStatus.isPermanentlyDenied
            ? 'Microphone permission is permanently denied. Enable it in app settings.'
            : 'Microphone permission denied. Please allow microphone access.';
        _onError?.call(message);
        return false;
      }
    }

    try {
      _initialized = await _speech.initialize(
        onError: _onSpeechError,
        onStatus: _onSpeechStatus,
        debugLogging: true,
      );
    } catch (e) {
      _log('Speech initialize exception: $e');
      _initialized = false;
    }

    if (!_initialized) {
      _onError?.call('Speech initialization failed on this device.');
    }

    return _initialized;
  }

  Future<void> startContinuousListening() async {
    if (!_initialized) return;
    _runLoop = true;
    _log('Voice loop started.');
    await _listenOnce();
  }

  Future<void> startListening() async {
    await startContinuousListening();
  }

  Future<void> stopListening() async {
    _runLoop = false;
    _isListening = false;
    _bargeInMonitorActive = false;
    _resumeTimer?.cancel();
    _onListeningChanged?.call(false);
    _log('Voice loop stopped.');
    await _speech.stop();
  }

  Future<void> _listenOnce() async {
    if (!_runLoop || _isListening || _speech.isListening) return;

    try {
      _isListening = true;
      _onListeningChanged?.call(true);
      _log('Listening session started (continuous).');
      await _speech.listen(
        onResult: _onSpeechResult,
        listenFor: const Duration(minutes: 30),
        pauseFor: const Duration(seconds: 45),
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: false,
          listenMode: ListenMode.dictation,
        ),
        localeId: 'en_US',
      );
    } catch (e) {
      _log('Listen start failure: $e');
      _isListening = false;
      _onListeningChanged?.call(false);
    }
  }

  Future<void> _onSpeechResult(SpeechRecognitionResult result) async {
    final heard = result.recognizedWords.trim();
    if (heard.isEmpty || heard.length < 2) return;
    if (DateTime.now().isBefore(_ignoreUntil)) {
      _log('Ignored recognition while assistant speaking: $heard');
      return;
    }
    final normalized = _normalize(heard);
    if (_looksLikeNoise(normalized)) {
      _log('Ignored likely noise: $heard');
      return;
    }

    final confidence = result.confidence;
    if (_isSpeaking) {
      // Barge-in: allow user to interrupt assistant speech.
      final looksLikeEcho = _lastAssistantSpeechNormalized.isNotEmpty &&
          (normalized == _lastAssistantSpeechNormalized ||
              _lastAssistantSpeechNormalized.contains(normalized));
      if (looksLikeEcho) {
        _log('Ignored likely self-echo while speaking: $heard');
        return;
      }
      if ((confidence <= 0.0 || confidence >= _bargeInMinConfidence) &&
          (normalized.contains('stop') ||
              normalized.contains('wait') ||
              normalized.contains('listen') ||
              _containsWakeWord(normalized))) {
        _log('Barge-in detected while speaking: $heard');
        await _onBargeIn?.call(heard);
      }
      return;
    }

    // Avoid reacting to unstable partial chunks (for example single words like "open").
    if (!result.finalResult) {
      return;
    }

    if (confidence > 0.0 && confidence < _minConfidence) {
      _log('Ignored low confidence speech ($confidence): $heard');
      return;
    }
    if (_mode == VoiceListeningMode.passive) {
      if (!_containsWakeWord(normalized)) {
        _log('Ignored in passive mode: $heard');
        return;
      }
      final wakeWordCooldownActive =
          DateTime.now().difference(_lastWakeWordAt) < _wakeWordCooldown;
      if (wakeWordCooldownActive) {
        _log('Ignored wake word due to cooldown: $heard');
        return;
      }
      _lastWakeWordAt = DateTime.now();
    }
    if (_mode == VoiceListeningMode.active &&
        !_containsWakeWord(normalized) &&
        !_isActionableCommand(normalized)) {
      _log('Ignored short/incomplete active command: $heard');
      return;
    }
    _log('Recognized: $heard');

    final duplicate = normalized == _lastText &&
        DateTime.now().difference(_lastHeardAt) < _duplicateWindow;
    if (duplicate) return;

    _lastText = normalized;
    _lastHeardAt = DateTime.now();
    final now = DateTime.now();
    if (now.difference(_lastEmitAt) < _commandDebounceWindow) {
      return;
    }
    _lastEmitAt = now;
    await _onRecognizedText?.call(heard);
  }

  void _onSpeechStatus(String status) {
    _log('Speech status: $status');
    if (status == 'listening') {
      _isListening = true;
      _onListeningChanged?.call(true);
      return;
    }

    if (status == 'done' || status == 'notListening') {
      _isListening = false;
      _onListeningChanged?.call(false);
      if (_runLoop && !_bargeInMonitorActive) {
        _scheduleResumeListening();
      }
    }
  }

  void _onSpeechError(SpeechRecognitionError error) {
    _isListening = false;
    _onListeningChanged?.call(false);
    _log('Speech error: ${error.errorMsg}, permanent: ${error.permanent}');

    if (error.errorMsg.toLowerCase().contains('permission')) {
      _onError?.call('Microphone permission error. Please allow permission.');
    }

    if (!error.permanent) {
      _log('Speech error was non-permanent.');
      _scheduleResumeListening();
    }
  }

  void _scheduleResumeListening() {
    if (!_runLoop || _bargeInMonitorActive) return;
    final now = DateTime.now();
    if (now.difference(_lastResumeAttemptAt) < _resumeGuardWindow) {
      return;
    }
    _lastResumeAttemptAt = now;
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(milliseconds: 900), () async {
      if (!_runLoop || _bargeInMonitorActive || _speech.isListening || _isListening) return;
      _log('Resuming continuous listening.');
      await _listenOnce();
    });
  }

  void _log(String message) {
    _onSpeechDebug?.call(message);
  }

  void suppressRecognitionFor(Duration duration) {
    _ignoreUntil = DateTime.now().add(duration);
    _log('Recognition suppressed for ${duration.inMilliseconds}ms');
  }

  void setMode(VoiceListeningMode mode) {
    _mode = mode;
    _log('Listening mode set to: ${mode.name}');
  }

  void setBargeInHandler(OnBargeIn? onBargeIn) {
    _onBargeIn = onBargeIn;
  }

  void markAssistantSpeech(String text) {
    _lastAssistantSpeechNormalized = _normalize(text);
  }

  String _normalize(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim();
  }

  bool _containsWakeWord(String normalized) {
    for (final wake in _wakeWords) {
      if (normalized.contains(wake)) return true;
    }
    return false;
  }

  bool _looksLikeNoise(String normalized) {
    if (normalized.length < 2) return true;
    final words = normalized.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return true;
    // Single very short token is usually noise; allow common one-word commands.
    if (words.length == 1 && words.first.length <= 2) {
      const allowed = <String>{'no', 'go', 'ok', 'hi', 'so'};
      return !allowed.contains(words.first);
    }
    return false;
  }

  bool _isActionableCommand(String normalized) {
    final words = normalized.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length >= 2) return true;
    if (words.isEmpty) return false;
    const singleWordCommands = <String>{
      'stop',
      'cancel',
      'hello',
      'hi',
      'youtube',
      'whatsapp',
      'instagram',
    };
    return singleWordCommands.contains(words.first);
  }

  Future<void> dispose() async {
    _resumeTimer?.cancel();
    await stopListening();
    await _speech.cancel();
  }

  bool get isSpeaking => _isSpeaking;

  Future<void> runDuringTts(Future<void> Function() speakAction) async {
    _isSpeaking = true;
    _bargeInMonitorActive = true;
    await stopListening();
    await _startBargeInMonitor();
    try {
      await speakAction();
    } finally {
      _bargeInMonitorActive = false;
      await _speech.stop();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      _isSpeaking = false;
      await startListening();
    }
  }

  Future<void> _startBargeInMonitor() async {
    try {
      await _speech.listen(
        onResult: _onSpeechResult,
        listenFor: const Duration(minutes: 5),
        pauseFor: const Duration(seconds: 20),
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: false,
          listenMode: ListenMode.dictation,
        ),
        localeId: 'en_US',
      );
      _log('Barge-in monitor enabled during TTS.');
    } catch (e) {
      _log('Barge-in monitor failed to start: $e');
    }
  }
}
