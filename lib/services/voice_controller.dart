import 'package:flutter/foundation.dart';

import 'simple_dictation_service.dart';
import 'tts_service.dart';

class VoiceController {
  VoiceController({
    SimpleDictationService? dictation,
    TtsService? ttsService,
  })  : _dictation = dictation ?? SimpleDictationService(),
        _ttsService = ttsService ?? TtsService();

  final SimpleDictationService _dictation;
  final TtsService _ttsService;

  bool _initialized = false;
  bool _isSpeaking = false;

  /// False if microphone permission denied or speech engine failed to init.
  bool speechInputAvailable = false;

  bool get lastDictationCancelled => _dictation.lastSessionCancelled;

  Future<void> init() async {
    if (_initialized) return;
    await _ttsService.initialize();
    speechInputAvailable = await _dictation.ensureReady();
    if (!speechInputAvailable) {
      debugPrint('[VoiceController] Speech input unavailable (permission or engine).');
    }
    _initialized = true;
  }

  /// Single listening session; returns what was recognized, or null.
  Future<String?> dictateOnce() async {
    if (!_initialized) await init();
    if (!speechInputAvailable) return null;
    return _dictation.listenOnce();
  }

  Future<void> cancelDictation() => _dictation.cancel();

  Future<void> speak(String text) async {
    _isSpeaking = true;
    try {
      await _ttsService.speak(text);
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      _isSpeaking = false;
    }
  }

  Future<void> stopSpeaking() async {
    await _ttsService.stop();
    _isSpeaking = false;
  }

  bool get isSpeaking => _isSpeaking;

  Future<void> dispose() async {
    await _dictation.dispose();
    await _ttsService.dispose();
  }
}
