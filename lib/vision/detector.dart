import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import 'models/detection.dart';
import 'utils/detection_utils.dart';
import 'utils/image_utils.dart';

export 'models/detection.dart';

class Detector {
  /// Primary path (YOLOv8 small export — FP16/INT8 TFLite).
  static const String yolov8sAsset = 'assets/yolov8s.tflite';
  /// Fallback path for sustained low FPS / weak devices.
  static const String yolov8nAsset = 'assets/yolov8n.tflite';
  /// Legacy single-asset layout (`assets/model.tflite`).
  static const String legacyModelAsset = 'assets/model.tflite';
  /// Bundled with main Sentinal app (`pubspec.yaml`).
  static const String sentinalModelAsset = 'assets/models/detect.tflite';
  static const String labelsAsset = 'assets/models/labels.txt';
  /// Above ~0.50 filters anchors whose class logits are ~0 → sigmoid(0)=0.50 (garbage-input epidemic).
  static const double confidenceThreshold = 0.52;

  Detector({String? modelAsset}) : _modelAsset = modelAsset ?? yolov8sAsset;

  String _modelAsset;

  /// Active bundled model path (for diagnostics / switching).
  String get activeModelAsset => _modelAsset;

  Interpreter? _interpreter;
  IsolateInterpreter? _isolateInterpreter;
  List<String> _labels = <String>[];

  bool _inputIsFloat = true;
  /// True when input tensor is `[1, 3, H, W]` (common for YOLO TFLite).
  bool _inputIsNchw = false;
  late int _inputWidth;
  late int _inputHeight;
  dynamic _inputBuffer;
  Map<int, Object>? _outputBuffers;

  /// Last letterbox used for the current frame (maps boxes back to camera aspect).
  LetterboxParams? _letterbox;

  Future<void> load() async {
    _labels = await _loadLabels();

    _interpreter = await Interpreter.fromAsset(_modelAsset);
    final inputTensor = _interpreter!.getInputTensor(0);
    final shape = inputTensor.shape;
    _inputIsFloat = inputTensor.type == TensorType.float32;
    _inputIsNchw = false;
    if (shape.length == 4 && shape[1] == 3 && shape[3] != 3) {
      _inputIsNchw = true;
      _inputHeight = shape[2];
      _inputWidth = shape[3];
    } else if (shape.length == 4 && shape[3] == 3) {
      _inputHeight = shape[1];
      _inputWidth = shape[2];
    } else if (shape.length == 4) {
      _inputHeight = shape[1];
      _inputWidth = shape[2];
    } else {
      _inputHeight = shape[1];
      _inputWidth = shape[2];
    }
    _inputBuffer = _allocateTensor(shape, isFloat: _inputIsFloat);

    final outputs = <int, Object>{};
    for (int i = 0; i < _interpreter!.getOutputTensors().length; i++) {
      final tensor = _interpreter!.getOutputTensor(i);
      outputs[i] = _allocateTensor(tensor.shape, isFloat: true)!;
    }
    _outputBuffers = outputs;
    _isolateInterpreter = await IsolateInterpreter.create(address: _interpreter!.address);
  }

  /// Hot-swap weights at runtime (e.g. YOLOv8s → YOLOv8n). Closes the previous interpreter.
  Future<void> reloadWithAsset(String asset) async {
    if (_interpreter != null &&
        _isolateInterpreter != null &&
        _modelAsset == asset) {
      return;
    }
    await close();
    _modelAsset = asset;
    await load();
  }

  Future<List<Recognition>> runOnFrame(
    CameraImage cameraImage, {
    img.Image Function(img.Image image)? enhancer,
  }) async {
    final rgbRaw = ImageUtils.convertCameraImageToRgb(cameraImage);
    final rgb = enhancer != null ? enhancer(rgbRaw) : rgbRaw;
    final boxed = ImageUtils.letterboxRgb(
      rgb,
      dstWidth: _inputWidth,
      dstHeight: _inputHeight,
    );
    _letterbox = boxed.params;

    _fillInput(boxed.image);
    await _isolateInterpreter!.runForMultipleInputs(<Object>[_inputBuffer], _outputBuffers!);
    var detections = _parseOutputs().map(_mapLetterboxToSource).toList();
    // Bad camera decode / tensor garbage can yield hundreds of ties at ~sigmoid(0)=0.5; cap cost & UI.
    const maxRawBeforeNms = 64;
    if (detections.length > maxRawBeforeNms) {
      detections.sort((a, b) => b.confidence.compareTo(a.confidence));
      detections = detections.sublist(0, maxRawBeforeNms);
    }
    return DetectionUtils.nonMaximumSuppression(detections);
  }

