import '../models/driver_stats.dart';
import '../models/route_assignment.dart';
import '../models/run_listing.dart';
import '../models/run_time.dart';
import '../models/run_timing.dart';
import '../models/schedule_plan.dart';
import '../util/business_clock.dart';

/// One card on the driver's Runs tabs: either a run (a confirmed run sheet,
/// given to this driver), or a *booking* - a day the schedule puts them on a
/// route whose run sheet has not been uploaded yet.
class DriverRunCard {
  const DriverRunCard.run(
    RunListing this.run, {
    required this.routeName,
    required this.day,
    this.startTime,
    this.endTime,
  }) : booking = null,
       covering = false;

  const DriverRunCard.booking(
    RouteAssignment this.booking, {
    required this.routeName,
    required this.day,
    this.covering = false,
  }) : run = null,
       startTime = null,
       endTime = null;

  final RunListing? run;
  final RouteAssignment? booking;
  final String routeName;

  /// The local day it is for; null only for a run with no date on its sheet.
  final DateTime? day;

  final String? startTime;
  final String? endTime;

  /// A booking for a day someone else would otherwise drive (a one-day row).
  final bool covering;

  /// When to start ("HH:MM"): the schedule's for a run's day; a booking
  /// carries its own.
  String? get start => startTime ?? booking?.startTime;

  /// When the owner expects it finished ("HH:MM"), if they set one.
  String? get end => endTime ?? booking?.endTime;
}

/// The driver's Upcoming, Today and Past, from their runs and the business's
/// schedule. Pure, so the tabs are testable without Firestore.
///
///  * **Runs** are the ones the backend has given this driver (`rider_id`),
///    in the tab their date and progress put them in (RunListing.phase).
///  * **Bookings** come from the schedule: every day of the next two weeks
///    it gives them a route (SchedulePlan) - every day, some days of the
///    week, or a day they cover - and, further out, a route they take over
///    from a later date. They show until the run sheet for that day exists,
///    which then replaces them - so a driver sees "Run 3 · Tomorrow 5:00 am"
///    before the owner uploads it.
///
/// Start times come from the schedule for the run's own day, as on the
/// owner's Runs tab.
class DriverSchedule {
  const DriverSchedule._();

  static Map<RunPhase, List<DriverRunCard>> build({
    required String driverUid,
    required Iterable<RunListing> runs,
    required Iterable<RouteAssignment> assignments,
    required Map<String, String> routeNames,
    required DateTime now,
  }) {
    final byRoute = RouteAssignment.byRoute(assignments);
    final today = _day(now);
    final cards = {for (final phase in RunPhase.values) phase: <DriverRunCard>[]};

    final runDays = <String>{};
    for (final run in runs) {
      final name = routeNames[run.roundKey];
      if (name == null) continue; // a deleted route: nobody will drive it
      final day = run.date;
      if (day != null) runDays.add(SchedulePlan.key(run.roundKey, _day(day)));
      final scheduled = RouteAssignment.activeAt(
        byRoute[run.roundKey] ?? const [],
        BusinessClock.at((day ?? now).year, (day ?? now).month, (day ?? now).day, 12),
      );
      cards[run.phase(now)]!.add(
        DriverRunCard.run(
          run,
          routeName: name,
          day: day,
          startTime: scheduled?.startTime,
          endTime: scheduled?.endTime,
        ),
      );
    }

    // Every scheduled day of theirs in the next two weeks without a sheet yet.
    final planned = SchedulePlan.days(
      routeNames: routeNames,
      assignmentsByRoute: byRoute,
      hasSheet: runDays,
      from: today,
    );
    for (final day in planned) {
      if (day.driverUid != driverUid) continue;
      cards[day.day == today ? RunPhase.today : RunPhase.upcoming]!.add(
        DriverRunCard.booking(
          RouteAssignment(
            roundKey: day.roundKey,
            effectiveFrom: BusinessClock.startOf(day.day),
            driverUid: day.driverUid,
            driverName: day.driverName,
            startTime: day.startTime,
            endTime: day.endTime,
            oneDay: true, // this one day
          ),
          routeName: day.routeName,
          day: day.day,
          covering: day.covering,
        ),
      );
    }
    // Further out than that: a route they take over from a later date, or a
    // day they cover.
    final horizon = DateTime(today.year, today.month, today.day + SchedulePlan.defaultDays);
    for (final booking in RouteAssignment.routesFor(driverUid, assignments, now).upcoming) {
      final name = routeNames[booking.roundKey];
      if (name == null) continue;
      final day = _day(booking.effectiveFrom);
      if (day.isBefore(horizon)) continue; // already in the plan above
      cards[RunPhase.upcoming]!.add(
        DriverRunCard.booking(booking, routeName: name, day: day, covering: booking.oneDay),
      );
    }

    final far = DateTime(9999);
    for (final entry in cards.entries) {
      entry.value.sort((a, b) {
        final byDay = (a.day ?? far).compareTo(b.day ?? far);
        final ordered = entry.key == RunPhase.past ? -byDay : byDay;
        if (ordered != 0) return ordered;
        final byStart = (a.start ?? '99:99').compareTo(b.start ?? '99:99');
        return byStart != 0 ? byStart : a.routeName.compareTo(b.routeName);
      });
    }
    return cards;
  }

