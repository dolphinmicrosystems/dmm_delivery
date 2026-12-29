import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'live_run_art.dart';
import 'notification_channels.dart';
import 'notification_router.dart';

/// The owner's live notification of a run being driven: "South Runsheet · Ana"
/// / "23 of 60 delivered · Next: Harbour Glass", a progress bar, a clock running
/// from the start, and "Back ~7:30 am".
///
/// The backend's notify-run sends it as *data* (`type: run_live`, or
/// `run_live_end` when the run finishes), because only the app can draw a
/// progress bar and a running clock. It is drawn from the foreground listener
/// while the app is open and from the background handler while it is closed.
///
/// Redrawn on every delivery, and about once a minute in between from the
/// van's own progress (the backend's notify-live), so the truck moves as the
/// van drives rather than standing still until the next door.
class LiveRunNotification {
  const LiveRunNotification._();

  /// One id for every live run; the run id is the tag, so each run has its
  /// own notification and each update replaces it in place.
  static const _id = 7001;

  /// The progress bar and the truck go by thousandths of the run.
  static const _scale = 1000;

  /// How far along the run is, 0 to 1000: the backend's `track`, which counts
  /// the stops marked delivered plus the way driven to the next one; from a
  /// backend that doesn't send it, the stops alone. Null with no stops.
  static int? trackOf(Map<String, dynamic> data) {
    final max = int.tryParse('${data['max']}') ?? 0;
    if (max <= 0) return null;
    final track = int.tryParse('${data['track']}');
    final delivered = int.tryParse('${data['progress']}') ?? 0;
    return (track ?? (_scale * delivered / max).round()).clamp(0, _scale);
  }

  /// Draws (or clears) the notification for a notify-run message. Returns
  /// false for any other message, so the caller can try something else.
  ///
  /// It is ongoing - it stays put while the run is driven, like a delivery
  /// app's - but times out 30 minutes after its last update, so a lost
  /// "finished" can never leave one stuck in the shade.
  static Future<bool> handle(FlutterLocalNotificationsPlugin plugin, Map<String, dynamic> data) async {
    final runId = data['run_id'] as String?;
    if (runId == null) return false;
    switch (data['type']) {
      case 'run_live_end':
        await plugin.cancel(id: _id, tag: runId);
        return true;
      case 'run_live':
        final track = trackOf(data);
        final startedMs = int.tryParse('${data['started_ms']}') ?? 0;
        final sub = data['sub'] as String? ?? '';
        const channel = NotificationChannels.liveRuns;
        final title = data['title'] as String?, body = data['body'] as String?;
        await plugin.show(
          id: _id,
          title: title,
          body: body,
          // A tap opens the run's live map (NotificationRouter).
          payload: NotificationRouter.payloadFor(data),
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              channel.id,
              channel.name,
              channelDescription: channel.description,
              importance: Importance.low,
              priority: Priority.low,
              tag: runId,
              icon: NotificationChannels.icon,
              color: NotificationChannels.brandColor,
              // A truck beside it, and - pulled open - the truck part-way
              // along its road, as far as the van has got.
              largeIcon: NotificationChannels.truckIcon,
              styleInformation: track != null
                  ? BigPictureStyleInformation(
                      ByteArrayAndroidBitmap(LiveRunArt.track(track / _scale)),
                      contentTitle: title,
                      summaryText: body,
                    )
                  : null,
              ongoing: true,
              autoCancel: false,
              onlyAlertOnce: true,
              showProgress: track != null,
              maxProgress: _scale,
              progress: track ?? 0,
              // A clock counting up from the start, ticking on the phone
              // between updates: "1:12:05 on the road".
              usesChronometer: startedMs > 0,
              when: startedMs > 0 ? startedMs : null,
              subText: sub.isEmpty ? null : sub,
              category: AndroidNotificationCategory.progress,
              timeoutAfter: const Duration(minutes: 30).inMilliseconds,
            ),
          ),
        );
        return true;
    }
    return false;
  }
}
