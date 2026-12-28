import 'dart:io';
import 'dart:typed_data';

import 'package:dmm_delivery/models/run_stop.dart';
import 'package:dmm_delivery/services/photo_cache.dart';
import 'package:dmm_delivery/services/place_photos.dart';
import 'package:dmm_delivery/widgets/drop_off_photo.dart';
import 'package:dmm_delivery/widgets/pod_photo.dart';
import 'package:dmm_delivery/widgets/stop_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';

const oldPhoto = 'gs://photos/A/places/k-1.jpg';
const newPhoto = 'gs://photos/A/places/k-2.jpg';

void main() {
  late Directory dir;
  late List<String> downloads;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('drop_off_photo_test');
    downloads = [];
    PhotoCache.folder = () async => dir;
    PhotoCache.fetch = (gsUrl) async {
      downloads.add(gsUrl);
      return Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 6)));
    };
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      // A phone's width, so the photo leaves its buttons on the screen.
      home: Scaffold(
        body: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 360, child: child),
          ),
        ),
      ),
    ),
  );

  Widget editor({
    String? url,
    Future<String> Function(Uint8List)? onPicked,
    Future<void> Function()? onRemove,
    Future<Uint8List?> Function(ImageSource)? pick,
  }) => DropOffPhotoEditor(
    url: url,
    caption: 'Otago Glass',
    savedNote: 'Saved. Your driver will see it.',
    onPicked: onPicked ?? (_) async => newPhoto,
    onRemove: onRemove ?? () async {},
    pick: pick ?? (_) async => Uint8List.fromList([1]),
  );

  group('the owner adding a photo', () {
    testWidgets('offers the camera and the phone, and shows the photo once saved', (tester) async {
      final asked = <ImageSource>[];
      Uint8List? saved;
      await show(
        tester,
        editor(
          pick: (source) async {
            asked.add(source);
            return Uint8List.fromList([7]);
          },
          onPicked: (picked) async {
            saved = picked;
            return newPhoto;
          },
        ),
      );
      expect(find.byType(DropOffPhoto), findsNothing);
      expect(find.text('Remove photo'), findsNothing);

      await tester.tap(find.text('Upload photo'));
      await tester.pump();
      await tester.pump();

      expect(asked, [ImageSource.gallery]);
      expect(saved, [7]);
      expect(tester.widget<DropOffPhoto>(find.byType(DropOffPhoto)).url, newPhoto);
      expect(find.text('Saved. Your driver will see it.'), findsOneWidget);

      // And straight away again, with the camera this time.
      await tester.tap(find.text('Retake'));
      await tester.pump();
      expect(asked.last, ImageSource.camera);
    });

    testWidgets('backing out of the camera changes nothing', (tester) async {
      var saves = 0;
      await show(
        tester,
        editor(
          url: oldPhoto,
          pick: (_) async => null,
          onPicked: (_) async {
            saves++;
            return newPhoto;
          },
        ),
      );
      await tester.tap(find.text('Retake'));
      await tester.pump();
      expect(saves, 0);
      expect(tester.widget<DropOffPhoto>(find.byType(DropOffPhoto)).url, oldPhoto);
    });

    testWidgets('a failed save says so and keeps the photo there was', (tester) async {
      await show(tester, editor(url: oldPhoto, onPicked: (_) async => throw const SocketException('offline')));
      await tester.tap(find.text('Replace'));
      await tester.pump();
      await tester.pump();
      expect(find.text("Couldn't save the photo. Check your connection."), findsOneWidget);
      expect(tester.widget<DropOffPhoto>(find.byType(DropOffPhoto)).url, oldPhoto);
      expect(find.text('Replace'), findsOneWidget); // free to try again
    });

    testWidgets('a file that is not a photo gives its own reason', (tester) async {
      await show(
        tester,
        editor(onPicked: (_) async => throw const PlacePhotoException("That file isn't a photo.")),
      );
      await tester.tap(find.text('Upload photo'));
      await tester.pump();
      await tester.pump();
      expect(find.text("That file isn't a photo."), findsOneWidget);
    });

    testWidgets('removing asks first', (tester) async {
      var removed = 0;
      await show(tester, editor(url: oldPhoto, onRemove: () async => removed++));

      await tester.tap(find.text('Remove photo'));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Keep it'));
      await tester.pump(const Duration(seconds: 1));
      expect(removed, 0);

      await tester.tap(find.text('Remove photo'));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Remove'));
      await tester.pump(const Duration(seconds: 1));
      expect(removed, 1);
      expect(find.byType(DropOffPhoto), findsNothing);
    });
  });

  testWidgets('the next stop in the same place loads its own photo, not the last one', (tester) async {
    // The cache reads and writes real files, a step at a time.
    Future<void> settle() async {
      for (var step = 0; step < 50 && find.byType(Image).evaluate().isEmpty; step++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    await show(tester, const SizedBox(height: 60, width: 80, child: PodPhoto(url: oldPhoto)));
    await settle();
    expect(find.byType(Image), findsOneWidget);

    await show(tester, const SizedBox(height: 60, width: 80, child: PodPhoto(url: newPhoto)));
    expect(find.byType(Image), findsNothing); // nothing, rather than the wrong door
    await settle();
    expect(find.byType(Image), findsOneWidget);
    expect(downloads, [oldPhoto, newPhoto]);
  });

  group('a stop', () {
    const stop = RunStop(
      id: 's1',
      seqOrder: 0,
      customerName: 'Otago Glass',
      address: '12 Orari Street',
      location: LatLng(-45.9, 170.5),
      items: [],
      phone: '03 000 0000',
      instructions: 'Side gate',
      addressKey: 'k',
      precision: PinPrecision.learned,
    );

    test('reads its photo, and changing it keeps everything else', () {
      final read = RunStop.fromData('s1', {'lat': -45.9, 'lng': 170.5, 'place_photo_url': oldPhoto})!;
      expect(read.placePhotoUrl, oldPhoto);

      final changed = stop.withPlacePhoto(newPhoto);
      expect(changed.placePhotoUrl, newPhoto);
      expect(
        (changed.id, changed.customerName, changed.phone, changed.instructions, changed.addressKey),
        (stop.id, stop.customerName, stop.phone, stop.instructions, stop.addressKey),
      );
      expect(changed.precision, PinPrecision.learned);
      expect(changed.withPlacePhoto(null).placePhotoUrl, isNull);
    });

    testWidgets('its review card offers to add one, or opens the one it has', (tester) async {
      var opened = 0;
      await show(tester, StopCard(stop: stop, position: 1, onPhoto: () => opened++));
      await tester.tap(find.text('Add drop-off photo'));
      expect(opened, 1);

      await show(tester, StopCard(stop: stop.withPlacePhoto(oldPhoto), position: 1, onPhoto: () => opened++));
      expect(find.text('Drop-off photo'), findsOneWidget);

      // Where the card is only read, a stop without a photo says nothing.
      await show(tester, const StopCard(stop: stop, position: 1));
      expect(find.textContaining('drop-off photo'), findsNothing);
    });
  });

  test("the file goes in the business's own places folder, with a new name each time", () {
    // firestore.rules (isPlacePhoto) and storage_pod_photos.rules expect this shape.
    final first = PlacePhotos.pathFor('A', 'k', DateTime.fromMillisecondsSinceEpoch(1000));
    final second = PlacePhotos.pathFor('A', 'k', DateTime.fromMillisecondsSinceEpoch(2000));
    expect(first, 'A/places/k-1000.jpg');
    expect(second, isNot(first));
  });
}
