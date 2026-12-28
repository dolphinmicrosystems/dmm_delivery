import 'dart:async';

import '../util/app_log.dart';
import '../util/business_clock.dart';
import 'business_profile_store.dart';

/// Keeps [BusinessClock] on the signed-in business's time zone: watches
/// `business_profile/{ownerUid}` (owners and drivers can both read it) and
/// follows its `timezone`, which the owner changes in Settings.
///
/// Started by AuthState once it knows the business (`owner_uid` claim) and
/// stopped on sign-out, when the clock goes back to the phone's zone.
/// [onChange] runs whenever the zone actually changes, so the screens redraw
/// on the new clock (AuthState passes its notifyListeners).
class BusinessClockSync {
  BusinessClockSync._();

  static StreamSubscription<void>? _subscription;
  static String? _ownerUid;

  static void follow(String? ownerUid, {void Function()? onChange}) {
    if (ownerUid == _ownerUid) return;
    _ownerUid = ownerUid;
    unawaited(_subscription?.cancel());
    _subscription = null;
    if (ownerUid == null) {
      if (BusinessClock.use(null)) onChange?.call();
      return;
    }
    _subscription = BusinessProfileStore(ownerUid).watch().listen(
      (profile) {
        if (BusinessClock.use(profile.timezone)) {
          AppLog.auth('business clock', {'timezone': BusinessClock.zoneName});
          onChange?.call();
        }
      },
      // Unreadable (offline, or a rules change): keep whichever zone is in
      // use rather than flip days under the user.
      onError: (Object error, StackTrace stack) => AppLog.auth.error('business clock unavailable', error, stack),
    );
  }
}
