import 'run_stop.dart';

/// The stops on a route card (`circuits.stops_summary`), in route order: the
/// route as last confirmed, which a driver may read for every route of their
/// business. It has who, where, what to deliver, the instructions and the
/// drop-off photo, but no phone, order number or pin.
class RouteCardStops {
  RouteCardStops.of(Map<String, dynamic> card)
    : entries = [
        for (final raw in (card['stops_summary'] as List?) ?? const [])
          if (raw is Map) Map<String, dynamic>.from(raw),
      ]..sort((a, b) => ((a['seq_order'] as num?) ?? 0).compareTo((b['seq_order'] as num?) ?? 0));

  final List<Map<String, dynamic>> entries;

  /// A card's entry has no id of its own. The address isn't enough: two
  /// orders can go to one door.
  String idAt(int index) => '${entries[index]['address_key']}-$index';

  int indexOf(String id) => [for (var i = 0; i < entries.length; i++) idAt(i)].indexOf(id);

  /// For searching. Their location means nothing (RunStop.searchable).
  List<RunStop> get searchable => [
    for (final (index, entry) in entries.indexed) RunStop.searchable(idAt(index), entry),
  ];
}
