import 'package:flutter/material.dart';

import '../models/driver_stats.dart';
import '../models/route_card_stops.dart';
import '../models/run_listing.dart';
import '../models/stop_search.dart';
import '../services/route_stops_loader.dart';
import '../state/auth_state.dart';
import '../util/app_log.dart';
import '../util/business_clock.dart';
import '../widgets/stop_search_delegate.dart';
import 'driver_data.dart';
import 'driver_navigation.dart';
import 'driver_route_screen.dart';
import 'driver_schedule.dart';

/// One route as the driver's search covers it.
class DriverSearchRoute {
  const DriverSearchRoute({required this.roundKey, required this.name, this.card, this.route});

  final String roundKey;
  final String name;

  /// The driver's next day on it, today first: the run when its sheet exists,
  /// else the booking.
  final DriverRunCard? card;

  /// It is one of their regular routes, now or from a later date.
  final DriverRoute? route;

  /// False for a colleague's route, or one nobody drives. Those can be looked
  /// up, never started.
  bool get mine => card != null || route != null;

  /// Every route of the business: the driver's own first, soonest day first,
  /// then the rest by name. Pure, tested in test/driver_search_test.dart.
  static List<DriverSearchRoute> all({
    required String driverUid,
    required DriverData data,
    required DateTime now,
  }) {
    final days = DriverSchedule.build(
      driverUid: driverUid,
      runs: data.runs,
      assignments: data.assignments,
      routeNames: data.routeNames,
      now: now,
    );
    final cards = <String, DriverRunCard>{};
    for (final card in [...?days[RunPhase.today], ...?days[RunPhase.upcoming]]) {
      cards.putIfAbsent(card.run?.roundKey ?? card.booking!.roundKey, () => card);
    }
    final routes = <String, DriverRoute>{};
    for (final route in DriverSchedule.routes(
      driverUid: driverUid,
      assignments: data.assignments,
      routeNames: data.routeNames,
      now: now,
    )) {
      routes.putIfAbsent(route.roundKey, () => route);
    }

    final byName = data.routeNames.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final own = {...cards.keys, ...routes.keys};
    return [
      for (final key in own)
        if (data.routeNames[key] case final name?)
          DriverSearchRoute(roundKey: key, name: name, card: cards[key], route: routes[key]),
      for (final entry in byName)
        if (!own.contains(entry.key)) DriverSearchRoute(roundKey: entry.key, name: entry.value),
    ];
  }

  /// Their own run is read stop by stop, as they can open it: with the phone
  /// and order numbers. Every other route comes from its card, already here.
  Future<RouteStops> stops(DriverData data, DateTime now) {
    final run = card?.run;
    if (run != null) {
      final day = card?.day;
      return RouteStopsLoader.ofRun(
        run.id,
        roundKey: roundKey,
        name: name,
        day: day == null ? null : relativeDayLabel(day, now),
      );
    }
    final onCard = data.routeCards[roundKey] ?? const <String, dynamic>{};
    return Future.value(
      RouteStops(
        roundKey: roundKey,
        name: name,
        day: onCard['sheet_date'] as String?,
        note: mine ? null : 'not your route',
        stops: RouteCardStops.of(onCard).searchable,
      ),
    );
  }
}

/// The driver's search over every route, from the top bar and the Routes tab.
/// Lands on their run when they have one on that route, else on the route as
/// planned, with the stop picked open.
Future<void> findOnDriverRoutes(BuildContext context, AuthState authState, DriverData data) async {
  final uid = authState.user?.uid;
  if (uid == null) return;
  final now = BusinessClock.now();
  final routes = DriverSearchRoute.all(driverUid: uid, data: data, now: now);
  final pick = await searchAllRoutes(
    context,
    () => Future.wait([for (final route in routes) route.stops(data, now)]),
    covers:
        'customer, street, product, instructions or route name - '
        'and on your own runs, by phone or order number',
  );
  if (pick == null || !context.mounted) return;
  final found = routes.firstWhere((route) => route.roundKey == pick.route.roundKey);
  final stopId = pick.stop?.id;
  AppLog.auth('driver found on a route', {'roundKey': found.roundKey, 'mine': found.mine, 'stopId': stopId});

  final vehicle = data.vehicle?.description;
  final startToday = DriverSchedule.scheduledToday(uid, data.assignments, found.roundKey, now);
  if (found.card case final card?) {
    openDriverCard(context, authState, card, vehicle: vehicle, canStartToday: startToday, openStopId: stopId);
  } else if (found.route case final route?) {
    openDriverRoute(
      context,
      route,
      authState: authState,
      vehicle: vehicle,
      canStartToday: startToday,
      openStopId: stopId,
    );
  } else {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DriverRouteScreen(
          roundKey: found.roundKey,
          routeName: found.name,
          mine: false,
          openStopId: stopId,
        ),
      ),
    );
  }
}