  /// Converts normalized rects from letterboxed model input space into
  /// normalized coords relative to the original camera frame.
  Recognition _mapLetterboxToSource(Recognition r) {
    final lb = _letterbox;
    if (lb == null || lb.resizedWidth < 1 || lb.resizedHeight < 1) {
      return r;
    }

    double mapX(double normModel) {
      final px = normModel * lb.dstWidth;
      final sx = (px - lb.padX) * lb.srcWidth / lb.resizedWidth;
      return (sx / lb.srcWidth).clamp(0.0, 1.0);
    }

    double mapY(double normModel) {
      final py = normModel * lb.dstHeight;
      final sy = (py - lb.padY) * lb.srcHeight / lb.resizedHeight;
      return (sy / lb.srcHeight).clamp(0.0, 1.0);
    }

    var left = mapX(r.rect.left);
    var right = mapX(r.rect.right);
    var top = mapY(r.rect.top);
    var bottom = mapY(r.rect.bottom);
    if (left > right) {
      final t = left;
      left = right;
      right = t;
    }
    if (top > bottom) {
      final t = top;
      top = bottom;
      bottom = t;
    }

    return Recognition(
      label: r.label,
      confidence: r.confidence,
      classId: r.classId,
      rect: RectNorm(left: left, top: top, right: right, bottom: bottom),
    );
  }

  /// Ultralytics YOLOv8 TFLite detection export is typically one tensor:
  /// - `[1, 4 + num_classes, num_anchors]` (channels-first), or
  /// - `[1, num_anchors, 4 + num_classes]` (anchors-first).
  /// Box layout: center-x, center-y, width, height in **pixel** space of the
  /// model input (or normalized 0–1 if every component is ≤ ~1).
  static double _sigmoid(double x) {
    if (x >= 20.0) return 1.0;
    if (x <= -20.0) return 0.0;
    return 1.0 / (1.0 + exp(-x));
  }

  double _read(dynamic v) => (v as num).toDouble();

  /// Reads one prediction cell: channel `c`, anchor index `i`.
  double _yoloCell(
    Object buffer, {
    required bool channelsFirst,
    required int c,
    required int i,
  }) {
    final batch = buffer as List<dynamic>;
    final row = batch[0] as List<dynamic>;
    if (channelsFirst) {
      final channelRow = row[c] as List<dynamic>;
      return _read(channelRow[i]);
    }
    final anchorRow = row[i] as List<dynamic>;
    return _read(anchorRow[c]);
  }

  void _fillInput(img.Image image) {
    final batch = _inputBuffer[0] as List<dynamic>;
    if (_inputIsNchw) {
      final rPlane = batch[0] as List<dynamic>;
      final gPlane = batch[1] as List<dynamic>;
      final bPlane = batch[2] as List<dynamic>;
      for (int y = 0; y < _inputHeight; y++) {
        final rRow = rPlane[y] as List<dynamic>;
        final gRow = gPlane[y] as List<dynamic>;
        final bRow = bPlane[y] as List<dynamic>;
        for (int x = 0; x < _inputWidth; x++) {
          final p = image.getPixel(x, y);
          if (_inputIsFloat) {
            rRow[x] = p.r / 255.0;
            gRow[x] = p.g / 255.0;
            bRow[x] = p.b / 255.0;
          } else {
            rRow[x] = p.r.toInt();
            gRow[x] = p.g.toInt();
            bRow[x] = p.b.toInt();
          }
        }
      }
      return;
    }

    for (int y = 0; y < _inputHeight; y++) {
      final row = batch[y] as List<dynamic>;
      for (int x = 0; x < _inputWidth; x++) {
        final p = image.getPixel(x, y);
        final px = row[x] as List<dynamic>;
        if (_inputIsFloat) {
          px[0] = p.r / 255.0;
          px[1] = p.g / 255.0;
          px[2] = p.b / 255.0;
        } else {
          px[0] = p.r.toInt();
          px[1] = p.g.toInt();
          px[2] = p.b.toInt();
        }
      }
    }
  }

  List<Recognition> _parseOutputs() {
    if (_interpreter == null || _outputBuffers == null) return <Recognition>[];

    final tensors = _interpreter!.getOutputTensors();

    if (tensors.length == 1) {
      final shape = tensors[0].shape;
      final buffer = _outputBuffers![0]!;
      final yolo = _tryParseYoloV8Output(buffer, shape);
      if (yolo != null) {
        return yolo;
      }
    }

    return _parseSsdOutputs();
  }

