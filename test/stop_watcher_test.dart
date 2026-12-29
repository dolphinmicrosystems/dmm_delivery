import 'package:dmm_delivery/driver/driving/leg_progress.dart';
import 'package:dmm_delivery/driver/driving/stop_watcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

// Along one straight street heading south: a stop is this many metres down it.
LatLng down(double meters) => LatLng(-45.88 - meters / 111320, 170.5);

final _start = DateTime(2026, 12, 29, 5);

Position at(double meters, int second, {double speed = 0, double accuracy = 5}) => Position(
  latitude: down(meters).latitude,
  longitude: 170.5,
  timestamp: _start.add(Duration(seconds: second)),
  accuracy: accuracy,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 180,
  headingAccuracy: 0,
  speed: speed,
  speedAccuracy: 0,
);

/// Drives the positions past [stops] and returns the ids of those left unmarked.
List<String> drive(StopWatcher watcher, List<Position> positions, Map<String, LatLng> stops, {String? current}) => [
  for (final position in positions)
    for (final group in watcher.onPosition(position, stops: stops, currentId: current))
      for (final left in group) left.id,
];

void main() {
  final stops = {'a': down(0), 'b': down(400), 'c': down(800)};

  test('standing at the stop and driving away without marking it is noticed, once', () {
    final watcher = StopWatcher();
    // Parked 10 m short; the phone says nothing for 40 s, as parked phones do.
    final left = drive(watcher, [at(10, 0), at(14, 40), at(100, 48, speed: 11), at(200, 56, speed: 12), at(300, 64)], {
      'a': stops['a']!,
      'b': stops['b']!,
    }, current: 'a');
    expect(left, ['a']);
  });

  test('it says where the van stood, not where it is by then', () {
    final watcher = StopWatcher();
    watcher.onPosition(at(10, 0), stops: stops, currentId: 'a');
    watcher.onPosition(at(14, 40), stops: stops, currentId: 'a');
    final left = watcher.onPosition(at(300, 64, speed: 12), stops: stops, currentId: 'a');
    expect(left.single.single.stood!.latitude, closeTo(down(10).latitude, 1e-9));
  });

  test('driving past, or slowing for a moment, is not a delivery', () {
    final past = [for (var s = 0; s < 40; s++) at(-200 + s * 12.0, s, speed: 12)];
    expect(drive(StopWatcher(), past, stops, current: 'a'), isEmpty);
    final slowed = [at(-60, 0, speed: 10), at(0, 6, speed: 4), at(3, 9), at(60, 15, speed: 10), at(300, 40, speed: 12)];
    expect(drive(StopWatcher(), slowed, stops, current: 'a'), isEmpty);
  });

  test('a brief stop counts the same at any customer, planned next or not', () {
    for (final current in ['a', 'b', null]) {
      final brief = [at(405, 0), at(406, 8), at(600, 28, speed: 10)];
      expect(drive(StopWatcher(), brief, stops, current: current), ['b'], reason: 'heading to $current');
    }
  });

  test('nothing is decided while the van is still there', () {
    final watcher = StopWatcher();
    final there = [at(5, 0), at(7, 600), at(30, 610, speed: 2), at(90, 620, speed: 8)];
    expect(drive(watcher, there, stops, current: 'a'), isEmpty);
    expect(drive(watcher, [at(200, 632, speed: 10)], stops, current: 'a'), ['a']);
  });

  test('creeping along in traffic does not add up to a stop', () {
    // Two or three seconds still, every thirty metres.
    final queue = [
      for (var i = 0; i < 12; i++) ...[at(300 + i * 30.0, i * 12), at(301 + i * 30.0, i * 12 + 3)],
    ];
    expect(drive(StopWatcher(), [...queue, at(1200, 300, speed: 12)], stops, current: 'c'), isEmpty);
  });

  group('the customers beside the one the van stopped for', () {
    // Three and seven are within 100 m of five; nine and one are not.
    final street = {'nine': down(-110), 'three': down(95), 'five': down(0), 'seven': down(-60), 'one': down(120)};

    List<List<String>> park(int seconds, {String? current = 'five', double meters = 0}) {
      final watcher = StopWatcher();
      return [
        for (final position in [
          at(meters, 0),
          at(meters + 2, seconds),
          at(meters + 90, seconds + 9, speed: 10),
          at(500, seconds + 60, speed: 10),
        ])
          for (final group in watcher.onPosition(position, stops: street, currentId: current))
            [for (final stop in group) stop.id],
      ];
    }

    const besideFive = [
      ['three', 'five', 'seven'],
    ];

    test('go with it, in one question and in route order', () {
      expect(park(40), besideFive);
    });

    test('are the same few however long the van is there', () {
      expect(park(8), besideFive);
      expect(park(5 * 60), besideFive);
      expect(park(45 * 60), besideFive);
    });

    test('are counted from the customer, not from where the van found a space', () {
      // Parked 35 m down the street for five: one is 85 m from the van.
      expect(park(5 * 60, meters: 35), besideFive);
    });

    test('work the same at a stop the van was not heading to', () {
      expect(park(5 * 60, current: null), besideFive);
    });

    test('do not include the next customer because the van stayed on after marking this one', () {
      final watcher = StopWatcher();
      drive(watcher, [at(0, 0)], street, current: 'five');
      // Marked by hand; one, 120 m on, is next - and the van stays ten minutes.
      watcher.marked('five', street['five']);
      final left = Map.of(street)..remove('five');
      expect(
        drive(watcher, [at(2, 600), at(500, 660, speed: 10)], left, current: 'one'),
        ['three', 'seven'],
      );
    });

    group('as far as the setting says:', () {
      List<String> within(int meters) {
        final watcher = StopWatcher()..nearbyMeters = meters;
        final far = {...street, 'same': down(3), 'far': down(300)};
        // A fix a second while parked, as the phone sends them.
        final parked = [for (var s = 0; s <= 30; s++) at(0, s)];
        expect(drive(watcher, parked, far, current: 'five'), isEmpty, reason: 'still parked');
        return drive(watcher, [at(90, 40, speed: 10), at(1000, 120, speed: 10)], far, current: 'five');
      }

      test('only that stop, with orders at its door', () {
        expect(within(0), ['five', 'same']);
      });

      test('a middle distance', () {
        expect(within(60), ['five', 'seven', 'same']);
      });

      test('a long one, past where the van itself would have left them', () {
        expect(within(500), ['nine', 'three', 'five', 'seven', 'one', 'same', 'far']);
      });
    });

    test('a far neighbour waits for the van to go, though this door is marked by hand', () {
      final watcher = StopWatcher()..nearbyMeters = 300;
      final pins = {'five': down(0), 'far': down(250)};
      drive(watcher, [for (var s = 0; s <= 30; s++) at(0, s)], pins, current: 'five');
      watcher.marked('five', pins['five']);
      pins.remove('five');
      expect(drive(watcher, [for (var s = 31; s <= 60; s++) at(0, s)], pins, current: 'far'), isEmpty);
      expect(drive(watcher, [at(-400, 120, speed: 10)], pins, current: 'far'), ['far']);
    });

    test('get no position: only the door the van stood at does', () {
      final watcher = StopWatcher();
      drive(watcher, [at(0, 0), at(2, 60)], street, current: 'five');
      final group = watcher.onPosition(at(500, 120, speed: 10), stops: street, currentId: 'five').single;
      final stood = {for (final stop in group) stop.id: stop.stood};
      expect(stood['five'], isNotNull);
      expect([stood['three'], stood['seven']], everyElement(isNull));
    });
  });

  test('a customer 40 m on is delivered when the van goes there too', () {
    final street = {'a': down(0), 'b': down(40)};
    final watcher = StopWatcher();
    expect(
      drive(
        watcher,
        [at(0, 0), at(2, 60), at(40, 70, speed: 5), at(41, 130), at(400, 170, speed: 10)],
        street,
        current: 'a',
      ),
      unorderedEquals(['a', 'b']),
    );
  });

  test('on a long street, standing at the next place is having left the last', () {
    final street = {'a': down(0), 'b': down(120), 'c': down(240)};
    // Never 150 m from a before standing at b.
    expect(
      drive(StopWatcher(), [at(0, 0), at(2, 40), at(120, 50), at(121, 90), at(123, 95)], street, current: 'a'),
      ['a'],
    );
  });

  test('two orders at one door are both asked about', () {
    final door = {'cafe': down(0), 'office': down(3), 'far': down(500)};
    expect(
      drive(StopWatcher(), [at(5, 0), at(7, 60), at(300, 90, speed: 10)], door, current: 'cafe'),
      unorderedEquals(['cafe', 'office']),
    );
  });

  test('a stop marked at the door is never asked about', () {
    final watcher = StopWatcher();
    drive(watcher, [at(5, 0), at(7, 60)], stops, current: 'a');
    expect(drive(watcher, [at(300, 90, speed: 10)], {'b': stops['b']!, 'c': stops['c']!}, current: 'b'), isEmpty);
  });

  test('tapping Arrived is being there, however short the stop', () {
    final watcher = StopWatcher()..arrived('a', stops['a'], at(5, 0));
    expect(drive(watcher, [at(5, 1), at(300, 30, speed: 12)], stops, current: 'a'), ['a']);
  });

  test('a wobbling position while parked still counts as standing', () {
    final wobble = [for (var s = 0; s <= 30; s++) at(s.isEven ? 5 : 8, s)];
    expect(drive(StopWatcher(), [...wobble, at(300, 60, speed: 10)], stops, current: 'a'), ['a']);
  });

  test('losing the signal across town is not standing still', () {
    expect(drive(StopWatcher(), [at(5, 0), at(900, 1200)], stops, current: 'a'), isEmpty);
  });

  test('going back to a stop left on purpose asks again', () {
    final watcher = StopWatcher();
    final visit = [at(5, 0), at(7, 60), at(300, 90, speed: 10)];
    expect(drive(watcher, visit, stops, current: 'a'), ['a']);
    expect(drive(watcher, [at(5, 200), at(7, 260), at(300, 290, speed: 10)], stops, current: 'b'), ['a']);
  });

  group('the way to the next stop', () {
    test('fills as the van gets closer, and starts again for the next one', () {
      final leg = LegProgress();
      expect(leg.update('a', 1000), 0);
      expect(leg.update('a', 250), 0.75);
      expect(leg.update('a', 0), 1);
      expect(leg.update('b', 600), 0);
    });

    test('a detour holds it back rather than sending it below nothing', () {
      final leg = LegProgress()..update('a', 500);
      expect(leg.update('a', 2000), 0);
      expect(leg.update('a', 1000), 0.5);
    });
  });
}
