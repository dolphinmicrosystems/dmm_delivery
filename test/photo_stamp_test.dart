import 'dart:typed_data';

import 'package:dmm_delivery/driver/driving/photo_stamp.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List photo(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(200, 220, 240)); // a pale sky
  return Uint8List.fromList(img.encodeJpg(image, quality: 95));
}

void main() {
  test('a camera-sized photo comes out at most 1280 px and smaller', () {
    // The picker already caps photos at 1600 px; 2400 keeps the test quick.
    final original = photo(2400, 1800);

    final stamped = PhotoStamp.stampSync(original, ['Fri 10 Oct 2026, 5:42:10 am', 'Run 3']);

    final decoded = img.decodeJpg(stamped)!;
    expect((decoded.width, decoded.height), (1280, 960));
    expect(stamped.length, lessThan(original.length));
  });

  test('a portrait photo keeps its shape', () {
    final decoded = img.decodeJpg(PhotoStamp.stampSync(photo(1500, 2000), ['x']))!;
    expect((decoded.width, decoded.height), (960, 1280));
  });

  test('the stamp is a dark bar along the bottom, the top untouched', () {
    final decoded = img.decodeJpg(PhotoStamp.stampSync(photo(800, 600), ['Fri 10 Oct 2026, 5:42:10 am']))!;

    final top = decoded.getPixel(400, 20), bottom = decoded.getPixel(790, decoded.height - 5);
    expect(top.r, greaterThan(150));
    expect(bottom.r, lessThan(120));
  });

  test('the lines say when, and which run and stop, in characters the font can draw', () {
    final lines = PhotoStamp.linesFor(
      takenAt: DateTime(2026, 10, 10, 5, 42, 10),
      routeName: 'Run 3',
      stopNumber: 5,
      stopCount: 60,
      customerName: 'Café Mōkihi',
      address: '12 Orari Street',
    );

    expect(lines, ['Sat 10 Oct 2026, 5:42:10 am', 'Run 3 - Stop 5 of 60 - Caf- M-kihi, 12 Orari Street']);
  });

  group('a drop-off photo (shrink)', () {
    test('is as small as a delivery photo, without the stamp', () {
      final small = PhotoStamp.shrinkSync(photo(2400, 1800))!;
      final decoded = img.decodeJpg(small)!;
      expect((decoded.width, decoded.height), (1280, 960));
      // The bottom, where a delivery photo has its dark bar, is still sky.
      expect(decoded.getPixel(20, decoded.height - 10).r, greaterThan(180));
    });

    test('a photo already small enough keeps its size', () {
      final decoded = img.decodeJpg(PhotoStamp.shrinkSync(photo(640, 480))!)!;
      expect((decoded.width, decoded.height), (640, 480));
    });

    test('leaves out what the picked photo said about the phone and the place', () {
      final original = img.Image(width: 100, height: 80);
      original.exif.imageIfd['Make'] = 'Somebody';
      final bytes = Uint8List.fromList(img.encodeJpg(original));
      expect(img.decodeJpg(bytes)!.exif.imageIfd['Make'].toString(), contains('Somebody'));

      expect(img.decodeJpg(PhotoStamp.shrinkSync(bytes)!)!.exif.isEmpty, isTrue);
    });

    test('a file that is not a photo is refused, not uploaded', () {
      expect(PhotoStamp.shrinkSync(Uint8List.fromList('%PDF-1.4 not a photo'.codeUnits)), isNull);
      expect(PhotoStamp.shrinkSync(Uint8List(0)), isNull);
    });
  });
}
