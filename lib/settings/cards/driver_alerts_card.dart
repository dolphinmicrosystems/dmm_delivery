import 'package:flutter/material.dart';

import '../settings_store.dart';
import 'switch_setting_card.dart';

/// The owner's alerts about their drivers, each this person's own choice
/// (user_settings), not the business's: another owner of the same business
/// keeps theirs.
class DriverAlertsCard extends StatelessWidget {
  const DriverAlertsCard({super.key, required this.settings});

  final SettingsStore settings;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SwitchSettingCard(
          title: 'Drivers opening the app',
          subtitle: 'Any driver, after 30 minutes or more away.',
          value: settings.driverPresenceAlerts(),
          onChanged: settings.setDriverPresenceAlerts,
          what: 'presence alerts',
        ),
        const SizedBox(height: 8),
        SwitchSettingCard(
          title: 'Late and stopped runs',
          subtitle: 'Late to start, running behind, or no signal.',
          value: settings.lateStartAlerts(),
          onChanged: settings.setLateStartAlerts,
          what: 'late start alerts',
        ),
      ],
    );
  }
}
