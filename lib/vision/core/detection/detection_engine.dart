import 'dart:async';

import 'package:camera/camera.dart';

import '../../detector.dart';
import 'performance_manager.dart';
import 'postprocessing.dart';
import 'preprocessing.dart';
import 'tracking_engine.dart';

enum DetectionPipelineHealth { ok, inferenceFailed, cameraLikelyObstructed }

class DetectionEngineConfig {
  const DetectionEngineConfig({
    this.retryModelLoadCount = 2,
    this.scanningMessageIntervalMs = 2800,
    this.cameraBlockedConsecutiveFrames = 12,
  });

  final int retryModelLoadCount;
  final int scanningMessageIntervalMs;
  final int cameraBlockedConsecutiveFrames;
}

class DetectionEngineResult {
  const DetectionEngineResult({
    required this.rawDetections,
    required this.filteredDetections,
    required this.trackedDetections,
    required this.detectionThreshold,
    required this.inferenceMs,
    this.health = DetectionPipelineHealth.ok,
    this.activeModelAsset,
    this.isLiteModel = false,
  });

  final List<Recognition> rawDetections;
  final List<Recognition> filteredDetections;
  final List<TrackedDetection> trackedDetections;
  final double detectionThreshold;
  final int inferenceMs;
  final DetectionPipelineHealth health;
  final String? activeModelAsset;
  final bool isLiteModel;
}

class DetectionEngineTuning {
  const DetectionEngineTuning({
    required this.baseConfidence,
    required this.minConfidence,
    required this.maxConfidence,
    required this.nmsIou,
    required this.minBoxArea,
    required this.smoothingAlpha,
    required this.confirmationFrames,
    required this.maxMissedFrames,
    required this.targetFps,
    required this.autoTuneFps,
    required this.lowLightBoost,
    required this.contrastBoost,
    required this.sharpen,
    required this.gaussianBlur,
    required this.edgeEnhance,
    required this.frameSkip,
    required this.voiceCooldownMs,
  });

  final double baseConfidence;
  final double minConfidence;
  final double maxConfidence;
  final double nmsIou;
  final double minBoxArea;
  final double smoothingAlpha;
  final int confirmationFrames;
  final int maxMissedFrames;
  final int targetFps;
  final bool autoTuneFps;
  final bool lowLightBoost;
  final bool contrastBoost;
  final bool sharpen;
  final bool gaussianBlur;
  final bool edgeEnhance;
  final int frameSkip;
  final int voiceCooldownMs;
}

enum VisionPreset { indoor, outdoor, night, fast, custom }

class DetectionEngine {
  DetectionEngine({
    Detector? detector,
    Preprocessing? preprocessing,
    Postprocessing? postprocessing,
    ObjectTracker? tracker,
    PerformanceManager? performance,
    this.config = const DetectionEngineConfig(),
  })  : _detector = detector ?? Detector(),
        _preprocessing = preprocessing ?? Preprocessing(),
        _postprocessing = postprocessing ?? Postprocessing(),
        _tracker = tracker ?? ObjectTracker(),
        _ownsPerformanceManager = performance == null,
        _performance = performance ?? PerformanceManager() {
    if (_ownsPerformanceManager) {
      _performance.onRecommendLiteModel = () {
        unawaited(_maybeSwitchToLiteModel());
      };
    }
  }

  final Detector _detector;
  final Preprocessing _preprocessing;
  final Postprocessing _postprocessing;
  final ObjectTracker _tracker;
  final PerformanceManager _performance;
  final bool _ownsPerformanceManager;
  final DetectionEngineConfig config;

  bool _ready = false;
  bool _busy = false;
  bool _usingLiteModel = false;
  int _consecutiveDarkFrames = 0;

  bool get ready => _ready;
  int get targetFps => _performance.targetFps;
  bool get busy => _busy;
  bool get usingLiteModel => _usingLiteModel;
  String? get activeModelAsset => _detector.activeModelAsset;

