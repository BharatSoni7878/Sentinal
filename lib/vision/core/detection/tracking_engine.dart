import 'dart:math' as math;

import '../../models/detection.dart';
import 'postprocessing.dart';

class TrackedDetection {
  const TrackedDetection({
    required this.id,
    required this.recognition,
    required this.hits,
    required this.misses,
    required this.zone,
    required this.distance,
    required this.confirmed,
    this.motionSpeed = 0.0,
  });

  final int id;
  final Recognition recognition;
  final int hits;
  final int misses;
  final ScreenZone zone;
  final String distance;
  final bool confirmed;
  /// Normalized frame-units per frame (~0–0.25 typical); used for early warnings.
  final double motionSpeed;

  TrackedDetection copyWith({
    int? id,
    Recognition? recognition,
    int? hits,
    int? misses,
    ScreenZone? zone,
    String? distance,
    bool? confirmed,
    double? motionSpeed,
  }) {
    return TrackedDetection(
      id: id ?? this.id,
      recognition: recognition ?? this.recognition,
      hits: hits ?? this.hits,
      misses: misses ?? this.misses,
      zone: zone ?? this.zone,
      distance: distance ?? this.distance,
      confirmed: confirmed ?? this.confirmed,
      motionSpeed: motionSpeed ?? this.motionSpeed,
    );
  }
}

class _CentroidKalman {
  _CentroidKalman(double cx, double cy)
      : _x = cx,
        _y = cy;

  double _x;
  double _y;
  double _vx = 0;
  double _vy = 0;

  void predict() {
    _x += _vx;
    _y += _vy;
  }

  void correct(double zx, double zy) {
    final rx = zx - _x;
    final ry = zy - _y;
    _vx = _vx * 0.88 + rx * 0.42;
    _vy = _vy * 0.88 + ry * 0.42;
    _x = _x * 0.62 + zx * 0.38;
    _y = _y * 0.62 + zy * 0.38;
  }

  double get x => _x;
  double get y => _y;

  /// Speed in normalized coordinates per frame.
  double get speed => math.sqrt(_vx * _vx + _vy * _vy);
}

class _TrackState {
  _TrackState._({
    required this.id,
    required this.recognition,
    required _CentroidKalman kalman,
  }) : _kalman = kalman;

  factory _TrackState.initial(int id, Recognition r) {
    final k = _CentroidKalman(r.centerX, r.centerY);
    return _TrackState._(id: id, recognition: r, kalman: k);
  }

  final int id;
  Recognition recognition;
  final _CentroidKalman _kalman;
  final List<RectNorm> rectHistory = <RectNorm>[];

  int hits = 1;
  int misses = 0;

  void pushHistory(RectNorm r) {
    rectHistory.add(r);
    while (rectHistory.length > 5) {
      rectHistory.removeAt(0);
    }
  }

  void predictKalman() => _kalman.predict();

  void updateKalman(RectNorm r) {
    _kalman.correct(r.centerX, r.centerY);
  }

  double get motionSpeed => _kalman.speed;

  RectNorm predictedRectHint() {
    final r = recognition.rect;
    final cx = _kalman.x;
    final cy = _kalman.y;
    final hw = r.width / 2;
    final hh = r.height / 2;
    return RectNorm(
      left: (cx - hw).clamp(0.0, 1.0),
      top: (cy - hh).clamp(0.0, 1.0),
      right: (cx + hw).clamp(0.0, 1.0),
      bottom: (cy + hh).clamp(0.0, 1.0),
    );
  }
}

class TrackingConfig {
  const TrackingConfig({
    this.iouMatchThreshold = 0.32,
    this.confirmationFrames = 2,
    this.maxMissedFrames = 5,
    this.smoothingAlpha = 0.62,
    this.motionGatePadding = 0.02,
  });

  final double iouMatchThreshold;
  final int confirmationFrames;
  final int maxMissedFrames;
  final double smoothingAlpha;
  final double motionGatePadding;

  TrackingConfig copyWith({
    double? iouMatchThreshold,
    int? confirmationFrames,
    int? maxMissedFrames,
    double? smoothingAlpha,
    double? motionGatePadding,
  }) {
    return TrackingConfig(
      iouMatchThreshold: iouMatchThreshold ?? this.iouMatchThreshold,
      confirmationFrames: confirmationFrames ?? this.confirmationFrames,
      maxMissedFrames: maxMissedFrames ?? this.maxMissedFrames,
      smoothingAlpha: smoothingAlpha ?? this.smoothingAlpha,
      motionGatePadding: motionGatePadding ?? this.motionGatePadding,
    );
  }
}

