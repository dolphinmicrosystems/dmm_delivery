import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../models/auto_deliver.dart';
import '../../models/business_profile.dart';
import '../../models/delivery_estimate.dart';
import '../../models/road_legs.dart';
import '../../models/run_listing.dart';
import '../../models/run_stop.dart';
import '../../models/run_time.dart';
import '../../models/run_timing.dart';
import '../../services/business_profile_store.dart';
import '../../settings/settings_store.dart';
import '../../state/auth_state.dart';
import '../../theme/app_colors.dart';
import '../../util/app_log.dart';
import '../../util/business_clock.dart';
import '../../widgets/basemap.dart';
import '../../widgets/basemap_attribution.dart';
import '../../widgets/photo_viewer.dart';
import '../../widgets/pod_photo.dart';
import '../../widgets/route_preview_map.dart';
import '../../widgets/run_timing_pill.dart';
import '../../widgets/stop_details_sheet.dart';
import '../../widgets/stop_search_delegate.dart';
import '../driver_run_screen.dart';
import 'background_navigation.dart';
import 'delivery_writer.dart';
import 'driving_logic.dart';
import 'left_stop_card.dart';
import 'leg_progress.dart';
import 'nav_notice.dart';
import 'photo_stamp.dart';
import 'routes_client.dart';
import 'run_heartbeat.dart';
import 'stop_watcher.dart';
import 'turn_by_turn.dart';
import 'van_motion.dart';
import 'voice_guide.dart';

/// Driving a run: the map in the app's chosen style with the van on it,
/// following it; the road to the next stops; and the stop to go to now.
///
///   Start run -> drive to the stop (Navigate hands it to Google Maps) ->
///   "Arrived" (offered by itself within ~60 m) -> photo -> Delivered ->
///   the next stop ... -> End run.
///
/// The voice says where to go next, and as the van gets close, what to
/// deliver and the owner's instructions (DrivingLogic decides what and when;
/// VoiceGuide speaks). Turn-by-turn directions are Google Maps' job: Navigate
/// opens it on the stop.
///
/// The screen stays awake while open. Location is used only while it is open
/// - nothing runs with the screen off yet.
class DrivingScreen extends StatefulWidget {
  const DrivingScreen({
    super.key,
    required this.authState,
    required this.runId,
    required this.routeName,
    this.startTime,
    this.endTime,
    this.vehicle,
  });

  final AuthState authState;
  final String runId;
  final String routeName;

  /// The schedule's times for the day ("HH:MM"), for "On time" / "12 min
  /// late"; null when unknown.
  final String? startTime;
  final String? endTime;
  final String? vehicle;

  @override
  State<DrivingScreen> createState() => _DrivingScreenState();
}

/// One stop of the run, with its pin when the geocoder placed it.
class _Stop {
  const _Stop({required this.id, required this.data, required this.stop, required this.located});

  final String id;
  final Map<String, dynamic> data;
  final RunStop stop;
  final bool located;

  bool get delivered => data['status'] == 'delivered';

  String get name => stop.customerName.trim().isEmpty ? stop.address : stop.customerName;
}

class _DrivingScreenState extends State<DrivingScreen> with SingleTickerProviderStateMixin {
  static const _dunedin = LatLng(-45.8788, 170.5028);

  final _map = MapController();
  final _voice = VoiceGuide();
  late final DeliveryWriter _writer = DeliveryWriter(
    runId: widget.runId,
    ownerUid: widget.authState.ownerUid ?? '',
  );
  late final RunHeartbeat _heartbeat = RunHeartbeat(
    runId: widget.runId,
    ownerUid: widget.authState.ownerUid ?? '',
    riderId: widget.authState.user?.uid ?? '',
  );
  late final DocumentReference<Map<String, dynamic>> _runRef = FirebaseFirestore.instance
      .collection('delivery_run')
      .doc(widget.runId);
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _runStream = _runRef.snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stopsStream = _runRef
      .collection('delivery_stop')
      .orderBy('seq_order')
      .snapshots();

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<bool>? _voiceSetting;

  /// The owner's "Photo at every stop" (Settings; business_profile). Only
  /// binding when this build can upload photos at all - a driver must never
  /// be stuck at a door with no way to deliver.
  StreamSubscription<BusinessProfile>? _profileSub;
  bool _requirePhotoSetting = false;

  /// How far around a stop others are marked with it: the driver's own
  /// distance if they chose one, else the owner's.
  StreamSubscription<int?>? _distanceSetting;
  int? _ownDistance;
  int? _businessDistance;
  void _setDistance() =>
      _watcher.nearbyMeters = AutoDeliver.resolve(driver: _ownDistance, business: _businessDistance);

  bool get _requirePhoto => _requirePhotoSetting && DeliveryWriter.photosAvailable;
  Position? _position;
  bool _follow = true;
  bool _mapReady = false;
  String? _locationProblem;
  bool _busy = false;

  /// "Arrived" tapped this session (the stop's `arrived_at` follows).
  final _arrived = <String>{};
  // What has been said, per run, for as long as the app is open - so neither
  // turning the voice off and on nor reopening the run repeats it.
  static final _saidNext = <String, String>{};
  static final _saidApproach = <String, String>{};
  static final _saidArrive = <String, String>{};
  String? get _announcedArrive => _saidArrive[widget.runId];
  set _announcedArrive(String? id) =>
      id == null ? _saidArrive.remove(widget.runId) : _saidArrive[widget.runId] = id;

  /// Notices the stop the van stood at, and those close around it, left
  /// without them being marked.
  final _watcher = StopWatcher();

  /// Those stops, one entry per parking spot, waiting for "Delivered to
  /// ...?" to be answered, first to last; the first is the one on screen. Kept here rather than in the card,
  /// so an unanswered one is still marked when the app is behind another.
  final _unanswered = <_Question>[];
  Timer? _answerTimer;

  final _leg = LegProgress();

  /// The stop the last heartbeat out of turn was sent for.
  String? _beatFor;
  String? get _announcedNext => _saidNext[widget.runId];
  set _announcedNext(String? id) =>
      id == null ? _saidNext.remove(widget.runId) : _saidNext[widget.runId] = id;
  String? get _announcedApproach => _saidApproach[widget.runId];
  set _announcedApproach(String? id) =>
      id == null ? _saidApproach.remove(widget.runId) : _saidApproach[widget.runId] = id;

  // In-app turn-by-turn to the current stop (TurnByTurn, RoutesClient).
  static const _routes = RoutesClient();
  bool _guidance = true;

  /// Navigation mode, on from the start: the map turns to the way the van is
  /// heading and follows it close, and the stop panel shrinks to a bar -
  /// until the stop is near, when the full panel comes back for Arrived. It
  /// carries on to the next stop after a delivery.
  bool _navigating = true;

  /// The bar opened to the full stop panel while navigating.
  bool _panelOpen = false;

  /// The van's last known direction of travel, for the heading-up map.
  double _heading = 0;

  /// The van as drawn: it glides from fix to fix (VanMotion), on the
  /// route's line while it is near it, and the map follows every frame of
  /// that rather than jumping once a second. Only the van, the line ahead
  /// and the camera redraw per frame; the rest of the screen per fix.
  final _pose = ValueNotifier<VanPose?>(null);
  late final AnimationController _glide = AnimationController(vsync: this)..addListener(_onGlide);
  VanPose? _glideFrom, _glideTo;
  DateTime? _lastFixAt;

  /// North up (the default: street names stay readable, as the map pictures
  /// have them drawn in) or heading up. The driver's choice, kept on the phone.
  static const _orientationKey = 'driving_map_orientation';
  MapOrientation _orientation = MapOrientation.northUp;

  /// There is no top bar: the map has the screen. While driving, a tap on the
  /// map floats a back button over it for a few seconds; pressing it asks
  /// before leaving, exactly as the phone's own back does.
  bool _chrome = false;
  Timer? _chromeTimer;

  /// Moving the map by hand stops it following the van; while navigating it
  /// goes back to the van by itself once the map has been left alone this
  /// long, as a navigation app does. Every gesture restarts the wait.
  static const _recentreAfter = Duration(seconds: 8);
  Timer? _recentreTimer;

