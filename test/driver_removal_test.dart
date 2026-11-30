import 'package:dmm_delivery/models/driver_removal.dart';
import 'package:dmm_delivery/models/route_assignment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 30, 10);
  const names = {'r1': 'Run 3', 'r2': 'South'};

  List<String> blocking(List<RouteAssignment> rows, {String? uid = 'ana'}) =>
      DriverRemoval.routesInTheWay(driverUid: uid, assignments: rows, routeNames: names, now: now);

  test('a driver with a regular route cannot be removed', () {
    final rows = [
      RouteAssignment(roundKey: 'r1', effectiveFrom: DateTime(2026, 11, 20), driverUid: 'ana'),
    ];
    expect(blocking(rows), ['Run 3']);
  });

  test('a driver on certain weekdays only still counts', () {
    final rows = [
      RouteAssignment(
        roundKey: 'r1',
        effectiveFrom: DateTime(2026, 11, 18),
        driverUid: 'ana',
        weekdays: [6, 7],
      ),
    ];
    expect(blocking(rows), ['Run 3']);
  });

  test('a single day booked from today on counts; a past one does not', () {
    expect(blocking([
      RouteAssignment(roundKey: 'r2', effectiveFrom: DateTime(2026, 12, 3), driverUid: 'ana', oneDay: true),
    ]), ['South']);
    expect(blocking([
      RouteAssignment(roundKey: 'r2', effectiveFrom: DateTime(2026, 11, 20), driverUid: 'ana', oneDay: true),
    ]), isEmpty);
  });

  test('a route handed over to them from a later date counts', () {
    final rows = [
      RouteAssignment(roundKey: 'r1', effectiveFrom: DateTime(2026, 11, 1), driverUid: 'ben'),
      RouteAssignment(roundKey: 'r1', effectiveFrom: DateTime(2026, 12, 7), driverUid: 'ana'),
    ];
    expect(blocking(rows), ['Run 3']);
  });

  test('a route already given to someone else does not count', () {
    final rows = [
      RouteAssignment(roundKey: 'r1', effectiveFrom: DateTime(2026, 11, 1), driverUid: 'ana'),
      RouteAssignment(roundKey: 'r1', effectiveFrom: DateTime(2026, 11, 25), driverUid: 'ben'),
    ];
    expect(blocking(rows), isEmpty);
  });

  test('a deleted route does not count', () {
    final rows = [RouteAssignment(roundKey: 'gone', effectiveFrom: DateTime(2026, 11, 1), driverUid: 'ana')];
    expect(blocking(rows), isEmpty);
  });

  test('someone who never signed in has nothing in the way', () {
    expect(blocking(const [], uid: null), isEmpty);
  });

  test('the message names every route and says what to do', () {
    final m = DriverRemoval.blockedMessage('Sonia', ['Run 3', 'South']);
    expect(m, contains('• Run 3\n• South'));
    expect(m, contains("open Sonia's page"));
  });
}
