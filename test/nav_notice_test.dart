import 'package:dmm_delivery/driver/driving/background_navigation.dart';
import 'package:dmm_delivery/driver/driving/nav_notice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 10, 16, 15, 50);

  test('with directions: the next turn, then the stop, distance and arrival', () {
    final notice = NavNotice.of(
      stopName: 'Corner Cafe',
      number: 3,
      total: 73,
      now: now,
      metersToTurn: 310,
      instruction: 'Turn left onto\nGordon Rd',
      roadMeters: 4000,
      roadTime: const Duration(minutes: 8),
    );

    expect(notice.title, '300 m · Turn left onto Gordon Rd');
    expect(notice.text, 'Corner Cafe · 4.0 km · arrive 3:58 pm');
  });

  test('without a route: the stop, how far and which way', () {
    final notice = NavNotice.of(
      stopName: 'Corner Cafe',
      number: 3,
      total: 73,
      now: now,
      straightMeters: 1200,
      direction: 'north-east',
    );

    expect(notice, const NavNotice('Next: Corner Cafe', '1.2 km north-east · Stop 3 of 73'));
  });

  test('no position yet: just the stop', () {
    final notice = NavNotice.of(stopName: 'Corner Cafe', number: 1, total: 5, now: now);
    expect(notice, const NavNotice('Next: Corner Cafe', 'Stop 1 of 5'));
  });

  test('at the stop: what to deliver, over any directions', () {
    final notice = NavNotice.of(
      stopName: 'Corner Cafe',
      number: 3,
      total: 73,
      now: now,
      atStop: true,
      items: '2 × Trim 2L',
      metersToTurn: 20,
      instruction: 'Arrive at Corner Cafe',
    );

    expect(notice, const NavNotice('At Corner Cafe', 'Stop 3 of 73 · 2 × Trim 2L'));
  });

  group('notification updates', () {
    const shown = NavNotice('300 m · Turn left onto Gordon Rd', 'Corner Cafe · 4.0 km');
    final at = DateTime(2026, 10, 16, 15, 50);

    test('the first one, and a new instruction, go at once', () {
      expect(BackgroundNavigation.shouldUpdate(null, null, shown, at), isTrue);
      const next = NavNotice('300 m · Turn right onto Main Rd', 'Corner Cafe · 3.5 km');
      expect(BackgroundNavigation.shouldUpdate(shown, at, next, at.add(const Duration(milliseconds: 100))), isTrue);
    });

    test('the same instruction counting down waits for the gap; an identical one never goes', () {
      const closer = NavNotice('250 m · Turn left onto Gordon Rd', 'Corner Cafe · 3.9 km');
      expect(BackgroundNavigation.shouldUpdate(shown, at, closer, at.add(const Duration(milliseconds: 500))), isFalse);
      expect(BackgroundNavigation.shouldUpdate(shown, at, closer, at.add(const Duration(seconds: 2))), isTrue);
      expect(BackgroundNavigation.shouldUpdate(shown, at, shown, at.add(const Duration(minutes: 1))), isFalse);
    });
  });
}
