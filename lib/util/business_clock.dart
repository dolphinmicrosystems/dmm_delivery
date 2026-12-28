import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// The business's clock: which calendar day it is, and what time, in the time
/// zone the owner chose in Settings (`business_profile/{ownerUid}.timezone`),
/// rather than wherever the phone happens to be.
///
/// The backend decides "today's run", late starts and notification times on
/// the same zone (domain/business_time.py in the backend repo), so a driver
/// or owner whose phone is set to another zone - travelling, or a tester
/// abroad - still sees the same day as the business.
///
/// Three operations replace the phone-zone ones:
///  * [now] instead of `DateTime.now()`: the current moment, with year,
///    month, day and hour as they are where the business is.
///  * [local] instead of `moment.toLocal()`: a stored moment (a Firestore
///    timestamp), read on the business's clock.
///  * [at] instead of `DateTime(y, m, d, h, min)` whenever the result is a
///    real moment - compared with timestamps or written to Firestore - not a
///    plain calendar key: midday on a run's day, a 5:00 start, the midnight a
///    schedule takes effect.
///
/// Until a zone is set ([use]), all three are exactly the phone-zone
/// versions, so nothing changes before the profile has loaded (or in tests
/// that don't set one). BusinessClockSync sets it from the signed-in
/// business's profile.
class BusinessClock {
  BusinessClock._();

  static tz.Location? _location;

  /// The zone in use, or null while following the phone.
  static String? get zoneName => _location?.name;

  /// Follows [name] (an IANA zone such as "Pacific/Auckland"); null, blank or
  /// unknown goes back to the phone's zone. Returns whether it changed.
  static bool use(String? name) {
    final next = _find(name);
    if (next?.name == _location?.name) return false;
    _location = next;
    return true;
  }

  static tz.Location? _find(String? name) {
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    _ensureData();
    try {
      return tz.getLocation(trimmed);
    } on tz.LocationNotFoundException {
      return null;
    }
  }

  static bool _loaded = false;

  static void _ensureData() {
    if (_loaded) return;
    tzdata.initializeTimeZones();
    _loaded = true;
  }

  /// The current moment on the business's clock.
  static DateTime now() {
    final location = _location;
    return location == null ? DateTime.now() : tz.TZDateTime.now(location);
  }

  /// [moment] on the business's clock.
  static DateTime local(DateTime moment) {
    final location = _location;
    return location == null ? moment.toLocal() : tz.TZDateTime.from(moment, location);
  }

  /// The moment [hour]:[minute] on [year]-[month]-[day] where the business is.
  /// Out-of-range days roll over as with `DateTime` (day 32 is the 1st of the
  /// next month), so `at(d.year, d.month, d.day + i, 12)` walks the days.
  static DateTime at(int year, int month, int day, [int hour = 0, int minute = 0, int second = 0]) {
    final location = _location;
    return location == null
        ? DateTime(year, month, day, hour, minute, second)
        : tz.TZDateTime(location, year, month, day, hour, minute, second);
  }

  /// The business's calendar day [moment] falls on, as a plain date (local
  /// midnight with no zone meaning): for comparing days, never as a moment.
  static DateTime dayOf(DateTime moment) {
    final local = BusinessClock.local(moment);
    return DateTime(local.year, local.month, local.day);
  }

  /// The moment the business's calendar day [date] begins (its midnight
  /// there), for a day picked in the app and saved as a timestamp.
  static DateTime startOf(DateTime date) => at(date.year, date.month, date.day);
}

/// `moment.onBusinessClock` reads a stored moment on the business's clock,
/// in place of `moment.toLocal()` (which uses the phone's zone).
extension OnBusinessClock on DateTime {
  DateTime get onBusinessClock => BusinessClock.local(this);
}
