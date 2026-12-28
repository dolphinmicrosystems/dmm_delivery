import 'live_run_card.dart';
import '../../models/owner_today.dart';
import 'package:flutter/material.dart';

import '../../models/delivery_estimate.dart';
import '../../models/driver_stats.dart';
import '../../models/run_listing.dart';
import '../../models/run_time.dart';
import '../../models/run_timing.dart';
import '../../models/schedule_plan.dart';
import '../../state/auth_state.dart';
import '../../theme/app_colors.dart';
import '../../widgets/pill_badge.dart';
import '../../widgets/run_timing_pill.dart';
import '../../widgets/surface_card.dart';
import 'owner_run_data.dart';
import 'run_detail_screen.dart';
import 'schedule_actions.dart';
import '../../util/business_clock.dart';

/// The Runs tab: every run - one route's deliveries for one day - split into
/// Upcoming, Today and Past, with who drives it, when, and how far along it is.
///
/// Replaces the old "Maps" board, which showed a fabricated route shape and
/// a randomised driver position (rider-board's mock data). Everything here is
/// real: the runs are the confirmed run sheets, dated by the sheet itself;
/// the driver and start time come from the route's schedule for that day; the
/// progress is what the backend writes onto the run as stops are marked
/// delivered (domain/run_progress.py).
///
/// A body, not a Scaffold - it is one of the owner shell's tabs.
class RunsScreen extends StatelessWidget {
  const RunsScreen({super.key, required this.authState});

  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    final ownerUid = authState.ownerUid;
    return DefaultTabController(
      length: 4,
      initialIndex: 2, // Today: what the owner opens this to see
      child: Column(
        children: [
          const TabBar(
            tabs: [
              Tab(text: 'Live'),
              Tab(text: 'Upcoming'),
              Tab(text: 'Today'),
              Tab(text: 'Past'),
            ],
          ),
          Expanded(
            child: ownerUid == null
                ? const SizedBox.shrink()
                : OwnerRunDataBuilder(
                    authState: authState,
                    ownerUid: ownerUid,
                    builder: (context, data) => TabBarView(
                      children: [
                        _LiveList(data: data, authState: authState),
                        _RunList(data: data, phase: RunPhase.upcoming, authState: authState),
                        _RunList(data: data, phase: RunPhase.today, authState: authState),
                        _RunList(data: data, phase: RunPhase.past, authState: authState),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Every run on the road right now, whoever is driving it: the same cards as
/// Home's "Live now" (driver, vehicle, progress, next stop, on time or late),
/// worst first. Tap one for its live map - the van, the stops ticked off, the
/// photos.
class _LiveList extends StatelessWidget {
  const _LiveList({required this.data, required this.authState});

  final OwnerRunData data;
  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    final now = BusinessClock.now();
    return RunLiveBuilder(
      ownerUid: authState.ownerUid ?? '',
      runIds: [
        for (final run in data.runs)
          if (run.started != null && run.finished == null && run.phase(now) == RunPhase.today) run.id,
      ],
      builder: (context, lastSeen) {
        final live = OwnerToday.build(
          runs: data.runs,
          crewFor: (run) {
            final crew = data.crewFor(run);
            return (driver: crew.driver, startTime: crew.startTime, endTime: crew.endTime);
          },
          lastSeen: lastSeen,
          now: now,
        ).live;
        if (live.isEmpty) {
          return ListView(
            padding: const EdgeInsets.all(24),
            children: const [
              Text(
                'No runs on the road right now. A run appears here when its driver starts it, '
                'and you get a notification.',
                style: TextStyle(fontSize: 13, color: AppColors.inkMuted, height: 1.4),
              ),
            ],
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          itemCount: live.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            final row = live[index];
            return LiveRunCard(
              run: row.run,
              driver: row.crew.driver,
              vehicle: data.crewFor(row.run).vehicle?.description,
              timing: row.timing,
              onTap: () => openRunDetail(context, authState, row),
            );
          },
        );
      },
    );
  }
}

class _RunList extends StatelessWidget {
  const _RunList({required this.data, required this.phase, required this.authState});

  final OwnerRunData data;
  final RunPhase phase;
  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    final now = BusinessClock.now();
    final runs = RunListing.sorted(data.runs.where((run) => run.phase(now) == phase), phase);
    // Today and Upcoming also show the days the schedule has a route running
    // but no run sheet yet - "every day" and "Mon, Tue, weekends" as actual
    // days (SchedulePlan), for the next two weeks.
    final today = DateTime(now.year, now.month, now.day);
    final planned = phase == RunPhase.past
        ? const <PlannedRun>[]
        : [
            for (final day in SchedulePlan.days(
              routeNames: data.routeNames,
              assignmentsByRoute: data.assignmentsByRoute,
              driverNames: data.driverNames,
              hasSheet: {
                for (final run in data.runs)
                  if (run.date case final date?) SchedulePlan.key(run.roundKey, date),
              },
              from: today,
            ))
              if ((day.day == today) == (phase == RunPhase.today)) day,
          ];
    if (runs.isEmpty && planned.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(switch (phase) {
            RunPhase.upcoming =>
              'No runs coming up. Schedule a route (Routes tab, or Home → Schedule a run) and its days '
                  'appear here; a run sheet uploaded for a day takes its place.',
            RunPhase.today => 'No runs today.',
            RunPhase.past => 'No past runs yet.',
          }, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted, height: 1.4)),
        ],
      );
    }
    // One list in date order (then start time): an uploaded run on the 20th
    // after a scheduled day on the 16th. Past keeps the runs' own order.
    final entries = <({RunListing? run, PlannedRun? planned, DateTime day, String start})>[
      for (final run in runs)
        (run: run, planned: null, day: run.date ?? today, start: data.crewFor(run).startTime ?? '99:99'),
      for (final day in planned) (run: null, planned: day, day: day.day, start: day.startTime ?? '99:99'),
    ];
    if (phase != RunPhase.past) {
      entries.sort((a, b) {
        final byDay = a.day.compareTo(b.day);
        return byDay != 0 ? byDay : a.start.compareTo(b.start);
      });
    }
    // Today's runs on the road also read their heartbeat (run_live), for
    // "No signal since ...".
    return RunLiveBuilder(
      ownerUid: authState.ownerUid ?? '',
      runIds: [
        if (phase == RunPhase.today)
          for (final run in runs)
            if (run.started != null && run.finished == null) run.id,
      ],
      builder: (context, lastSeen) => ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final entry = entries[index];
          if (entry.planned case final day?) {
            return _PlannedCard(
              planned: day,
              now: now,
              // Change who drives that day, or when: the scheduling sheet,
              // on that day.
              onTap: () => scheduleRoute(
                context,
                authState: authState,
                roundKey: day.roundKey,
                routeName: day.routeName,
                assignments: data.assignmentsByRoute[day.roundKey] ?? const [],
                date: day.day,
                oneDay: true,
              ),
            );
          }
          final run = entry.run!;
          final crew = data.crewFor(run);
          return _RunCard(
            run: run,
            now: now,
            timing: RunTiming.of(
              run: run,
              startTime: crew.startTime,
              endTime: crew.endTime,
              lastSeen: lastSeen[run.id],
              now: now,
            ),
            driver: crew.driver,
            startTime: crew.startTime,
            endTime: crew.endTime,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => RunDetailScreen(
                  authState: authState,
                  runId: run.id,
                  routeName: run.routeName ?? 'Run',
                  driver: crew.driver,
                  startTime: crew.startTime,
                  endTime: crew.endTime,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({
    required this.run,
    required this.now,
    required this.timing,
    required this.driver,
    required this.startTime,
    required this.endTime,
    required this.onTap,
  });

  final RunListing run;
  final DateTime now;
  final RunTiming timing;
  final String? driver;
  final String? startTime;
  final String? endTime;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = run.status(now);
    final (tone, soft) = switch (status) {
      RunStatus.onTheRoad => (AppColors.brand, AppColors.brandSoft),
      RunStatus.done => (AppColors.success, const Color(0x1A1FA971)),
      RunStatus.unfinished || RunStatus.notRun => (AppColors.warning, const Color(0x1AE4A83A)),
      RunStatus.notStarted => (AppColors.inkMuted, AppColors.surfaceMuted),
    };
    // The owner's own finish time when they set one, else start + estimate.
    final finish = endTime == null
        ? expectedFinish(startTime, run.estimatedTotal)
        : formatStartTime(endTime!);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: SurfaceCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    run.routeName ?? 'Run',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                // Against the schedule where that says more than the status:
                // "12 min late", "No signal since 6:40 am", "Finished 20 min late".
                if (_showTiming)
                  RunTimingPill(timing)
                else
                  PillBadge(label: status.label, background: soft, foreground: tone),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              [
                relativeDayLabel(run.date, now),
                ?formatWindow(startTime, endTime),
                driver ?? 'No driver',
              ].join(' · '),
              style: TextStyle(
                fontSize: 12.5,
                color: driver == null ? AppColors.warning : AppColors.inkMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            if (run.startedAt != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: run.progress,
                  minHeight: 6,
                  backgroundColor: AppColors.hairline,
                  color: tone,
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(_detail(status, finish), style: const TextStyle(fontSize: 12, color: AppColors.inkMuted)),
          ],
        ),
      ),
    );
  }

  bool get _showTiming => switch (timing.kind) {
    TimingKind.onTime || TimingKind.late || TimingKind.noSignal || TimingKind.left || TimingKind.lateStart => true,
    TimingKind.done => timing.by != null,
    TimingKind.notStarted || TimingKind.unfinished => false,
  };

  String _detail(RunStatus status, String? finish) {
    final took = run.actualDuration;
    final estimate = run.estimatedTotal;
    return switch (status) {
      RunStatus.done =>
        '${run.stopCount} stops delivered${took == null ? '' : ' in ${DeliveryEstimate.format(took)}'}',
      RunStatus.onTheRoad =>
        '${run.deliveredCount} of ${run.stopCount} delivered'
            '${run.nextStopName == null ? '' : ' · next: ${run.nextStopName}'}',
      RunStatus.unfinished => '${run.deliveredCount} of ${run.stopCount} delivered',
      RunStatus.notRun => '${run.stopCount} stops · nothing marked delivered',
      RunStatus.notStarted =>
        '${run.stopCount} stops'
            '${estimate == null ? '' : ' · about ${DeliveryEstimate.format(estimate)}'}'
            '${finish == null ? '' : ', back ~$finish'}',
    };
  }
}

/// A day the schedule has a route running, with no run sheet uploaded yet.
class _PlannedCard extends StatelessWidget {
  const _PlannedCard({required this.planned, required this.now, required this.onTap});

  final PlannedRun planned;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final driver = planned.driverName;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: SurfaceCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(planned.routeName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
                PillBadge(
                  label: planned.covering ? 'Cover' : 'Scheduled',
                  background: AppColors.surfaceMuted,
                  foreground: AppColors.inkMuted,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              [relativeDayLabel(planned.day, now), ?formatWindow(planned.startTime, planned.endTime), driver ?? 'No driver']
                  .join(' · '),
              style: TextStyle(
                fontSize: 12.5,
                color: driver == null ? AppColors.warning : AppColors.inkMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Run sheet not uploaded yet · tap to change the driver or times',
              style: TextStyle(fontSize: 12, color: AppColors.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}