  /// Returns `null` if [shape] does not look like YOLOv8 TFLite detection output.
  List<Recognition>? _tryParseYoloV8Output(Object buffer, List<int> shape) {
    if (shape.length != 3 || shape[0] != 1) return null;

    final int dim1 = shape[1];
    final int dim2 = shape[2];
    int channels;
    int anchors;
    bool channelsFirst;

    if (dim1 <= dim2) {
      channels = dim1;
      anchors = dim2;
      channelsFirst = true;
    } else {
      channels = dim2;
      anchors = dim1;
      channelsFirst = false;
    }

    final int numClasses = channels - 4;
    if (numClasses < 1 || numClasses > 512) return null;
    // Enough anchors for a real detection head; keep loose so small imgsz exports still parse.
    if (anchors < max(32, channels + 4)) return null;

    final results = <Recognition>[];
    final labelCount = _labels.length;

    for (int i = 0; i < anchors; i++) {
      final cx = _yoloCell(buffer, channelsFirst: channelsFirst, c: 0, i: i);
      final cy = _yoloCell(buffer, channelsFirst: channelsFirst, c: 1, i: i);
      final bw = _yoloCell(buffer, channelsFirst: channelsFirst, c: 2, i: i);
      final bh = _yoloCell(buffer, channelsFirst: channelsFirst, c: 3, i: i);

      double bestScore = 0.0;
      double secondScore = 0.0;
      int bestClass = 0;
      for (int k = 0; k < numClasses; k++) {
        final raw = _yoloCell(buffer, channelsFirst: channelsFirst, c: 4 + k, i: i);
        final p = _sigmoid(raw);
        if (p > bestScore) {
          secondScore = bestScore;
          bestScore = p;
          bestClass = k;
        } else if (p > secondScore) {
          secondScore = p;
        }
      }

      if (bestScore < confidenceThreshold) continue;
      // Uniform logits → many classes tie near 0.5; drop ambiguous anchors.
      if (bestScore < 0.62 && (bestScore - secondScore) < 0.035) continue;

      final bool looksNormalized =
          cx <= 1.05 && cy <= 1.05 && bw <= 1.05 && bh <= 1.05 && bw > 0 && bh > 0;

      double left;
      double top;
      double right;
      double bottom;
      if (looksNormalized) {
        left = (cx - bw / 2.0).clamp(0.0, 1.0);
        top = (cy - bh / 2.0).clamp(0.0, 1.0);
        right = (cx + bw / 2.0).clamp(0.0, 1.0);
        bottom = (cy + bh / 2.0).clamp(0.0, 1.0);
      } else {
        final iw = _inputWidth.toDouble();
        final ih = _inputHeight.toDouble();
        left = ((cx - bw / 2.0) / iw).clamp(0.0, 1.0);
        top = ((cy - bh / 2.0) / ih).clamp(0.0, 1.0);
        right = ((cx + bw / 2.0) / iw).clamp(0.0, 1.0);
        bottom = ((cy + bh / 2.0) / ih).clamp(0.0, 1.0);
      }

      if (right <= left || bottom <= top) continue;

      final int classId = labelCount > 0 ? bestClass.clamp(0, max(0, labelCount - 1)) : bestClass;
      final label = labelCount > 0 ? _labels[classId] : 'class_$bestClass';

      results.add(
        Recognition(
          label: label,
          confidence: bestScore,
          classId: classId,
          rect: RectNorm(left: left, top: top, right: right, bottom: bottom),
        ),
      );
    }

    // Degenerate frame: hundreds of ties at sigmoid(0).
    if (results.length >= 12) {
      var nearHalf = 0;
      for (final r in results) {
        if ((r.confidence - 0.5).abs() <= 0.02) nearHalf++;
      }
      if (nearHalf / results.length >= 0.65) {
        return <Recognition>[];
      }
    }

    return results;
  }

