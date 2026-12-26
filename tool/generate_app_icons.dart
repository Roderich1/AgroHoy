import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

/// Generates deterministic AgroHoy launcher icons for Android (legacy +
/// Adaptive Icon API 26+) and iOS (`AppIcon.appiconset`, opaque RGB with no
/// alpha channel) using only `package:image/image.dart` offline.
void main() {
  final root = Directory.current;

  const androidLegacySizes = <String, int>{
    'mipmap-mdpi': 48,
    'mipmap-hdpi': 72,
    'mipmap-xhdpi': 96,
    'mipmap-xxhdpi': 144,
    'mipmap-xxxhdpi': 192,
  };

  const androidForegroundSizes = <String, int>{
    'mipmap-mdpi': 108,
    'mipmap-hdpi': 162,
    'mipmap-xhdpi': 216,
    'mipmap-xxhdpi': 324,
    'mipmap-xxxhdpi': 432,
  };

  var generatedCount = 0;

  for (final entry in androidLegacySizes.entries) {
    final path =
        '${root.path}/android/app/src/main/res/${entry.key}/ic_launcher.png';
    final image = _renderIcon(
      size: entry.value,
      transparentBackground: false,
      includeAlpha: true,
      emblemScale: 0.90,
    );
    _writeAndVerifyPng(
      path: path,
      image: image,
      expectedSize: entry.value,
      expectOpaqueRgb: false,
    );
    generatedCount++;
  }

  for (final entry in androidForegroundSizes.entries) {
    final path =
        '${root.path}/android/app/src/main/res/${entry.key}/ic_launcher_foreground.png';
    // Android adaptive icon safe zone is ~66dp inside 108dp (~0.611).
    final image = _renderIcon(
      size: entry.value,
      transparentBackground: true,
      includeAlpha: true,
      emblemScale: 0.60,
    );
    _writeAndVerifyPng(
      path: path,
      image: image,
      expectedSize: entry.value,
      expectOpaqueRgb: false,
    );
    generatedCount++;
  }

  final iosDir =
      '${root.path}/ios/Runner/Assets.xcassets/AppIcon.appiconset';
  final contentsFile = File('$iosDir/Contents.json');
  if (!contentsFile.existsSync()) {
    stderr.writeln('Missing iOS Contents.json at ${contentsFile.path}');
    exitCode = 1;
    return;
  }

  final contents =
      jsonDecode(contentsFile.readAsStringSync()) as Map<String, dynamic>;
  final images = contents['images'] as List<dynamic>;
  final iosTargets = <String, int>{};
  for (final raw in images) {
    final map = raw as Map<String, dynamic>;
    final filename = map['filename'] as String?;
    final sizeText = map['size'] as String?;
    final scaleText = map['scale'] as String?;
    if (filename == null || sizeText == null || scaleText == null) {
      continue;
    }
    final baseSize = double.parse(sizeText.split('x').first);
    final scale = int.parse(scaleText.replaceAll('x', ''));
    final px = (baseSize * scale).round();
    final existing = iosTargets[filename];
    if (existing != null && existing != px) {
      stderr.writeln(
        'Conflicting pixel dimensions for $filename: $existing vs $px',
      );
      exitCode = 1;
      return;
    }
    iosTargets[filename] = px;
  }

  final sortedIos = iosTargets.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  for (final entry in sortedIos) {
    final path = '$iosDir/${entry.key}';
    final image = _renderIcon(
      size: entry.value,
      transparentBackground: false,
      includeAlpha: false,
      emblemScale: 0.90,
    );
    _writeAndVerifyPng(
      path: path,
      image: image,
      expectedSize: entry.value,
      expectOpaqueRgb: true,
    );
    generatedCount++;
  }

  stdout.writeln(
    'Generated and verified $generatedCount AgroHoy icon PNGs '
    '(${androidLegacySizes.length} Android legacy, '
    '${androidForegroundSizes.length} Android adaptive foreground, '
    '${sortedIos.length} iOS opaque RGB).',
  );
}