class ObjectTracker {
  ObjectTracker({TrackingConfig config = const TrackingConfig()})
      : _config = config;

  TrackingConfig _config;
  TrackingConfig get config => _config;

  int _nextId = 1;
  final List<_TrackState> _tracks = <_TrackState>[];

  void updateConfig(TrackingConfig next) {
    _config = next;
  }

  void reset() {
    _tracks.clear();
    _nextId = 1;
  }

  List<TrackedDetection> update(List<Recognition> detections) {
    for (final t in _tracks) {
      t.predictKalman();
    }

    final assigned = <int>{};

    for (final track in _tracks) {
      int bestIdx = -1;
      double bestIou = 0.0;
      final gateRect = track.predictedRectHint();
      final inflated = _inflate(gateRect, _config.motionGatePadding);

      for (int i = 0; i < detections.length; i++) {
        if (assigned.contains(i)) continue;
        if (detections[i].classId != track.recognition.classId) continue;
        final iouPred =
            _iou(inflated, detections[i].rect).clamp(0.0, 1.0);
        final iouLast =
            _iou(track.recognition.rect, detections[i].rect).clamp(0.0, 1.0);
        final score = math.max(iouPred, iouLast);
        if (score > bestIou) {
          bestIou = score;
          bestIdx = i;
        }
      }

      if (bestIdx >= 0 && bestIou >= _config.iouMatchThreshold) {
        final meas = detections[bestIdx];
        track.updateKalman(meas.rect);
        track.recognition = _smooth(track.recognition, meas);
        track.pushHistory(meas.rect);
        track.hits++;
        track.misses = 0;
        assigned.add(bestIdx);
      } else {
        track.misses++;
      }
    }

    for (int i = 0; i < detections.length; i++) {
      if (assigned.contains(i)) continue;
      final r = detections[i];
      final state = _TrackState.initial(_nextId++, r);
      state.pushHistory(r.rect);
      _tracks.add(state);
    }

    _tracks.removeWhere((t) => t.misses > _config.maxMissedFrames);

    final out = <TrackedDetection>[];
    for (final t in _tracks) {
      final zone = Postprocessing.zoneFor(t.recognition);
      final dist = Postprocessing.estimateDistance(t.recognition);
      final speed = t.motionSpeed;
      final rec = t.recognition.copyWith(
        motionSpeed: speed,
        zoneHint: zone.name,
        distanceHint: dist,
      );
      out.add(
        TrackedDetection(
          id: t.id,
          recognition: rec,
          hits: t.hits,
          misses: t.misses,
          zone: zone,
          distance: dist,
          confirmed: t.hits >= _config.confirmationFrames,
          motionSpeed: speed,
        ),
      );
    }
    return out;
  }

  Recognition _smooth(Recognition oldR, Recognition newR) {
    final a = _config.smoothingAlpha;
    double blend(double oldV, double newV) => oldV * a + newV * (1.0 - a);

    return Recognition(
      label: newR.label,
      confidence: blend(oldR.confidence, newR.confidence),
      classId: newR.classId,
      motionSpeed: newR.motionSpeed,
      rect: RectNorm(
        left: blend(oldR.rect.left, newR.rect.left),
        top: blend(oldR.rect.top, newR.rect.top),
        right: blend(oldR.rect.right, newR.rect.right),
        bottom: blend(oldR.rect.bottom, newR.rect.bottom),
      ),
    );
  }

  RectNorm _inflate(RectNorm r, double p) {
    return RectNorm(
      left: (r.left - p).clamp(0.0, 1.0),
      top: (r.top - p).clamp(0.0, 1.0),
      right: (r.right + p).clamp(0.0, 1.0),
      bottom: (r.bottom + p).clamp(0.0, 1.0),
    );
  }

  double _iou(RectNorm a, RectNorm b) {
    final left = a.left > b.left ? a.left : b.left;
    final top = a.top > b.top ? a.top : b.top;
    final right = a.right < b.right ? a.right : b.right;
    final bottom = a.bottom < b.bottom ? a.bottom : b.bottom;
    final iw = (right - left).clamp(0.0, 1.0);
    final ih = (bottom - top).clamp(0.0, 1.0);
    final inter = iw * ih;
    if (inter <= 0) return 0;
    final union = a.area + b.area - inter;
    if (union <= 0) return 0;
    return inter / union;
  }
}
