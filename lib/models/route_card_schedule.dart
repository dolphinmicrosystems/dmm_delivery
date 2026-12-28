import '../util/business_clock.dart';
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
///   Sonia · 9:00 pm - 11:30 pm
///   Fri 4 Dec only
///
/// A route doesn't have to run every day, so a day with nobody on it is not
/// a problem to report: the card shows the next run that has a driver, and
/// says "No driver assigned" only when none is planned in [lookAhead] days.
///
/// Worked out against the clock on every build, from the same rule as every
/// other screen ([RouteAssignment.activeAt]); a one-day booking stops
/// counting when its day ends without anything being rewritten. The card
/// redraws itself at midnight so that change shows up.
class RouteCardSchedule {
  const RouteCardSchedule({required this.who, this.when, required this.assigned});

  /// The driver and their times for their next run, or "No driver assigned".
  final String who;

  /// Which days, and what changes next. Null when there is nothing to add.
  final String? when;

  /// Someone drives it today or within [lookAhead] days.
  final bool assigned;

  /// How far ahead to look for the next driver, or the next change.
  static const lookAhead = 14;

  static RouteCardSchedule of(List<RouteAssignment> rows, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    DateTime noonIn(int days) => BusinessClock.at(today.year, today.month, today.day + days, 12);
    final active = RouteAssignment.activeAt(rows, now);

    if (active == null || active.isUnassignment) {
      for (var d = 1; d <= lookAhead; d++) {
        final day = noonIn(d);
        final next = RouteAssignment.activeAt(rows, day);
        if (next == null || next.isUnassignment) continue;
        final from = relativeDayLabel(day, now);
        final days = next.oneDay ? null : weekdaysLabel(next.weekdays?.toSet() ?? const {});
        return RouteCardSchedule(
          who: _who(next),
          when: days == null ? '$from only' : '$days · next run $from',
          assigned: true,
        );
      }
      return const RouteCardSchedule(who: 'No driver assigned', assigned: false);
    }

    final who = _who(active);

    if (active.oneDay) {
      final tomorrow = RouteAssignment.activeAt(rows, noonIn(1));
      final String? then;
      if (tomorrow == null || tomorrow.isUnassignment) {
        then = null;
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
    var lastRun = noonIn(0);
    for (var d = 1; d <= lookAhead; d++) {
      final day = noonIn(d);
      if (!active.appliesOn(day)) continue;
      final next = RouteAssignment.activeAt(regulars, day);
      if (identical(next, active)) {
        lastRun = day;
        continue;
      }
      if (next != null && !next.isUnassignment && next.driverUid == active.driverUid) continue;
      // Handed over, or taken off them: say who takes it, or when theirs ends.
      return RouteCardSchedule(
        who: who,
        when: next == null || next.isUnassignment
            ? '$days · last run ${relativeDayLabel(lastRun, now)}'
            : '$days · ${_name(next)} from ${relativeDayLabel(day, now)}',
        assigned: true,
      );
    }
    return RouteCardSchedule(who: who, when: days, assigned: true);
  }

  /// "Sonia · 8:00 pm - 10:45 pm".
  static String _who(RouteAssignment a) {
    final window = formatWindow(a.startTime, a.endTime);
    return '${_name(a)}${window == null ? '' : ' · $window'}';
  }

  static String _name(RouteAssignment a) => a.driverName ?? 'Assigned';
}
