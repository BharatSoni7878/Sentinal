class Recognition {
  Recognition({
    required this.label,
    required this.confidence,
    required this.rect,
    required this.classId,
    this.trackId,
    this.distanceHint,
    this.zoneHint,
    this.motionSpeed,
  });

  final String label;
  final double confidence;
  final RectNorm rect;
  final int classId;
  final int? trackId;
  final String? distanceHint;
  final String? zoneHint;
  /// Normalized motion magnitude from tracker (optional).
  final double? motionSpeed;

  double get area => rect.area;
  double get centerX => rect.centerX;
  double get centerY => rect.centerY;

  Recognition copyWith({
    String? label,
    double? confidence,
    RectNorm? rect,
    int? classId,
    int? trackId,
    String? distanceHint,
    String? zoneHint,
    double? motionSpeed,
  }) {
    return Recognition(
      label: label ?? this.label,
      confidence: confidence ?? this.confidence,
      rect: rect ?? this.rect,
      classId: classId ?? this.classId,
      trackId: trackId ?? this.trackId,
      distanceHint: distanceHint ?? this.distanceHint,
      zoneHint: zoneHint ?? this.zoneHint,
      motionSpeed: motionSpeed ?? this.motionSpeed,
    );
  }
}

class RectNorm {
  const RectNorm({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => (right - left).clamp(0.0, 1.0);
  double get height => (bottom - top).clamp(0.0, 1.0);
  double get area => width * height;
  double get centerX => (left + right) / 2.0;
  double get centerY => (top + bottom) / 2.0;

  RectNorm copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) {
    return RectNorm(
      left: left ?? this.left,
      top: top ?? this.top,
      right: right ?? this.right,
      bottom: bottom ?? this.bottom,
    );
  }
}
