import 'route_assignment.dart';

/// Whether a driver can be removed yet, decided from the schedule.
///
/// A driver who is still scheduled can't be removed: their routes would go
/// on naming someone who can no longer sign in, so the runs would go out
/// with nobody able to drive them, and nothing would say so until a run
/// was missed. The owner hands the routes to someone else first.
class DriverRemoval {
  const DriverRemoval._();

  /// The names of the routes [driverUid] still drives or is booked on, one
  /// entry per route, in name order. Empty means they can be removed.
  ///
  /// The same rule as their own page's Schedule section
  /// ([RouteAssignment.routesFor]): regular routes in force, handovers to
  /// them from a later date, and single days from today on. Routes that have
  /// been deleted ([routeNames] has no entry) don't count: nothing runs on
  /// them any more.
  static List<String> routesInTheWay({
    required String? driverUid,
    required Iterable<RouteAssignment> assignments,
    required Map<String, String> routeNames,
    required DateTime now,
  }) {
    // Never signed in: no uid, so nothing could have been assigned to them.
    if (driverUid == null) return const [];
    final live = assignments.where((a) => routeNames.containsKey(a.roundKey));
    final routes = RouteAssignment.routesFor(driverUid, live, now);
    final keys = {...routes.current, for (final a in routes.upcoming) a.roundKey};
    return [for (final key in keys) routeNames[key]!]..sort();
  }

  /// What the owner is told when [routes] stand in the way.
  static String blockedMessage(String driverName, List<String> routes) {
    final list = routes.map((r) => '• $r').join('\n');
    final these = routes.length == 1 ? 'this route' : 'these routes';
    return '$driverName is still scheduled on $these:\n$list\n\n'
        'Give ${routes.length == 1 ? 'it' : 'them'} to another driver first: open $driverName\'s page, '
        'then under Schedule tap ⋮ on each one to take it off them.';
  }
}
