import 'dart:io';
import 'dart:typed_data';

import 'package:dmm_delivery/services/photo_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late List<String> downloads;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pod_photos_test');
    downloads = [];
    PhotoCache.folder = () async => dir;
    PhotoCache.fetch = (gsUrl) async {
      downloads.add(gsUrl);
      return Uint8List.fromList(gsUrl.codeUnits);
    };
  });

  tearDown(() => dir.delete(recursive: true));

  test('a photo is downloaded once, then read from the phone', () async {
    const url = 'gs://bucket/owner/run/stop-1.jpg';
    final first = await PhotoCache.load(url);
    final second = await PhotoCache.load(url);
    expect(second, first);
    expect(downloads, [url]);
  });

  test('each photo has its own file, and no half-written one is left', () async {
    await PhotoCache.load('gs://bucket/owner/run/stop-1.jpg');
    await PhotoCache.load('gs://bucket/owner/run/stop-2.jpg');
    final names = dir.listSync().map((entry) => entry.uri.pathSegments.last).toList();
    expect(names, hasLength(2));
    expect(names.every((name) => name.endsWith('.jpg')), isTrue);
  });

  test('a photo this phone just uploaded is not downloaded back', () async {
    const url = 'gs://bucket/owner/places/key-1.jpg';
    await PhotoCache.keep(url, Uint8List.fromList([1, 2, 3]));
    expect(await PhotoCache.load(url), [1, 2, 3]);
    expect(downloads, isEmpty);
  });

  test('a failed download is not kept, so the next view tries again', () async {
    PhotoCache.fetch = (gsUrl) async => throw StateError('offline');
    await expectLater(PhotoCache.load('gs://bucket/a.jpg'), throwsStateError);
    expect(dir.listSync(), isEmpty);
  });

  test('past the limit, the least recently opened photos go', () async {
    final old = DateTime(2026, 1, 1);
    for (var i = 0; i < PhotoCache.maxFiles + 2; i++) {
      final file = File('${dir.path}/$i.jpg')..writeAsBytesSync([i % 256]);
      file.setLastModifiedSync(old.add(Duration(minutes: i)));
    }
    await PhotoCache.trim();
    final left = dir.listSync().map((entry) => entry.uri.pathSegments.last).toSet();
    expect(left, hasLength(PhotoCache.maxFiles));
    expect(left.containsAll(['0.jpg', '1.jpg']), isFalse);
    expect(left, contains('${PhotoCache.maxFiles + 1}.jpg'));
  });
}
