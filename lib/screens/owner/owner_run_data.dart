import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../models/driver_invitation.dart';
import '../../models/route_assignment.dart';
import '../../models/run_listing.dart';
import '../../models/vehicle.dart';
import '../../state/auth_state.dart';
import '../../util/app_log.dart';
import '../../util/business_clock.dart';

/// Everything the owner's run lists need - the Runs tab and Home's Live now
/// - gathered once.
class OwnerRunData {
  const OwnerRunData({
    required this.runs,
    required this.routeNames,
    required this.assignmentsByRoute,
    required this.driverNames,
    this.vehiclesByDriver = const {},
  });

  final List<RunListing> runs;
  final Map<String, String> routeNames;
  final Map<String, List<RouteAssignment>> assignmentsByRoute;
  final Map<String, String> driverNames;

  /// The vehicle each driver is assigned (one per driver, VehicleService).
  final Map<String, Vehicle> vehiclesByDriver;

  /// The schedule in force on the run's own day, from its route's
  /// [assignments]: who, and from when to when.
  static RouteAssignment? scheduleFor(RunListing run, Iterable<RouteAssignment> assignments) {
    final day = run.date ?? BusinessClock.now();
    return RouteAssignment.activeAt(assignments, BusinessClock.at(day.year, day.month, day.day, 12));
  }

  /// Who drives [run], in what, and from what time. The driver stamped on the
  /// run at confirm wins; otherwise it is whoever the route's schedule names
  /// for that day - which is also where the times always come from.
  ({String? driver, String? driverUid, Vehicle? vehicle, String? startTime, String? endTime}) crewFor(
    RunListing run,
  ) {
    final scheduled = scheduleFor(run, assignmentsByRoute[run.roundKey] ?? const []);
    final uid = run.riderId ?? scheduled?.driverUid;
    return (
      driver: uid == null ? null : (driverNames[uid] ?? scheduled?.driverName),
      driverUid: uid,
      vehicle: uid == null ? null : vehiclesByDriver[uid],
      startTime: scheduled?.startTime,
      endTime: scheduled?.endTime,
    );
  }
}

/// Streams [OwnerRunData] for the signed-in owner's business.
class OwnerRunDataBuilder extends StatelessWidget {
  const OwnerRunDataBuilder({
    super.key,
    required this.authState,
    required this.ownerUid,
    required this.builder,
    this.loading = const Center(child: CircularProgressIndicator()),
    this.onlyDays,
  });

  final AuthState authState;
  final String ownerUid;
  final Widget Function(BuildContext context, OwnerRunData data) builder;
  final Widget loading;

  /// Just the runs dated these days (Home: today and tomorrow), rather than
  /// every run the business has ever had - which, for a business with many
  /// drivers, is thousands of documents re-read every time the screen opens.
  /// Null for all (the Runs tab's Past needs the history).
  final List<DateTime>? onlyDays;

  /// A day as run sheets print it, and `delivery_date` stores it: "15/10/2026".
  static String sheetDate(DateTime day) =>
      '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';

