import 'dart:math';
import 'dart:typed_data';

import 'package:agrohoy/features/ocr/data/scan_image_processor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

void main() {
  const processor = ScanImageProcessor();

  test(
    'keeps the 4:3 aspect and compresses with a stable source hash',
    () async {
      final source = image.encodePng(image.Image(width: 2000, height: 1500));
      final first = await processor.process(source);
      final second = await processor.process(source);
      expect((first.width, first.height), (1600, 1200));
      expect(first.bytes.length, lessThanOrEqualTo(1000000));
      expect(image.decodeJpg(first.bytes), isNotNull);
      expect(first.sha256Hex, sha256.convert(source).toString());
      expect(second.sha256Hex, first.sha256Hex);
      expect(second.bytes, orderedEquals(first.bytes));
    },
  );

  test(
    'bakes EXIF then applies clockwise rotation and strips metadata',
    () async {
      final frame = image.Image(width: 96, height: 64)
        ..exif.imageIfd.orientation = 6;
      for (final pixel in frame) {
        pixel
          ..r = pixel.y < 32 ? 245 : 5
          ..g = 5
          ..b = pixel.y < 32 ? 5 : 245;
      }
      final source = image.encodeJpg(frame);
      final upright = await processor.process(source);
      expect((upright.width, upright.height), (64, 96));
      expect(
        image.decodeJpg(upright.bytes)!.getPixel(54, 10).r,
        greaterThan(200),
      );
      final turned = await processor.process(source, quarterTurns: 1);
      expect((turned.width, turned.height), (96, 64));
      final result = image.decodeJpg(turned.bytes)!;
      expect(result.exif.imageIfd.hasOrientation, isFalse);
      expect(result.getPixel(8, 54).r, greaterThan(200));
      expect(result.getPixel(8, 10).b, greaterThan(200));
    },
  );

  test(
    'rectifies a trapezoid with projective, not bilinear, coordinates',
    () async {
      final frame = image.Image(width: 400, height: 400);
      for (final pixel in frame) {
        final gray = pixel.y * 255 ~/ 399;
        pixel
          ..r = gray
          ..g = gray
          ..b = gray;
      }
      final page = await processor.process(
        image.encodePng(frame),
        crop: const ScanCrop(
          topLeft: Point(0.25, 0.125),
          topRight: Point(0.75, 0.125),
          bottomRight: Point(0.95, 0.875),
          bottomLeft: Point(0.05, 0.875),
        ),
      );
      expect(page.width, lessThan(frame.width));
      final corrected = image.decodeJpg(page.bytes)!;
      expect(
        corrected.getPixel(page.width ~/ 2, page.height ~/ 2).r,
        inInclusiveRange(92, 108),
      );
    },
  );

  test(
    'rejects broken images, pathological dimensions and invalid quadrilaterals',
    () async {
      await expectLater(
        processor.process(Uint8List.fromList([0xff, 0xd8, 0xff, 0x01])),
        throwsFormatException,
      );
      await expectLater(
        processor.process(image.encodePng(image.Image(width: 9000, height: 2))),
        throwsFormatException,
      );
      await expectLater(
        processor.process(
          image.encodePng(image.Image(width: 64, height: 64)),
          crop: const ScanCrop(
            topLeft: Point(0, 0),
            topRight: Point(1, 1),
            bottomRight: Point(1, 0),
            bottomLeft: Point(0, 1),
          ),
        ),
        throwsFormatException,
      );
    },
  );
}