  DetectionEngineTuning get tuning => DetectionEngineTuning(
        baseConfidence: _postprocessing.config.baseConfidence,
        minConfidence: _postprocessing.config.minConfidence,
        maxConfidence: _postprocessing.config.maxConfidence,
        nmsIou: _postprocessing.config.nmsIouThreshold,
        minBoxArea: _postprocessing.config.minBoxArea,
        smoothingAlpha: _tracker.config.smoothingAlpha,
        confirmationFrames: _tracker.config.confirmationFrames,
        maxMissedFrames: _tracker.config.maxMissedFrames,
        targetFps: _performance.targetFps,
        autoTuneFps: _performance.autoTuneEnabled,
        lowLightBoost: _preprocessing.config.enableLowLightBoost,
        contrastBoost: _preprocessing.config.enableContrastBoost,
        sharpen: _preprocessing.config.enableSharpen,
        gaussianBlur: _preprocessing.config.enableGaussianBlur,
        edgeEnhance: _preprocessing.config.enableEdgeEnhance,
        frameSkip: _performance.processEveryNthFrame,
        voiceCooldownMs: _voiceCooldownMs,
      );

  int _voiceCooldownMs = 2400;

  Future<void> _maybeSwitchToLiteModel() async {
    if (_usingLiteModel || !_ready) return;
    try {
      await _detector.reloadWithAsset(Detector.yolov8nAsset);
      _usingLiteModel = true;
      _performance.resetLiteModelSignal();
    } catch (_) {
      try {
        await _detector.reloadWithAsset(Detector.legacyModelAsset);
        _usingLiteModel = true;
        _performance.resetLiteModelSignal();
      } catch (_) {}
    }
  }

  void updateTuning({
    double? baseConfidence,
    double? minConfidence,
    double? maxConfidence,
    double? nmsIou,
    double? minBoxArea,
    double? smoothingAlpha,
    int? confirmationFrames,
    int? maxMissedFrames,
    int? targetFps,
    bool? autoTuneFps,
    bool? lowLightBoost,
    bool? contrastBoost,
    bool? sharpen,
    bool? gaussianBlur,
    bool? edgeEnhance,
    int? frameSkip,
    int? voiceCooldownMs,
  }) {
    _postprocessing.updateConfig(
      _postprocessing.config.copyWith(
        baseConfidence: baseConfidence,
        minConfidence: minConfidence,
        maxConfidence: maxConfidence,
        nmsIouThreshold: nmsIou,
        minBoxArea: minBoxArea,
      ),
    );
    _tracker.updateConfig(
      _tracker.config.copyWith(
        smoothingAlpha: smoothingAlpha,
        confirmationFrames: confirmationFrames,
        maxMissedFrames: maxMissedFrames,
      ),
    );
    _preprocessing.updateConfig(
      _preprocessing.config.copyWith(
        enableLowLightBoost: lowLightBoost,
        enableContrastBoost: contrastBoost,
        enableSharpen: sharpen,
        enableGaussianBlur: gaussianBlur,
        enableEdgeEnhance: edgeEnhance,
      ),
    );
    if (targetFps != null) {
      _performance.setTargetFps(targetFps);
    }
    if (autoTuneFps != null) {
      _performance.autoTuneEnabled = autoTuneFps;
    }
    if (frameSkip != null) {
      _performance.processEveryNthFrame = frameSkip.clamp(1, 4);
    }
    if (voiceCooldownMs != null) {
      _voiceCooldownMs = voiceCooldownMs.clamp(1200, 6000);
    }
  }

  /// Optional allow-list for COCO-style labels used in navigation.
  void setNavigationLabels(Set<String> labels) {
    _postprocessing.setNavigationLabels(labels);
  }

  void resetTracking() {
    _tracker.reset();
  }

