import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../models/auto_deliver.dart';
import 'driving_logic.dart';

/// A stop the van has left without it being marked. [stood] is where the van
/// was, for the delivery's position; null for the customers around it, whose
/// doors are somewhere else (a position teaches the backend the drop point).
typedef LeftStop = ({String id, Position? stood});

/// Works out which stops were delivered from the van's positions alone, for a
/// driver whose phone stays in the van: the stop the van stood at, and those
/// within [nearbyMeters] of that door, once it has driven away.
///
/// Stopping there is enough, however briefly and whichever customer it is;
/// driving past isn't. Nothing is said until the van has moved off again, so
/// the driver always has the chance to mark it first. Standing is measured
/// between two positions rather than by the phone's speed, because a phone
/// standing still may report nothing at all until it moves again.
///
/// One parking spot serves one door and the ones around it, however
/// long the van is there: a slow delivery says nothing about the customers
/// further down the street.
class StopWatcher {
  /// The shortest stop that counts. Only long enough that slowing for a
  /// corner, or one odd position, isn't a stop: a driver dropping a crate at a
  /// gate is gone in seconds.
  static const briefStop = Duration(seconds: 5);

  /// How near a customer the van must stop when it isn't at the one it was
  /// heading to.
  static const otherRadiusMeters = 35.0;

  /// How near the door the van stopped for another must be to go with it: the
  /// customers a driver walks to from one parking spot. The driver's setting,
  /// else the owner's; orders at the same door go together whatever it says.
  int nearbyMeters = AutoDeliver.fallbackMeters;

  /// Two positions further apart than this are a gap in the signal, not a van
  /// standing still in between.
  static const _maxDriftMeters = 60.0;
  static const _maxWobble = 4.0; // m/s
  static const _maxWobbleMeters = 10.0;
  static const _sameDoorMeters = 10.0;

  /// Moved on by this much, it is a different parking spot.
  static const _newVisitMeters = 25.0;

  final _stands = <String, _Stand>{};
  Position? _last;
  Position? _visitAt;
  int _visit = 0;

  /// The door this parking spot is for, once that is certain: the van has
  /// stood there long enough, or the driver tapped it.
  LatLng? _door;

  /// A door tapped since the last position, for the spot the van is at.
  LatLng? _tapped;

  /// "Arrived" tapped: the driver says they are there, whatever the GPS thinks.
  void arrived(String stopId, LatLng? pin, Position? position) {
    _tapped = pin;
    (_stands[stopId] ??= _Stand(_visit))
      ..confirmed = true
      ..position ??= position;
  }

  /// Marked delivered by the driver. The van may stay a while yet, and that
  /// time isn't the next customer's.
  void marked(String stopId, LatLng? pin) {
    _tapped = pin;
    _stands.remove(stopId);
  }

  /// A new position, with the pins of the stops still to deliver in route
  /// order. Returns the stops the van has now left without them being marked,
  /// those of one parking spot together, each once per visit.
  List<List<LeftStop>> onPosition(Position now, {required Map<String, LatLng> stops, String? currentId}) {
    final last = _last;
    _last = now;
    _stands.removeWhere((id, _) => !stops.containsKey(id));
    if (last != null) _credit(last, now, stops, currentId);

    // Standing somewhere new, clear of a door, is having left it too: on a
    // street of customers the van may never get far from the last one.
    var latest = -1;
    for (final stand in _stands.values) {
      if (stand.isDelivery && stand.visit > latest) latest = stand.visit;
    }
    // A customer round the corner is far from the van while it is still parked
    // for them, so it is the parking spot that has to be left first.
    final spot = _visitAt;
    final parked =
        spot != null &&
        !DrivingLogic.hasLeft(DrivingLogic.metersBetween(_point(spot), _point(now)), accuracy: now.accuracy);
    bool gone(String id, _Stand stand) {
      if (parked && stand.visit == _visit) return false;
      final meters = _meters(now, stops[id]!);
      return DrivingLogic.hasLeft(meters, accuracy: now.accuracy) ||
          (stand.visit < latest && !DrivingLogic.isNear(meters, accuracy: now.accuracy));
    }

    // By visit, so one parking spot is one question.
    final visits = <int, List<String>>{};
    final staying = <int>{};
    for (final id in stops.keys) {
      final stand = _stands[id];
      if (stand == null) continue;
      if (!gone(id, stand)) {
        if (stand.isDelivery) staying.add(stand.visit);
      } else if (stand.isDelivery) {
        (visits[stand.visit] ??= []).add(id);
      } else {
        _stands.remove(id);
      }
    }
    return [
      for (final MapEntry(key: visit, value: ids) in visits.entries)
        if (!staying.contains(visit)) [for (final id in ids) (id: id, stood: _stands.remove(id)!.position)],
    ];
  }

