import 'package:flutter/material.dart';

import '../models/run_listing.dart';
import '../state/auth_state.dart';
import '../util/business_clock.dart';
import 'driver_route_screen.dart';
import 'driver_run_screen.dart';
import 'driver_schedule.dart';
import 'driving/driving_screen.dart';

/// Opens what a driver's card stands for: the day's run when its run sheet
/// exists (DriverRunScreen), else the route as planned (DriverRouteScreen).
/// Every card the driver sees opens - none is a dead end. [openStopId] is the
/// stop to open on it, picked in a search.
void openDriverCard(
  BuildContext context,
  AuthState authState,
  DriverRunCard card, {
  String? vehicle,
  bool canStartToday = false,
  String? openStopId,
}) {
  final run = card.run;
  final past = run != null && run.phase(BusinessClock.now()) == RunPhase.past;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => run != null
          ? DriverRunScreen(
              authState: authState,
              runId: run.id,
              routeName: card.routeName,
              startTime: card.start,
              endTime: card.end,
              // History doesn't record which vehicle was used.
              vehicle: past ? null : vehicle,
              openStopId: openStopId,
            )
          : DriverRouteScreen(
              roundKey: card.booking!.roundKey,
              routeName: card.routeName,
              startTime: card.start,
              endTime: card.end,
              vehicle: vehicle,
              authState: authState,
              canStartToday: canStartToday,
              openStopId: openStopId,
            ),
    ),
  );
}

/// Opens one of the driver's routes as planned - with "Start this route
/// today" when [canStartToday].
void openDriverRoute(
  BuildContext context,
  DriverRoute route, {
  required AuthState authState,
  String? vehicle,
  bool canStartToday = false,
  String? openStopId,
}) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => DriverRouteScreen(
        roundKey: route.roundKey,
        routeName: route.name,
        startTime: route.startTime,
        endTime: route.endTime,
        vehicle: vehicle,
        authState: authState,
        canStartToday: canStartToday,
        openStopId: openStopId,
      ),
    ),
  );
}

/// Opens the driving screen for [card]'s run: the map following the van,
/// Arrived, the photo, Delivered.
void openDriving(BuildContext context, AuthState authState, DriverRunCard card, {String? vehicle}) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => DrivingScreen(
        authState: authState,
        runId: card.run!.id,
        routeName: card.routeName,
        startTime: card.start,
        endTime: card.end,
        vehicle: vehicle,
      ),
    ),
  );
}

/// Whether [card] is a run that can be driven now: today's, or one already
/// under way, and not finished.
bool canDrive(DriverRunCard card, DateTime now) {
  final run = card.run;
  if (run == null) return false;
  final phase = run.phase(now);
  return phase == RunPhase.today && run.finished == null;
}
