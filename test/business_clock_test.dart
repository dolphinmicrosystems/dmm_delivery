import 'package:dmm_delivery/models/route_assignment.dart';
import 'package:dmm_delivery/models/run_time.dart';
import 'package:dmm_delivery/util/business_clock.dart';
import 'package:flutter_test/flutter_test.dart';

// 9:00 am Tuesday 13 Oct in Dunedin (NZDT, UTC+13) is 10:00 am Monday 12 Oct
// in Honolulu (UTC-10).
final moment = DateTime.utc(2026, 10, 12, 20);

void main() {
  tearDown(() => BusinessClock.use(null));

  test('with no zone set it is the phone clock, exactly as before', () {
    expect(BusinessClock.zoneName, isNull);
    expect(BusinessClock.local(moment), moment.toLocal());
    expect(BusinessClock.at(2026, 10, 12, 5), DateTime(2026, 10, 12, 5));
  });

  test('days and hours follow the business zone, wherever the phone is', () {
    expect(BusinessClock.use('Pacific/Honolulu'), isTrue);
    expect(BusinessClock.dayOf(moment), DateTime(2026, 10, 12));
    expect(moment.onBusinessClock.hour, 10);

    BusinessClock.use('Pacific/Auckland');
    expect(BusinessClock.dayOf(moment), DateTime(2026, 10, 13));
    expect(moment.onBusinessClock.hour, 9);
  });

  test('at() is the real moment in the business zone, and rolls days over', () {
    BusinessClock.use('Pacific/Honolulu');
    expect(BusinessClock.at(2026, 10, 12, 5).toUtc(), DateTime.utc(2026, 10, 12, 15));
    expect(BusinessClock.dayOf(BusinessClock.at(2026, 10, 31 + 1, 12)), DateTime(2026, 11, 1));
    expect(BusinessClock.startOf(DateTime(2026, 10, 12)).toUtc(), DateTime.utc(2026, 10, 12, 10));
  });

  test('a blank or unknown zone goes back to the phone clock', () {
    BusinessClock.use('Pacific/Honolulu');
    expect(BusinessClock.use('Mars/Olympus'), isTrue);
    expect(BusinessClock.zoneName, isNull);
    BusinessClock.use('Pacific/Honolulu');
    BusinessClock.use('  ');
    expect(BusinessClock.zoneName, isNull);
  });

  test('setting the same zone again is not a change', () {
    BusinessClock.use('Pacific/Chatham');
    expect(BusinessClock.use(' Pacific/Chatham '), isFalse);
  });

  group('a business in Honolulu', () {
    setUp(() => BusinessClock.use('Pacific/Honolulu'));

    final regular = RouteAssignment(
      roundKey: 'run3',
      effectiveFrom: DateTime.utc(2026, 9, 1),
      driverUid: 'sonia',
      driverName: 'Sonia',
    );

    test('a one-day cover holds for its own day there, not the phone\'s', () {
      // Saved as midnight 12 Oct in Honolulu: already 11 pm on the 12th in
      // New Zealand, so a phone there used to file it under the wrong day.
      final cover = RouteAssignment(
        roundKey: 'run3',
        effectiveFrom: BusinessClock.startOf(DateTime(2026, 10, 12)),
        driverUid: 'pawan',
        driverName: 'Pawan',
        oneDay: true,
      );
      final rows = [regular, cover];

      expect(RouteAssignment.activeAt(rows, BusinessClock.at(2026, 10, 12, 12))?.driverUid, 'pawan');
      expect(RouteAssignment.activeAt(rows, BusinessClock.at(2026, 10, 13, 12))?.driverUid, 'sonia');
    });

    test('weekdays are the business\'s weekdays', () {
      final weekends = RouteAssignment(
        roundKey: 'run3',
        effectiveFrom: DateTime.utc(2026, 9, 1),
        driverUid: 'pawan',
        weekdays: const [6, 7],
      );
      // 8 pm Saturday 17 Oct in Honolulu is already Sunday in New Zealand -
      // a weekend either way; 8 pm Sunday is Monday in New Zealand.
      expect(weekends.appliesOn(BusinessClock.at(2026, 10, 18, 20)), isTrue);
      expect(weekends.appliesOn(BusinessClock.at(2026, 10, 19, 1)), isFalse);
    });

    test('a start time has passed by the business clock', () {
      final now = BusinessClock.at(2026, 10, 12, 5, 30);
      expect(startHasPassed(DateTime(2026, 10, 12), '05:00', now), isTrue);
      expect(startHasPassed(DateTime(2026, 10, 12), '06:00', now), isFalse);
    });
  });
}
