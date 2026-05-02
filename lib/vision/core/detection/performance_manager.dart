import 'dart:math' as math;

/// FPS gating, optional frame skipping, and latency-driven auto-tuning.
class PerformanceManager {
  PerformanceManager({
    int targetFps = 18,
    this.minFps = 15,
    this.maxFps = 25,
    this.autoTuneEnabled = true,
    int frameSkipInterval = 2,
    this.slowInferenceMsThreshold = 96,
    this.slowStreakBeforeFpsDrop = 4,
    this.slowStreakBeforeLiteModel = 9,
    this.onRecommendLiteModel,
  }) : _targetFps = targetFps.clamp(minFps, maxFps),
       processEveryNthFrame = frameSkipInterval.clamp(1, 4);

  final int minFps;
  final int maxFps;
  bool autoTuneEnabled;

  /// Process 1 of every N camera frames (reduces queue backlog).
  int processEveryNthFrame;

  final double slowInferenceMsThreshold;
  final int slowStreakBeforeFpsDrop;
  final int slowStreakBeforeLiteModel;

  /// Fires when inference has been slow for many consecutive processed frames.
  void Function()? onRecommendLiteModel;

  int _targetFps;

  DateTime _lastInferenceAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _framePhase = 0;
  int _slowStreak = 0;
  int droppedFrames = 0;
  int processedFrames = 0;

  int get targetFps => _targetFps;

  Duration get minInferenceGap =>
      Duration(milliseconds: (1000 / _targetFps).round().clamp(1, 1000));

  bool canProcessNow(DateTime now) {
    _framePhase++;
    if (processEveryNthFrame > 1 &&
        (_framePhase % processEveryNthFrame) != 0) {
      droppedFrames++;
      return false;
    }

    if (now.difference(_lastInferenceAt) < minInferenceGap) {
      droppedFrames++;
      return false;
    }
    _lastInferenceAt = now;
    return true;
  }

  void markProcessed() {
    processedFrames++;
  }

  void setTargetFps(int fps) {
    _targetFps = fps.clamp(minFps, maxFps);
  }

  void tuneForLatency(int inferenceMs) {
    if (inferenceMs > slowInferenceMsThreshold) {
      _slowStreak++;
    } else {
      _slowStreak = math.max(0, _slowStreak - 1);
    }

    if (_slowStreak >= slowStreakBeforeLiteModel) {
      onRecommendLiteModel?.call();
      _slowStreak = 0;
    }

    if (!autoTuneEnabled) return;

    if (_slowStreak >= slowStreakBeforeFpsDrop && _targetFps > minFps) {
      _targetFps--;
      _slowStreak = 0;
    } else if (inferenceMs < 52 && _targetFps < maxFps) {
      _targetFps++;
    }
  }

  void resetLiteModelSignal() {
    _slowStreak = 0;
  }
}
