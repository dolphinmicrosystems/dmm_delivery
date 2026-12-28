import 'package:flutter/material.dart';

import 'pod_photo.dart';

/// Opens one photo full screen, pinch to zoom. [caption] goes in the title.
Future<void> openPhoto(BuildContext context, {required String url, required String caption}) =>
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => _PhotoViewer(url: url, caption: caption)),
    );

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.url, required this.caption});

  final String url;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(caption, overflow: TextOverflow.ellipsis),
      ),
      body: InteractiveViewer(
        maxScale: 5,
        child: Center(child: PodPhoto(url: url)),
      ),
    );
  }
}