void _writeAndVerifyPng({
  required String path,
  required img.Image image,
  required int expectedSize,
  required bool expectOpaqueRgb,
}) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  final bytes = img.encodePng(image, level: 9);
  file.writeAsBytesSync(bytes, flush: true);

  final decoded = img.decodePng(file.readAsBytesSync());
  if (decoded == null) {
    throw StateError('Failed to decode generated PNG: $path');
  }
  if (decoded.width != expectedSize || decoded.height != expectedSize) {
    throw StateError(
      'Dimension mismatch for $path: expected ${expectedSize}x$expectedSize, '
      'got ${decoded.width}x${decoded.height}.',
    );
  }
  if (expectOpaqueRgb && (decoded.numChannels != 3 || decoded.hasAlpha)) {
    throw StateError(
      'iOS icon $path must be opaque 3-channel RGB without alpha '
      '(got numChannels=${decoded.numChannels}, hasAlpha=${decoded.hasAlpha}).',
    );
  }
}

/// Renders the AgroHoy brand mark using 4×4 supersampling for crisp edges.
///
/// Palette:
/// - Background gradient: `#1E4E8C` -> `#153661`
/// - Primary emblem (soy sprout + stem): `#FFFFFF`
/// - Accent (top bud + reconciliation check arc): `#DBEAFE`
img.Image _renderIcon({
  required int size,
  required bool transparentBackground,
  required bool includeAlpha,
  required double emblemScale,
}) {
  final image = img.Image(
    width: size,
    height: size,
    numChannels: includeAlpha ? 4 : 3,
  );

  // Use 4x4 supersampling for small/medium sizes and 2x2 for 1024px to stay fast
  // while keeping razor-sharp anti-aliasing across every density.
  final samples = size >= 512 ? 2 : 4;
  final invSamplesSq = 1.0 / (samples * samples);

  const bgTopR = 0x1E, bgTopG = 0x4E, bgTopB = 0x8C;
  const bgBotR = 0x15, bgBotG = 0x36, bgBotB = 0x61;
  const accentR = 0xDB, accentG = 0xEA, accentB = 0xFE;

  final invEmblemScale = 1.0 / emblemScale;

  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      var outR = 0.0;
      var outG = 0.0;
      var outB = 0.0;
      var outA = 0.0;

      for (var sy = 0; sy < samples; sy++) {
        final fy = (y + (sy + 0.5) / samples) / size;
        final ny = fy * 2.0 - 1.0;

        for (var sx = 0; sx < samples; sx++) {
          final fx = (x + (sx + 0.5) / samples) / size;
          final nx = fx * 2.0 - 1.0;

          double r = 0.0;
          double g = 0.0;
          double b = 0.0;
          double a = 0.0;

          if (!transparentBackground) {
            final t = (fx * 0.45 + fy * 0.55).clamp(0.0, 1.0);
            // Subtle top-center soft glow so the icon keeps depth on dark/light walls.
            final gx = nx;
            final gy = ny + 0.35;
            final glow = math.max(0.0, 1.0 - math.sqrt(gx * gx + gy * gy) * 0.72);
            final glowAmt = glow * glow * 0.14;
            r = bgTopR + (bgBotR - bgTopR) * t;
            g = bgTopG + (bgBotG - bgTopG) * t;
            b = bgTopB + (bgBotB - bgTopB) * t;
            r = r + (255.0 - r) * glowAmt;
            g = g + (255.0 - g) * glowAmt;
            b = b + (255.0 - b) * glowAmt;
            a = 1.0;
          }

          final ex = nx * invEmblemScale;
          final ey = ny * invEmblemScale;

          // Layer 1: Accent reconciliation check-arc below the sprout (#DBEAFE).
          if (_isInCheckArc(ex, ey)) {
            r = accentR.toDouble();
            g = accentG.toDouble();
            b = accentB.toDouble();
            a = 1.0;
          }

          // Layer 2: Accent top center sprout bud (#DBEAFE), separated cleanly
          // above the stem tip.
          if (_isInLeaf(
            ex,
            ey,
            ax: 0.0,
            ay: -0.10,
            bx: 0.0,
            by: -0.60,
            widthRatio: 0.38,
          )) {
            r = accentR.toDouble();
            g = accentG.toDouble();
            b = accentB.toDouble();
            a = 1.0;
          }

          // Layer 3: Pure white central stem + symmetrical soy leaves (#FFFFFF).
          if (_isInStemAndLeaves(ex, ey)) {
            r = 255.0;
            g = 255.0;
            b = 255.0;
            a = 1.0;
          }

          outR += r * a;
          outG += g * a;
          outB += b * a;
          outA += a;
        }
      }

      final alpha = (outA * invSamplesSq).clamp(0.0, 1.0);
      if (includeAlpha) {
        if (alpha <= 0.0) {
          image.setPixelRgba(x, y, 0, 0, 0, 0);
        } else {
          final invAlpha = 1.0 / outA;
          image.setPixelRgba(
            x,
            y,
            (outR * invAlpha).round().clamp(0, 255),
            (outG * invAlpha).round().clamp(0, 255),
            (outB * invAlpha).round().clamp(0, 255),
            (alpha * 255.0).round().clamp(0, 255),
          );
        }
      } else {
        final invAlpha = outA > 0 ? 1.0 / outA : 0.0;
        image.setPixelRgb(
          x,
          y,
          (outR * invAlpha).round().clamp(0, 255),
          (outG * invAlpha).round().clamp(0, 255),
          (outB * invAlpha).round().clamp(0, 255),
        );
      }
    }
  }

  return image;
}