  /// What the Home tab leads with: the run that is [live] now (started, not
  /// finished), and the [next] thing to drive - today's first card not yet
  /// started, else the soonest upcoming one. [later] is what follows it.
  static ({DriverRunCard? live, DriverRunCard? next, List<DriverRunCard> later}) home(
    Map<RunPhase, List<DriverRunCard>> cards,
    DateTime now,
  ) {
    final today = cards[RunPhase.today] ?? const [];
    final live = today.where((card) => card.run?.status(now) == RunStatus.onTheRoad).firstOrNull;
    final waiting = [
      for (final card in today)
        if (card.run == null || card.run!.status(now) == RunStatus.notStarted) card,
      ...?cards[RunPhase.upcoming],
    ];
    return (live: live, next: waiting.firstOrNull, later: waiting.skip(1).take(3).toList());
  }

  /// The line under "Kia ora, Sonia" on the driver's Home, and whether it is
  /// good news, something to act on, or neither:
  ///
  ///   "Run 3 is live · 23 of 60 delivered"        good
  ///   "Run 3 · 12 min late"                       warn
  ///   "Run 3 was due at 5:00 am"                  warn  (not started, 10 min past)
  ///   "Run 3 today at 5:00 am"                    good
  ///   "Next: Run 3 · Tomorrow 5:00 am"            quiet
  ///   "Nothing scheduled - enjoy the day"         quiet
  static ({String text, GreetingTone tone}) greeting(
    ({DriverRunCard? live, DriverRunCard? next, List<DriverRunCard> later}) home,
    DateTime now,
  ) {
    if (home.live case final live?) {
      final run = live.run!;
      final timing = RunTiming.of(
        run: run,
        startTime: live.start,
        endTime: live.end,
        lastSeen: now,
        now: now,
      );
      if (timing.kind == TimingKind.late) {
        return (text: '${live.routeName} · ${timing.label}', tone: GreetingTone.warn);
      }
      return (
        text: '${live.routeName} is live · ${run.deliveredCount} of ${run.stopCount} delivered',
        tone: GreetingTone.good,
      );
    }
    final next = home.next;
    if (next == null) return (text: 'Nothing scheduled - enjoy the day', tone: GreetingTone.quiet);
    final at = next.start == null ? null : formatStartTime(next.start!);
    final day = relativeDayLabel(next.day, now);
    if (day == 'Today') {
      final start = parseStartTime(next.start);
      final due = start == null
          ? null
          : BusinessClock.at(now.year, now.month, now.day, start.hour, start.minute);
      if (due != null && now.isAfter(due.add(RunTiming.lateStartAfter))) {
        return (text: '${next.routeName} was due at $at', tone: GreetingTone.warn);
      }
      return (text: '${next.routeName} today${at == null ? '' : ' at $at'}', tone: GreetingTone.good);
    }
    return (text: 'Next: ${next.routeName} · $day${at == null ? '' : ' $at'}', tone: GreetingTone.quiet);
  }

  /// Whether [driverUid] is the one scheduled on [roundKey] today - who may
  /// "Start this route today" (the backend checks the same).
  static bool scheduledToday(
    String driverUid,
    Iterable<RouteAssignment> assignments,
    String roundKey,
    DateTime now,
  ) =>
      RouteAssignment.activeAt(assignments.where((a) => a.roundKey == roundKey), now)?.driverUid == driverUid;

  /// The routes the driver has now, each with its start time, then those
  /// they take over from a later date - the Routes tab.
  static List<DriverRoute> routes({
    required String driverUid,
    required Iterable<RouteAssignment> assignments,
    required Map<String, String> routeNames,
    required DateTime now,
  }) {
    final byRoute = RouteAssignment.byRoute(assignments);
    final mine = RouteAssignment.routesFor(driverUid, assignments, now);
    return [
      for (final key in mine.current)
        if (routeNames[key] case final name?)
          if (RouteAssignment.activeAt(byRoute[key]!.where((a) => !a.oneDay), now) case final regular)
            DriverRoute(roundKey: key, name: name, startTime: regular?.startTime, endTime: regular?.endTime),
      for (final booking in mine.upcoming)
        if (!booking.oneDay)
          if (routeNames[booking.roundKey] case final name?)
            DriverRoute(
              roundKey: booking.roundKey,
              name: name,
              startTime: booking.startTime,
              endTime: booking.endTime,
              from: _day(booking.effectiveFrom),
            ),
    ]..sort((a, b) => (a.from ?? DateTime(0)).compareTo(b.from ?? DateTime(0)));
  }

  static DateTime _day(DateTime moment) {
    final local = moment.onBusinessClock;
    return DateTime(local.year, local.month, local.day);
  }
}

/// A route the driver has: now, or [from] a later date.
class DriverRoute {
  const DriverRoute({required this.roundKey, required this.name, this.startTime, this.endTime, this.from});

  final String roundKey;
  final String name;
  final String? startTime;
  final String? endTime;
  final DateTime? from;
}

/// How the driver's Home greeting line reads: good news, something to act
/// on, or neither.
enum GreetingTone { good, warn, quiet }
