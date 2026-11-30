import 'driver_stats.dart' show relativeDayLabel;
import 'route_assignment.dart';
import 'run_time.dart';

/// What a route's card on the Routes tab says about who drives it and when.
///
/// Two lines, because one wasn't enough: "Sonia · 8:00 pm - …" left out the
/// finish time and every hint of which days. Now:
///
///   Sonia · 8:00 pm - 10:45 pm
///   Weekdays · Ana from Mon 7 Dec
///
///   Ana · 5:00 am - 7:30 am
///   Today only · then Sonia
///
///   No driver today
///   Next: Sonia, Tomorrow · 9:00 pm - 11:30 pm
///
/// Worked out against the clock on every build, from the same rule as every
/// other screen ([RouteAssignment.activeAt]); a one-day booking stops
/// counting when its day ends without anything being rewritten. The card
/// redraws itself at midnight so that change shows up.
class RouteCardSchedule {
  const RouteCardSchedule({required this.who, this.when, required this.assigned});

  /// The driver and their times today, or why there is nobody.
  final String who;

  /// Which days, and what changes next. Null when there is nothing to add.
  final String? when;

  /// Someone drives it today.
  final bool assigned;

  /// How far ahead to look for the next driver, or the next change.
  static const lookAhead = 14;

  static RouteCardSchedule of(List<RouteAssignment> rows, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    DateTime noonIn(int days) => DateTime(today.year, today.month, today.day + days, 12);
    final active = RouteAssignment.activeAt(rows, now);

    if (active == null || active.isUnassignment) {
      for (var d = 1; d <= lookAhead; d++) {
        final day = noonIn(d);
        final next = RouteAssignment.activeAt(rows, day);
        if (next == null || next.isUnassignment) continue;
        final window = formatWindow(next.startTime, next.endTime);
        return RouteCardSchedule(
          who: active?.off == true ? 'Not running today' : 'No driver today',
          when: 'Next: ${_name(next)}, ${relativeDayLabel(day, now)}${window == null ? '' : ' · $window'}',
          assigned: false,
        );
      }
      return RouteCardSchedule(
        who: active?.off == true ? 'Not running today' : 'No driver assigned',
        assigned: false,
      );
    }

    final window = formatWindow(active.startTime, active.endTime);
    final who = '${_name(active)}${window == null ? '' : ' · $window'}';

    if (active.oneDay) {
      final tomorrow = RouteAssignment.activeAt(rows, noonIn(1));
      final String? then;
      if (tomorrow == null || tomorrow.isUnassignment) {
        then = tomorrow?.off == true ? 'then not running' : 'then no driver';
      } else {
        then = tomorrow.driverUid == active.driverUid ? null : 'then ${_name(tomorrow)}';
      }
      return RouteCardSchedule(
        who: who,
        when: then == null ? 'Today only' : 'Today only · $then',
        assigned: true,
      );
    }

    // A regular row: which days, and the first day it stops being the one
    // in force on a day it covers (a handover, or the route taken off them).
    final days = weekdaysLabel(active.weekdays?.toSet() ?? const {});
    final regulars = rows.where((a) => !a.oneDay).toList();
    for (var d = 1; d <= lookAhead; d++) {
      final day = noonIn(d);
      if (!active.appliesOn(day)) continue;
      final next = RouteAssignment.activeAt(regulars, day);
      if (identical(next, active)) continue;
      if (next != null && !next.isUnassignment && next.driverUid == active.driverUid) continue;
      final whoNext = next == null || next.isUnassignment
          ? (next?.off == true ? 'not running' : 'no driver')
          : _name(next);
      return RouteCardSchedule(
        who: who,
        when: '$days · $whoNext from ${relativeDayLabel(day, now)}',
        assigned: true,
      );
    }
    return RouteCardSchedule(who: who, when: days, assigned: true);
  }

  static String _name(RouteAssignment a) => a.driverName ?? 'Assigned';
}
