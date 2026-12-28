import 'package:dmm_delivery/models/run_stop.dart';
import 'package:dmm_delivery/models/stop_search.dart';
import 'package:dmm_delivery/widgets/stop_search_delegate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

RunStop _stop(
  String name,
  String address, {
  String? order,
  String? phone,
  String? instructions,
  List<String> products = const [],
}) => RunStop(
      id: name,
      seqOrder: 0,
      customerName: name,
      address: address,
      location: const LatLng(-45.88, 170.50),
      orderNumber: order,
      phone: phone,
      instructions: instructions,
      items: [
        for (final product in products) StopItem(code: '80', product: product, quantity: 1, crates: 0, loose: 0),
      ],
    );

// Customers and addresses from the South Runsheet, in route order.
final _run = [
  _stop('Cooke Howlison Toyota', '500 Andersons Bay Road, South Dunedin', order: '122000'),
  _stop('Cooke Howlison Toyota Service Lounge', '500 Andersons Bay Road, South Dunedin'),
  _stop('Otago Glass', '18 Orari Street, South Dunedin', products: ['1 L Trim Milk']),
  _stop('Wood Solutions', '5 Orari Street, South Dunedin'),
  _stop('Mitre 10 Mega Dunedin', '20 Timaru Street, South Dunedin', phone: '027 455 1234'),
  _stop('Toyota Parts Direct', '9 Orari Street, South Dunedin'),
];

List<String> _names(String query) => [for (final m in searchStops(_run, query)) m.stop.customerName];

