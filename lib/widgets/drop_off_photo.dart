import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/place_photos.dart';
import '../theme/app_colors.dart';
import '../util/app_log.dart';
import 'photo_viewer.dart';
import 'pod_photo.dart';

/// The drop-off photo as a driver sees it: tap for full screen.
class DropOffPhoto extends StatelessWidget {
  const DropOffPhoto({super.key, required this.url, required this.caption});

  final String url;

  /// The stop's name, for the full-screen title.
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Drop-off photo. Tap to enlarge',
      child: GestureDetector(
        onTap: () => openPhoto(context, url: url, caption: caption),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(aspectRatio: 4 / 3, child: PodPhoto(url: url, fit: BoxFit.cover)),
        ),
      ),
    );
  }
}

/// On a stop in the owner's lists: this one has a photo already.
class HasDropOffPhoto extends StatelessWidget {
  const HasDropOffPhoto({super.key});

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Icon(Icons.photo_outlined, size: 13, color: AppColors.inkMuted),
        SizedBox(width: 6),
        Text('Drop-off photo', style: TextStyle(fontSize: 11, color: AppColors.inkMuted)),
      ],
    );
  }
}

/// The same line as a button, on the review screen's cards: that is where an
/// owner goes through a new route stop by stop, so adding one is offered.
class DropOffPhotoLink extends StatelessWidget {
  const DropOffPhotoLink({super.key, required this.hasPhoto, required this.onTap});

  final bool hasPhoto;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(
              hasPhoto ? Icons.photo_outlined : Icons.add_a_photo_outlined,
              size: 15,
              color: AppColors.brand,
            ),
            const SizedBox(width: 6),
            Text(
              hasPhoto ? 'Drop-off photo' : 'Add drop-off photo',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.brand),
            ),
          ],
        ),
      ),
    );
  }
}

/// The owner's side of it, on a stop's sheet: add a photo with the camera or
/// from the phone, change it, or take it off. Each choice is saved at once -
/// there is no Save to forget - so [onPicked] and [onRemove] do the writing
/// ([PlacePhotos]) and the outcome is said here, under the buttons.
class DropOffPhotoEditor extends StatefulWidget {
  const DropOffPhotoEditor({
    super.key,
    required this.url,
    required this.caption,
    required this.savedNote,
    required this.onPicked,
    required this.onRemove,
    this.pick = _pickOnPhone,
  });

  /// The photo when the sheet opened, if there was one.
  final String? url;
  final String caption;

  /// Said after a change: what happens for the driver now.
  final String savedNote;

  /// Saves the picked photo and returns its link.
  final Future<String> Function(Uint8List picked) onPicked;
  final Future<void> Function() onRemove;

  /// The camera or the phone's photos; null when the owner backs out.
  final Future<Uint8List?> Function(ImageSource source) pick;

  /// Already smaller than the camera's: less to hold in memory, and the phone
  /// turns formats PhotoStamp can't read (HEIC) into JPEG on the way.
  static Future<Uint8List?> _pickOnPhone(ImageSource source) async =>
      (await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85))?.readAsBytes();

  @override
  State<DropOffPhotoEditor> createState() => _DropOffPhotoEditorState();
}

class _DropOffPhotoEditorState extends State<DropOffPhotoEditor> {
  late String? _url = widget.url;
  bool _busy = false;
  String? _note;
  bool _failed = false;

  Future<void> _choose(ImageSource source) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final Uint8List? picked;
    try {
      picked = await widget.pick(source);
    } catch (error, stack) {
      AppLog.owner.error('drop-off photo pick failed', error, stack);
      _say(
        source == ImageSource.camera ? "Couldn't open the camera." : "Couldn't open your photos.",
        failed: true,
        messenger: messenger,
      );
      return;
    }
    if (picked == null || !mounted) return;
    final bytes = picked;
    await _save(messenger, () async => _url = await widget.onPicked(bytes));
  }

  Future<void> _remove() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text("Your driver won't see it any more, on this run or later ones."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _save(messenger, () async {
      await widget.onRemove();
      _url = null;
    });
  }

  Future<void> _save(ScaffoldMessengerState? messenger, Future<void> Function() change) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await change();
      if (mounted) _say(widget.savedNote);
    } on PlacePhotoException catch (error) {
      _say(error.message, failed: true, messenger: messenger);
    } catch (error, stack) {
      AppLog.owner.error('drop-off photo save failed', error, stack);
      _say("Couldn't save the photo. Check your connection.", failed: true, messenger: messenger);
    }
  }

  /// Under the buttons; a failure after the sheet was closed goes to the screen
  /// behind it instead, since nobody would know the photo isn't there.
  void _say(String note, {bool failed = false, ScaffoldMessengerState? messenger}) {
    if (!mounted) {
      if (failed) messenger?.showSnackBar(SnackBar(content: Text(note)));
      return;
    }
    setState(() {
      _busy = false;
      _note = note;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Drop-off photo', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        const Text(
          'Shows your driver where to leave it. Kept for this address.',
          style: TextStyle(fontSize: 12, color: AppColors.inkMuted),
        ),
        if (url != null) ...[const SizedBox(height: 8), DropOffPhoto(url: url, caption: widget.caption)],
        const SizedBox(height: 8),
        if (_busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 10),
                Text('Saving photo…'),
              ],
            ),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _choose(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(url == null ? 'Take photo' : 'Retake'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _choose(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: Text(url == null ? 'Upload photo' : 'Replace'),
                ),
              ),
            ],
          ),
          if (url != null)
            TextButton.icon(
              onPressed: _remove,
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Remove photo'),
              style: TextButton.styleFrom(foregroundColor: AppColors.inkMuted),
            ),
        ],
        if (_note case final note?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              note,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _failed ? AppColors.warning : AppColors.success,
              ),
            ),
          ),
      ],
    );
  }
}
