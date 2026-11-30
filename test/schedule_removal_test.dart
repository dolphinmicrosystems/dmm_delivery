import 'package:dmm_delivery/models/route_assignment.dart';
import 'package:dmm_delivery/widgets/schedule_run_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

// Monday 30 November 2026, 11:23 pm: tonight's 8 pm start has gone, so the
// sheet opens on tomorrow.
final now = DateTime(2026, 11, 30, 23, 23);
final today = DateTime(2026, 11, 30);
final tomorrow = DateTime(2026, 12, 1);

RouteAssignment sonia({bool oneDay = false}) => RouteAssignment(
  roundKey: 'r',
  effectiveFrom: oneDay ? today : DateTime(2026, 11, 1),
  driverUid: 'sonia',
  driverName: 'Sonia',
  oneDay: oneDay,
);

void main() {
  test("removing a today-only booking clears today, not tomorrow", () {
    final removal = removalDay(
      current: sonia(oneDay: true), chosenDate: tomorrow, dateChosen: false, oneDay: false, now: now);
    expect(removal.date, today);
    expect(removal.oneDay, isTrue);
  });

  test('removing a regular driver takes effect from today', () {
    final removal = removalDay(
      current: sonia(), chosenDate: tomorrow, dateChosen: false, oneDay: false, now: now);
    expect(removal.date, today);
    expect(removal.oneDay, isFalse);
  });

  test('and the new row actually beats the booking today', () {
    final booking = sonia(oneDay: true);
    final removal = removalDay(current: booking, chosenDate: tomorrow, dateChosen: false, oneDay: false, now: now);
    final row = RouteAssignment(
      roundKey: 'r', effectiveFrom: removal.date, oneDay: removal.oneDay, createdAt: now);
    final rows = [
      RouteAssignment(
        roundKey: 'r', effectiveFrom: today, driverUid: 'sonia', oneDay: true,
        createdAt: DateTime(2026, 11, 30, 9)),
      row,
    ];
    expect(RouteAssignment.activeAt(rows, now)?.driverUid, isNull);
  });

  test('a day the owner picked is kept', () {
    final later = DateTime(2026, 12, 7);
    final removal = removalDay(
      current: sonia(oneDay: true), chosenDate: later, dateChosen: true, oneDay: false, now: now);
    expect(removal.date, later);
    expect(removal.oneDay, isFalse);
  });

  test('"this day only" keeps the sheet\'s day', () {
    final removal = removalDay(current: sonia(), chosenDate: tomorrow, dateChosen: false, oneDay: true, now: now);
    expect(removal.date, tomorrow);
    expect(removal.oneDay, isTrue);
  });
}
