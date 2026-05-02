import 'dart:math' show max, min;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:image/image.dart' as img;

/// Params for Ultralytics-style letterbox (aspect-preserving resize + pad).
class LetterboxParams {
  const LetterboxParams({
    required this.padX,
    required this.padY,
    required this.resizedWidth,
    required this.resizedHeight,
    required this.srcWidth,
    required this.srcHeight,
    required this.dstWidth,
    required this.dstHeight,
  });

  /// Left padding (pixels): resized image starts at x = padX.
  final double padX;

  /// Top padding (pixels).
  final double padY;

  /// Width of the scaled (unpadded) content.
  final int resizedWidth;

  /// Height of the scaled (unpadded) content.
  final int resizedHeight;

  final int srcWidth;
  final int srcHeight;
  final int dstWidth;
  final int dstHeight;
}

class LetterboxedRgb {
  const LetterboxedRgb({required this.image, required this.params});

  final img.Image image;
  final LetterboxParams params;
}

class ImageUtils {
  static img.Image convertCameraImageToRgb(CameraImage image) {
    // Prefer NV21 on Android (native packs chroma correctly). Also accept raw=17 when
    // platform_interface maps format to unknown.
    if (_isNv21(image)) {
      return _nv21PackedToRgb(image);
    }
    if (image.format.group == ImageFormatGroup.yuv420) {
      return _yuv420ToRgb(image);
    }
    if (image.format.group == ImageFormatGroup.bgra8888) {
      return _bgra8888ToRgb(image);
    }
    throw UnsupportedError(
      'Unsupported camera format: ${image.format.group} raw=${image.format.raw}',
    );
  }

  /// Android [ImageFormat.NV21] == 17.
  static bool _isNv21(CameraImage image) {
    if (image.format.group == ImageFormatGroup.nv21) return true;
    if (defaultTargetPlatform == TargetPlatform.android &&
        image.format.raw == 17 &&
        image.planes.length == 1) {
      return true;
    }
    return false;
  }

