import 'package:flutter/material.dart';

import '../notifications/notification_permission_banner.dart';
import '../state/auth_state.dart';
import '../widgets/blue_dot_app_bar.dart';
import 'driver_data.dart';
import 'driver_home_screen.dart';
import 'driver_load_screen.dart';
import 'driver_menu_drawer.dart';
import 'driver_presence.dart';
import 'driver_routes_screen.dart';
import 'driver_runs_screen.dart';
import 'driver_search.dart';

/// Everything a driver sees once signed in: four tabs - Home (the run live now, or the next one), Runs (Upcoming /
/// Today / Past), Load (what to put on the truck) and Routes.
///
/// Replaces the original prototype's mock tabs (Orders / Active / Earnings),
/// which showed made-up jobs and earnings to real drivers. All three tabs read the
/// same live data (DriverDataBuilder), gathered once here.
///
/// Being open is being online (DriverPresenceTracker): there is no switch.
class DriverShell extends StatefulWidget {
  const DriverShell({super.key, required this.authState});

  final AuthState authState;

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> {
  int _tab = 0;

  /// As last streamed, for the search in the app bar - which sits outside the
  /// streams.
  DriverData? _data;

  void _search() {
    final data = _data;
    if (data == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your routes are still loading. Try again in a moment.')),
      );
      return;
    }
    findOnDriverRoutes(context, widget.authState, data);
  }

  @override
  Widget build(BuildContext context) {
    final scaffold = Scaffold(
      backgroundColor: Colors.white,
      appBar: BlueDotAppBar(
        ownerUid: widget.authState.ownerUid,
        actions: [
          IconButton(
            tooltip: 'Search every route',
            icon: const Icon(Icons.search_rounded),
            onPressed: _search,
          ),
          // Flutter adds this itself only when a bar has no actions.
          const EndDrawerButton(),
        ],
      ),
      endDrawer: DriverMenuDrawer(authState: widget.authState),
      body: Column(
        children: [
          const NotificationPermissionBanner(),
          Expanded(
            child: DriverDataBuilder(
              authState: widget.authState,
              builder: (context, data) {
                _data = data;
                return IndexedStack(
                  index: _tab,
                  children: [
                    DriverHomeScreen(authState: widget.authState, data: data),
                    DriverRunsScreen(authState: widget.authState, data: data),
                    DriverLoadScreen(authState: widget.authState, data: data),
                    DriverRoutesScreen(authState: widget.authState, data: data),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_rounded), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.local_shipping_outlined), label: 'Runs'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Load'),
          NavigationDestination(icon: Icon(Icons.alt_route_rounded), label: 'Routes'),
        ],
      ),
    );
    final uid = widget.authState.user?.uid, ownerUid = widget.authState.ownerUid;
    if (uid == null || ownerUid == null) return scaffold;
    return DriverPresenceTracker(uid: uid, ownerUid: ownerUid, child: scaffold);
  }
}
