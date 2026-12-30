/// How much of the way to the next stop the van has covered, 0 to 1 - what
/// moves the truck in the owner's notification between deliveries.
///
/// Measured against the furthest the van has been from the stop since it
/// became the next one, so a detour holds the truck back instead of giving a
/// figure below zero, and a change of stop starts again from nothing.
class LegProgress {
  String? _stopId;
  double _furthest = 0;

  double update(String stopId, double metersLeft) {
    if (stopId != _stopId) {
      _stopId = stopId;
      _furthest = metersLeft;
    }
    if (metersLeft > _furthest) _furthest = metersLeft;
    return _furthest <= 0 ? 1 : (1 - metersLeft / _furthest).clamp(0.0, 1.0);
  }
}
