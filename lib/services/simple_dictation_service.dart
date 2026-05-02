import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Tap mic → one listening session → returns text when you pause or reach the time limit.
/// Tap mic again while listening calls [cancel]. No background always-on mic.
class SimpleDictationService {
  SimpleDictationService({SpeechToText? speech}) : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  bool _engineReady = false;
  String? _localeId;
  bool _userCancelled = false;

  bool get isEngineReady => _engineReady;

  /// True if [listenOnce] ended because [cancel] was called.
  bool lastSessionCancelled = false;

  Future<bool> ensureReady() async {
    if (_engineReady) return true;
    final needsRuntimePermission = !kIsWeb &&
        (Platform.isAndroid || Platform.isIOS);
    if (needsRuntimePermission) {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) return false;
    }

    bool ok = false;
    try {
      ok = await _speech.initialize(
        onError: _onSpeechError,
        onStatus: (_) {},
      );
    } catch (e, st) {
      debugPrint('[Dictation] initialize failed: $e');
      debugPrint('$st');
      ok = false;
    }
    if (!ok) return false;

    final systemLocale = await _speech.systemLocale();
    _localeId = systemLocale?.localeId;
    _engineReady = true;
    return true;
  }

  void _onSpeechError(SpeechRecognitionError error) {
    debugPrint('[Dictation] ${error.errorMsg}');
  }

  /// Blocks until this listen session finishes (silence timeout, time limit, error, or [cancel]).
  Future<String?> listenOnce() async {
    if (!await ensureReady()) return null;
    if (_speech.isListening) {
      await _speech.stop();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    lastSessionCancelled = false;
    _userCancelled = false;
    var latest = '';

    try {
      await _speech.listen(
        onResult: (SpeechRecognitionResult r) {
          latest = r.recognizedWords.trim();
        },
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 4),
        localeId: _localeId,
        listenOptions: SpeechListenOptions(
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
        ),
      );
    } catch (e, st) {
      debugPrint('[Dictation] listen failed: $e');
      debugPrint('$st');
    }

    if (_userCancelled) {
      lastSessionCancelled = true;
      return null;
    }
    final t = latest.trim();
    return t.isEmpty ? null : t;
  }

  Future<void> cancel() async {
    _userCancelled = true;
    await _speech.stop();
  }

  Future<void> dispose() async {
    await _speech.cancel();
    _engineReady = false;
  }
}
