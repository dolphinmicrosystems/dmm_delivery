import 'package:flutter/material.dart';

import '../models/run_stop.dart';
import '../models/stop_search.dart';
import '../theme/app_colors.dart';
import 'route_preview_map.dart';
import 'section_label.dart';

/// Opens a search over a run's stops and returns the chosen stop's index, or
/// null if the owner backed out. [notOnMap] are the run's stops without a pin:
/// they are driven last, so they follow [stops] in the numbering and in the
/// index returned.
///
/// Shared by the review screen and the confirmed route screen; each decides
/// what "take me to it" means (scroll the list, open the stop's sheet), and
/// both call the pin out on the map.
Future<int?> searchForStop(
  BuildContext context,
  List<RunStop> stops, {
  List<RunStop> notOnMap = const [],
}) => showSearch<int?>(context: context, delegate: _StopSearchDelegate(stops, notOnMap));

/// Where a search across every route ended: a route, and the stop on it unless
/// the route itself was picked.
typedef RoutePick = ({RouteStops route, RunStop? stop});

/// One search over every route's stops, as [load] reads them. Read once per
/// opening, so typing costs nothing. [covers] finishes "Search by ...": what
/// the stops it loads can be found by.
Future<RoutePick?> searchAllRoutes(
  BuildContext context,
  Future<List<RouteStops>> Function() load, {
  String covers = 'customer, street, phone, order number, product, instructions or route name',
}) => showSearch<RoutePick?>(context: context, delegate: _RouteSearchDelegate(load, covers));

/// What opens a search: looks like the field it leads to, and says what it
/// covers. A bare magnifier in the top bar was easy to miss.
class StopSearchBar extends StatelessWidget {
  const StopSearchBar({super.key, required this.label, required this.onTap, this.inset = 16});

  static const double height = 56;

  final String label;
  final VoidCallback? onTap;

  /// Space either side; none where the list around it already has its own.
  final double inset;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: EdgeInsets.fromLTRB(inset, 4, inset, 8),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.hairline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, size: 20, color: AppColors.inkMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, color: AppColors.inkMuted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _count(int n, String what) => '$n $what${n == 1 ? '' : 's'}';

abstract class _SearchDelegate<T> extends SearchDelegate<T?> {
  _SearchDelegate({required String hint})
    : super(searchFieldLabel: hint, keyboardType: TextInputType.text, textInputAction: TextInputAction.search);

  @override
  List<Widget> buildActions(BuildContext context) => [
    if (query.isNotEmpty)
      IconButton(tooltip: 'Clear', icon: const Icon(Icons.close_rounded), onPressed: () => query = ''),
  ];

  @override
  Widget buildLeading(BuildContext context) =>
      IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: () => close(context, null));

  // Results update as the owner types - there is no separate "submit" step
  // worth waiting for on a list this size.
  @override
  Widget buildSuggestions(BuildContext context) => results(context);

  @override
  Widget buildResults(BuildContext context) => results(context);

  Widget results(BuildContext context);
}

class _StopSearchDelegate extends _SearchDelegate<int> {
  _StopSearchDelegate(this.stops, this.notOnMap) : super(hint: 'Customer, street, phone, order…');

  final List<RunStop> stops;
  final List<RunStop> notOnMap;

  @override
  Widget results(BuildContext context) {
    final all = [...stops, ...notOnMap];
    if (query.trim().isEmpty) {
      return _Hint(
        '${all.length} stops. Search by customer, street, phone, order number, product or instructions.',
      );
    }
    final matches = searchStops(all, query);
    if (matches.isEmpty) return _Hint('No stop matches “${query.trim()}”.');

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: matches.length,
      separatorBuilder: (_, _) => const _ResultDivider(),
      itemBuilder: (context, i) {
        final match = matches[i];
        return _StopResult(
          stop: match.stop,
          position: match.index + 1,
          why: match.why,
          where: match.index >= stops.length ? 'Not on the map' : null,
          onTap: () => close(context, match.index),
        );
      },
    );
  }
}

