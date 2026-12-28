import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../util/app_log.dart';

/// Delivery and drop-off photos kept on this phone after the first view, so a
/// photo opens instantly the next time and is downloaded (and billed, once it
/// is in Nearline or Coldline storage) only once.
///
/// A photo never changes after it is uploaded: each upload has its own name
/// (`...-{millis}.jpg`, DeliveryWriter and PlacePhotos), so a cached copy can never be
/// out of date and is never checked again. Files live in the app's cache
/// folder, which Android may empty when the phone runs low on space, and
/// uninstalling the app removes them. Either way the photo is simply
/// downloaded again; the cloud copy is the record.
///
/// At most [maxFiles] photos (about 150 MB at 250 KB each); past that the
/// least recently opened ones are removed.
class PhotoCache {
  const PhotoCache._();

  static const maxFiles = 600;

  /// Tests point this at a temporary folder and replace [fetch].
  static Future<Directory> Function() folder = _defaultFolder;
  static Future<Uint8List> Function(String gsUrl) fetch = _download;

  static Future<Directory> _defaultFolder() async {
    final dir = Directory('${(await getApplicationCacheDirectory()).path}/pod_photos');
    return dir.create(recursive: true);
  }

  /// The photo at [gsUrl] (`gs://bucket/path`), from this phone if it was
  /// opened before, else downloaded and kept.
  static Future<Uint8List> load(String gsUrl) async {
    final file = File('${(await folder()).path}/${fileName(gsUrl)}');
    if (await file.exists()) {
      // Marks it recently opened, so trimming keeps it; failing that is harmless.
      unawaited(file.setLastModified(DateTime.now()).then<void>((_) {}, onError: (_) {}));
      return file.readAsBytes();
    }
    final bytes = await fetch(gsUrl);
    await keep(gsUrl, bytes);
    return bytes;
  }

  /// Keeps [bytes] as the photo at [gsUrl]: after a download, or straight after
  /// this phone uploaded it, so its own photo isn't downloaded back.
  static Future<void> keep(String gsUrl, Uint8List bytes) async {
    try {
      final file = File('${(await folder()).path}/${fileName(gsUrl)}');
      // Written beside it, then renamed: a half-written file is never read as a photo.
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);
      await trim();
    } catch (error, stack) {
      AppLog.owner.error('photo cache write failed', error, stack); // shown anyway, just not kept
    }
  }

  /// The cached file's name: a hash of the link, so any link is a safe file name.
  static String fileName(String gsUrl) => '${sha256.convert(utf8.encode(gsUrl))}.jpg';

  /// Removes the least recently opened photos beyond [maxFiles].
  static Future<void> trim() async {
    final files = await (await folder())
        .list()
        .where((entry) => entry is File && entry.path.endsWith('.jpg'))
        .cast<File>()
        .toList();
    if (files.length <= maxFiles) return;
    final opened = {for (final file in files) file: await file.lastModified()};
    files.sort((a, b) => opened[a]!.compareTo(opened[b]!));
    for (final file in files.take(files.length - maxFiles)) {
      await file.delete();
    }
  }

  static Future<Uint8List> _download(String gsUrl) async {
    final match = RegExp(r'^gs://([^/]+)/(.+)$').firstMatch(gsUrl);
    if (match == null) throw ArgumentError('not a gs:// link');
    final ref = FirebaseStorage.instanceFor(bucket: 'gs://${match.group(1)}').ref(match.group(2));
    final bytes = await ref.getData(10 * 1024 * 1024); // the upload limit in storage_pod_photos.rules
    if (bytes == null) throw StateError('photo not found');
    return bytes;
  }
}
