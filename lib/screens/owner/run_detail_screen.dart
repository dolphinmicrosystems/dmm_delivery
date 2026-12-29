import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../models/delivery_estimate.dart';
import '../../models/driver_stats.dart';
import '../../models/road_legs.dart';
import '../../models/route_assignment.dart';
import '../../models/run_listing.dart';
import '../../models/run_stop.dart';
import '../../models/run_summary.dart';
import '../../models/run_time.dart';
import '../../models/run_timing.dart';
import '../../services/depot_locator.dart';
import '../../services/run_sheet_pdf.dart';
import '../../state/auth_state.dart';
import '../../theme/app_colors.dart';
import '../../util/app_log.dart';
import '../../util/business_clock.dart';
import '../../widgets/map_with_sheet.dart';
import '../../widgets/route_preview_map.dart';
import '../../widgets/run_progress_strip.dart';
import '../../widgets/run_summary_card.dart';
import '../../widgets/run_timing_pill.dart';
import '../../widgets/run_track_watcher.dart';
import '../../widgets/stop_details_sheet.dart';
import '../../widgets/stop_instructions_sheet.dart';
import '../../widgets/stop_search_delegate.dart';
import 'owner_run_data.dart';
import 'run_load_screen.dart';
import 'run_photos_screen.dart';

/// One run, live: the route on the map with delivered stops ticked off, how
/// far along it is, and each stop's status.
///
/// Everything streams, so a run being driven updates as the driver marks
/// stops delivered - the stops' own statuses for the list and the pins, and
/// the progress the backend writes onto the run (domain/run_progress.py) for
/// the header - and the van is on the map where its driving screen last
/// reported being (run_live, every 15 seconds).
class RunDetailScreen extends StatefulWidget {
  const RunDetailScreen({
    super.key,
    required this.authState,
    required this.runId,
    required this.routeName,
    this.driver,
    this.startTime,
    this.endTime,
  });

  final AuthState authState;
  final String runId;
  final String routeName;
  final String? driver;

  /// The schedule's times for the run's day. Left out by whoever doesn't have
  /// them (a tapped notification): the screen then looks them up, since
  /// without them a late run would read "On time".
  final String? startTime;
  final String? endTime;

  @override
  State<RunDetailScreen> createState() => _RunDetailScreenState();
}

class _RunDetailScreenState extends State<RunDetailScreen> with RunTrackWatcher {
  StopHighlight? _highlight;

  /// The stops as last streamed, for "Find a stop" in the app bar - which
  /// sits outside the streams.
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs = const [];

  /// Search every stop, then do what tapping its row does: pulse the pin
  /// (panning to it) and open the stop - its photo and time once delivered.
  Future<void> _findStop() async {
    final docs = _docs;
    final index = await searchForStop(context, [for (final doc in docs) RunStop.searchable(doc.id, doc.data())]);
    if (index == null || !mounted || index >= docs.length) return;
    setState(() => _highlight = StopHighlight.after(_highlight, docs[index].id));
    _openStop(docs[index], index + 1);
  }

  late String? _startTime = widget.startTime;
  late String? _endTime = widget.endTime;
  bool _timesAsked = false;

  Future<void> _findTimes(RunListing run) async {
    if (_timesAsked || widget.startTime != null || widget.endTime != null || run.roundKey.isEmpty) return;
    _timesAsked = true;
    try {
      final rows = await widget.authState.routeAssignments().first;
      final schedule = OwnerRunData.scheduleFor(run, [
        for (final doc in rows.docs)
          if (RouteAssignment.fromDoc(doc) case final row when row.roundKey == run.roundKey) row,
      ]);
      if (!mounted || schedule?.startTime == null) return;
      setState(() {
        _startTime = schedule!.startTime;
        _endTime = schedule.endTime;
      });
    } catch (error, stack) {
      AppLog.owner.error('schedule for the run failed', error, stack);
    }
  }

