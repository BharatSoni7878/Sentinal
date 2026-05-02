import '../models/detection.dart';

class DetectionUtils {
  static List<Recognition> nonMaximumSuppression(
    List<Recognition> detections, {
    double iouThreshold = 0.45,
  }) {
    if (detections.isEmpty) return detections;

    final sorted = List<Recognition>.from(detections)
      ..sort((a, b) => b.confidence.compareTo(a.confidence));

    final kept = <Recognition>[];
    for (final candidate in sorted) {
      bool overlaps = false;
      for (final chosen in kept) {
        if (candidate.classId != chosen.classId) continue;
        if (_iou(candidate.rect, chosen.rect) > iouThreshold) {
          overlaps = true;
          break;
        }
      }
      if (!overlaps) kept.add(candidate);
    }
    return kept;
  }

  static double _iou(RectNorm a, RectNorm b) {
    final interLeft = a.left > b.left ? a.left : b.left;
    final interTop = a.top > b.top ? a.top : b.top;
    final interRight = a.right < b.right ? a.right : b.right;
    final interBottom = a.bottom < b.bottom ? a.bottom : b.bottom;

    final interW = (interRight - interLeft).clamp(0.0, 1.0);
    final interH = (interBottom - interTop).clamp(0.0, 1.0);
    final interArea = interW * interH;
    if (interArea <= 0) return 0;

    final areaA = (a.right - a.left).clamp(0.0, 1.0) * (a.bottom - a.top).clamp(0.0, 1.0);
    final areaB = (b.right - b.left).clamp(0.0, 1.0) * (b.bottom - b.top).clamp(0.0, 1.0);
    final union = areaA + areaB - interArea;
    if (union <= 0) return 0;
    return interArea / union;
  }
}
