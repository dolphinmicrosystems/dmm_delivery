import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

/// "Delivered to Harbour Glass?", or "... and 3 nearby?", after driving away
/// from a parking spot without marking its stops. A card above the stop
/// panel, not a pop-up: the map, the next turn and the van stay in view, and
/// nothing has to be touched. The voice asks the same thing, and the driving
/// screen marks them delivered by itself once [countdown] runs out - this
/// only draws it.
///
/// With several stops, "Not all" opens them as a list ([choosing]) to untick
/// the ones that weren't.
class LeftStopCard extends StatelessWidget {
  const LeftStopCard({
    super.key,
    required this.stops,
    required this.countdown,
    required this.onYes,
    required this.onNo,
    this.choosing = false,
    this.notDelivered = const {},
    this.onToggle,
    this.onPhoto,
  });

  final List<({String id, String name, String items})> stops;

  /// Null when the owner requires a photo at every stop: then it waits for
  /// the photo or a No, and never answers itself.
  final Duration? countdown;

  /// "Yes", "Yes, all", or "Done" with the list open.
  final VoidCallback onYes;

  /// "No", or "Not all", which opens the list.
  final VoidCallback onNo;

  final bool choosing;
  final Set<String> notDelivered;
  final void Function(String id)? onToggle;

  /// Null when this build can't upload photos.
  final VoidCallback? onPhoto;

  static const _buttonHeight = 56.0;

  /// "Harbour Glass", "Harbour Glass and 3 nearby".
  static String title(List<String> names) =>
      names.length == 1 ? names.first : '${names.first} and ${names.length - 1} nearby';

  @override
  Widget build(BuildContext context) {
    final wait = countdown, several = stops.length > 1;
    final names = [for (final stop in stops) stop.name];
    final detail = several ? names.skip(1).join(', ') : stops.first.items;
    return Material(
      color: Colors.white,
      elevation: 6,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (wait != null)
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 1, end: 0),
              duration: wait,
              builder: (_, left, _) => LinearProgressIndicator(
                value: left,
                minHeight: 5,
                backgroundColor: AppColors.hairline,
                color: AppColors.success,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            choosing ? 'Untick any not delivered' : 'Delivered to ${title(names)}?',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                          ),
                          if (!choosing)
                            Text(
                              wait == null
                                  ? 'A photo is needed to mark it delivered'
                                  : detail.isEmpty
                                  ? 'Marked delivered by itself if you do nothing'
                                  : detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
                            ),
                        ],
                      ),
                    ),
                    if (wait != null && onPhoto != null && !several)
                      IconButton(
                        tooltip: 'Yes, and add a photo',
                        onPressed: onPhoto,
                        icon: const Icon(Icons.photo_camera_outlined, color: AppColors.brand),
                      ),
                  ],
                ),
                if (choosing)
                  // A few rows, then it scrolls: the map stays in view.
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        for (final stop in stops)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(stop.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            value: !notDelivered.contains(stop.id),
                            onChanged: (_) => onToggle?.call(stop.id),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (!choosing) ...[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: onNo,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(_buttonHeight),
                            foregroundColor: AppColors.danger,
                          ),
                          child: Text(
                            several ? 'Not all' : 'No',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: FilledButton(
                        onPressed: wait == null ? onPhoto : onYes,
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(_buttonHeight)),
                        child: Text(
                          wait == null
                              ? 'Add photo'
                              : choosing
                              ? 'Done'
                              : several
                              ? 'Yes, all'
                              : 'Yes',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
