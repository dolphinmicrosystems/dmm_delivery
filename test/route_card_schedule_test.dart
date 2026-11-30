import 'package:dmm_delivery/models/route_assignment.dart';
import 'package:dmm_delivery/models/route_card_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

// Monday 30 November 2026, 10 am.
final now = DateTime(2026, 11, 30, 10);

RouteAssignment row(
  String? driver,
  DateTime from, {
  String? start,
  String? end,
  bool oneDay = false,
  List<int>? weekdays,
  bool off = false,
  DateTime? created,
}) => RouteAssignment(
  roundKey: 'r',
  effectiveFrom: from,
  driverUid: driver,
  driverName: driver,
  startTime: start,
  endTime: end,
  oneDay: oneDay,
  weekdays: weekdays,
  off: off,
  createdAt: created,
);

void main() {
  test('a regular driver shows the whole window and which days', () {
    final s = RouteCardSchedule.of([row('Sonia', DateTime(2026, 11, 1), start: '20:00', end: '22:45')], now);
    expect(s.who, 'Sonia · 8:00 pm - 10:45 pm');
    expect(s.when, 'Every day');
    expect(s.assigned, isTrue);
  });

  test('weekday routes say which weekdays', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 11, 1), start: '21:00', weekdays: [1, 2, 3, 4, 5]),
    ], now);
    expect(s.when, 'Weekdays');
  });

  test('a booking for today only says so, and who has it after', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 11, 1), start: '05:00', end: '07:00'),
      row('Ana', DateTime(2026, 11, 30), oneDay: true, start: '06:00', end: '08:00'),
    ], now);
    expect(s.who, 'Ana · 6:00 am - 8:00 am');
    expect(s.when, 'Today only · then Sonia');
  });

  test('a one-day booking on a route nobody else drives is just today', () {
    final rows = [row('Ana', DateTime(2026, 11, 30), oneDay: true, start: '06:00')];
    expect(RouteCardSchedule.of(rows, now).when, 'Today only');
  });

  test('the day after a one-day booking, the route is unassigned again', () {
    final rows = [row('Ana', DateTime(2026, 11, 30), oneDay: true, start: '06:00')];
    final tomorrow = RouteCardSchedule.of(rows, DateTime(2026, 12, 1, 0, 1));
    expect(tomorrow.who, 'No driver assigned');
    expect(tomorrow.assigned, isFalse);
  });

  test('a handover coming up is named with its day', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 11, 1), start: '05:00'),
      row('Ana', DateTime(2026, 12, 7), start: '05:00'),
    ], now);
    expect(s.who, 'Sonia · 5:00 am');
    expect(s.when, 'Every day · Ana from Mon 7 Dec');
  });

  test('a route taken off its driver later says their last run', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 11, 1)),
      row(null, DateTime(2026, 12, 2)),
    ], now);
    expect(s.when, 'Every day · last run Tomorrow');
  });

  test('nobody today: the next run with a driver, not a warning', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 11, 1), start: '21:00', end: '23:30', weekdays: [2]),
    ], now);
    expect(s.who, 'Sonia · 9:00 pm - 11:30 pm');
    expect(s.when, 'Tue · next run Tomorrow');
    expect(s.assigned, isTrue);
  });

  test('a one-off booked later shows its day', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 12, 4), start: '20:00', end: '23:59', oneDay: true),
    ], now);
    expect(s.who, 'Sonia · 8:00 pm - 11:59 pm');
    expect(s.when, 'Fri 4 Dec only');
  });

  test('a day the route does not run shows the next one', () {
    final s = RouteCardSchedule.of([
      row('Sonia', DateTime(2026, 11, 1), weekdays: [6, 7]),
      row(null, DateTime(2026, 11, 1), weekdays: [1, 2, 3, 4, 5], off: true),
    ], now);
    expect(s.who, 'Sonia');
    expect(s.when, 'Weekends · next run Sat 5 Dec');
  });

  test('nobody at all', () {
    final s = RouteCardSchedule.of(const [], now);
    expect(s.who, 'No driver assigned');
    expect(s.when, isNull);
  });
}
