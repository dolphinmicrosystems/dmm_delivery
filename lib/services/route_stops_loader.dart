import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/run_stop.dart';
import '../models/stop_search.dart';
import '../util/app_log.dart';

/// Every route's current stops, for the owner's search over all routes. (The
/// driver's, DriverSearchRoute, reads their own runs here too.)
///
/// Read from each route's latest run rather than its route card: the card has
/// no phone or order number, and its entries can't be opened - these carry the
/// stop's own id.
abstract final class RouteStopsLoader {
  static Future<List<RouteStops>> load(String ownerUid) async {
    // The same order as the Routes tab, so equal matches read the same way.
    final circuits = await FirebaseFirestore.instance
        .collection('circuits')
        .where('owner_uid', isEqualTo: ownerUid)
        .orderBy('updated_at', descending: true)
        .get();
    return Future.wait([for (final doc in circuits.docs) _route(doc.id, doc.data())]);
  }

  static Future<RouteStops> _route(String roundKey, Map<String, dynamic> circuit) async {
    final name = circuit['round'] as String? ?? 'Route', day = circuit['sheet_date'] as String?;
    final runId = circuit['latest_run_id'] as String?;
    if (runId == null) return RouteStops(roundKey: roundKey, name: name, day: day, stops: const []);
    return ofRun(runId, roundKey: roundKey, name: name, day: day);
  }

  /// One run's stops, each with its own document's id.
  static Future<RouteStops> ofRun(
    String runId, {
    required String roundKey,
    required String name,
    String? day,
  }) async {
    try {
      final docs = await FirebaseFirestore.instance
          .collection('delivery_run')
          .doc(runId)
          .collection('delivery_stop')
          .orderBy('seq_order')
          .get();
      final live = [for (final doc in docs.docs) if (doc.data()['excluded'] != true) doc];
      bool pinned(QueryDocumentSnapshot<Map<String, dynamic>> doc) => RunStop.fromDoc(doc) != null;
      return RouteStops(
        roundKey: roundKey,
        name: name,
        day: day,
        // Numbered as the route screen numbers them: stops without a pin last.
        stops: [
          for (final doc in [...live.where(pinned), ...live.where((doc) => !pinned(doc))])
            RunStop.searchable(doc.id, doc.data()),
        ],
      );
    } on FirebaseException catch (error, stack) {
      // One unreadable route must not hide the others; the search says so.
      AppLog.owner.error('route stops read failed', error, stack, {'roundKey': roundKey});
      return RouteStops(roundKey: roundKey, name: name, day: day, stops: const [], loaded: false);
    }
  }
}