  Future<LatLng?>? _depotFuture;
  String? _depotAddress;

  Object? _roadLegsSource;
  RoadLegs _roadLegs = const RoadLegs();

  RoadLegs _roadLegsFor(Map<String, dynamic>? run) {
    final raw = run?['road_legs'];
    if (!identical(raw, _roadLegsSource)) {
      _roadLegsSource = raw;
      _roadLegs = RoadLegs.fromRun(raw);
    }
    return _roadLegs;
  }

  /// The run's stored depot when it has one; runs from before that was
  /// stored look the depot up by address, as the route screen does.
  Future<LatLng?> _depot(Map<String, dynamic>? run) {
    final lat = (run?['depot_lat'] as num?)?.toDouble();
    final lng = (run?['depot_lng'] as num?)?.toDouble();
    if (lat != null && lng != null) return Future.value(LatLng(lat, lng));
    final address = run?['depot_address'] as String?;
    if (address != _depotAddress || _depotFuture == null) {
      _depotAddress = address;
      _depotFuture = DepotLocator().resolve(address);
    }
    return _depotFuture!;
  }

  @override
  Widget build(BuildContext context) {
    final runRef = FirebaseFirestore.instance.collection('delivery_run').doc(widget.runId);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.routeName, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Find a stop', icon: const Icon(Icons.search_rounded), onPressed: _findStop),
          RunSheetPdfButton(routeName: widget.routeName, runId: widget.runId),
        ],
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: runRef.snapshots(),
        builder: (context, runSnap) {
          final run = runSnap.data?.data();
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: runRef.collection('delivery_stop').orderBy('seq_order').snapshots(),
            builder: (context, stopsSnap) {
              if (!runSnap.hasData || !stopsSnap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = [
                for (final doc in stopsSnap.data!.docs)
                  if (doc.data()['excluded'] != true) doc,
              ];
              _docs = docs;
              final stops = [for (final doc in docs) ?RunStop.fromDoc(doc)];
              final byId = {for (final doc in docs) doc.id: doc};
              final delivered = {
                for (final doc in docs)
                  if (doc.data()['status'] == 'delivered') doc.id,
              };
              final listing = RunListing.fromMap(widget.runId, run ?? const {}, routeName: widget.routeName);
              // The path driven: live while the run is under way, and in the
              // summary once it is done.
              final done = listing.finished != null;
              if (listing.started != null) watchTrack(widget.runId);
              if (run != null) _findTimes(listing);

              return FutureBuilder<LatLng?>(
                future: _depot(run),
                builder: (context, depotSnap) {
                  Widget row(int index) {
                          if (index == 0) {
                            final header = _Header(
                              ownerUid: widget.authState.ownerUid ?? '',
                              listing: listing,
                              driver: widget.driver,
                              startTime: _startTime,
                              endTime: _endTime,
                              photoCount: docs.where((doc) => doc.data()['pod_photo_url'] is String).length,
                              onPhotos: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => RunPhotosScreen(routeName: widget.routeName, stops: docs),
                                ),
                              ),
                              onLoad: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => RunLoadScreen(
                                    authState: widget.authState,
                                    runId: widget.runId,
                                    routeName: widget.routeName,
                                    finished: listing.finished != null,
                                    driverAssigned: listing.riderId != null,
                                  ),
                                ),
                              ),
                            );
                            if (!done) return header;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                header,
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                                  child: RunSummaryCard(
                                    summary: RunSummary.from(
                                      listing: listing,
                                      stops: [for (final doc in docs) doc.data()],
                                      track: track,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }
                          final doc = docs[index - 1];
                          final data = doc.data();
                          final isDone = data['status'] == 'delivered';
                          final at = (data['delivered_at'] as Timestamp?)?.toDate().onBusinessClock;
                          return ListTile(
                            onTap: () {
                              setState(() => _highlight = StopHighlight.after(_highlight, doc.id));
                              _openStop(doc, index);
                            },
                            leading: StopPin(number: index, compact: true, delivered: isDone),
                            title: Text(
                              data['customer_name'] as String? ?? '',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: isDone ? AppColors.inkMuted : AppColors.ink,
                              ),
                            ),
                            subtitle: Text(
                              data['address'] as String? ?? '',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: isDone
                                ? Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (data['pod_photo_url'] is String)
                                            const Padding(
                                              padding: EdgeInsets.only(right: 4),
                                              child: Icon(
                                                Icons.photo_camera_outlined,
                                                size: 16,
                                                color: AppColors.inkMuted,
                                              ),
                                            ),
                                          const Icon(
                                            Icons.check_circle_rounded,
                                            color: AppColors.success,
                                            size: 20,
                                          ),
                                        ],
                                      ),
                                      if (at != null)
                                        Text(
                                          // Marked by the driving screen's countdown
                                          // after the van drove away, not by a tap.
                                          data['rider_note'] is String
                                              ? '${formatClock(at.hour, at.minute)} · auto'
                                              : formatClock(at.hour, at.minute),
                                          style: const TextStyle(fontSize: 11, color: AppColors.inkMuted),
                                        ),
                                    ],
                                  )
                                : null,
                          );
                  }

                  // Swipe the list down for the whole map. While the run is
                  // being driven, the van is on it: where the driving screen
                  // last reported being (run_live, every 15 s).
                  final underway = listing.started != null && listing.finished == null;
                  return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: underway
                        ? FirebaseFirestore.instance.collection('run_live').doc(widget.runId).snapshots()
                        : null,
                    builder: (context, liveSnap) {
                      final live = liveSnap.data?.data();
                      final lat = (live?['lat'] as num?)?.toDouble(), lng = (live?['lng'] as num?)?.toDouble();
                      return MapWithSheet(
                        map: RoutePreviewMap(
                          stops: stops,
                          depot: depotSnap.data,
                          highlight: _highlight,
                          roadLegs: _roadLegsFor(run),
                          deliveredIds: delivered,
                          driven: track.points,
                          van: underway && lat != null && lng != null ? LatLng(lat, lng) : null,
                          attributionAtTop: true,
                          onStopTap: (index) => _openStop(byId[stops[index].id], stops.indexOf(stops[index]) + 1),
                        ),
                        children: [for (var index = 0; index <= docs.length; index++) row(index)],
                      );
                    },
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  /// A delivered stop opens what happened there - when, how, and the driver's
  /// photo - with the instructions a tap further; one still to do opens its
  /// instructions straight away.
  void _openStop(QueryDocumentSnapshot<Map<String, dynamic>>? stop, [int? number]) {
    if (stop == null) return;
    final data = stop.data();
    if (data['status'] == 'delivered') {
      showStopDetails(
        context,
        number: number ?? 0,
        customerName: data['customer_name'] as String? ?? '',
        address: data['address'] as String? ?? '',
        items: RunStop.fromDoc(stop)?.items ?? const [],
        instructions: data['instructions'] as String?,
        placePhotoUrl: data['place_photo_url'] as String?,
        deliveredAt: (data['delivered_at'] as Timestamp?)?.toDate().onBusinessClock,
        photoUrl: data['pod_photo_url'] as String?,
        deliveryNote: data['rider_note'] as String?,
        actionLabel: 'Edit instructions or photo',
        actionIcon: Icons.edit_outlined,
        onAction: () => _editInstructions(stop),
      );
      return;
    }
    _editInstructions(stop);
  }

  void _editInstructions(QueryDocumentSnapshot<Map<String, dynamic>> stop) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => StopInstructionsSheet(authState: widget.authState, stopDoc: stop),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.ownerUid,
    required this.listing,
    required this.driver,
    required this.startTime,
    this.endTime,
    this.photoCount = 0,
    this.onPhotos,
    this.onLoad,
  });

  final String ownerUid;
  final RunListing listing;
  final String? driver;
  final String? startTime;
  final String? endTime;

  /// Stops with a delivery photo, and how to open them.
  final int photoCount;
  final VoidCallback? onPhotos;

  /// Opens the run's load sheet: what goes on the truck, and changing it.
  final VoidCallback? onLoad;

  @override
  Widget build(BuildContext context) {
    final now = BusinessClock.now();
    final status = listing.status(now);
    final lastDrop = listing.lastDeliveredAt?.onBusinessClock;
    final took = listing.actualDuration;
    final estimate = listing.estimatedTotal;
    final finish = endTime == null ? expectedFinish(startTime, estimate) : formatStartTime(endTime!);

    final lines = <String>[
      [
        if (listing.date != null) formatShortDate(listing.date!, thisYear: now.year),
        ?formatWindow(startTime, endTime),
        driver ?? 'No driver assigned',
      ].join(' · '),
      switch (status) {
        RunStatus.done => 'All ${listing.stopCount} delivered${took == null ? '' : ' in ${DeliveryEstimate.format(took)}'}',
        // How many, how long and when it ends: RunProgressStrip, below.
        RunStatus.onTheRoad =>
          lastDrop == null ? 'Nothing delivered yet' : 'Last drop ${formatClock(lastDrop.hour, lastDrop.minute)}',
        RunStatus.unfinished => '${listing.deliveredCount} of ${listing.stopCount} delivered - not finished',
        RunStatus.notRun => 'Nothing was marked delivered on this run',
        RunStatus.notStarted =>
          '${listing.stopCount} stops'
              '${estimate == null ? '' : ' · about ${DeliveryEstimate.format(estimate)}'}'
              '${finish == null ? '' : ', back ~$finish'}',
      },
      if (listing.nextStopName != null && status == RunStatus.onTheRoad) 'Next: ${listing.nextStopName}',
      // The driver's times: Start (or first delivery) to End (or last).
      if (listing.started?.onBusinessClock case final started?)
        [
          'Started ${formatClock(started.hour, started.minute)}',
          if (listing.finished?.onBusinessClock case final finished?)
            'finished ${formatClock(finished.hour, finished.minute)}',
          if (listing.totalTime case final total?) 'total ${DeliveryEstimate.format(total)}',
        ].join(' · '),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(status.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              // Against the schedule, with the driving screen's heartbeat:
              // "12 min late", "No signal since 6:40 am".
              RunLiveBuilder(
                ownerUid: ownerUid,
                runIds: [if (listing.started != null && listing.finished == null) listing.id],
                builder: (context, lastSeen) {
                  final timing = RunTiming.of(
                    run: listing,
                    startTime: startTime,
                    endTime: endTime,
                    lastSeen: lastSeen[listing.id],
                    now: now,
                  );
                  return timing.kind == TimingKind.notStarted || timing.kind == TimingKind.unfinished
                      ? const SizedBox.shrink()
                      : RunTimingPill(timing);
                },
              ),
            ],
          ),
          if (status == RunStatus.onTheRoad)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: RunProgressStrip(
                run: listing,
                timing: RunTiming.of(run: listing, startTime: startTime, endTime: endTime, lastSeen: now, now: now),
                now: now,
              ),
            ),
          const SizedBox(height: 4),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(line, style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted)),
            ),
          if (listing.startedAt != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: listing.progress,
                minHeight: 6,
                backgroundColor: AppColors.hairline,
                color: status == RunStatus.done ? AppColors.success : AppColors.brand,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (onLoad != null)
                OutlinedButton.icon(
                  onPressed: onLoad,
                  icon: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: const Text('Load sheet'),
                ),
              if (photoCount > 0)
                OutlinedButton.icon(
                  onPressed: onPhotos,
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: Text('Delivery photos ($photoCount)'),
                ),
            ],
          ),
          const Divider(height: 24, color: AppColors.hairline),
        ],
      ),
    );
  }
}
