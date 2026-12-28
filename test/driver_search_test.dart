import 'package:dmm_delivery/driver/driver_data.dart';
import 'package:dmm_delivery/driver/driver_search.dart';
import 'package:dmm_delivery/models/route_assignment.dart';
import 'package:dmm_delivery/models/route_card_stops.dart';
import 'package:dmm_delivery/models/run_listing.dart';
import 'package:dmm_delivery/models/stop_search.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 10, 5, 9); // Monday 5 Oct, 9 am
final longAgo = DateTime(2026, 9, 1);

RouteAssignment row(String route, String driver, DateTime from, {bool oneDay = false}) =>
    RouteAssignment(
      roundKey: route,
      effectiveFrom: from,
      driverUid: driver,
      createdAt: from,
      startTime: '05:00',
      oneDay: oneDay,
    );

RunListing run(String route, String date, {DateTime? completed}) => RunListing.fromMap('$route-$date', {
  'round_key': route,
  'delivery_date': date,
  'stop_count': 2,
  'completed_at': completed,
});

Map<String, dynamic> stop(int seq, String key, String name, {String? instructions}) => {
  'seq_order': seq,
  'address_key': key,
  'customer_name': name,
  'address': '$seq Example Street',
  'instructions': instructions,
  'items': [
    {'code': '70', 'product': '2 L Light Blue', 'quantity': 2, 'crates': 0, 'loose': 0},
  ],
};

DriverData data({List<RunListing> runs = const [], List<RouteAssignment> rows = const []}) => DriverData(
  runs: runs,
  assignments: rows,
  routeNames: const {'south': 'South Runsheet', 'run3': 'Run 3', 'hill': 'Hill Loop', 'bay': 'Bay Loop'},
  routeCards: {
    'hill': {
      'sheet_date': '02/10/2026',
      // As stored: not always in order.
      'stops_summary': [
        stop(1, 'k2', 'Hill Top Dairy'),
        stop(0, 'k1', 'Corner Cafe', instructions: 'Side gate'),
        stop(2, 'k1', 'Corner Cafe'), // a second order to the same door
      ],
    },
  },
);

List<DriverSearchRoute> all(DriverData data) => DriverSearchRoute.all(driverUid: 'ana', data: data, now: now);

void main() {
  test('every route is covered: their own first, soonest day first, then the rest by name', () {
    final routes = all(
      data(
        runs: [run('south', '05/10/2026')],
        rows: [
          row('south', 'ana', longAgo),
          row('run3', 'ana', DateTime(2026, 10, 7), oneDay: true),
          row('bay', 'ben', longAgo),
        ],
      ),
    );

    expect([for (final r in routes) r.name], ['South Runsheet', 'Run 3', 'Bay Loop', 'Hill Loop']);
    expect([for (final r in routes) r.mine], [true, true, false, false]);
  });

  test("today's run is what opens, not a later day; a day without a sheet is a booking", () {
    final routes = all(
      data(
        runs: [run('south', '06/10/2026'), run('south', '05/10/2026')],
        rows: [row('south', 'ana', longAgo), row('run3', 'ana', DateTime(2026, 10, 7), oneDay: true)],
      ),
    );

    expect(routes[0].card!.run!.id, 'south-05/10/2026');
    expect((routes[1].card!.run, routes[1].card!.booking!.roundKey), (null, 'run3'));
  });

  test('a finished run gives way to the next day on the route', () {
    final routes = all(
      data(
        runs: [run('south', '05/10/2026', completed: DateTime(2026, 10, 5, 7))],
        rows: [row('south', 'ana', longAgo)],
      ),
    );

    expect(routes.first.card!.run, isNull);
    expect(routes.first.card!.day, DateTime(2026, 10, 6));
  });

  test('a driver with no route yet can still search them all', () {
    final routes = all(data());
    expect(routes, hasLength(4));
    expect(routes.every((r) => !r.mine), isTrue);
  });

  test("a colleague's route is searched from its card, and says it isn't theirs", () async {
    final d = data();
    final hill = await all(d).firstWhere((r) => r.roundKey == 'hill').stops(d, now);

    expect([for (final s in hill.stops) s.customerName], ['Corner Cafe', 'Hill Top Dairy', 'Corner Cafe']);
    expect((hill.note, hill.day), ('not your route', '02/10/2026'));
    final found = searchRoutes([hill], 'side gate').stops.single;
    expect((found.stop.customerName, found.index), ('Corner Cafe', 0));
    expect(searchRoutes([hill], 'light blue').stops, hasLength(3));
  });

  test('the stop picked is the one opened, even with two orders at one door', () {
    final card = RouteCardStops.of(data().routeCards['hill']!);
    final second = card.searchable[2];
    expect(second.id, isNot(card.searchable[0].id));
    expect(card.indexOf(second.id), 2);
    expect(card.indexOf('gone-9'), -1);
    expect(RouteCardStops.of(const {}).entries, isEmpty);
  });
}
