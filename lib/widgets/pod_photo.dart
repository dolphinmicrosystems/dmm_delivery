import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/photo_cache.dart';
import '../theme/app_colors.dart';
import '../util/app_log.dart';

/// A delivery or drop-off photo from its `gs://bucket/path` link, kept on the
/// phone after the first view (PhotoCache).
class PodPhoto extends StatefulWidget {
  const PodPhoto({super.key, required this.url, this.fit = BoxFit.contain});

  final String url;
  final BoxFit fit;

  @override
  State<PodPhoto> createState() => _PodPhotoState();
}

class _PodPhotoState extends State<PodPhoto> {
  late Future<Uint8List> _photo = PhotoCache.load(widget.url);

  /// A replaced photo, or the next stop's in the same place on the driving
  /// screen: never the last one's under a new name.
  @override
  void didUpdateWidget(PodPhoto old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _photo = PhotoCache.load(widget.url);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _photo,
      builder: (context, snapshot) {
        // First, and not `!hasData`: while a new photo loads, the snapshot
        // still holds the last one (or its error).
        if (snapshot.connectionState != ConnectionState.done) {
          return const _Placeholder(icon: Icons.photo_outlined);
        }
        if (snapshot.hasError) {
          AppLog.owner.error('photo load failed', snapshot.error, snapshot.stackTrace);
          return const _Placeholder(icon: Icons.broken_image_outlined);
        }
        return Image.memory(
          snapshot.data!,
          fit: widget.fit,
          gaplessPlayback: true,
          errorBuilder: (context, error, stack) => const _Placeholder(icon: Icons.broken_image_outlined),
        );
      },
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.hairline,
      alignment: Alignment.center,
      child: Icon(icon, color: AppColors.inkMuted),
    );
  }
}