  /// The time from [from] to [to], given to the stops the van stood among.
  void _credit(Position from, Position to, Map<String, LatLng> stops, String? currentId) {
    final time = to.timestamp.difference(from.timestamp);
    final seconds = time.inMilliseconds / 1000;
    if (seconds <= 0) return;
    final moved = DrivingLogic.metersBetween(_point(from), _point(to));
    if (moved > _maxDriftMeters || !_standing(from, to, moved, moved / seconds)) return;

    final spot = _visitAt;
    if (spot == null || DrivingLogic.metersBetween(_point(spot), _point(from)) > _newVisitMeters) {
      _visit++;
      _visitAt = from;
      _door = null;
    }
    final tapped = _tapped;
    _tapped = null;
    if (tapped != null && DrivingLogic.isNear(_meters(from, tapped), accuracy: from.accuracy)) _door = tapped;

    final currentPin = stops[currentId];
    // Already stood at from an earlier spot, only not marked yet: parked again
    // further on is for whoever is here, though that door is still close by.
    final before = _stands[currentId];
    final served = before != null && before.isDelivery && before.visit < _visit;
    final atCurrent =
        currentPin != null && !served && DrivingLogic.isNear(_meters(from, currentPin), accuracy: from.accuracy);
    final door = _door ?? (atCurrent ? currentPin : _nearestDoor(from, stops.values));
    if (door == null) return;

    for (final MapEntry(key: id, value: pin) in stops.entries) {
      final apart = DrivingLogic.metersBetween(door, pin);
      if (apart > nearbyMeters && apart > _sameDoorMeters) continue;
      final stand = (_stands[id] ??= _Stand(_visit))..add(time, _visit);
      if (apart <= _sameDoorMeters) stand.position = from;
      if (apart == 0 && stand.isDelivery) _door = door;
    }
  }

  /// The door the van is right outside, when it isn't at the stop it was
  /// heading to; null in the middle of nowhere.
  static LatLng? _nearestDoor(Position from, Iterable<LatLng> pins) {
    LatLng? nearest;
    var best = otherRadiusMeters + from.accuracy.clamp(0, DrivingLogic.maxAccuracyAllowance);
    for (final pin in pins) {
      final meters = _meters(from, pin);
      if (meters <= best) (nearest, best) = (pin, meters);
    }
    return nearest;
  }

  /// Barely moving between the two; or wobbling a little faster than that,
  /// as a parked phone's position does, with the phone itself saying it is
  /// still.
  static bool _standing(Position from, Position to, double moved, double speed) =>
      speed <= DrivingLogic.stoppedSpeed ||
      (moved <= _maxWobbleMeters &&
          speed <= _maxWobble &&
          from.speed <= DrivingLogic.stoppedSpeed &&
          to.speed <= DrivingLogic.stoppedSpeed);

  static LatLng _point(Position position) => LatLng(position.latitude, position.longitude);
  static double _meters(Position from, LatLng pin) => DrivingLogic.metersBetween(_point(from), pin);
}

/// The van's time beside one stop.
class _Stand {
  _Stand(this.visit);

  /// The parking spot it was last seen from.
  int visit;
  Duration total = Duration.zero;
  bool confirmed = false;
  Position? position;

  bool get isDelivery => confirmed || total >= StopWatcher.briefStop;

  void add(Duration time, int at) {
    // Seconds here and there, creeping along a street, don't add up to a stop.
    if (at != visit && !isDelivery) total = Duration.zero;
    visit = at;
    total += time;
  }
}
