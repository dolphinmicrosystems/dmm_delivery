import 'run_stop.dart';

/// Finding one stop in a run of sixty, or across every route.
///
/// Every word typed has to appear somewhere on the stop - customer, address,
/// product, order number, docket, phone or instructions - so "orari 18" finds
/// 18 Orari Street and "toyota service" finds the service lounge rather than
/// every Toyota. Case and punctuation are ignored: "mitre10" finds "Mitre 10".
///
/// Ranked so the stop the owner most likely means comes first: a customer
/// name that starts with the query, then one that contains it, then a match
/// anywhere else, then one only its instructions explain. Within a rank,
/// route order - which is how the owner thinks about the run.
///
/// Pure, so it is tested directly (test/stop_search_test.dart) rather than
/// through a screen that needs Firebase to build.
List<StopMatch> searchStops(List<RunStop> stops, String query) {
  final words = _words(query);
  if (words.isEmpty) return const [];

  final matches = <({StopMatch match, int rank})>[];
  for (var i = 0; i < stops.length; i++) {
    final found = _match(stops[i], words);
    if (found != null) matches.add((match: (stop: stops[i], index: i, why: found.why), rank: found.rank));
  }
  matches.sort((a, b) => a.rank != b.rank ? a.rank.compareTo(b.rank) : a.match.index.compareTo(b.match.index));
  return [for (final entry in matches) entry.match];
}

/// A stop found, and its position in the list searched. [why] is set when
/// what was typed isn't on the result's face: "Order 122000".
typedef StopMatch = ({RunStop stop, int index, String? why});

/// One route as it stands now: its latest confirmed sheet's stops, in order.
class RouteStops {
  const RouteStops({
    required this.roundKey,
    required this.name,
    required this.stops,
    this.day,
    this.note,
    this.loaded = true,
  });

  final String roundKey;
  final String name;
  final List<RunStop> stops;

  /// The day its stops are for: "Today", or as the sheet prints it.
  final String? day;

  /// Said beside the route's name on every result: "not your route".
  final String? note;

  /// False when its stops couldn't be read. Said on screen: "no match" would
  /// otherwise claim this route had been searched.
  final bool loaded;
}

typedef RouteStopMatch = ({RouteStops route, RunStop stop, int index, String? why});

/// Search over every route at once: the routes whose own name matches, and the
/// stops, best match first whichever route they are on.
///
/// A word may name the route instead of the stop ("run 3 toyota"), which ranks
/// below stops that match on every word themselves.
({List<RouteStops> routes, List<RouteStopMatch> stops}) searchRoutes(List<RouteStops> routes, String query) {
  final words = _words(query);
  if (words.isEmpty) return (routes: const [], stops: const []);

  final named = <RouteStops>[];
  final found = <({RouteStopMatch match, int rank, int route})>[];
  for (var r = 0; r < routes.length; r++) {
    final route = routes[r];
    final onStop = [for (final word in words) if (!_has(route.name, word)) word];
    if (onStop.isEmpty) named.add(route);
    for (var i = 0; i < route.stops.length; i++) {
      final stop = route.stops[i];
      var hit = _match(stop, words);
      if (hit == null && onStop.isNotEmpty && onStop.length < words.length) {
        final partly = _match(stop, onStop);
        if (partly != null) hit = (rank: partly.rank + _viaRouteName, why: partly.why);
      }
      if (hit == null) continue;
      found.add((match: (route: route, stop: stop, index: i, why: hit.why), rank: hit.rank, route: r));
    }
  }
  found.sort((a, b) {
    if (a.rank != b.rank) return a.rank.compareTo(b.rank);
    return a.route != b.route ? a.route.compareTo(b.route) : a.match.index.compareTo(b.match.index);
  });
  return (routes: named, stops: [for (final entry in found) entry.match]);
}

const _viaRouteName = 10;

({int rank, String? why})? _match(RunStop stop, List<String> words) {
  final onFace = [stop.customerName, stop.address, for (final item in stop.items) item.product];
  final behind = {'Order': stop.orderNumber, 'Docket': stop.docket, 'Phone': stop.phone};
  final note = stop.instructions?.trim();

  final reasons = <String>{};
  var onlyInNote = false;
  for (final word in words) {
    if (onFace.any((text) => _has(text, word))) continue;
    final field = behind.entries.where((entry) => _has(entry.value, word)).firstOrNull;
    if (field != null) {
      reasons.add('${field.key} ${field.value}');
    } else if (_has(note, word)) {
      reasons.add('Note: $note');
      onlyInNote = true;
    } else {
      return null;
    }
  }

  final name = _compact(stop.customerName), phrase = words.join();
  final rank = onlyInNote ? 3 : (name.startsWith(phrase) ? 0 : (name.contains(phrase) ? 1 : 2));
  return (rank: rank, why: reasons.isEmpty ? null : reasons.join(' · '));
}

List<String> _words(String query) => _normalise(query).split(' ').where((word) => word.isNotEmpty).toList();

/// Compared with the spaces taken out as well, so "mitre10" still finds
/// "Mitre 10" and "0274" finds "027 4...".
bool _has(String? text, String word) =>
    text != null && (_normalise(text).contains(word) || _compact(text).contains(word));

String _compact(String text) => _normalise(text).replaceAll(' ', '');

String _normalise(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
