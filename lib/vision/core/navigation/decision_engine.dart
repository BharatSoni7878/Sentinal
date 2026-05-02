import '../../models/detection.dart';
import '../detection/postprocessing.dart';

enum NavigationPriority { normal, caution, emergency }

class NavigationCommand {
  const NavigationCommand({
    required this.message,
    required this.priority,
  });

  final String message;
  final NavigationPriority priority;
}

/// Hazard-aware navigation from stabilized tracks (uses zone / distance hints when present).
class NavigationDecisionEngine {
  NavigationDecisionEngine({
    this.stopThresholdArea = 0.18,
    this.nearGuidanceThresholdArea = 0.065,
    this.motionCautionSpeed = 0.019,
    this.motionEarlyBiasArea = 0.045,
  });

  /// Minimum box area to trigger full stop in center corridor.
  final double stopThresholdArea;

  /// Minimum area to issue lateral guidance when object is near side corridors.
  final double nearGuidanceThresholdArea;

  /// Normalized tracker speed above ⇒ earlier verbal cue.
  final double motionCautionSpeed;

  /// When motion is high, treat depth as one notch closer for messaging.
  final double motionEarlyBiasArea;

  static const Set<String> _navigationLabels = <String>{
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

  NavigationCommand decide(List<Recognition> recognitions) {
    if (recognitions.isEmpty) {
      return const NavigationCommand(
        message: 'Walk straight',
        priority: NavigationPriority.normal,
      );
    }

    final candidates = recognitions.where((r) {
      final label = r.label.toLowerCase();
      return _navigationLabels.contains(label) ||
          r.confidence >= 0.45 ||
          r.area >= 0.045;
    }).toList();

    if (candidates.isEmpty) {
      return const NavigationCommand(
        message: 'Walk straight',
        priority: NavigationPriority.normal,
      );
    }

    candidates.sort((a, b) => _navigationScore(b).compareTo(_navigationScore(a)));
    final primary = candidates.first;

    final zone = _zoneOf(primary);
    final band = _distanceBandOf(primary);
    final motion = primary.motionSpeed ?? 0.0;

    final bool movingFast = motion >= motionCautionSpeed;
    final bool depthAggressive =
        movingFast && (band.index >= DistanceBand.medium.index || primary.area >= motionEarlyBiasArea);

    if (movingFast && depthAggressive) {
      final lateral = _motionLateralCue(zone);
      if (lateral != null) {
        return NavigationCommand(message: lateral, priority: NavigationPriority.caution);
      }
    }

    final bool blockingNear =
        (band == DistanceBand.near || band == DistanceBand.veryNear) ||
            primary.area >= stopThresholdArea * 0.92;

    if (blockingNear && zone == ScreenZone.center) {
      return const NavigationCommand(
        message: 'Stop immediately',
        priority: NavigationPriority.emergency,
      );
    }

    if (blockingNear && zone == ScreenZone.left) {
      return const NavigationCommand(
        message: 'Move right',
        priority: NavigationPriority.normal,
      );
    }

    if (blockingNear && zone == ScreenZone.right) {
      return const NavigationCommand(
        message: 'Move left',
        priority: NavigationPriority.normal,
      );
    }

    final bool mediumClose =
        band == DistanceBand.medium && primary.area >= nearGuidanceThresholdArea;

    if (mediumClose) {
      if (zone == ScreenZone.left) {
        return const NavigationCommand(
          message: 'Steer slightly right',
          priority: NavigationPriority.normal,
        );
      }
      if (zone == ScreenZone.right) {
        return const NavigationCommand(
          message: 'Steer slightly left',
          priority: NavigationPriority.normal,
        );
      }
      if (zone == ScreenZone.center && primary.area >= stopThresholdArea * 0.55) {
        return const NavigationCommand(
          message: 'Slow down, obstacle ahead',
          priority: NavigationPriority.caution,
        );
      }
    }

    return const NavigationCommand(
      message: 'Walk straight',
      priority: NavigationPriority.normal,
    );
  }

  double _navigationScore(Recognition r) {
    final area = r.area;
    final cx = r.centerX;
    final centerWeight = (1.0 - (cx - 0.5).abs() * 2.0).clamp(0.0, 1.0);
    final motion = r.motionSpeed ?? 0.0;
    final motionBoost = motion > motionCautionSpeed ? motion * 1.6 : 0.0;
    final tier = ClassPrioritizer.effectiveConfidence(r) / (r.confidence + 1e-6);
    return area * 1.05 + centerWeight * 0.14 + motionBoost + (tier - 1.0) * 0.02;
  }

  ScreenZone _zoneOf(Recognition r) {
    final hint = r.zoneHint;
    if (hint != null) {
      for (final z in ScreenZone.values) {
        if (z.name == hint) return z;
      }
    }
    return Postprocessing.zoneFor(r);
  }

  DistanceBand _distanceBandOf(Recognition r) {
    final hint = r.distanceHint;
    if (hint != null) {
      switch (hint) {
        case 'very-near':
          return DistanceBand.veryNear;
        case 'near':
          return DistanceBand.near;
        case 'medium':
          return DistanceBand.medium;
        case 'far':
          return DistanceBand.far;
      }
    }
    return DistanceBand.fromArea(r.area);
  }

  String? _motionLateralCue(ScreenZone zone) {
    switch (zone) {
      case ScreenZone.left:
        return 'Caution, movement on your left, bias right';
      case ScreenZone.right:
        return 'Caution, movement on your right, bias left';
      case ScreenZone.center:
        return 'Caution, something moving ahead';
    }
  }
}