  void applyPreset(VisionPreset preset) {
    switch (preset) {
      case VisionPreset.indoor:
        updateTuning(
          baseConfidence: 0.52,
          nmsIou: 0.36,
          minBoxArea: 0.003,
          smoothingAlpha: 0.64,
          confirmationFrames: 3,
          maxMissedFrames: 5,
          targetFps: 17,
          autoTuneFps: true,
          lowLightBoost: true,
          contrastBoost: true,
          sharpen: false,
          gaussianBlur: false,
          edgeEnhance: false,
          frameSkip: 2,
          voiceCooldownMs: 2400,
        );
        break;
      case VisionPreset.outdoor:
        updateTuning(
          baseConfidence: 0.56,
          nmsIou: 0.35,
          minBoxArea: 0.004,
          smoothingAlpha: 0.58,
          confirmationFrames: 3,
          maxMissedFrames: 4,
          targetFps: 20,
          autoTuneFps: true,
          lowLightBoost: false,
          contrastBoost: false,
          sharpen: false,
          gaussianBlur: false,
          edgeEnhance: false,
          frameSkip: 2,
          voiceCooldownMs: 2200,
        );
        break;
      case VisionPreset.night:
        updateTuning(
          baseConfidence: 0.48,
          nmsIou: 0.40,
          minBoxArea: 0.0025,
          smoothingAlpha: 0.72,
          confirmationFrames: 4,
          maxMissedFrames: 6,
          targetFps: 14,
          autoTuneFps: false,
          lowLightBoost: true,
          contrastBoost: true,
          sharpen: true,
          gaussianBlur: false,
          edgeEnhance: true,
          frameSkip: 2,
          voiceCooldownMs: 2600,
        );
        break;
      case VisionPreset.fast:
        updateTuning(
          baseConfidence: 0.58,
          nmsIou: 0.34,
          minBoxArea: 0.005,
          smoothingAlpha: 0.52,
          confirmationFrames: 3,
          maxMissedFrames: 3,
          targetFps: 22,
          autoTuneFps: false,
          lowLightBoost: false,
          contrastBoost: false,
          sharpen: false,
          gaussianBlur: false,
          edgeEnhance: false,
          frameSkip: 2,
          voiceCooldownMs: 2000,
        );
        break;
      case VisionPreset.custom:
        break;
    }
  }

  Future<void> initialize() async {
    if (_ready) return;
    Object? lastError;
    const ordered = <String>[
      Detector.sentinalModelAsset,
      Detector.yolov8sAsset,
      Detector.yolov8nAsset,
      Detector.legacyModelAsset,
    ];
    for (var attempt = 0; attempt <= config.retryModelLoadCount; attempt++) {
      for (final asset in ordered) {
        try {
          await _detector.reloadWithAsset(asset);
          _ready = true;
          _usingLiteModel =
              asset != Detector.yolov8sAsset;
          applyPreset(VisionPreset.indoor);
          return;
        } catch (e) {
          lastError = e;
        }
      }
    }
    throw StateError('Failed to load detection model: $lastError');
  }

  bool shouldProcessNow(DateTime now) {
    return _performance.canProcessNow(now);
  }

  Future<DetectionEngineResult?> processFrame(CameraImage image) async {
    if (!_ready || _busy) return null;
    _busy = true;
    final watch = Stopwatch()..start();
    var health = DetectionPipelineHealth.ok;

    try {
      List<Recognition> raw;
      try {
        raw = await _detector.runOnFrame(
          image,
          enhancer: _preprocessing.enhanceForDetection,
        );
      } catch (e) {
        health = DetectionPipelineHealth.inferenceFailed;
        raw = <Recognition>[];
      }

      if (_preprocessing.lastFrameLikelyBlocked) {
        _consecutiveDarkFrames++;
        if (_consecutiveDarkFrames >= config.cameraBlockedConsecutiveFrames) {
          health = DetectionPipelineHealth.cameraLikelyObstructed;
        }
      } else {
        _consecutiveDarkFrames = 0;
      }

      final filtered = _postprocessing.process(raw);
      final fallbackDetections = raw
          .where((r) => r.confidence >= 0.32 && r.area >= 0.0008)
          .toList();
      final trackerInput =
          filtered.items.isNotEmpty ? filtered.items : fallbackDetections;
      final trackedAll = _tracker.update(trackerInput);
      final tracked = trackedAll
          .where((t) => t.confirmed || t.hits >= 1)
          .map(
            (t) => t.copyWith(
              recognition: t.recognition.copyWith(
                trackId: t.id,
                zoneHint: t.zone.name,
                distanceHint: t.distance,
                motionSpeed: t.motionSpeed,
              ),
            ),
          )
          .toList();

      watch.stop();
      _performance.markProcessed();
      _performance.tuneForLatency(watch.elapsedMilliseconds);

      return DetectionEngineResult(
        rawDetections: raw,
        filteredDetections: trackerInput,
        trackedDetections: tracked,
        detectionThreshold: filtered.dynamicConfidenceThreshold,
        inferenceMs: watch.elapsedMilliseconds,
        health: health,
        activeModelAsset: _detector.activeModelAsset,
        isLiteModel: _usingLiteModel,
      );
    } finally {
      _busy = false;
    }
  }

  Future<void> dispose() async {
    await _detector.close();
  }

  int get configuredVoiceCooldownMs => _voiceCooldownMs;
}
