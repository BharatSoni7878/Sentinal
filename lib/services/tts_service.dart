import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter_tts/flutter_tts.dart';

/// Four discrete speaking speeds: **0.25** (slowest) … **1.0** (fastest step; normal engine rate).
enum VoiceSpeedStep {
  speed025,
  speed050,
  speed075,
  speed100;

  /// Shown in the app bar and admin (matches user steps).
  String get label => switch (this) {
        VoiceSpeedStep.speed025 => '0.25',
        VoiceSpeedStep.speed050 => '0.50',
        VoiceSpeedStep.speed075 => '0.75',
        VoiceSpeedStep.speed100 => '1.0',
      };

  VoiceSpeedStep get next => switch (this) {
        VoiceSpeedStep.speed025 => VoiceSpeedStep.speed050,
        VoiceSpeedStep.speed050 => VoiceSpeedStep.speed075,
        VoiceSpeedStep.speed075 => VoiceSpeedStep.speed100,
        VoiceSpeedStep.speed100 => VoiceSpeedStep.speed025,
      };

  /// Parses stored preference or legacy `natural` / `fast` / `calm`.
  static VoiceSpeedStep parse(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case '0.25':
      case '0.2':
      case 'calm':
        return VoiceSpeedStep.speed025;
      case '0.5':
      case '0.50':
      case 'natural':
        return VoiceSpeedStep.speed050;
      case '0.75':
      case '0.7':
        return VoiceSpeedStep.speed075;
      case '1':
      case '1.0':
      case '1.00':
      case 'fast':
        return VoiceSpeedStep.speed100;
      default:
        return VoiceSpeedStep.speed050;
    }
  }
}

class _TtsTask {
  const _TtsTask(this.text, this.generation, this.done);
  final String text;
  final int generation;
  final Completer<void> done;
}

class TtsService {
  TtsService();

  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  bool _isSpeaking = false;
  String _lastSpokenNormalized = '';
  DateTime _lastSpokenAt = DateTime.fromMillisecondsSinceEpoch(0);
  final StreamController<_TtsTask> _queue = StreamController<_TtsTask>();
  StreamSubscription<void>? _queueSub;
  int _generation = 0;
  static const Duration _duplicateGuardWindow = Duration(milliseconds: 1600);
  VoiceSpeedStep _speedStep = VoiceSpeedStep.speed050;
  final bool _ttsAvailable = true;

  Future<void> initialize() async {
    _queueSub ??= _queue.stream.asyncMap(_speakInternal).listen((_) {});
    if (_initialized) return;
    try {
      dynamic langOk = await _tts.setLanguage('en-US');
      if (langOk != 1 && langOk != true) {
        langOk = await _tts.setLanguage('en-IN');
      }
      if (langOk != 1 && langOk != true) {
        await _tts.setLanguage('en');
      }
      await _applySpeedStepToEngine(_speedStep);
      await _tts.setVolume(1.0);
      await _tts.awaitSpeakCompletion(true);
      _tts.setStartHandler(() => _isSpeaking = true);
      _tts.setCompletionHandler(() => _isSpeaking = false);
      _tts.setCancelHandler(() => _isSpeaking = false);
      _tts.setErrorHandler((dynamic m) {
        debugPrint('[TtsService] engine error: $m');
        _isSpeaking = false;
      });
      _initialized = true;
    } catch (e, st) {
      debugPrint('[TtsService] init failed: $e\n$st');
    }
  }

  Future<void> speak(String text) async {
    await initialize();
    if (!_initialized || !_ttsAvailable) return;
    final done = Completer<void>();
    _queue.add(_TtsTask(text, _generation, done));
    await done.future;
  }

  Future<void> _speakInternal(_TtsTask task) async {
    try {
      if (!_initialized) return;
      if (task.generation != _generation) return;
      final text = task.text;
      final normalized = _normalize(text);
      if (normalized.isEmpty) return;

      final isDuplicate = normalized == _lastSpokenNormalized &&
          DateTime.now().difference(_lastSpokenAt) < _duplicateGuardWindow;
      if (isDuplicate) return;

      if (_isSpeaking) {
        await _tts.stop();
      }
      await _tts.stop();

      await Future<void>.delayed(const Duration(milliseconds: 520));

      final chunks = _splitIntoSpeechChunks(text);
      for (var i = 0; i < chunks.length; i++) {
        if (task.generation != _generation) return;
        await _tts.speak(chunks[i]);
        if (i < chunks.length - 1) {
          await Future<void>.delayed(const Duration(milliseconds: 580));
        }
      }
      _lastSpokenNormalized = normalized;
      _lastSpokenAt = DateTime.now();
    } finally {
      if (!task.done.isCompleted) {
        task.done.complete();
      }
    }
  }

  Future<void> stop() async {
    if (!_ttsAvailable) return;
    _generation++;
    _isSpeaking = false;
    await _tts.stop();
  }

  Future<void> dispose() async {
    await stop();
    await _queueSub?.cancel();
    await _queue.close();
  }

  Future<void> applyVoiceSpeed(VoiceSpeedStep step) async {
    _speedStep = step;
    await initialize();
    if (!_initialized || !_ttsAvailable) return;
    await _applySpeedStepToEngine(step);
  }

  /// Kept for call sites that still say “profile”; prefer [applyVoiceSpeed].
  Future<void> applyVoiceProfile(VoiceSpeedStep step) => applyVoiceSpeed(step);

  VoiceSpeedStep get currentSpeedStep => _speedStep;
  bool get isSpeaking => _isSpeaking;

  String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').trim();

  List<String> _splitIntoSpeechChunks(String text) {
    final source = text.trim();
    if (source.isEmpty) return <String>[];
    final parts = source
        .split(RegExp(r'(?<=[\.\!\?])\s+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return parts.isEmpty ? <String>[source] : parts;
  }

  Future<void> _applySpeedStepToEngine(VoiceSpeedStep step) async {
    final android =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (android) {
      // Android TextToSpeech: ~1.0 ≈ normal; four steps from slower → 1.0.
      final (double rate, double pitch) = switch (step) {
        VoiceSpeedStep.speed025 => (0.58, 1.02),
        VoiceSpeedStep.speed050 => (0.72, 1.03),
        VoiceSpeedStep.speed075 => (0.86, 1.04),
        VoiceSpeedStep.speed100 => (1.0, 1.05),
      };
      await _tts.setSpeechRate(rate);
      await _tts.setPitch(pitch);
      return;
    }
    // iOS / others: flutter_tts uses lower numeric rates (~0.5 default).
    final (double rate, double pitch) = switch (step) {
      VoiceSpeedStep.speed025 => (0.30, 1.02),
      VoiceSpeedStep.speed050 => (0.36, 1.03),
      VoiceSpeedStep.speed075 => (0.43, 1.04),
      VoiceSpeedStep.speed100 => (0.50, 1.05),
    };
    await _tts.setSpeechRate(rate);
    await _tts.setPitch(pitch);
  }
}
