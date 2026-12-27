import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;

/// Four clockwise corners in normalized coordinates (0–1), relative to the
/// visible image after EXIF orientation and manual rotation.
final class ScanCrop {
  const ScanCrop({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
  });

  final Point<double> topLeft;
  final Point<double> topRight;
  final Point<double> bottomRight;
  final Point<double> bottomLeft;
}

final class ProcessedScanImage {
  const ProcessedScanImage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.sha256Hex,
  });

  /// JPEG pixels without source metadata.
  final Uint8List bytes;
  final int width;
  final int height;

  /// Full SHA-256 of the source bytes, independent of edits.
  final String sha256Hex;
}

/// Prepares a bounded JPEG for an offline queue, off the UI isolate.
final class ScanImageProcessor {
  const ScanImageProcessor();

  static const maxSourceBytes = 20 * 1024 * 1024;
  static const maxOutputBytes = 1000000;
  static const maxLongSide = 2048;

  Future<ProcessedScanImage> process(
    Uint8List source, {
    int quarterTurns = 0,
    ScanCrop? crop,
  }) async {
    if (source.isEmpty || source.length > maxSourceBytes) {
      throw const FormatException('Invalid scan image size.');
    }
    return Isolate.run(() => _process(source, quarterTurns % 4, crop));
  }
}

ProcessedScanImage _process(Uint8List source, int turns, ScanCrop? crop) {
  var original = _decode(source);
  if (original.exif.imageIfd.hasOrientation &&
      original.exif.imageIfd.orientation != 1) {
    original = image.bakeOrientation(original);
  }
  if (crop == null &&
      max(original.width, original.height) > ScanImageProcessor.maxLongSide) {
    original = _resize(original, ScanImageProcessor.maxLongSide);
  }
  if (turns != 0) {
    original = image.copyRotate(original, angle: turns * 90);
  }
  var prepared = _paintPage(original, crop);
  image.adjustColor(prepared, contrast: 1.06);

  while (true) {
    for (final quality in const [82, 72, 62, 52]) {
      final bytes = image.encodeJpg(
        prepared,
        quality: quality,
        chroma: image.JpegChroma.yuv420,
      );
      if (bytes.length <= ScanImageProcessor.maxOutputBytes) {
        return ProcessedScanImage(
          bytes: bytes,
          width: prepared.width,
          height: prepared.height,
          sha256Hex: sha256.convert(source).toString(),
        );
      }
    }
    final longSide = max(prepared.width, prepared.height);
    if (longSide < 320) {
      throw const FormatException('Scan image exceeds the JPEG size limit.');
    }
    prepared = _resize(prepared, longSide * 4 ~/ 5);
  }
}

image.Image _decode(Uint8List source) {
  try {
    final decoder = image.findDecoderForData(source);
    if (decoder == null ||
        !const {
          image.ImageFormat.jpg,
          image.ImageFormat.png,
          image.ImageFormat.webp,
        }.contains(decoder.format)) {
      throw const FormatException('Scan image must be JPEG, PNG or WebP.');
    }
    final info = decoder.startDecode(source);
    if (info == null ||
        info.numFrames != 1 ||
        info.width < 2 ||
        info.height < 2 ||
        info.width > 8192 ||
        info.height > 8192 ||
        info.width * info.height > 64000000) {
      throw const FormatException('Invalid or unsupported scan dimensions.');
    }
    final frame = decoder.decodeFrame(0);
    if (frame == null) {
      throw const FormatException('Scan image could not be decoded.');
    }
    return frame;
  } on FormatException {
    rethrow;
  } on image.ImageException {
    throw const FormatException('Scan image could not be decoded.');
  } on RangeError {
    throw const FormatException('Truncated scan image.');
  }
}

image.Image _resize(image.Image source, int longSide) {
  final scale = longSide / max(source.width, source.height);
  return image.copyResize(
    source,
    width: max(2, (source.width * scale).round()),
    height: max(2, (source.height * scale).round()),
    interpolation: image.Interpolation.average,
  );
}

image.Image _paintPage(image.Image source, ScanCrop? crop) {
  final (int width, int height, _Projection? projection) = crop == null
      ? (source.width, source.height, null)
      : _cropGeometry(source, crop);
  // A fresh RGB canvas copies no EXIF/GPS, text, or source ICC metadata.
  final output = image.Image(width: width, height: height);
  for (final pixel in output) {
    final image.Color sample;
    if (projection == null) {
      sample = source.getPixel(pixel.x, pixel.y);
    } else {
      final point = projection.map(
        pixel.x / (width - 1),
        pixel.y / (height - 1),
      );
      sample = source.getPixelInterpolate(
        point.x.clamp(0, source.width - 1),
        point.y.clamp(0, source.height - 1),
        interpolation: image.Interpolation.linear,
      );
    }
    // Transparent pixels become white paper rather than black JPEG artifacts.
    int whiteBackground(num channel) =>
        ((1 - sample.aNormalized * (1 - channel)) * 255).round();
    pixel.setRgb(
      whiteBackground(sample.rNormalized),
      whiteBackground(sample.gNormalized),
      whiteBackground(sample.bNormalized),
    );
  }
  return output;
}

(int, int, _Projection) _cropGeometry(image.Image source, ScanCrop crop) {
  final normalized = [
    crop.topLeft,
    crop.topRight,
    crop.bottomRight,
    crop.bottomLeft,
  ];
  for (var i = 0; i < 4; i++) {
    final a = normalized[i];
    final b = normalized[(i + 1) % 4];
    final c = normalized[(i + 2) % 4];
    if (!a.x.isFinite ||
        !a.y.isFinite ||
        a.x < 0 ||
        a.x > 1 ||
        a.y < 0 ||
        a.y > 1 ||
        (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) < 0.00001) {
      throw const FormatException(
        'Crop requires four clockwise convex corners.',
      );
    }
  }
  final [a, b, c, d] = normalized
      .map(
        (point) =>
            Point(point.x * (source.width - 1), point.y * (source.height - 1)),
      )
      .toList(growable: false);
  final width = max(a.distanceTo(b), d.distanceTo(c)) + 1;
  final height = max(a.distanceTo(d), b.distanceTo(c)) + 1;
  final scale = min(1.0, ScanImageProcessor.maxLongSide / max(width, height));
  return (
    max(2, (width * scale).round()),
    max(2, (height * scale).round()),
    _Projection(a, b, c, d),
  );
}

/// Inverse homography: sample the skewed source at each regular output pixel.
final class _Projection {
  _Projection(this.a, this.b, Point<double> c, this.d) {
    final dx1 = b.x - c.x;
    final dx2 = d.x - c.x;
    final dy1 = b.y - c.y;
    final dy2 = d.y - c.y;
    final dx3 = a.x - b.x + c.x - d.x;
    final dy3 = a.y - b.y + c.y - d.y;
    final det = dx1 * dy2 - dx2 * dy1;
    if (det.abs() < 0.00001) {
      throw const FormatException('Crop is too small to rectify.');
    }
    g = (dx3 * dy2 - dx2 * dy3) / det;
    h = (dx1 * dy3 - dx3 * dy1) / det;
  }

  final Point<double> a, b, d;
  late final double g, h;

  Point<double> map(double u, double v) {
    final weight = 1 + g * u + h * v;
    return Point(
      (a.x + (b.x - a.x + g * b.x) * u + (d.x - a.x + h * d.x) * v) / weight,
      (a.y + (b.y - a.y + g * b.y) * u + (d.y - a.y + h * d.y) * v) / weight,
    );
  }
}