class _RouteSearchDelegate extends _SearchDelegate<RoutePick> {
  _RouteSearchDelegate(this.load, this.covers) : super(hint: 'Customer, street, product…');

  final Future<List<RouteStops>> Function() load;
  final String covers;
  late final _routes = ValueNotifier(load());

  @override
  Widget results(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _routes,
      builder: (context, routes, _) => FutureBuilder<List<RouteStops>>(
        future: routes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Hint("Couldn't load your routes. Check your connection."),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextButton(onPressed: () => _routes.value = load(), child: const Text('Try again')),
                ),
              ],
            );
          }
          return _matches(context, snapshot.data!);
        },
      ),
    );
  }

  Widget _matches(BuildContext context, List<RouteStops> routes) {
    final unread = [for (final route in routes) if (!route.loaded) route.name];
    final missing = unread.isEmpty ? null : _Hint("Couldn't search ${unread.join(', ')}.");
    if (query.trim().isEmpty) {
      final stops = routes.fold(0, (sum, route) => sum + route.stops.length);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Hint('${_count(stops, 'stop')} on ${_count(routes.length, 'route')}. Search by $covers.'),
          ?missing,
        ],
      );
    }

    final found = searchRoutes(routes, query);
    if (found.routes.isEmpty && found.stops.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_Hint('Nothing on any route matches “${query.trim()}”.'), ?missing],
      );
    }
    return CustomScrollView(
      slivers: [
        if (missing != null) SliverToBoxAdapter(child: missing),
        if (found.routes.isNotEmpty) ...[
          const _Heading('Routes'),
          SliverList.list(
            children: [
              for (final route in found.routes)
                ListTile(
                  leading: const Icon(Icons.alt_route_rounded, color: AppColors.brand),
                  title: Text(route.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    [_count(route.stops.length, 'stop'), ?route.day, ?route.note].join(' · '),
                    style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
                  ),
                  onTap: () => close(context, (route: route, stop: null)),
                ),
            ],
          ),
        ],
        if (found.stops.isNotEmpty) ...[
          _Heading('Stops (${found.stops.length})'),
          SliverList.separated(
            itemCount: found.stops.length,
            separatorBuilder: (_, _) => const _ResultDivider(),
            itemBuilder: (context, i) {
              final match = found.stops[i];
              return _StopResult(
                stop: match.stop,
                position: match.index + 1,
                why: match.why,
                where: [
                  match.route.name,
                  'stop ${match.index + 1} of ${match.route.stops.length}',
                  ?match.route.note,
                ].join(' · '),
                onTap: () => close(context, (route: match.route, stop: match.stop)),
              );
            },
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
      ],
    );
  }
}

/// One stop found: who, where, what it gets, and - when what was typed isn't
/// any of those - what matched.
class _StopResult extends StatelessWidget {
  const _StopResult({
    required this.stop,
    required this.position,
    required this.onTap,
    this.why,
    this.where,
  });

  final RunStop stop;
  final int position;
  final VoidCallback onTap;
  final String? why;
  final String? where;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 12, color: AppColors.inkMuted);
    return ListTile(
      leading: StopPin(number: position, compact: true),
      title: Text(
        stop.customerName.isEmpty ? stop.address : stop.customerName,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(stop.address, style: muted),
          if (stop.itemsSummary.isNotEmpty) Text(stop.itemsSummary, style: muted),
          if (why case final why?)
            Text(
              why,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          if (where case final where?)
            Text(
              where,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.brandDark),
            ),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _ResultDivider extends StatelessWidget {
  const _ResultDivider();

  @override
  Widget build(BuildContext context) => const Divider(height: 1, indent: 60, color: AppColors.hairline);
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 4), child: SectionLabel(text)),
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      child: Text(text, style: const TextStyle(color: AppColors.inkMuted)),
    );
  }
}
