import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';

import '../config/local_backend.dart';
import '../driver/driving/photo_stamp.dart';
import '../util/app_log.dart';
import 'depot_locator.dart';
import 'photo_cache.dart';

/// Why a picked file couldn't become a drop-off photo - shown to the owner as is.
class PlacePhotoException implements Exception {
  const PlacePhotoException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The owner's drop-off photos: where to leave the delivery at an address.
///
/// Kept **per address**, as their instructions are, so next week's sheet has it
/// without asking again. Two links to one file, written together:
///
///  * `stop_instructions/{owner}__{addressKey}.owner_photo_url` - the backend
///    puts it on that address's stop on every later sheet;
///  * the stop's own `place_photo_url` - the driver sees it now, and is told
///    (the backend's notify-stop-change: "New drop-off photo: Otago Glass").
///
/// The file is `{ownerUid}/places/{addressKey}-{millis}.jpg` in the pod-photos
/// bucket, where only the business's owners can add one
/// (storage_pod_photos.rules). A changed photo is a new file, never an
/// overwrite, so no phone goes on showing a copy it kept (PhotoCache).
/// Removing a photo clears the links and leaves the file.
class PlacePhotos {
  const PlacePhotos({required this.ownerUid, required this.userUid});

  /// The business, and the person changing the photo (they differ for an
  /// owner who was invited).
  final String ownerUid;
  final String userUid;

  /// Whether this build knows where photos go (InfraConfig).
  static bool get available => Backend.podPhotosBucket.isNotEmpty;

  /// Shrinks [picked] (PhotoStamp.shrink: at most 1280 px, 150-300 KB), uploads
  /// it and links it to the stop and its address. Returns its link.
  Future<String> save({
    required DocumentReference<Map<String, dynamic>> stop,
    required String addressKey,
    required Uint8List picked,
  }) async {
    final photo = await PhotoStamp.shrink(picked);
    if (photo == null) throw const PlacePhotoException("That file isn't a photo this phone can read.");
    final path = pathFor(ownerUid, addressKey, DateTime.now());
    AppLog.owner('drop-off photo', {'stopId': stop.id, 'picked': picked.length, 'bytes': photo.length});
    await FirebaseStorage.instanceFor(bucket: Backend.podPhotosBucket)
        .ref(path)
        .putData(
          photo,
          SettableMetadata(contentType: 'image/jpeg', cacheControl: 'private, max-age=31536000, immutable'),
        );
    final url = '${Backend.podPhotosBucket}/$path';
    await PhotoCache.keep(url, photo);
    await _link(stop, addressKey, url);
    return url;
  }

  Future<void> remove({required DocumentReference<Map<String, dynamic>> stop, required String addressKey}) {
    AppLog.owner('drop-off photo removed', {'stopId': stop.id});
    return _link(stop, addressKey, null);
  }

  /// Both links or neither: a driver never sees a photo next week's sheet
  /// won't have. The rules accept exactly these fields.
  Future<void> _link(DocumentReference<Map<String, dynamic>> stop, String addressKey, String? url) {
    final db = FirebaseFirestore.instance;
    final address = db
        .collection('stop_instructions')
        .doc(DepotLocator.stopInstructionsId(ownerUid, addressKey));
    return (db.batch()
          ..set(address, {
            'owner_uid': ownerUid,
            'owner_photo_url': url,
            'owner_photo_updated_at': FieldValue.serverTimestamp(),
            'owner_photo_updated_by': userUid,
          }, SetOptions(merge: true))
          ..update(stop, {'place_photo_url': url, 'place_photo_updated_at': FieldValue.serverTimestamp()}))
        .commit();
  }

  /// A new name every time (see above).
  static String pathFor(String ownerUid, String addressKey, DateTime at) =>
      '$ownerUid/places/$addressKey-${at.millisecondsSinceEpoch}.jpg';
}