void main() {
  test('an empty query finds nothing rather than everything', () {
    expect(searchStops(_run, '   '), isEmpty);
  });

  test('matches customer names regardless of case', () {
    expect(_names('otago glass'), ['Otago Glass']);
  });

  test('every word must match, so a street and a number narrow to one stop', () {
    expect(_names('orari 18'), ['Otago Glass']);
    expect(_names('orari'), ['Otago Glass', 'Wood Solutions', 'Toyota Parts Direct']);
  });

  test('extra words narrow a common name', () {
    expect(_names('toyota service'), ['Cooke Howlison Toyota Service Lounge']);
  });

  test('a name that starts with the query ranks first, then route order', () {
    expect(_names('toyota'), ['Toyota Parts Direct', 'Cooke Howlison Toyota', 'Cooke Howlison Toyota Service Lounge']);
  });

  test('finds by order number, phone and product', () {
    expect(_names('122000'), ['Cooke Howlison Toyota']);
    expect(_names('0274551234'), ['Mitre 10 Mega Dunedin']);
    expect(_names('trim milk'), ['Otago Glass']);
  });

  test('ignores spacing and punctuation', () {
    expect(_names('mitre10'), ['Mitre 10 Mega Dunedin']);
  });

  test('reports each match with its position in the route', () {
    final match = searchStops(_run, 'wood').single;
    expect(match.index, 3);
  });

  testWidgets('picking a result returns that stop\'s position in the route', (tester) async {
    int? picked = -1;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await searchForStop(context, _run),
            child: const Text('search'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'wood');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wood Solutions'));
    await tester.pumpAndSettle();

    expect(picked, 3);
  });

  testWidgets('backing out returns nothing', (tester) async {
    int? picked = -1;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await searchForStop(context, _run),
            child: const Text('search'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('search'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(picked, isNull);
  });

  test('a stop the map could not pin is still searchable, products and all', () {
    // A route card entry: no lat/lng, items as the sheet listed them.
    final unpinned = RunStop.searchable('k-0', {
      'customer_name': 'Hill Top Cafe',
      'address': '3 Kaikorai Valley Road, Dunedin',
      'items': [
        {'code': '80', 'product': '2 L Standard Milk', 'quantity': 4, 'crates': 0, 'loose': 4},
      ],
    });
    final found = searchStops([..._run, unpinned], 'standard milk');
    expect([for (final m in found) m.stop.customerName], ['Hill Top Cafe']);
    expect(RunStop.fromData('k-0', {'customer_name': 'Hill Top Cafe'}), isNull);
  });

  test('says what matched when it is not on the face of the result', () {
    expect(searchStops(_run, '122000').single.why, 'Order 122000');
    expect(searchStops(_run, '0274551234').single.why, 'Phone 027 455 1234');
    expect(searchStops(_run, 'orari 18').single.why, isNull);
  });

  test("finds by the owner's instructions, after stops that match by name", () {
    final run = [
      _stop('Wood Solutions', '5 Orari Street', instructions: 'Leave at the side gate'),
      _stop('Gate Pa Motors', '7 Orari Street'),
    ];
    final found = searchStops(run, 'gate');
    expect([for (final m in found) m.stop.customerName], ['Gate Pa Motors', 'Wood Solutions']);
    expect(found.last.why, 'Note: Leave at the side gate');
  });

  test('two numbers side by side are not read as one', () {
    final run = [_stop('Corner Cafe', '1 Example Street', order: '12', phone: '345')];
    expect(searchStops(run, '1234'), isEmpty);
  });

  testWidgets('a stop without a pin is found too, numbered after the rest', (tester) async {
    int? picked;
    final lost = _stop('Green Island Landfill', 'Green Island Landfill');
    await _open(tester, (context) async => picked = await searchForStop(context, _run, notOnMap: [lost]));
    await tester.enterText(find.byType(TextField), 'landfill');
    await tester.pumpAndSettle();
    expect(find.text('Not on the map'), findsOneWidget);
    await tester.tap(find.text('Not on the map'));
    await tester.pumpAndSettle();
    expect(picked, _run.length);
  });

  group('every route at once', () {
    final south = RouteStops(roundKey: 'south', name: 'Run 3', day: '16/10/2026', stops: _run);
    final north = RouteStops(
      roundKey: 'north',
      name: 'North Loop',
      stops: [
        _stop('Opoho Dairy', '3 Signal Hill Road'),
        _stop('Toyota North', '1 North Road', phone: '021 555 000'),
      ],
    );
    final both = [south, north];
    List<String> stops(String query) => [
      for (final m in searchRoutes(both, query).stops) '${m.route.name}: ${m.stop.customerName}',
    ];

    test('the best match comes first, whichever route it is on', () {
      expect(stops('toyota'), [
        'Run 3: Toyota Parts Direct',
        'North Loop: Toyota North',
        'Run 3: Cooke Howlison Toyota',
        'Run 3: Cooke Howlison Toyota Service Lounge',
      ]);
      expect(stops('021555000'), ['North Loop: Toyota North']);
    });

    test('the route can be part of the question', () {
      expect(stops('run 3 wood'), ['Run 3: Wood Solutions']);
      // "north" is on the stop itself, so that match is first either way.
      expect(stops('toyota north'), ['North Loop: Toyota North']);
    });

    test("a route's own name finds the route, not all its stops", () {
      final found = searchRoutes(both, 'run 3');
      expect([for (final route in found.routes) route.roundKey], ['south']);
      expect(found.stops, isEmpty);
      expect(searchRoutes(both, '  ').routes, isEmpty);
    });

    testWidgets('picking a stop says which route to open, and which stop on it', (tester) async {
      RoutePick? picked;
      await _open(tester, (context) async => picked = await searchAllRoutes(context, () async => both));
      expect(find.textContaining('8 stops on 2 routes'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'opoho');
      await tester.pumpAndSettle();
      expect(find.text('North Loop · stop 1 of 2'), findsOneWidget);
      await tester.tap(find.text('Opoho Dairy'));
      await tester.pumpAndSettle();
      expect((picked!.route.roundKey, picked!.stop!.id), ('north', 'Opoho Dairy'));
    });

    testWidgets('picking a route opens it at no stop in particular', (tester) async {
      RoutePick? picked;
      await _open(tester, (context) async => picked = await searchAllRoutes(context, () async => both));
      await tester.enterText(find.byType(TextField), 'north loop');
      await tester.pumpAndSettle();
      await tester.tap(find.text('North Loop'));
      await tester.pumpAndSettle();
      expect((picked!.route.roundKey, picked!.stop), ('north', null));
    });

    testWidgets('a route that could not be read is named, never passed off as no match', (tester) async {
      const unread = RouteStops(roundKey: 'west', name: 'West Run', stops: [], loaded: false);
      await _open(tester, (context) => searchAllRoutes(context, () async => [south, unread]));
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('Nothing on any route matches “zzz”.'), findsOneWidget);
      expect(find.text("Couldn't search West Run."), findsOneWidget);
    });

    testWidgets('offline says so and can be tried again', (tester) async {
      var tries = 0;
      await _open(
        tester,
        (context) => searchAllRoutes(context, () async => ++tries == 1 ? throw StateError('offline') : both),
      );
      expect(find.textContaining("Couldn't load your routes"), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.textContaining('8 stops on 2 routes'), findsOneWidget);
    });
  });
}

/// Pumps a screen whose search bar runs [search], and taps it.
Future<void> _open(WidgetTester tester, Future<void> Function(BuildContext) search) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => StopSearchBar(label: 'Search 6 stops', onTap: () => search(context)),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Search 6 stops'));
  await tester.pumpAndSettle();
}
