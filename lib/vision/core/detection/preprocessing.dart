import 'dart:math' as math;

import 'package:image/image.dart' as img;

class PreprocessingConfig {
  const PreprocessingConfig({
    this.enableLowLightBoost = true,
    this.lowLightThreshold = 70.0,
    this.maxBrightnessBoost = 28,
    this.enableContrastBoost = true,
    this.contrastGain = 1.08,
    this.enableSharpen = false,
    this.enableGaussianBlur = true,
    this.enableEdgeEnhance = false,
    this.darkFrameThreshold = 12.0,
  });

  final bool enableLowLightBoost;
  final double lowLightThreshold;
  final int maxBrightnessBoost;
  final bool enableContrastBoost;
  final double contrastGain;
  final bool enableSharpen;
  /// Light noise reduction before inference (small kernel).
  final bool enableGaussianBlur;
  /// Mild unsharp mask; slightly increases latency — optional.
  final bool enableEdgeEnhance;
  /// Mean luminance below this ⇒ likely lens covered / pitch black.
  final double darkFrameThreshold;

  PreprocessingConfig copyWith({
    bool? enableLowLightBoost,
    double? lowLightThreshold,
    int? maxBrightnessBoost,
    bool? enableContrastBoost,
    double? contrastGain,
    bool? enableSharpen,
    bool? enableGaussianBlur,
    bool? enableEdgeEnhance,
    double? darkFrameThreshold,
  }) {
    return PreprocessingConfig(
      enableLowLightBoost: enableLowLightBoost ?? this.enableLowLightBoost,
      lowLightThreshold: lowLightThreshold ?? this.lowLightThreshold,
      maxBrightnessBoost: maxBrightnessBoost ?? this.maxBrightnessBoost,
      enableContrastBoost: enableContrastBoost ?? this.enableContrastBoost,
      contrastGain: contrastGain ?? this.contrastGain,
      enableSharpen: enableSharpen ?? this.enableSharpen,
      enableGaussianBlur: enableGaussianBlur ?? this.enableGaussianBlur,
      enableEdgeEnhance: enableEdgeEnhance ?? this.enableEdgeEnhance,
      darkFrameThreshold: darkFrameThreshold ?? this.darkFrameThreshold,
    );
  }
}

class Preprocessing {
  Preprocessing({PreprocessingConfig config = const PreprocessingConfig()})
      : _config = config;

  PreprocessingConfig _config;
  PreprocessingConfig get config => _config;

  /// Mean luminance of the **incoming** camera RGB before enhancements.
  double lastInputMeanLuminance = 128.0;

  void updateConfig(PreprocessingConfig next) {
    _config = next;
  }

  img.Image enhanceForDetection(img.Image source) {
    lastInputMeanLuminance = _estimateLuminance(source);
    var out = img.Image.from(source);

    if (config.enableLowLightBoost &&
        lastInputMeanLuminance < config.lowLightThreshold) {
      final diff = config.lowLightThreshold - lastInputMeanLuminance;
      final boost = math.min(config.maxBrightnessBoost, diff.round());
      out = img.adjustColor(out, brightness: boost / 100.0);
    }

    if (config.enableContrastBoost) {
      out = img.adjustColor(out, contrast: config.contrastGain);
    }

    if (config.enableGaussianBlur) {
      out = img.gaussianBlur(out, radius: 1);
    }

    if (config.enableEdgeEnhance) {
      final blurred = img.gaussianBlur(img.Image.from(out), radius: 2);
      out = _unsharpMask(out, blurred, amount: 0.35);
    }

    if (config.enableSharpen) {
      out = img.convolution(
        out,
        filter: <num>[
          0, -1, 0,
          -1, 5, -1,
          0, -1, 0,
        ],
      );
    }
    return out;
  }

  bool get lastFrameLikelyBlocked =>
      lastInputMeanLuminance < config.darkFrameThreshold;

  img.Image _unsharpMask(img.Image base, img.Image blurred, {required double amount}) {
    final w = base.width;
    final h = base.height;
    final out = img.Image(width: w, height: h);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final pb = base.getPixel(x, y);
        final pu = blurred.getPixel(x, y);
        double clampChannel(double v) => v.clamp(0.0, 255.0);
        out.setPixelRgba(
          x,
          y,
          clampChannel(pb.r + amount * (pb.r - pu.r)).round(),
          clampChannel(pb.g + amount * (pb.g - pu.g)).round(),
          clampChannel(pb.b + amount * (pb.b - pu.b)).round(),
          pb.a.toInt(),
        );
      }
    }
    return out;
  }

  double _estimateLuminance(img.Image image) {
    final int stepX = math.max(1, image.width ~/ 32);
    final int stepY = math.max(1, image.height ~/ 32);
    double sum = 0.0;
    int count = 0;
    for (int y = 0; y < image.height; y += stepY) {
      for (int x = 0; x < image.width; x += stepX) {
        final p = image.getPixel(x, y);
        sum += 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        count++;
      }
    }
    if (count == 0) return 128.0;
    return sum / count;
  }
}