  void _toggleChrome() {
    _chromeTimer?.cancel();
    setState(() => _chrome = !_chrome);
    if (_chrome) {
      _chromeTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _chrome = false);
      });
    }
  }

  NavRoute? _nav;
  String? _navFor;
  NavProgress? _progress;
  bool _navLoading = false;

  /// Shown in the banner while there is no route: "Getting directions..." or
  /// why it failed. Null once a route is up.
  String? _navStatus;
  bool _navFailed = false;

  /// Where the van was when directions failed: once it is somewhere else,
  /// they are asked for again without the driver tapping Retry.
  LatLng? _navFailedFrom;
  DateTime? _navRequestedAt;
  int _offRouteFixes = 0;
  final _cues = <String>{};

  /// Whether the background service (BackgroundNavigation) has been asked
  /// to show navigation, so it is only stopped when it was started.
  bool _backgroundOn = false;

  // The latest run and stops, for the position callback.
  Map<String, dynamic> _run = const {};
  List<_Stop> _stops = const [];
  Object? _roadSource;
  RoadLegs _road = const RoadLegs();

  bool get _started => _run['driver_started_at'] != null || _run['started_at'] != null;
  bool get _finished => _run['completed_at'] != null || _run['driver_ended_at'] != null;

  /// The run against its schedule - the same words the owner sees - while
  /// under way. This screen is the heartbeat, so it is never "no signal" here.
  RunTiming? get _timing {
    if (!_started || _finished) return null;
    final now = BusinessClock.now();
    return RunTiming.of(
      run: RunListing.fromMap(widget.runId, _run),
      startTime: widget.startTime,
      endTime: widget.endTime,
      lastSeen: now,
      now: now,
    );
  }

  /// The stop being driven to when it isn't simply the first one left: the
  /// driver picked it ("Go here next", or "Deliver here" beside another
  /// stop), or it was worked out after an out-of-order delivery
  /// (DrivingLogic.nextAfterDelivery). Null: the planned order.
  String? _targetId;

  /// Whether the driver chose [_targetId] themselves ("Go here next"), which
  /// a stop marked late, behind them, must not change.
  bool _targetPicked = false;

  /// Whether a run reopened part-way has had its next stop worked out from
  /// what was delivered last (once, when the first position arrives).
  bool _targetResolved = false;

  List<String> get _stopIds => [for (final s in _stops) s.id];
  Set<String> get _deliveredIds => {
    for (final s in _stops)
      if (s.delivered) s.id,
  };

  _Stop? get _current {
    final chosen = _stops.where((s) => s.id == _targetId && !s.delivered).firstOrNull;
    if (chosen != null) return chosen;
    final index = DrivingLogic.currentIndex(_stopIds, _deliveredIds);
    return index == null ? null : _stops[index];
  }

  double? _metersToId(String stopId) {
    final stop = _stops.where((s) => s.id == stopId).firstOrNull;
    return stop == null ? null : _metersTo(stop);
  }

  /// Another stop still to deliver that the van is standing at, while the
  /// one being driven to is somewhere else: offered as "Deliver here".
  _Stop? get _nearbyOther {
    final current = _current, accuracy = _position?.accuracy;
    if (!_started || _finished || current == null || _position == null) return null;
    bool near(_Stop stop) {
      final meters = _metersTo(stop);
      return meters != null && DrivingLogic.isNear(meters, accuracy: accuracy);
    }

    if (near(current)) return null;
    return _stops.where((s) => !s.delivered && s.id != current.id && near(s)).firstOrNull;
  }

  /// Drive to [stop] next, whatever the planned order says. Directions, the
  /// voice and the line ahead all follow from the new target.
  void _goTo(_Stop stop) {
    AppLog.auth('driving: target chosen', {'stopId': stop.id});
    setState(() {
      _targetId = stop.id;
      _targetPicked = true;
      _targetResolved = true;
      _panelOpen = false;
      _follow = true;
      _resetDirections();
    });
    final here = _position;
    if (here != null) {
      _speakIfDue();
      _guide(here);
    }
  }

  /// A new stop to route to: forget the last one's failure or wait.
  void _resetDirections() {
    _navFailed = false;
    _navFailedFrom = null;
    _navStatus = null;
    _navRequestedAt = null;
    _offRouteFixes = 0;
  }

  /// A run opened part-way through: carry on from the stop delivered last
  /// rather than going back to the first one skipped, if that is nearer.
  void _resolveTarget() {
    if (_targetResolved || _position == null || _stops.isEmpty) return;
    _targetResolved = true;
    _Stop? last;
    for (final stop in _stops.where((s) => s.delivered)) {
      final at = stop.data['delivered_at'], lastAt = last?.data['delivered_at'];
      if (at is Timestamp && (lastAt is! Timestamp || at.compareTo(lastAt) > 0)) last = stop;
    }
    if (last == null) return;
    _targetId = DrivingLogic.nextAfterDelivery(_stopIds, _deliveredIds, last.id, metersTo: _metersToId);
  }

  double? _metersTo(_Stop stop) {
    final here = _position;
    if (here == null || !stop.located) return null;
    return DrivingLogic.metersBetween(LatLng(here.latitude, here.longitude), stop.stop.location);
  }

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    if (widget.authState.ownerUid case final ownerUid?) {
      _profileSub = BusinessProfileStore(ownerUid).watch().listen(
        (profile) {
          _businessDistance = profile.autoDeliverMeters;
          _setDistance();
          if (mounted) setState(() => _requirePhotoSetting = profile.requirePhoto);
        },
        onError: (Object error) => AppLog.auth('business profile unavailable', {'error': '$error'}),
      );
    }
    _distanceSetting = SettingsStore(widget.authState).autoDeliverMeters().listen((meters) {
      _ownDistance = meters;
      _setDistance();
    }, onError: (Object error) => AppLog.auth('distance setting unavailable', {'error': '$error'}));
    _voiceSetting = SettingsStore(widget.authState).voicePrompts().listen((on) {
      if (mounted) setState(() => _voice.muted = !on);
    });
    _startLocation();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() => _orientation = MapOrientation.parse(prefs.getString(_orientationKey)));
      _placeCamera();
    });
    _heartbeat.start(
      position: () => _position,
      active: () => _started && !_finished,
      heading: _vanHeading,
    );
  }

  @override
  void dispose() {
    _chromeTimer?.cancel();
    _recentreTimer?.cancel();
    _answerTimer?.cancel();
    _positionSub?.cancel();
    _heartbeat.stop();
    if (_backgroundOn) BackgroundNavigation.stop();
    _voiceSetting?.cancel();
    _profileSub?.cancel();
    _distanceSetting?.cancel();
    _voice.stop();
    WakelockPlus.disable();
    _glide.dispose();
    _pose.dispose();
    _map.dispose();
    super.dispose();
  }

  Future<void> _startLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        setState(
          () => _locationProblem = 'Location is off on this phone - "Arrived" won\'t appear by itself.',
        );
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        setState(() => _locationProblem = 'The app can\'t see where you are - tap "Arrived" yourself.');
        return;
      }
      _positionSub =
          Geolocator.getPositionStream(
            // A fix every second, for a van that moves smoothly (VanMotion glides between them).
            locationSettings: defaultTargetPlatform == TargetPlatform.android
                ? AndroidSettings(
                    accuracy: LocationAccuracy.high,
                    distanceFilter: 2,
                    intervalDuration: const Duration(seconds: 1),
                  )
                : const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 2),
          ).listen(
            _onPosition,
            onError: (Object error) => AppLog.auth.error('position stream failed', error, null),
          );
      // The stream can take a while to give a first fix to a phone standing
      // still: start from where it last was, so directions come up at once.
      final last = await Geolocator.getLastKnownPosition();
      // Only a recent one: an old fix may be from another place entirely.
      final fresh =
          last != null && BusinessClock.now().difference(last.timestamp).abs() < const Duration(minutes: 2);
      if (fresh && mounted && _position == null) _onPosition(last);
    } catch (error, stack) {
      AppLog.auth.error('location setup failed', error, stack);
    }
  }

  void _onPosition(Position position) {
    if (!mounted) return;
    setState(() {
      _position = position;
      _locationProblem = null;
    });
    // The path driven, for the run's summary - only while it is under way.
    if (_started && !_finished) _heartbeat.record(position);
    _resolveTarget();
    _speakIfDue();
    _guide(position); // first: it updates the progress the van is drawn on
    _moveVan(position);
    _checkLeftStops(position);
    _syncBackground();
    _beatIfNewStop();
  }

  /// The navigation notification, kept to the moment: the next turn while
  /// there is a route, else the stop and how far, else "At …". It is what
  /// keeps navigation running when the driver goes to the home screen or
  /// another app (BackgroundNavigation), so it is on for the whole of a run
  /// under way and off before and after.
  void _syncBackground() {
    final stop = _current;
    if (!_started || _finished || stop == null) {
      if (_backgroundOn) {
        _backgroundOn = false;
        BackgroundNavigation.stop();
      }
      return;
    }
    final name = stop.stop.customerName.trim().isEmpty ? stop.stop.address : stop.stop.customerName;
    final here = _position;
    final nav = _guidance && _navFor == stop.id ? _nav : null;
    final progress = nav == null ? null : _progress;
    final meters = _metersTo(stop);
    final atStop =
        _arrived.contains(stop.id) ||
        stop.data['arrived_at'] != null ||
        (meters != null && DrivingLogic.isNear(meters, accuracy: here?.accuracy));
    final turn = nav == null || progress == null ? null : TurnByTurn.ahead(nav, progress, name);
    final notice = NavNotice.of(
      stopName: name,
      number: _stops.indexOf(stop) + 1,
      total: _stops.length,
      now: BusinessClock.now(),
      atStop: atStop,
      items: stop.stop.itemsSummary,
      metersToTurn: progress?.metersToTurn,
      instruction: turn?.instruction,
      roadMeters: nav == null || progress == null ? null : TurnByTurn.remainingMeters(nav, progress),
      roadTime: nav == null || progress == null ? null : TurnByTurn.remainingTime(nav, progress),
      straightMeters: meters,
      direction: here == null || !stop.located
          ? null
          : DrivingLogic.direction(LatLng(here.latitude, here.longitude), stop.stop.location),
    );
    _backgroundOn = true;
    BackgroundNavigation.show(notice);
  }

  /// The stop the van is heading to and how far along the way it is, for the
  /// owner's notification: by road while there is a route, else the straight
  /// line with the usual allowance for streets.
  VanHeading? _vanHeading() {
    final stop = _current;
    if (stop == null) return null;
    final name = stop.name;
    final nav = _guidance && _navFor == stop.id ? _nav : null, progress = _progress;
    final straight = _metersTo(stop);
    // At the door the route has nothing more to say; the pin does.
    final near = straight != null && DrivingLogic.isNear(straight, accuracy: _position?.accuracy);
    final meters = nav != null && progress != null && !near
        ? TurnByTurn.remainingMeters(nav, progress)
        : (straight == null ? null : straight * (near ? 1 : DeliveryEstimate.roadFactor));
    return (name: name, meters: meters, progress: meters == null ? 0 : _leg.update(stop.id, meters));
  }

  /// Tells the owner's notification at once when the van sets off for a
  /// different stop, rather than at the next heartbeat.
  void _beatIfNewStop() {
    final id = _current?.id;
    if (!_started || _finished || id == null || id == _beatFor) return;
    _beatFor = id;
    _heartbeat.now();
  }

  /// The stop the van stood at, and those within a short walk of it, once
  /// it has left without them being marked: asked about in one go, and marked
  /// delivered if nobody answers. A driver walks a street with the phone left
  /// in the van; it shouldn't have to be picked up at every door.
  void _checkLeftStops(Position position) {
    if (!_started || _finished) return;
    final asking = _asking;
    final left = _watcher.onPosition(
      position,
      stops: {
        for (final stop in _stops)
          if (stop.located && !stop.delivered && !asking.contains(stop.id)) stop.id: stop.stop.location,
      },
      currentId: _current?.id,
    );
    for (final group in left) {
      final ids = {for (final stop in group) stop.id};
      AppLog.auth('driving: left stops unmarked', {'stopIds': ids.join(',')});
      final current = _current?.id, first = _unanswered.isEmpty;
      // Where each photo is required, each needs its own question.
      _unanswered.addAll(_requirePhoto ? [for (final stop in group) _Question([stop])] : [_Question(group)]);
      // On to the next stop straight away, whatever the answer: directions
      // back to the one just left would be a U-turn the driver doesn't want.
      if (ids.contains(current)) {
        _moveOnFrom(current!);
      } else if (!_targetPicked) {
        _moveOnFrom(group.first.id);
      }
      if (first) _ask();
    }
  }

  Set<String> get _asking => {
    for (final question in _unanswered)
      for (final stop in question.stops) stop.id,
  };

  /// Where next after [stopId]: the planned order, unless stops are being
  /// done out of it - then the nearer of the earliest one skipped and the one
  /// after this. Decided once, so it doesn't swap as the van moves.
  void _moveOnFrom(String stopId) {
    if (!mounted) return;
    final dealtWith = {..._deliveredIds, ..._asking};
    setState(() {
      _targetId = DrivingLogic.nextAfterDelivery(_stopIds, dealtWith, stopId, metersTo: _metersToId);
      _targetPicked = false;
      _targetResolved = true;
      _resetDirections();
    });
    _speakIfDue();
    _ensureRoute();
  }

  _Stop? _stopById(String id) => _stops.where((s) => s.id == id).firstOrNull;

  /// The stops of [question] still to be settled, in route order.
  List<_Stop> _openIn(_Question question) => [
    for (final left in question.stops)
      if (_stopById(left.id) case final stop? when !stop.delivered) stop,
  ];

  /// Asks about the first parking spot unanswered, by voice and on the card.
  /// The voice waits its turn: a question never cuts off "Turn left".
  void _ask() {
    _answerTimer?.cancel();
    if (!_started || _finished) _unanswered.clear();
    _unanswered.removeWhere((question) => _openIn(question).isEmpty);
    if (mounted) setState(() {});
    if (_unanswered.isEmpty) return;
    final stops = [for (final stop in _openIn(_unanswered.first)) stop.stop];
    _voice.say(DrivingLogic.leftLine(stops, needsPhoto: _requirePhoto), keep: true);
    _answerItselfAfter(DrivingLogic.autoConfirmAfter);
  }

  void _answerItselfAfter(Duration wait) {
    _answerTimer?.cancel();
    if (!_requirePhoto) _answerTimer = Timer(wait, () => _answer(_LeftAnswer.timedOut));
  }

  /// "Not all", and each tick on the list it opens: the wait starts again.
  void _choose({String? toggle}) {
    if (_unanswered.isEmpty) return;
    final question = _unanswered.first;
    setState(() {
      question.choosing = true;
      question.touches++;
      if (toggle != null && !question.notDelivered.remove(toggle)) question.notDelivered.add(toggle);
    });
    _answerItselfAfter(DrivingLogic.autoConfirmChoosing);
  }

  Future<void> _answer(_LeftAnswer answer) async {
    if (_unanswered.isEmpty) return;
    _answerTimer?.cancel();
    final question = _unanswered.first;
    switch (answer) {
      case _LeftAnswer.delivered || _LeftAnswer.timedOut:
        _markLeft(question, auto: answer == _LeftAnswer.timedOut);
      case _LeftAnswer.photo:
        final stop = _openIn(question).firstOrNull;
        // Backed out of the camera, or it didn't save: ask again.
        if (stop != null &&
            !await _deliver(stop, withPhoto: true, at: question.stops.first.stood, late: true)) {
          return _ask();
        }
      case _LeftAnswer.notDelivered:
        // Left on purpose: it stays on the run and comes round again.
        AppLog.auth('driving: not delivered', {'stopId': question.stops.first.id});
    }
    if (!mounted) return;
    _unanswered.remove(question);
    _ask();
  }

  /// Marks the stops of a parking spot the van has left as delivered, but for
  /// the unticked ones, from where it stood - not where it is now, since a
  /// delivery's position teaches the backend the drop point. Not waited for:
  /// with no signal the write goes when there is some, and nothing on the
  /// screen should hang on it meanwhile. Returns their ids.
  Set<String> _markLeft(_Question question, {required bool auto}) {
    final stops = [
      for (final stop in _openIn(question))
        if (!question.notDelivered.contains(stop.id)) stop,
    ];
    if (stops.isEmpty) return const {};
    final ids = {for (final stop in stops) stop.id};
    _writer
        .deliveredTogether([
          for (final left in question.stops)
            if (ids.contains(left.id)) left,
        ], note: auto ? DrivingLogic.autoConfirmNote : null)
        .catchError((Object error, StackTrace stack) {
          AppLog.auth.error('driving: marking left stops failed', error, stack);
          if (!mounted) return;
          final what = LeftStopCard.title([for (final stop in stops) stop.name]);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text("Couldn't mark $what delivered. Mark it yourself.")));
        });
    if (_stops.every((s) => s.delivered || ids.contains(s.id))) {
      _voice.say(DrivingLogic.doneLine(_stops.length));
    } else if (auto) {
      _voice.say(DrivingLogic.autoConfirmedLine([for (final stop in stops) stop.stop]));
    }
    return ids;
  }

  /// The run is ending or being left with questions open: unanswered means
  /// delivered, as it would have a few seconds later. Returns those stops.
  Set<String> _settleUnanswered() {
    _answerTimer?.cancel();
    if (_requirePhoto) return const {};
    final settled = {for (final question in _unanswered) ..._markLeft(question, auto: true)};
    if (mounted) setState(_unanswered.clear);
    return settled;
  }

  /// A new fix: glide the van from where it is drawn to where it now is
  /// (on the route while near it, pointing along the road), over about the
  /// time since the last fix, so it is always moving and never jumps.
  void _moveVan(Position position) {
    final fix = LatLng(position.latitude, position.longitude);
    final nav = _guidance && _navFor == _current?.id ? _nav : null;
    // From this fix (guidance skips some, at the stop): a stale one would
    // hold the van where it was. _onPosition's setState redraws with it.
    final progress = nav == null ? null : TurnByTurn.progress(nav, fix);
    if (progress != null) _progress = progress;
    final target = VanMotion.target(
      fix: fix,
      phoneHeading: position.heading,
      speed: position.speed,
      previousHeading: _heading,
      progress: progress,
    );
    _heading = target.heading;
    final now = BusinessClock.now(), last = _lastFixAt;
    _lastFixAt = now;
    final from = _pose.value;
    if (from == null || last == null) {
      _glide.stop();
      _glideFrom = _glideTo = target;
      _pose.value = target;
      _placeCamera();
      return;
    }
    _glideFrom = from;
    _glideTo = target;
    _glide
      ..duration = VanMotion.glide(now.difference(last))
      ..forward(from: 0);
  }

  void _onGlide() {
    final from = _glideFrom, to = _glideTo;
    if (from == null || to == null) return;
    _pose.value = VanMotion.lerp(from, to, _glide.value);
    _placeCamera();
  }

  /// Keeps the van in view, every frame while it glides. Navigating: close
  /// in, and the van low on the screen when the map is heading up, so the
  /// road ahead shows. Otherwise north up at a street zoom.
  void _placeCamera() {
    final pose = _pose.value;
    if (!_follow || !_mapReady || pose == null || !mounted) return;
    if (_navigatingNow) {
      final headingUp = _orientation == MapOrientation.headingUp;
      final rotation = headingUp ? -pose.heading : 0.0;
      if (_map.camera.rotation != rotation) _map.rotate(rotation);
      _map.move(
        pose.point,
        _map.camera.zoom < 16.5 ? 17.5 : _map.camera.zoom,
        offset: headingUp ? Offset(0, MediaQuery.sizeOf(context).height * 0.18) : Offset.zero,
      );
    } else {
      if (_map.camera.rotation != 0) _map.rotate(0);
      _map.move(pose.point, _map.camera.zoom < 15.5 ? 16.5 : _map.camera.zoom);
    }
  }

  Future<void> _toggleOrientation() async {
    final next = _orientation == MapOrientation.northUp ? MapOrientation.headingUp : MapOrientation.northUp;
    setState(() => _orientation = next);
    _recentre();
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(next == MapOrientation.northUp ? 'North up' : 'Map turns with the road'),
            duration: const Duration(seconds: 2),
          ),
        );
    }
    await (await SharedPreferences.getInstance()).setString(_orientationKey, next.name);
  }

  /// Navigating, with a route up and the stop not yet reached.
  bool get _navigatingNow {
    final stop = _current;
    if (!_navigating || stop == null || _nav == null || _navFor != stop.id) return false;
    if (_arrived.contains(stop.id) || stop.data['arrived_at'] != null) return false;
    final meters = _metersTo(stop);
    return meters == null || !DrivingLogic.isNear(meters, accuracy: _position?.accuracy);
  }

  /// Turn-by-turn to the current stop: fetch its route once, follow the van
  /// along it, re-route after two fixes off it, and say each turn.
  void _guide(Position position) {
    final stop = _current;
    final here = LatLng(position.latitude, position.longitude);
    // A failure from somewhere else (a stale first fix, a spot with no road)
    // says nothing about here.
    final failedFrom = _navFailedFrom;
    if (_navFailed && failedFrom != null && DrivingLogic.metersBetween(failedFrom, here) > 150) {
      _resetDirections();
    }
    final ready = _guidance && _started && !_finished && RoutesClient.available && !_navFailed;
    if (!ready || stop == null) return;
    if (_arrived.contains(stop.id) || stop.data['arrived_at'] != null) return; // there: no more directions
    final nav = _nav;
    if (_navFor != stop.id || nav == null) {
      _fetchRoute(stop, here, position.heading);
      return;
    }
    final progress = TurnByTurn.progress(nav, here);
    setState(() => _progress = progress);
    if (TurnByTurn.isOffRoute(progress, accuracy: position.accuracy)) {
      if (++_offRouteFixes >= 2) _fetchRoute(stop, here, position.heading, reroute: true);
      return;
    }
    _offRouteFixes = 0;
    final cue = TurnByTurn.cue(nav, progress, stop.stop.customerName, _cues);
    if (cue != null) _voice.say(cue, urgent: progress.metersToTurn <= TurnByTurn.nowMeters);
  }

  /// Directions to the current stop without waiting for the van to move. A
  /// phone standing still reports no new fix, so a route asked for only on a
  /// fix never came when the fix arrived before the run's stops did, or
  /// before Start was pressed. Called whenever the run or its stops change.
  void _ensureRoute() {
    final stop = _current, here = _position;
    if (here == null || stop == null) return;
    if (_nav != null && _navFor == stop.id) return;
    _guide(here);
  }

  /// Directions from [here] to [stop]. A re-route ([reroute]) swaps the line
  /// in place, without a word: the old line stays drawn until the new one
  /// arrives, and the next instruction on the new route is what the driver
  /// hears - as a navigation app does, rather than announcing the fact.
  Future<void> _fetchRoute(_Stop stop, LatLng here, double heading, {bool reroute = false}) async {
    final last = _navRequestedAt;
    final gap = reroute ? TurnByTurn.rerouteGap : const Duration(seconds: 10);
    final tooSoon = last != null && BusinessClock.now().difference(last) < gap;
    if (_navLoading || tooSoon) return;
    _navLoading = true;
    _navRequestedAt = BusinessClock.now();
    AppLog.auth('directions: requesting', {'stopId': stop.id, 'reroute': reroute, 'located': stop.located});
    if (mounted && _nav == null) setState(() => _navStatus = 'Getting directions...');
    try {
      final nav = await _routes.route(
        here,
        to: stop.located ? stop.stop.location : null,
        address: stop.stop.address,
        heading: heading,
      );
      AppLog.auth('directions: route', {'steps': nav.steps.length, 'meters': nav.distanceMeters});
      if (!mounted) return;
      setState(() {
        _nav = nav;
        _navFor = stop.id;
        _navStatus = null;
        _navFailed = false;
        _offRouteFixes = 0;
        _progress = TurnByTurn.progress(nav, here);
        // Fresh either way: what was said belongs to the old route's steps,
        // and a new route numbers its steps from 0 again.
        _cues.clear();
      });
      // Say the new route's next turn at once rather than on the next fix.
      if (reroute) {
        final progress = _progress!;
        final cue = TurnByTurn.cue(nav, progress, stop.stop.customerName, _cues);
        if (cue != null) _voice.say(cue, urgent: progress.metersToTurn <= TurnByTurn.nowMeters);
      }
    } catch (error, stack) {
      AppLog.auth.error('directions failed', error, stack);
      if (mounted) {
        setState(() {
          _navStatus = error is RoutesException
              ? error.message
              : "Couldn't get directions. Check your connection.";
          // Stop asking on every fix; "Retry", or moving on, asks again.
          _navFailed = true;
          _navFailedFrom = here;
        });
      }
    } finally {
      _navLoading = false;
    }
  }

  /// "Next: ..." once per stop, then "Approaching ..." once, close to it.
  void _speakIfDue() {
    final stop = _current;
    if (!_started || _finished || stop == null) return;
    final meters = _metersTo(stop);
    if (_announcedNext != stop.id) {
      _announcedNext = stop.id;
      final here = _position;
      _voice.say(
        DrivingLogic.nextLine(
          stop.stop,
          meters: meters,
          direction: here == null || !stop.located
              ? null
              : DrivingLogic.direction(LatLng(here.latitude, here.longitude), stop.stop.location),
        ),
      );
      return;
    }
    // At the stop: what to deliver, and the owner's note. Said over anything
    // else, since this is the moment it is needed.
    if (meters != null &&
        DrivingLogic.isNear(meters, accuracy: _position?.accuracy) &&
        _announcedArrive != stop.id) {
      _announcedArrive = stop.id;
      _announcedApproach = stop.id; // too late for "Approaching"
      _voice.say(DrivingLogic.arriveLine(stop.stop), urgent: true);
      return;
    }
    if (meters != null && meters <= DrivingLogic.approachMeters && _announcedApproach != stop.id) {
      _announcedApproach = stop.id;
      _voice.say(DrivingLogic.approachLine(stop.stop));
    }
  }

  // --- Actions ---------------------------------------------------------------

  /// Whether it worked.
  Future<bool> _attempt(String what, Future<void> Function() action) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      return true;
    } catch (error, stack) {
      AppLog.auth.error('driving: $what failed', error, stack);
      messenger.showSnackBar(SnackBar(content: Text("Couldn't $what. Check your connection and try again.")));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() => _attempt('start the run', () async {
    await _writer.start();
    _voice.say(DrivingLogic.startLine(widget.routeName, _stops.length, _current?.stop));
    _announcedNext = _current?.id; // the start line already named it
  });

  Future<void> _arrive(_Stop stop) async {
    await _attempt('mark it arrived', () async {
      _watcher.arrived(stop.id, stop.located ? stop.stop.location : null, _position);
      await _writer.arrived(stop.id);
      setState(() => _arrived.add(stop.id));
    });
  }

  /// [late] is a delivery confirmed after driving away: it is saved from
  /// where the van stood ([at], possibly unknown), never from where it is now,
  /// and leaves the stop being driven to alone. Whether it was saved.
  Future<bool> _deliver(
    _Stop stop, {
    required bool withPhoto,
    Position? at,
    bool late = false,
    String? note,
  }) async {
    Uint8List? photo;
    if (withPhoto) {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null || !mounted) return false; // cancelled: still at the stop
      setState(() => _busy = true);
      try {
        // Stamped with the moment it was taken, then shrunk (PhotoStamp).
        photo = await PhotoStamp.stamp(
          await picked.readAsBytes(),
          PhotoStamp.linesFor(
            takenAt: BusinessClock.now(),
            routeName: widget.routeName,
            stopNumber: _stops.indexOf(stop) + 1,
            stopCount: _stops.length,
            customerName: stop.stop.customerName,
            address: stop.stop.address,
          ),
        );
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    return _attempt('save the delivery', () async {
      await _writer.delivered(stop.id, position: late ? at : _position, photo: photo, note: note);
      if (!late) {
        _watcher.marked(stop.id, stop.located ? stop.stop.location : null);
        _moveOnFrom(stop.id);
        _panelOpen = false;
      }
      // The stream brings the next stop, a different id: it is said when it
      // arrives. (Clearing what was said would repeat this one meanwhile.)
      final remaining = _stops.where((s) => !s.delivered && s.id != stop.id).length;
      if (remaining == 0) _voice.say(DrivingLogic.doneLine(_stops.length));
    });
  }

  Future<void> _end() async {
    final settled = _settleUnanswered();
    final left = _stops.where((s) => !s.delivered && !settled.contains(s.id)).length;
    if (left > 0) {
      final go = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Complete the run?'),
          content: Text(
            '$left ${left == 1 ? 'stop is' : 'stops are'} not delivered. Your owner will see that '
            'in the run summary.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep going')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Complete run')),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    // The last stretch of the path, before the run stops recording it.
    _heartbeat.flushTrack();
    await _attempt('complete the run', () async {
      await _writer.end(hasStart: _run['driver_started_at'] != null);
      _openSummary();
    });
  }

  /// The run's summary - time, deliveries, the path driven on the map - in
  /// place of the driving screen. The owner is told by notify-run.
  void _openSummary() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => DriverRunScreen(
          authState: widget.authState,
          runId: widget.runId,
          routeName: widget.routeName,
          startTime: widget.startTime,
          endTime: widget.endTime,
          vehicle: widget.vehicle,
        ),
      ),
    );
  }

  /// "Directions": turn-by-turn in the app, from where the van is now.
  /// "Directions": turn-by-turn in the app, from where the van is now. Asks
  /// the phone for a fix if none has come in yet - a phone standing still
  /// indoors may not report one by itself for a long while.
  Future<void> _directions(_Stop stop) async {
    AppLog.auth('directions: tapped', {'stopId': stop.id, 'hasFix': _position != null});
    setState(() {
      _guidance = true;
      _follow = true;
      _navFailed = false;
      _navRequestedAt = null; // ask now, even if a route was just fetched
      _navStatus = 'Getting directions...';
    });
    var here = _position;
    if (here == null) {
      try {
        here =
            await Geolocator.getLastKnownPosition() ??
            await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.high,
                timeLimit: Duration(seconds: 15),
              ),
            );
        if (mounted) setState(() => _position = here);
      } catch (error, stack) {
        AppLog.auth.error('directions: no location', error, stack);
      }
    }
    if (!mounted) return;
    if (here == null) {
      setState(() {
        _navStatus = "Can't find your location - check location is on for this app.";
        _navFailed = true;
      });
      return;
    }
    await _fetchRoute(stop, LatLng(here.latitude, here.longitude), here.heading);
    if (!mounted) return;
    if (_nav != null && _navFor == stop.id) {
      setState(() {
        _navigating = true;
        _panelOpen = false;
      });
      if (here.heading >= 0 && here.speed > 1.5) _heading = here.heading;
    }
    _recentre();
  }

  /// "Exit" on the bottom bar: no turn-by-turn, no line to follow, the map
  /// north-up again - for a driver who knows the way. The stop, its items and
  /// Arrived all stay; "Navigate" brings the directions back.
  void _exitNavigation() {
    AppLog.auth('directions: exited');
    _voice.stop();
    setState(() {
      _guidance = false;
      _nav = null;
      _navFor = null;
      _progress = null;
      _resetDirections();
    });
    if (_mapReady && _map.camera.rotation != 0) _map.rotate(0);
    _recentre();
  }

  /// The voice on or off - the button on the map, and the icon in the bar.
  /// Saved as the driver's setting (Settings -> Voice prompts), so it stays
  /// as they left it next time. Turning it back on doesn't repeat anything.
  Future<void> _toggleMute() async {
    final on = _voice.muted; // muted now -> turning voice on
    setState(() => _voice.muted = !on);
    // Back on: carries on from here - nothing already said is said again.
    if (!on) await _voice.stop();
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(on ? 'Voice on' : 'Voice off - tap the speaker to turn it back on'),
            duration: const Duration(seconds: 2),
          ),
        );
    }
    await SettingsStore(widget.authState).setVoicePrompts(on);
  }

  void _recentre() {
    _recentreTimer?.cancel();
    setState(() => _follow = true);
    _placeCamera();
  }

  void _showStop(int number, _Stop stop) {
    showStopDetails(
      context,
      number: number,
      customerName: stop.stop.customerName,
      address: stop.stop.address,
      items: stop.stop.items,
      instructions: stop.stop.instructions,
      placePhotoUrl: stop.stop.placePhotoUrl,
      phone: stop.data['phone'] as String?,
      deliveredAt: (stop.data['delivered_at'] as Timestamp?)?.toDate().onBusinessClock,
      photoUrl: stop.data['pod_photo_url'] as String?,
      // Any stop still to do can be the next one, whatever the order says.
      actionLabel: _started && !_finished && !stop.delivered && stop.id != _current?.id
          ? 'Go here next'
          : null,
      onAction: () => _goTo(stop),
    );
  }

  /// Search the whole run, pinned or not, then open the stop: what to deliver,
  /// and "Go here next". The run, the voice and the heartbeat carry on behind.
  Future<void> _findStop() async {
    final id = await _pickStop();
    if (id == null || !mounted) return;
    // By id: a delivery may have landed while searching.
    final index = _stops.indexWhere((stop) => stop.id == id);
    if (index >= 0) _showStop(index + 1, _stops[index]);
  }

  Future<String?> _pickStop() async {
    final stops = _stops;
    final index = await searchForStop(context, [
      for (final stop in stops) RunStop.searchable(stop.id, stop.data),
    ]);
    return index == null || index >= stops.length ? null : stops[index].id;
  }

  // --- Build -------------------------------------------------------------------

  static _Stop _toStop(QueryDocumentSnapshot<Map<String, dynamic>> doc, int index) {
    final data = doc.data();
    final placed = RunStop.fromDoc(doc);
    return _Stop(
      id: doc.id,
      data: data,
      located: placed != null,
      stop:
          placed ??
          RunStop(
            id: doc.id,
            seqOrder: index,
            customerName: data['customer_name'] as String? ?? '',
            address: data['address'] as String? ?? '',
            location: _dunedin,
            items: [
              for (final raw in (data['items'] as List?) ?? const [])
                if (raw is Map) StopItem.fromMap(Map<String, dynamic>.from(raw)),
            ],
            instructions: data['instructions'] as String?,
            placePhotoUrl: data['place_photo_url'] as String?,
          ),
    );
  }

  /// Set once "Leave" is confirmed, so a second back press doesn't ask again.
  bool _leaving = false;
  bool _resumeChecked = false;

  /// Back (the floating arrow or the phone's back gesture) on a run under
  /// way asks first, and the owner hears that the driver left. A run not
  /// started, or finished, just closes.
  Future<void> _confirmLeave() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Leave the run?'),
        content: Text(
          '${widget.routeName} is still under way. Your owner will be told you left. '
          'Open it again to carry on from where you are.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, 'end'), child: const Text('Complete run')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, 'leave'), child: const Text('Leave')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Stay')),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'end':
        await _end();
      case 'leave':
        _settleUnanswered();
        // Not awaited: offline, the write waits in Firestore's queue and
        // goes when there is signal; the driver shouldn't wait for it.
        _writer.left().catchError((Object error, StackTrace stack) {
          AppLog.auth.error('leave run failed', error, stack);
        });
        _leaving = true;
        Navigator.of(context).pop();
    }
  }

  /// Reopened after "Leave": tell the owner the driver is back. Once per
  /// screen, on the first look at the run.
  void _resumeIfLeft() {
    if (_resumeChecked) return;
    _resumeChecked = true;
    if (_started && !_finished && RunListing.fromMap(widget.runId, _run).hasLeft) {
      _writer.resumed().catchError((Object error, StackTrace stack) {
        AppLog.auth.error('resume run failed', error, stack);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Decided at the moment of the back press, from the latest run: the run
    // stream rebuilds only its own subtree, so a canPop worked out here
    // could be a snapshot behind.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_leaving || !_started || _finished) {
          Navigator.of(context).pop();
        } else {
          _confirmLeave();
        }
      },
      child: _scaffold(context),
    );
  }

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      // No app bar: keep the map (and its credits) below the status bar.
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _runStream,
          builder: (context, runSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _stopsStream,
            builder: (context, stopsSnap) {
              if (runSnap.hasError || stopsSnap.hasError) {
                return const Center(child: Text("This run isn't yours to drive."));
              }
              if (!runSnap.hasData || !stopsSnap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              _run = runSnap.data!.data() ?? const {};
              _resumeIfLeft();
              _stops = [
                for (final (index, doc) in stopsSnap.data!.docs.indexed)
                  if (doc.data()['excluded'] != true) _toStop(doc, index),
              ];
              if (!identical(_run['road_legs'], _roadSource)) {
                _roadSource = _run['road_legs'];
                _road = RoadLegs.fromRun(_roadSource);
              }
              // A newly arrived stop list (a delivery landing) may need saying.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                _speakIfDue();
                _ensureRoute();
                _syncBackground();
                _beatIfNewStop();
              });
              return Stack(
                children: [
                  Positioned.fill(child: _buildMap()),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Column(
                      children: [
                        const MapStyleButton(),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'search',
                          tooltip: 'Find a stop',
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.brand,
                          onPressed: _findStop,
                          child: const Icon(Icons.search_rounded),
                        ),
                        const SizedBox(height: 8),
                        // The voice, on the map where a driver's thumb is.
                        FloatingActionButton.small(
                          heroTag: 'voice',
                          tooltip: _voice.muted ? 'Voice off - tap to turn on' : 'Voice on - tap to turn off',
                          backgroundColor: _voice.muted ? Colors.white : AppColors.brand,
                          foregroundColor: _voice.muted ? AppColors.inkMuted : Colors.white,
                          onPressed: _toggleMute,
                          child: Icon(
                            _voice.muted ? Icons.volume_off_rounded : Icons.record_voice_over_rounded,
                          ),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'recentre',
                          tooltip: 'Follow me',
                          backgroundColor: _follow ? AppColors.brand : Colors.white,
                          foregroundColor: _follow ? Colors.white : AppColors.brand,
                          onPressed: _recentre,
                          child: const Icon(Icons.my_location_rounded),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'orientation',
                          tooltip: _orientation == MapOrientation.northUp
                              ? 'North up - tap to turn the map with the road'
                              : 'Turning with the road - tap for north up',
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.brand,
                          onPressed: _toggleOrientation,
                          child: Icon(
                            _orientation == MapOrientation.northUp
                                ? Icons.explore_rounded
                                : Icons.navigation_rounded,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 72,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Always there before the run starts and after it
                        // ends; mid-run only for a moment after a map tap.
                        if (_chrome || !_started || _finished || _current == null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FloatingActionButton.small(
                              heroTag: 'back',
                              tooltip: 'Back',
                              backgroundColor: Colors.white,
                              foregroundColor: AppColors.ink,
                              onPressed: () => Navigator.of(context).maybePop(),
                              child: const Icon(Icons.arrow_back_rounded),
                            ),
                          ),
                        ?_turnBanner(),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [?_leftStopCard(), _buildPanel()]),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildMap() {
    final current = _current;
    final here = _position == null ? null : LatLng(_position!.latitude, _position!.longitude);
    final depotLat = (_run['depot_lat'] as num?)?.toDouble(),
        depotLng = (_run['depot_lng'] as num?)?.toDouble();
    final depot = depotLat == null || depotLng == null ? null : LatLng(depotLat, depotLng);

    // The road ahead. First to the stop being driven to: the directions'
    // line, else the run's own road shape from the stop before it (when that
    // is where the van has come from), else straight from the van. Then
    // through every stop left - that one first, the rest in the planned
    // order - along the run's road shapes where it has them.
    final nav = _guidance && _navFor == current?.id ? _nav : null;
    final progress = _progress;
    // Only the road still to drive: from the van's place on it onwards.
    final onLine = nav != null && progress != null && progress.offRouteMeters <= VanMotion.snapMeters;
    final navLine = nav == null ? null : (onLine ? TurnByTurn.lineAhead(nav, progress) : nav.points);
    final byId = {for (final stop in _stops) stop.id: stop};
    List<LatLng>? lead = navLine;
    if (lead == null && current != null && current.located) {
      final index = _stops.indexOf(current);
      final before = index > 0 ? _stops[index - 1] : null;
      final fromKey = index == 0
          ? DeliveryEstimate.depotKey
          : (before!.delivered ? before.stop.addressKey : null);
      final toKey = current.stop.addressKey;
      lead = fromKey == null || toKey == null ? null : _road.shapes[DeliveryEstimate.legKey(fromKey, toKey)];
      lead ??= here == null ? null : [here, current.stop.location];
    }
    final legs = <List<LatLng>>[];
    _Stop? previous;
    for (final id in DrivingLogic.remainingOrder(_stopIds, _deliveredIds, current?.id)) {
      final stop = byId[id]!;
      if (!stop.located) continue;
      if (previous != null) {
        final fromKey = previous.stop.addressKey, toKey = stop.stop.addressKey;
        final shape = fromKey == null || toKey == null
            ? null
            : _road.shapes[DeliveryEstimate.legKey(fromKey, toKey)];
        legs.add(shape ?? [previous.stop.location, stop.stop.location]);
      }
      previous = stop;
    }

    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: here ?? (current?.located == true ? current!.stop.location : (depot ?? _dunedin)),
        initialZoom: 15.5,
        minZoom: 5,
        maxZoom: 19,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onMapReady: () {
          _mapReady = true;
          _placeCamera();
        },
        // A tap on the map shows the top bar (back, End run); another hides it.
        onTap: (_, _) => _toggleChrome(),
        // Dragging the map stops it following the van until "Follow me" -
        // or, while navigating, until it has been left alone a few seconds.
        onPositionChanged: (camera, hasGesture) {
          if (!hasGesture) return;
          if (_follow) setState(() => _follow = false);
          _recentreTimer?.cancel();
          _recentreTimer = Timer(_recentreAfter, () {
            if (mounted && !_follow && _navigating && _started && !_finished) _recentre();
          });
        },
      ),
      children: [
        const BasemapLayer(),
        PolylineLayer(
          polylines: [
            // The rest of the run, faint; the way to the next stop leads.
            for (final points in legs)
              Polyline(points: points, strokeWidth: 4, color: AppColors.brand.withValues(alpha: 0.35)),
          ],
        ),
        // The line ahead and the van, redrawn every frame of the van's glide,
        // so the line always starts right at the van.
        ValueListenableBuilder<VanPose?>(
          valueListenable: _pose,
          builder: (context, pose, _) => PolylineLayer(
            polylines: [
              if (lead != null)
                Polyline(
                  points: onLine && pose != null ? [pose.point, ...lead.skip(1)] : lead,
                  strokeWidth: navLine == null ? 6 : 7,
                  color: AppColors.brand,
                  borderStrokeWidth: navLine == null ? 0 : 2,
                  borderColor: Colors.white,
                ),
            ],
          ),
        ),
        MarkerLayer(
          markers: [
            for (final (index, stop) in _stops.indexed)
              if (stop.located)
                Marker(
                  rotate: true,
                  point: stop.stop.location,
                  width: stop.id == current?.id ? 44 : 28,
                  height: stop.id == current?.id ? 52 : 28,
                  alignment: stop.id == current?.id ? Alignment.topCenter : Alignment.center,
                  child: GestureDetector(
                    onTap: () => _showStop(index + 1, stop),
                    child: StopPin(
                      number: index + 1,
                      compact: stop.id != current?.id,
                      selected: stop.id == current?.id,
                      delivered: stop.delivered,
                    ),
                  ),
                ),
          ],
        ),
        ValueListenableBuilder<VanPose?>(
          valueListenable: _pose,
          builder: (context, pose, _) => MarkerLayer(
            markers: [
              if (pose != null)
                Marker(
                  rotate: true,
                  point: pose.point,
                  width: 46,
                  height: 46,
                  // The arrow points the way the van is going, on either map.
                  child: Transform.rotate(
                    angle: (pose.heading + MapCamera.of(context).rotation) * math.pi / 180,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.brand,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6)],
                      ),
                      child: const Icon(Icons.navigation_rounded, color: Colors.white, size: 24),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const BasemapAttribution(atTop: true),
      ],
    );
  }

  /// The next turn, over the map: its arrow, how far, and what it is. Tap the
  /// cross to hide directions (the run carries on; "Directions" brings them
  /// back).
  Widget? _turnBanner() {
    final stop = _current, nav = _nav, progress = _progress;
    if (!_guidance || stop == null) return null;
    final status = _navStatus;
    if (status != null && (nav == null || _navFor != stop.id || _navFailed)) {
      return Material(
        color: _navFailed ? AppColors.warning : AppColors.brand,
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(
            children: [
              if (_navFailed)
                const Icon(Icons.error_outline_rounded, color: Colors.white)
              else
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(status, style: const TextStyle(color: Colors.white, fontSize: 13.5)),
              ),
              if (_navFailed)
                TextButton(
                  onPressed: () => _directions(stop),
                  child: const Text('Retry', style: TextStyle(color: Colors.white)),
                ),
            ],
          ),
        ),
      );
    }
    if (nav == null || progress == null || _navFor != stop.id) return null;
    if (_arrived.contains(stop.id) || stop.data['arrived_at'] != null) return null;
    final turn = TurnByTurn.ahead(nav, progress, stop.stop.customerName);
    return Material(
      color: AppColors.brand,
      elevation: 4,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          children: [
            Icon(TurnByTurn.icon(turn.maneuver), color: Colors.white, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    DrivingLogic.distanceLabel(progress.metersToTurn),
                    style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    turn.instruction.replaceAll('\n', ' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.25),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }

  /// The question about the stops last left unmarked, above the panel.
  Widget? _leftStopCard() {
    if (_unanswered.isEmpty || _finished) return null;
    final question = _unanswered.first, stops = _openIn(question);
    if (stops.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: LeftStopCard(
        // A new question, or a tick on its list, starts the countdown again.
        key: ValueKey((question, question.touches)),
        stops: [for (final stop in stops) (id: stop.id, name: stop.name, items: stop.stop.itemsSummary)],
        countdown: _requirePhoto
            ? null
            : (question.choosing ? DrivingLogic.autoConfirmChoosing : DrivingLogic.autoConfirmAfter),
        choosing: question.choosing,
        notDelivered: question.notDelivered,
        onToggle: (id) => _choose(toggle: id),
        onYes: () => _answer(_LeftAnswer.delivered),
        onNo: () => stops.length > 1 ? _choose() : _answer(_LeftAnswer.notDelivered),
        onPhoto: DeliveryWriter.photosAvailable ? () => _answer(_LeftAnswer.photo) : null,
      ),
    );
  }

  Widget _buildPanel() {
    final current = _current;
    final Widget content;
    if (!_started) {
      content = _StartPanel(
        routeName: widget.routeName,
        stopCount: _stops.length,
        vehicle: widget.vehicle,
        busy: _busy,
        onStart: _start,
      );
    } else if (current == null || _finished) {
      content = _DonePanel(
        stopCount: _stops.length,
        delivered: _stops.where((s) => s.delivered).length,
        ended: _finished,
        busy: _busy,
        onEnd: _end,
        onClose: _openSummary,
      );
    } else {
      final meters = _metersTo(current);
      final here = _position;
      // Directions' own figures when there is a route to this stop.
      final nav = _guidance && _navFor == current.id ? _nav : null;
      final progress = nav == null ? null : _progress;
      final time = nav == null || progress == null ? null : TurnByTurn.remainingTime(nav, progress);
      content = _DrivePanel(
        stop: current,
        number: _stops.indexOf(current) + 1,
        total: _stops.length,
        deliveredCount: _stops.where((s) => s.delivered).length,
        timing: _timing,
        meters: meters,
        direction: here == null || !current.located
            ? null
            : DrivingLogic.direction(LatLng(here.latitude, here.longitude), current.stop.location),
        roadMeters: nav == null || progress == null ? null : TurnByTurn.remainingMeters(nav, progress),
        roadTime: time,
        near: meters != null && DrivingLogic.isNear(meters, accuracy: here?.accuracy),
        arrived: _arrived.contains(current.id) || current.data['arrived_at'] != null,
        busy: _busy,
        photos: DeliveryWriter.photosAvailable,
        guidance: _guidance,
        directionsAvailable: RoutesClient.available,
        noLocation: _locationProblem != null,
        expanded: _panelOpen,
        onToggle: () => setState(() => _panelOpen = !_panelOpen),
        onExitNavigation: _exitNavigation,
        onNavigate: () => _directions(current),
        onArrived: () => _arrive(current),
        onDeliver: (withPhoto) => _deliver(current, withPhoto: withPhoto),
        onComplete: _end,
        requirePhoto: _requirePhoto,
      );
    }
    final other = _nearbyOther;
    // A sheet flush with the screen's edges, as map apps have it: the white
    // runs under the gesture bar, so no strip of map is stranded below it.
    final compact = content is _DrivePanel;
    return Container(
      padding: EdgeInsets.fromLTRB(
        12,
        compact ? 4 : 14,
        12,
        MediaQuery.viewPaddingOf(context).bottom + (compact ? 6 : 12),
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, -2))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_locationProblem case final problem?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(problem, style: const TextStyle(fontSize: 12, color: AppColors.warning)),
            ),
          // Standing at a different stop from the one being driven to:
          // deliver this one first, and the route carries on from here.
          if (other != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: AppColors.brandSoft,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _goTo(other),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    child: Row(
                      children: [
                        const Icon(Icons.place_rounded, size: 18, color: AppColors.brand),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "You're at ${other.stop.customerName} (stop ${_stops.indexOf(other) + 1})",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const Text(
                          'Deliver here',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.brand),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // Start and Done have no stop line to carry the run's timing.
          if (content is! _DrivePanel)
            if (_timing case final timing?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(alignment: Alignment.centerLeft, child: RunTimingPill(timing)),
              ),
          content,
        ],
      ),
    );
  }
}

class _StartPanel extends StatelessWidget {
  const _StartPanel({
    required this.routeName,
    required this.stopCount,
    required this.vehicle,
    required this.busy,
    required this.onStart,
  });

  final String routeName;
  final int stopCount;
  final String? vehicle;
  final bool busy;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(routeName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(
          ['$stopCount stops', ?vehicle].join(' · '),
          style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: busy ? null : onStart,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Start run'),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
        ),
      ],
    );
  }
}

/// The bar across the bottom while driving to a stop, laid out like a
/// navigation app's: how long and how far, who it is, what to deliver - in a
/// few lines, so the map keeps the screen. Tap it for the address, every
/// product and the whole note.
///
///   8 min   4.0 km · arrive 3:58 pm                        (x)  ^
///   Dynes Mechanical Ltd
///   24 Donald Street, Kenmure
///   Stop 1 of 73 · 0 delivered                        [On time]
///   2 x 2 L Standard Milk
///   Previously Transport Repairs
///
/// The (x) exits navigation (no turn-by-turn, no line; the stop stays) and
/// becomes "Navigate" to bring it back. Arrived shows at the stop; the
/// deliver buttons after it.
class _DrivePanel extends StatelessWidget {
  const _DrivePanel({
    required this.stop,
    required this.number,
    required this.total,
    required this.deliveredCount,
    required this.timing,
    required this.meters,
    required this.direction,
    required this.roadMeters,
    required this.roadTime,
    required this.near,
    required this.arrived,
    required this.busy,
    required this.photos,
    required this.guidance,
    required this.directionsAvailable,
    required this.noLocation,
    required this.expanded,
    required this.onToggle,
    required this.onExitNavigation,
    required this.onNavigate,
    required this.onArrived,
    required this.onDeliver,
    required this.onComplete,
    this.requirePhoto = false,
  });

  final _Stop stop;
  final int number;
  final int total;
  final int deliveredCount;
  final RunTiming? timing;

  /// Straight-line distance and compass direction to the pin, if known.
  final double? meters;
  final String? direction;

  /// By road, from the directions, while there is a route up.
  final double? roadMeters;
  final Duration? roadTime;

  final bool near;
  final bool arrived;
  final bool busy;
  final bool photos;

  /// Turn-by-turn is on (it may still be loading, or have failed).
  final bool guidance;
  final bool directionsAvailable;

  /// The phone can't tell where it is: Arrived is offered anyway.
  final bool noLocation;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onExitNavigation;
  final VoidCallback onNavigate;
  final VoidCallback onArrived;
  final void Function(bool withPhoto) onDeliver;

  /// "Complete run" - in the opened panel, so it is there mid-run without
  /// sitting under a thumb on every glance.
  final VoidCallback onComplete;
  final bool requirePhoto;

  /// The big figure and the line beside it: time and distance by road while
  /// navigating, else how far and which way, else just "At the stop".
  (String, String, Color) get _headline {
    if (arrived) return ('At the stop', '', AppColors.success);
    final time = roadTime, road = roadMeters;
    if (time != null && road != null) {
      final arrive = BusinessClock.now().add(time);
      final minutes = (time.inSeconds / 60).ceil();
      return (
        minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${minutes % 60} min',
        '${DrivingLogic.distanceLabel(road)} · arrive ${formatClock(arrive.hour, arrive.minute)}',
        AppColors.success,
      );
    }
    if (meters != null) return (DrivingLogic.distanceLabel(meters!), direction ?? '', AppColors.brand);
    return ('Stop $number', '', AppColors.ink);
  }

  @override
  Widget build(BuildContext context) {
    final details = stop.stop;
    final note = details.instructions?.trim() ?? '';
    final (headline, beside, tone) = _headline;
    final late = timing != null && timing!.isProblem ? timing!.label : null;
    final name = details.customerName.isEmpty ? details.address : details.customerName;
    // What to hand over matters at the door, so it opens by itself there.
    final handover = expanded || arrived;
    const muted = TextStyle(fontSize: 12.5, color: AppColors.inkMuted, fontWeight: FontWeight.w600);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The whole strip opens and closes the details: tap, or swipe.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          onVerticalDragEnd: (drag) {
            final speed = drag.primaryVelocity ?? 0;
            if ((speed < -150 && !expanded) || (speed > 150 && expanded)) onToggle();
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: const Color(0x33000000),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  // Exit navigation, here on the bar - or bring it back.
                  if (directionsAvailable && !arrived)
                    _RoundButton(
                      icon: guidance ? Icons.close_rounded : Icons.navigation_rounded,
                      tooltip: guidance ? 'Exit navigation' : 'Navigate',
                      color: guidance ? AppColors.ink : AppColors.brand,
                      onPressed: guidance ? onExitNavigation : onNavigate,
                    )
                  else
                    const SizedBox(width: 44),
                  Expanded(
                    child: Column(
                      children: [
                        Text.rich(
                          TextSpan(
                            text: headline,
                            children: [if (beside.isNotEmpty) TextSpan(text: '  $beside', style: muted)],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            height: 1.15,
                            color: tone,
                          ),
                        ),
                        Text.rich(
                          TextSpan(
                            text: '$number · $name',
                            children: [
                              if (late != null && !expanded)
                                TextSpan(
                                  text: ' · $late',
                                  style: const TextStyle(
                                    color: AppColors.warning,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _RoundButton(
                    icon: expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_up_rounded,
                    tooltip: expanded ? 'Hide details' : 'Stop details',
                    color: AppColors.inkMuted,
                    onPressed: onToggle,
                  ),
                ],
              ),
              if (expanded) ...[
                const SizedBox(height: 8),
                if (details.customerName.isNotEmpty && details.address.isNotEmpty)
                  Text(details.address, style: const TextStyle(fontSize: 13, color: AppColors.inkMuted)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(child: Text('Stop $number of $total · $deliveredCount delivered', style: muted)),
                    if (timing case final timing?) RunTimingPill(timing),
                  ],
                ),
              ],
              if (handover && details.items.isNotEmpty) ...[
                const SizedBox(height: 8),
                if (expanded)
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final item in details.items)
                        Chip(
                          label: Text(item.label, style: const TextStyle(fontSize: 12.5)),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  )
                else
                  Row(
                    children: [
                      const Icon(Icons.inventory_2_outlined, size: 16, color: AppColors.brand),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          details.itemsSummary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
              ],
              if (handover && note.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  note,
                  maxLines: expanded ? null : 2,
                  overflow: expanded ? null : TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic),
                ),
              ],
              // Small, so the map and the buttons keep the screen; a tap
              // (this one, not the strip's) opens it full size.
              if (details.placePhotoUrl case final photo? when handover) ...[
                const SizedBox(height: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => openPhoto(context, url: photo, caption: name),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(width: 84, height: 63, child: PodPhoto(url: photo, fit: BoxFit.cover)),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Where to leave it',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      const Icon(Icons.zoom_out_map_rounded, size: 18, color: AppColors.inkMuted),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!arrived) ...[
          // Arrived only at the stop - or when the phone can't tell where it
          // is, so the driver is never stuck. Never from kilometres away.
          if (near || noLocation) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: busy ? null : onArrived,
              icon: const Icon(Icons.place_rounded),
              label: const Text('Arrived'),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
            ),
          ],
        ] else ...[
          const SizedBox(height: 8),
          if (photos)
            FilledButton.icon(
              onPressed: busy ? null : () => onDeliver(true),
              icon: const Icon(Icons.photo_camera_rounded),
              label: const Text('Take photo & deliver'),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
            ),
          // "Photo at every stop" (the owner's setting) leaves no way round it.
          if (!requirePhoto)
            TextButton(
              onPressed: busy ? null : () => onDeliver(false),
              child: Text(photos ? 'Deliver without a photo' : 'Delivered'),
            ),
        ],
        if (expanded) ...[
          const Divider(height: 20, color: AppColors.hairline),
          OutlinedButton.icon(
            onPressed: busy ? null : onComplete,
            icon: const Icon(Icons.flag_rounded),
            label: const Text('Complete run'),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
          ),
        ],
      ],
    );
  }
}

enum _LeftAnswer { delivered, photo, notDelivered, timedOut }

/// "Delivered to ...?" about the stops of one parking spot.
class _Question {
  _Question(this.stops);

  final List<LeftStop> stops;

  /// "Not all" was tapped: the list is open, and these are unticked on it.
  bool choosing = false;
  final notDelivered = <String>{};
  int touches = 0;
}

/// A round outlined button on the drive bar.
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 44,
      child: IconButton.outlined(
        onPressed: onPressed,
        tooltip: tooltip,
        style: IconButton.styleFrom(
          foregroundColor: color,
          side: const BorderSide(color: Color(0x22000000)),
        ),
        icon: Icon(icon),
      ),
    );
  }
}

class _DonePanel extends StatelessWidget {
  const _DonePanel({
    required this.stopCount,
    required this.delivered,
    required this.ended,
    required this.busy,
    required this.onEnd,
    required this.onClose,
  });

  final int stopCount;
  final int delivered;
  final bool ended;
  final bool busy;
  final VoidCallback onEnd;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          delivered == stopCount ? 'All $stopCount delivered' : '$delivered of $stopCount delivered',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          ended ? 'This run is complete.' : 'Head back to the depot, then complete the run.',
          style: const TextStyle(fontSize: 13, color: AppColors.inkMuted),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: busy ? null : (ended ? onClose : onEnd),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
          child: Text(ended ? 'See the summary' : 'Complete run'),
        ),
      ],
    );
  }
}
