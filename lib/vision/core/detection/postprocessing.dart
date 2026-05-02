import '../../models/detection.dart';
import '../../utils/detection_utils.dart';
import 'spatial.dart';

export 'spatial.dart' show ScreenZone, DistanceBand;

class PostprocessingConfig {
  const PostprocessingConfig({
    this.baseConfidence = 0.44,
    this.minConfidence = 0.30,
    this.maxConfidence = 0.72,
    this.nmsIouThreshold = 0.38,
    this.minBoxArea = 0.0012,
    this.crowdedSceneBoost = 0.055,
    this.sparseSceneRelax = 0.048,
    this.looseRawConfidence = 0.28,
    this.crowdedRawCount = 6,
    this.sparseRawMax = 3,
  });

  final double baseConfidence;
  final double minConfidence;
  final double maxConfidence;
  /// Lower ⇒ stronger suppression (merges more overlapping boxes).
  final double nmsIouThreshold;
  final double minBoxArea;
  final double crowdedSceneBoost;
  final double sparseSceneRelax;
  final double looseRawConfidence;
  final int crowdedRawCount;
  final int sparseRawMax;

  PostprocessingConfig copyWith({
    double? baseConfidence,
    double? minConfidence,
    double? maxConfidence,
    double? nmsIouThreshold,
    double? minBoxArea,
    double? crowdedSceneBoost,
    double? sparseSceneRelax,
    double? looseRawConfidence,
    int? crowdedRawCount,
    int? sparseRawMax,
  }) {
    return PostprocessingConfig(
      baseConfidence: baseConfidence ?? this.baseConfidence,
      minConfidence: minConfidence ?? this.minConfidence,
      maxConfidence: maxConfidence ?? this.maxConfidence,
      nmsIouThreshold: nmsIouThreshold ?? this.nmsIouThreshold,
      minBoxArea: minBoxArea ?? this.minBoxArea,
      crowdedSceneBoost: crowdedSceneBoost ?? this.crowdedSceneBoost,
      sparseSceneRelax: sparseSceneRelax ?? this.sparseSceneRelax,
      looseRawConfidence: looseRawConfidence ?? this.looseRawConfidence,
      crowdedRawCount: crowdedRawCount ?? this.crowdedRawCount,
      sparseRawMax: sparseRawMax ?? this.sparseRawMax,
    );
  }
}

class DetectionSnapshot {
  const DetectionSnapshot({
    required this.items,
    required this.dynamicConfidenceThreshold,
  });

  final List<Recognition> items;
  final double dynamicConfidenceThreshold;
}

/// Priority tiers for navigation-critical classes (confidence scaling).
class ClassPrioritizer {
  static const Set<String> highPriority = <String>{
    'person',
    'car',
    'bus',
    'truck',
    'motorcycle',
  };

  static const Set<String> mediumPriority = <String>{
    'bicycle',
  };

  static double tierMultiplier(String label) {
    final l = label.toLowerCase();
    if (highPriority.contains(l)) return 1.0;
    if (mediumPriority.contains(l)) return 0.93;
    return 0.86;
  }

  static double effectiveConfidence(Recognition r) =>
      r.confidence * tierMultiplier(r.label);
}

class Postprocessing {
  Postprocessing({
    PostprocessingConfig config = const PostprocessingConfig(),
    Set<String>? navigationLabels,
  })  : _config = config,
        _navigationLabels = navigationLabels ??
            <String>{
              'person',
              'car',
              'bicycle',
              'motorcycle',
              'bus',
              'truck',
              'dog',
              'chair',
              'dining table',
              'laptop',
              'tv',
              'cell phone',
              'couch',
              'obstacle',
            };

  PostprocessingConfig _config;
  Set<String> _navigationLabels;

  PostprocessingConfig get config => _config;
  Set<String> get navigationLabels => Set<String>.unmodifiable(_navigationLabels);

  void updateConfig(PostprocessingConfig next) {
    _config = next;
  }

  void setNavigationLabels(Set<String> labels) {
    _navigationLabels = Set<String>.from(labels);
  }

  DetectionSnapshot process(List<Recognition> raw) {
    final threshold = _dynamicConfidence(raw);

    final filtered = raw.where((r) {
      final label = r.label.toLowerCase();
      if (r.area < config.minBoxArea) return false;
      final isNavigationClass = _navigationLabels.contains(label);
      final effective = ClassPrioritizer.effectiveConfidence(r);
      if (isNavigationClass) {
        return effective >= threshold;
      }
      // Fallback for label-map mismatches (common when switching models):
      // keep strong unknown classes so boxes still appear instead of zero detections.
      return r.confidence >= (threshold + 0.10);
    }).toList();

    final dedup = DetectionUtils.nonMaximumSuppression(
      filtered,
      iouThreshold: config.nmsIouThreshold,
    );

    return DetectionSnapshot(
      items: dedup,
      dynamicConfidenceThreshold: threshold,
    );
  }

  double _dynamicConfidence(List<Recognition> raw) {
    if (raw.isEmpty) return config.baseConfidence;

    final looseCount =
        raw.where((e) => e.confidence >= config.looseRawConfidence).length;
    var threshold = config.baseConfidence;

    if (looseCount >= config.crowdedRawCount) {
      threshold += config.crowdedSceneBoost;
    } else if (looseCount >= 4) {
      threshold += config.crowdedSceneBoost * 0.55;
    }

    if (raw.length <= config.sparseRawMax && looseCount <= 2) {
      threshold -= config.sparseSceneRelax;
    }

    final avgConf =
        raw.map((e) => e.confidence).reduce((a, b) => a + b) / raw.length;
    threshold += (0.52 - avgConf) * 0.22;

    return threshold.clamp(config.minConfidence, config.maxConfidence);
  }

  static ScreenZone zoneFor(Recognition r) =>
      ScreenZone.fromCenterX(r.centerX);

  static String estimateDistance(Recognition r) =>
      DistanceBand.fromArea(r.area).hintLabel;
}
