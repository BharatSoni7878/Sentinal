/// Horizontal corridor zones for navigation (normalized frame coordinates).
enum ScreenZone {
  left,
  center,
  right;

  static ScreenZone fromCenterX(double cx) {
    if (cx < 1 / 3) return ScreenZone.left;
    if (cx > 2 / 3) return ScreenZone.right;
    return ScreenZone.center;
  }
}

/// Depth bands derived from bounding-box scale (proxy for distance).
enum DistanceBand {
  far,
  medium,
  near,
  veryNear;

  static DistanceBand fromArea(double area) {
    if (area > 0.22) return DistanceBand.veryNear;
    if (area > 0.12) return DistanceBand.near;
    if (area > 0.045) return DistanceBand.medium;
    return DistanceBand.far;
  }

  /// Strings stored on [Recognition.distanceHint] for TTS / debugging.
  String get hintLabel {
    switch (this) {
      case DistanceBand.far:
        return 'far';
      case DistanceBand.medium:
        return 'medium';
      case DistanceBand.near:
        return 'near';
      case DistanceBand.veryNear:
        return 'very-near';
    }
  }

  bool get isNearOrCloser =>
      this == DistanceBand.near || this == DistanceBand.veryNear;
}