  @override
  Widget build(BuildContext context) {
    final db = FirebaseFirestore.instance;
    // Only confirmed runs: drafts under review and runs a same-day re-upload
    // replaced ('superseded') are not deliveries anyone will make.
    var runs = db
        .collection('delivery_run')
        .where('owner_uid', isEqualTo: ownerUid)
        .where('status', isEqualTo: 'sequenced');
    if (onlyDays case final days?) {
      runs = runs.where('delivery_date', whereIn: [for (final day in days) sheetDate(day)]);
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: runs.snapshots(),
      builder: (context, runsSnap) {
        if (runsSnap.hasError) {
          AppLog.owner.error('runs stream failed', runsSnap.error, runsSnap.stackTrace);
        }
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db.collection('circuits').where('owner_uid', isEqualTo: ownerUid).snapshots(),
          builder: (context, circuitsSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: authState.routeAssignments(),
            builder: (context, assignmentsSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: authState.invitations(),
              builder: (context, invitationsSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db.collection('vehicles').where('owner_uid', isEqualTo: ownerUid).snapshots(),
                builder: (context, vehiclesSnap) {
                  if (!runsSnap.hasData || !circuitsSnap.hasData) return loading;
                  final routeNames = {
                    for (final doc in circuitsSnap.data!.docs)
                      doc.id: doc.data()['round'] as String? ?? 'Route',
                  };
                  final now = BusinessClock.now();
                  return builder(
                    context,
                    OwnerRunData(
                      // Runs of deleted routes are left out: the route is gone,
                      // and so is anyone who would drive it.
                      runs: [
                        for (final doc in runsSnap.data!.docs)
                          if (routeNames.containsKey(doc.data()['round_key']))
                            RunListing.fromDoc(doc, routeName: routeNames[doc.data()['round_key']]),
                      ],
                      routeNames: routeNames,
                      assignmentsByRoute: RouteAssignment.byRoute([
                        for (final doc in assignmentsSnap.data?.docs ?? const [])
                          RouteAssignment.fromDoc(doc),
                      ]),
                      driverNames: {
                        for (final doc in invitationsSnap.data?.docs ?? const [])
                          if (DriverInvitation.fromDoc(doc, now: now) case final d when d.acceptedUid != null)
                            d.acceptedUid!: d.displayName,
                      },
                      // Optional: a fleet that fails to load must not hide runs.
                      vehiclesByDriver: {
                        for (final doc in vehiclesSnap.data?.docs ?? const [])
                          if (Vehicle.fromDoc(doc) case final v when v.assignedDriverUid != null)
                            v.assignedDriverUid!: v,
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The driving screens' heartbeats (`run_live`, RunHeartbeat) for [runIds],
/// as run id -> last seen. Handed to [builder] empty until they load, and
/// for runs nobody has driven yet.
class RunLiveBuilder extends StatefulWidget {
  const RunLiveBuilder({super.key, required this.ownerUid, required this.runIds, required this.builder});

  final String ownerUid;
  final List<String> runIds;
  final Widget Function(BuildContext context, Map<String, DateTime> lastSeen) builder;

  @override
  State<RunLiveBuilder> createState() => _RunLiveBuilderState();
}

class _RunLiveBuilderState extends State<RunLiveBuilder> {
  /// Firestore's `whereIn` takes at most 30 ids, so a busy morning - more
  /// than 30 runs on the road - is read as several queries, merged. It used
  /// to read the first 30 only, and every run after that showed "No signal".
  static const _chunk = 30;

  final _subscriptions = <StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>[];
  final _byChunk = <int, Map<String, DateTime>>{};
  String _key = '';

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  void _cancel() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    _byChunk.clear();
  }

  /// Re-subscribed only when the set of runs changes, not on every rebuild.
  void _subscribe(List<String> ids) {
    _cancel();
    for (var start = 0, chunk = 0; start < ids.length; start += _chunk, chunk++) {
      final index = chunk;
      final part = ids.sublist(start, start + _chunk > ids.length ? ids.length : start + _chunk);
      _subscriptions.add(
        FirebaseFirestore.instance
            .collection('run_live')
            .where('owner_uid', isEqualTo: widget.ownerUid)
            .where(FieldPath.documentId, whereIn: part)
            .snapshots()
            .listen(
              (snap) {
                if (!mounted) return;
                setState(
                  () => _byChunk[index] = {
                    for (final doc in snap.docs)
                      if (doc.data()['last_seen_at'] case final Timestamp t)
                        doc.id: t.toDate().onBusinessClock,
                  },
                );
              },
              onError: (Object error, StackTrace stack) =>
                  AppLog.owner.error('run_live stream failed', error, stack),
            ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ids = [...widget.runIds]..sort();
    final key = ids.join(',');
    if (key != _key) {
      _key = key;
      _subscribe(ids);
    }
    return widget.builder(context, {for (final part in _byChunk.values) ...part});
  }
}