bool _isInStemAndLeaves(double x, double y) {
  // Left leaf
  if (_isInLeaf(
    x,
    y,
    ax: -0.02,
    ay: 0.14,
    bx: -0.50,
    by: -0.32,
    widthRatio: 0.44,
  )) {
    return true;
  }
  // Right leaf
  if (_isInLeaf(
    x,
    y,
    ax: 0.02,
    ay: 0.14,
    bx: 0.50,
    by: -0.32,
    widthRatio: 0.44,
  )) {
    return true;
  }
  // Short rounded stem connecting leaves cleanly
  return _distToSegment(x, y, 0.0, 0.21, 0.0, -0.02) <= 0.052;
}

bool _isInCheckArc(double x, double y) {
  const r = 0.062;
  return _distToSegment(x, y, -0.38, 0.35, -0.09, 0.54) <= r ||
      _distToSegment(x, y, -0.09, 0.54, 0.38, 0.23) <= r;
}

/// Exact vesica-piscis pointed leaf defined by base `(ax, ay)`, tip `(bx, by)`,
/// and maximum half-width relative to chord length (`widthRatio`).
bool _isInLeaf(
  double px,
  double py, {
  required double ax,
  required double ay,
  required double bx,
  required double by,
  required double widthRatio,
}) {
  final dx = bx - ax;
  final dy = by - ay;
  final len = math.sqrt(dx * dx + dy * dy);
  if (len <= 0.0) return false;

  // Local coordinates along leaf axis: u in [-len/2, len/2], v perpendicular.
  final ux = dx / len;
  final uy = dy / len;
  final vx = -uy;
  final vy = ux;
  final mx = (ax + bx) * 0.5;
  final my = (ay + by) * 0.5;
  final rx = px - mx;
  final ry = py - my;
  final u = rx * ux + ry * uy;
  final v = rx * vx + ry * vy;

  final halfLen = len * 0.5;
  if (u.abs() > halfLen) return false;
  final halfWidth = len * widthRatio * 0.5;
  // Circle radius whose chord of length `len` yields sagitta `halfWidth`.
  final radius = (halfLen * halfLen + halfWidth * halfWidth) / (2.0 * halfWidth);
  final offset = radius - halfWidth;

  final d1 = u * u + (v + offset) * (v + offset);
  final d2 = u * u + (v - offset) * (v - offset);
  final rSq = radius * radius;
  return d1 <= rSq && d2 <= rSq;
}

double _distToSegment(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final abx = bx - ax;
  final aby = by - ay;
  final lenSq = abx * abx + aby * aby;
  if (lenSq <= 0.0) {
    final dx = px - ax;
    final dy = py - ay;
    return math.sqrt(dx * dx + dy * dy);
  }
  final t = (((px - ax) * abx + (py - ay) * aby) / lenSq).clamp(0.0, 1.0);
  final cx = ax + abx * t;
  final cy = ay + aby * t;
  final dx = px - cx;
  final dy = py - cy;
  return math.sqrt(dx * dx + dy * dy);
}