  /// Single-plane NV21 from Android camera plugin: **packed** luminance `width×height`,
  /// then chroma rows with stride `width` (V,U,V,U,…). Chroma starts at index `width*height`
  /// — not `bytesPerRow*height`, which can spill into UV bytes when OEM reports padded stride.
  static img.Image _nv21PackedToRgb(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final plane = image.planes.first;
    final bytes = plane.bytes;

    final int yPackedPixels = width * height;

    final rgb = img.Image(width: width, height: height);

    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final yi = y * width + x;
        final yIdx = min(yi, yPackedPixels - 1).clamp(0, bytes.length - 1);
        final yp = bytes[yIdx];

        final uvRow = y >> 1;
        final uvCol = x >> 1;
        final co = yPackedPixels + uvRow * width + uvCol * 2;

        var vp = 128;
        var up = 128;
        if (co + 1 < bytes.length) {
          vp = bytes[co];
          up = bytes[co + 1];
        }

        final r = (yp + 1.402 * (vp - 128)).round().clamp(0, 255);
        final g = (yp - 0.344136 * (up - 128) - 0.714136 * (vp - 128))
            .round()
            .clamp(0, 255);
        final b = (yp + 1.772 * (up - 128)).round().clamp(0, 255);

        rgb.setPixelRgb(x, y, r, g, b);
      }
    }
    return rgb;
  }

  /// Letterbox [src] into [dstWidth]×[dstHeight] without stretching content.
  /// Padding matches YOLO defaults (gray 114). Tensor fill uses this image.
  static LetterboxedRgb letterboxRgb(
    img.Image src, {
    required int dstWidth,
    required int dstHeight,
    int padR = 114,
    int padG = 114,
    int padB = 114,
  }) {
    final srcW = src.width;
    final srcH = src.height;
    if (srcW <= 0 || srcH <= 0) {
      throw ArgumentError('Invalid source image size ${srcW}x$srcH');
    }

    final scale = min(dstWidth / srcW, dstHeight / srcH);
    final newW = max(1, (srcW * scale).round());
    final newH = max(1, (srcH * scale).round());
    final padX = (dstWidth - newW) / 2.0;
    final padY = (dstHeight - newH) / 2.0;
    final padLeft = padX.floor();
    final padTop = padY.floor();

    final canvas = img.Image(width: dstWidth, height: dstHeight);
    img.fill(
      canvas,
      color: img.ColorRgb8(padR, padG, padB),
    );

    final resized = img.copyResize(
      src,
      width: newW,
      height: newH,
      interpolation: img.Interpolation.linear,
    );

    img.compositeImage(
      canvas,
      resized,
      dstX: padLeft,
      dstY: padTop,
      blend: img.BlendMode.alpha,
    );

    return LetterboxedRgb(
      image: canvas,
      params: LetterboxParams(
        padX: padLeft.toDouble(),
        padY: padTop.toDouble(),
        resizedWidth: newW,
        resizedHeight: newH,
        srcWidth: srcW,
        srcHeight: srcH,
        dstWidth: dstWidth,
        dstHeight: dstHeight,
      ),
    );
  }

  static img.Image _bgra8888ToRgb(CameraImage image) {
    final plane = image.planes.first;
    return img.Image.fromBytes(
      width: image.width,
      height: image.height,
      bytes: plane.bytes.buffer,
      order: img.ChannelOrder.bgra,
    );
  }

  static img.Image _yuv420ToRgb(CameraImage image) {
    if (image.planes.length < 3) {
      throw UnsupportedError('YUV420 expected 3 planes, got ${image.planes.length}');
    }
    final uPs = image.planes[1].bytesPerPixel ?? 1;
    // Semi-planar chroma (NV21-like): interleaved V,U in plane 1 — reading plane 2 at the
    // same index corrupts color and confuses YOLO.
    if (uPs >= 2) {
      return _yuv420SemiPlanarVuToRgb(image);
    }
    return _yuv420PlanarToRgb(image);
  }

  static img.Image _yuv420SemiPlanarVuToRgb(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final yPlane = image.planes[0];
    final uvPlane = image.planes[1];
    final yBytes = yPlane.bytes;
    final uvBytes = uvPlane.bytes;
    final yRowStride = yPlane.bytesPerRow;
    final yPixStride = yPlane.bytesPerPixel ?? 1;
    final uvRowStride = uvPlane.bytesPerRow;
    final uvPixStride = uvPlane.bytesPerPixel ?? 2;

    final rgb = img.Image(width: width, height: height);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final yi = y * yRowStride + x * yPixStride;
        final yp = yBytes[yi < yBytes.length ? yi : yBytes.length - 1];

        final uvOffset = (y >> 1) * uvRowStride + (x >> 1) * uvPixStride;
        final o = uvOffset < uvBytes.length - 1 ? uvOffset : uvBytes.length - 2;
        final vp = uvBytes[o];
        final up = uvBytes[o + 1];

        final r = (yp + 1.402 * (vp - 128)).round().clamp(0, 255);
        final g = (yp - 0.344136 * (up - 128) - 0.714136 * (vp - 128))
            .round()
            .clamp(0, 255);
        final b = (yp + 1.772 * (up - 128)).round().clamp(0, 255);

        rgb.setPixelRgb(x, y, r, g, b);
      }
    }
    return rgb;
  }

  static img.Image _yuv420PlanarToRgb(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final yBytes = yPlane.bytes;
    final uBytes = uPlane.bytes;
    final vBytes = vPlane.bytes;
    final yRowStride = yPlane.bytesPerRow;
    final yPixStride = yPlane.bytesPerPixel ?? 1;
    final uRowStride = uPlane.bytesPerRow;
    final uPixStride = uPlane.bytesPerPixel ?? 1;
    final vRowStride = vPlane.bytesPerRow;
    final vPixStride = vPlane.bytesPerPixel ?? 1;

    final rgb = img.Image(width: width, height: height);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final yIndex = y * yRowStride + x * yPixStride;
        final uvRow = y >> 1;
        final uvCol = x >> 1;
        final uIndex = uvRow * uRowStride + uvCol * uPixStride;
        final vIndex = uvRow * vRowStride + uvCol * vPixStride;

        final yp = yBytes[yIndex < yBytes.length ? yIndex : yBytes.length - 1];
        final up = uBytes[uIndex < uBytes.length ? uIndex : uBytes.length - 1];
        final vp = vBytes[vIndex < vBytes.length ? vIndex : vBytes.length - 1];

        final r = (yp + 1.402 * (vp - 128)).round().clamp(0, 255);
        final g = (yp - 0.344136 * (up - 128) - 0.714136 * (vp - 128))
            .round()
            .clamp(0, 255);
        final b = (yp + 1.772 * (up - 128)).round().clamp(0, 255);

        rgb.setPixelRgb(x, y, r, g, b);
      }
    }
    return rgb;
  }
}
