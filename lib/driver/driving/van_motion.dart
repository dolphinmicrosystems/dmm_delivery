import 'package:latlong2/latlong.dart';

import 'turn_by_turn.dart';

/// Where the van is drawn and which way it points.
class VanPose {
  const VanPose(this.point, this.heading);

  final LatLng point;

  /// Degrees clockwise from north.
  final double heading;

  @override
  bool operator ==(Object other) => other is VanPose && other.point == point && other.heading == heading;

  @override
  int get hashCode => Object.hash(point, heading);
}

/// Smooth van movement, as in a navigation app: a GPS fix comes about once a
/// second and wanders a few metres either side of the road, so the van is
/// drawn on the route's line while it is near it, pointing along the road,
/// and glides from one fix to the next instead of jumping.
class VanMotion {
  const VanMotion._();

  /// Within this of the route's line, the van is drawn on it. Further off it
  /// is drawn where the phone says (it may really have turned off).
  static const snapMeters = 25.0;

  /// Below this speed (m/s) the phone's own heading is noise.
  static const headingSpeed = 1.5;

  /// The glide between two fixes is as long as the gap between them, within
  /// these bounds: shorter looks like a jump, longer lags behind the van.
  static const minGlide = Duration(milliseconds: 300);
  static const maxGlide = Duration(milliseconds: 1500);

  /// Where to draw the van for a fix: on the route when it is near it, else
  /// at the fix. It points along the road when snapped, else the way the
  /// phone is moving, else the way it pointed before.
  static VanPose target({
    required LatLng fix,
    required double phoneHeading,
    required double speed,
    required double previousHeading,
    NavProgress? progress,
  }) {
    final snapped = progress?.snapped;
    if (progress != null && snapped != null && progress.offRouteMeters <= snapMeters) {
      return VanPose(snapped, progress.bearing ?? previousHeading);
    }
    final moving = speed > headingSpeed && phoneHeading >= 0;
    return VanPose(fix, moving ? phoneHeading % 360 : previousHeading);
  }

  /// [t] (0..1) of the way from [a] to [b], turning the short way round.
  static VanPose lerp(VanPose a, VanPose b, double t) => VanPose(
    LatLng(
      a.point.latitude + (b.point.latitude - a.point.latitude) * t,
      a.point.longitude + (b.point.longitude - a.point.longitude) * t,
    ),
    lerpAngle(a.heading, b.heading, t),
  );

  /// Degrees, the short way round: from 350 to 10 passes through 0, not 180.
  static double lerpAngle(double from, double to, double t) {
    final delta = ((to - from) % 360 + 540) % 360 - 180;
    return (from + delta * t) % 360;
  }

  static Duration glide(Duration sinceLastFix) => sinceLastFix < minGlide
      ? minGlide
      : (sinceLastFix > maxGlide ? maxGlide : sinceLastFix);
}

/// Which way up the driving map is. North up keeps street names the right
/// way up (the map pictures have them drawn in); heading up turns the map to
/// the road ahead, and the names with it.
enum MapOrientation {
  northUp,
  headingUp;

  static MapOrientation parse(String? value) =>
      values.firstWhere((o) => o.name == value, orElse: () => MapOrientation.northUp);
}
