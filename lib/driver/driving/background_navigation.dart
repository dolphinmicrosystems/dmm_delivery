import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show AndroidFlutterLocalNotificationsPlugin, FlutterLocalNotificationsPlugin;

import '../../theme/app_colors.dart';
import '../../util/app_log.dart';
import '../../util/business_clock.dart';
import 'nav_notice.dart';

/// Keeps a run's navigation going when the driver leaves the app - the home
/// screen, another app, the screen off - the way a navigation app does.
///
/// An Android foreground service of type `location` (flutter_foreground_task):
/// while it runs, Android treats the app as in use, so the position stream,
/// the voice and the heartbeat carry on at full rate in the background, with
/// no "all the time" location permission. It shows an ongoing notification,
/// updated with the next turn ([NavNotice]); a tap on it brings the driving
/// screen back.
///
/// The driving screen still does all the work - this only keeps it alive and
/// owns the notification - so there is no background isolate to keep in step.
/// Started from the screen while it is in front (Android refuses a location
/// service started from the background), stopped when the run ends or the
/// screen closes. Swiping the app away stops it too: the manifest's
/// `android:stopWithTask`. Never the plugin's own `stopWithTask` option, which
/// (11.0.3) stops the service as soon as the app leaves the screen - the
/// very moment it is needed.
class BackgroundNavigation {
  BackgroundNavigation._();

  static const _serviceId = 4417;

  /// Notification updates closer together than this are dropped unless the
  /// instruction itself changed: Android rate-limits a chatty notification.
  static const minUpdateGap = Duration(milliseconds: 1500);

  static bool _running = false;
  static bool _busy = false;
  static NavNotice? _shown;
  static DateTime? _shownAt;

  /// Shows [notice], starting the service first if it isn't running.
  static Future<void> show(NavNotice notice) async {
    if (!Platform.isAndroid || _busy) return;
    if (_running) {
      if (!shouldUpdate(_shown, _shownAt, notice, BusinessClock.now())) return;
      _shown = notice;
      _shownAt = BusinessClock.now();
      final result = await FlutterForegroundTask.updateService(
        notificationTitle: notice.title,
        notificationText: notice.text,
      );
      // Stopped from outside (Android, or the driver in Settings): start it
      // again on the next fix while the screen is in front.
      if (result is ServiceRequestFailure) {
        _running = false;
        AppLog.auth.error('background navigation update failed', result.error, null);
      }
      return;
    }
    // Android refuses a location service started from the background; it is
    // started on the next fix after the driving screen is back in front.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    _busy = true;
    try {
      _init();
      final result = await FlutterForegroundTask.isRunningService
          ? await FlutterForegroundTask.updateService(
              notificationTitle: notice.title,
              notificationText: notice.text,
            )
          : await FlutterForegroundTask.startService(
              serviceId: _serviceId,
              serviceTypes: const [ForegroundServiceTypes.location],
              notificationTitle: notice.title,
              notificationText: notice.text,
              notificationIcon: const NotificationIcon(
                metaDataName: 'com.dmm.bluedot.NAVIGATION_ICON',
                backgroundColor: AppColors.brand,
              ),
            );
      _running = result is ServiceRequestSuccess;
      if (_running) {
        _shown = notice;
        _shownAt = BusinessClock.now();
      }
      AppLog.auth('background navigation', {'started': _running});
      if (result case ServiceRequestFailure(:final error)) {
        AppLog.auth.error('background navigation failed to start', error, null);
      }
    } catch (error, stack) {
      AppLog.auth.error('background navigation failed to start', error, stack);
    } finally {
      _busy = false;
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    _shown = null;
    _shownAt = null;
    try {
      if (_running || await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
        AppLog.auth('background navigation', {'stopped': true});
      }
    } catch (error, stack) {
      AppLog.auth.error('background navigation failed to stop', error, stack);
    } finally {
      _running = false;
    }
  }

  /// Whether [next] is worth a notification update after [shown] (at [shownAt]).
  /// A new instruction always is; the same one counting down, once the gap
  /// has passed.
  static bool shouldUpdate(NavNotice? shown, DateTime? shownAt, NavNotice next, DateTime now) {
    if (shown == null || shownAt == null) return true;
    if (shown == next) return false;
    if (_instruction(shown.title) != _instruction(next.title)) return true;
    return now.difference(shownAt) >= minUpdateGap;
  }

  /// "Turn left onto Gordon Rd" out of "300 m · Turn left onto Gordon Rd".
  static String _instruction(String title) {
    final dot = title.indexOf(' · ');
    return dot < 0 ? title : title.substring(dot + 3);
  }

  static void _init() {
    // The first build's channel was low importance, which Samsung folds into
    // "Silent" with no status-bar icon. A channel's importance can't change
    // once made, so it is replaced.
    FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.deleteNotificationChannel(channelId: 'navigation')
        .catchError((Object _) {});
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'directions',
        channelName: 'Turn-by-turn directions',
        channelDescription: 'The next turn while you drive a run, shown when the app is in the background',
        // Shown in full, with an icon in the status bar, but silent: the
        // voice says the turns; the notification is to read.
        channelImportance: NotificationChannelImportance.DEFAULT,
        priority: NotificationPriority.DEFAULT,
        playSound: false,
        enableVibration: false,
        onlyAlertOnce: true,
        visibility: NotificationVisibility.VISIBILITY_PUBLIC,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        // Nothing to restart into: the work is the driving screen's.
        allowAutoRestart: false,
      ),
    );
  }
}