  List<Recognition> _parseSsdOutputs() {
    if (_interpreter == null || _outputBuffers == null) return <Recognition>[];

    final tensors = _interpreter!.getOutputTensors();
    List<List<List<double>>>? boxes;
    List<List<double>>? classes;
    List<List<double>>? scores;
    List<double>? numDetections;
    final matrixCandidates = <List<List<double>>>[];

    for (int i = 0; i < tensors.length; i++) {
      final shape = tensors[i].shape;
      final buffer = _outputBuffers![i]!;

      if (shape.length == 3 && shape[0] == 1 && shape[2] == 4) {
        boxes = _asBoxes(buffer);
      } else if (shape.length == 2 && shape[0] == 1) {
        final m = _asMatrix(buffer);
        if (m != null) matrixCandidates.add(m);
      } else if (shape.length == 1 || (shape.length == 2 && shape[0] == 1 && shape[1] == 1)) {
        numDetections = _asScalar(buffer);
      }
    }

    for (final matrix in matrixCandidates) {
      if (_looksLikeScores(matrix)) {
        scores = matrix;
      } else {
        classes ??= matrix;
      }
    }
    scores ??= matrixCandidates.length > 1 ? matrixCandidates[1] : null;
    classes ??= matrixCandidates.isNotEmpty ? matrixCandidates.first : null;

    if (boxes == null || scores == null || classes == null) return <Recognition>[];

    final int detectedCount = (numDetections != null && numDetections.isNotEmpty)
        ? numDetections.first.round().clamp(1, boxes[0].length)
        : boxes[0].length;

    final results = <Recognition>[];
    for (int i = 0; i < detectedCount; i++) {
      final score = scores[0][i];
      if (score < confidenceThreshold) continue;

      int classId = classes[0][i].round();
      classId = classId.clamp(0, max(0, _labels.length - 1));
      final label = _labels.isNotEmpty ? _labels[classId] : 'object';
      final box = boxes[0][i];

      results.add(
        Recognition(
          label: label,
          confidence: score,
          classId: classId,
          rect: RectNorm(
            left: box[1].clamp(0.0, 1.0),
            top: box[0].clamp(0.0, 1.0),
            right: box[3].clamp(0.0, 1.0),
            bottom: box[2].clamp(0.0, 1.0),
          ),
        ),
      );
    }

    return results;
  }

  Future<List<String>> _loadLabels() async {
    final txt = await rootBundle.loadString(labelsAsset);
    return txt
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .map((e) => e == '???' ? 'object' : e)
        .toList();
  }

  dynamic _allocateTensor(List<int> shape, {required bool isFloat}) {
    if (shape.isEmpty) return isFloat ? 0.0 : 0;
    if (shape.length == 1) {
      return List<dynamic>.filled(shape[0], isFloat ? 0.0 : 0);
    }
    return List<dynamic>.generate(
      shape[0],
      (_) => _allocateTensor(shape.sublist(1), isFloat: isFloat),
    );
  }

  List<List<List<double>>>? _asBoxes(Object o) {
    try {
      final batch = o as List<dynamic>;
      final row0 = batch[0] as List<dynamic>;
      return <List<List<double>>>[
        List<List<double>>.generate(row0.length, (i) {
          final item = row0[i] as List<dynamic>;
          return <double>[
            (item[0] as num).toDouble(),
            (item[1] as num).toDouble(),
            (item[2] as num).toDouble(),
            (item[3] as num).toDouble(),
          ];
        }),
      ];
    } catch (_) {
      return null;
    }
  }

  List<List<double>>? _asMatrix(Object o) {
    try {
      final batch = o as List<dynamic>;
      final row0 = batch[0] as List<dynamic>;
      return <List<double>>[
        List<double>.generate(row0.length, (i) => (row0[i] as num).toDouble()),
      ];
    } catch (_) {
      return null;
    }
  }

  List<double>? _asScalar(Object o) {
    try {
      if (o is List && o.isNotEmpty && o[0] is num) {
        return <double>[(o[0] as num).toDouble()];
      }
      final outer = o as List<dynamic>;
      final inner = outer[0];
      if (inner is List && inner.isNotEmpty && inner[0] is num) {
        return <double>[(inner[0] as num).toDouble()];
      }
      return <double>[0.0];
    } catch (_) {
      return <double>[0.0];
    }
  }

  bool _looksLikeScores(List<List<double>> m) {
    if (m.isEmpty || m.first.isEmpty) return false;
    final row = m.first;
    int scoreLike = 0;
    for (final v in row) {
      if (v >= 0.0 && v <= 1.0) scoreLike++;
    }
    return scoreLike >= (row.length * 0.6).ceil();
  }

  Future<void> close() async {
    await _isolateInterpreter?.close();
    _isolateInterpreter = null;
    _interpreter?.close();
    _interpreter = null;
    _outputBuffers = null;
    _inputBuffer = null;
  }
}
