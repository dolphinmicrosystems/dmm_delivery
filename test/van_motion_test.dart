import 'package:dmm_delivery/driver/driving/turn_by_turn.dart';
import 'package:dmm_delivery/driver/driving/van_motion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

// The same L-shaped drive as turn_by_turn_test: ~550 m east, then left, ~330 m north.
const start = LatLng(-45.8800, 170.5000);
const corner = LatLng(-45.8800, 170.5070);
const end = LatLng(-45.8770, 170.5070);

NavRoute route() => const NavRoute(
  points: [start, corner, end],
  steps: [
    NavStep(instruction: 'Head east on Princes St', maneuver: 'DEPART', points: [start, corner]),
    NavStep(instruction: 'Turn left onto King St', maneuver: 'TURN_LEFT', points: [corner, end]),
  ],
  distanceMeters: 880,
  duration: Duration(minutes: 3),
);

void main() {
  group('the van on the road', () {
    test('a fix a few metres beside the road is drawn on it, pointing along it', () {
      const beside = LatLng(-45.88008, 170.5035); // ~9 m south of Princes St
      final progress = TurnByTurn.progress(route(), beside);

      final pose = VanMotion.target(
        fix: beside,
        phoneHeading: 200, // GPS noise
        speed: 8,
        previousHeading: 0,
        progress: progress,
      );

      expect(pose.point.latitude, closeTo(-45.8800, 0.00001));
      expect(pose.heading, closeTo(90, 1)); // east, the way the road goes
    });

    test('far off the road it is drawn where the phone is, pointing the way it moves', () {
      const off = LatLng(-45.8791, 170.5035); // ~100 m off
      final progress = TurnByTurn.progress(route(), off);

      final pose = VanMotion.target(
        fix: off,
        phoneHeading: 10,
        speed: 8,
        previousHeading: 90,
        progress: progress,
      );

      expect(pose.point, off);
      expect(pose.heading, 10);
    });

    test('standing still keeps the heading it had (the phone heading is noise then)', () {
      final pose = VanMotion.target(fix: start, phoneHeading: 250, speed: 0.3, previousHeading: 90);

      expect(pose.heading, 90);
    });
  });

  group('the line ahead', () {
    test('starts at the van and leaves out the road behind it', () {
      const halfway = LatLng(-45.8800, 170.5035);
      final line = TurnByTurn.lineAhead(route(), TurnByTurn.progress(route(), halfway));

      expect(line.first.longitude, closeTo(170.5035, 0.00001));
      expect(line, isNot(contains(start)));
      expect(line.sublist(1), [corner, end]);
    });

    test('on the last step it is just the rest of that street', () {
      const onKing = LatLng(-45.8785, 170.5070);
      final line = TurnByTurn.lineAhead(route(), TurnByTurn.progress(route(), onKing));

      expect(line.length, 2);
      expect(line.last, end);
    });
  });

  group('gliding between fixes', () {
    test('half way between two fixes is half way along', () {
      const a = VanPose(LatLng(-45.0, 170.0), 0), b = VanPose(LatLng(-45.0002, 170.0004), 0);

      final mid = VanMotion.lerp(a, b, 0.5);

      expect(mid.point.latitude, closeTo(-45.0001, 1e-9));
      expect(mid.point.longitude, closeTo(170.0002, 1e-9));
    });

    test('turns the short way round north', () {
      expect(VanMotion.lerpAngle(350, 10, 0.5), closeTo(0, 1e-9));
      expect(VanMotion.lerpAngle(10, 350, 0.25), closeTo(5, 1e-9));
      expect(VanMotion.lerpAngle(90, 270, 1), closeTo(270, 1e-9));
    });

    test('lasts as long as the gap between fixes, within bounds', () {
      expect(VanMotion.glide(const Duration(milliseconds: 1000)), const Duration(milliseconds: 1000));
      expect(VanMotion.glide(const Duration(milliseconds: 50)), VanMotion.minGlide);
      expect(VanMotion.glide(const Duration(seconds: 10)), VanMotion.maxGlide);
    });
  });

  test('bearing: east is 90, north is 0', () {
    expect(TurnByTurn.bearingBetween(start, corner), closeTo(90, 0.5));
    expect(TurnByTurn.bearingBetween(corner, end), closeTo(0, 0.5));
  });

  test('the map is north up unless the driver chose heading up', () {
    expect(MapOrientation.parse(null), MapOrientation.northUp);
    expect(MapOrientation.parse('headingUp'), MapOrientation.headingUp);
    expect(MapOrientation.parse('nonsense'), MapOrientation.northUp);
  });
}
