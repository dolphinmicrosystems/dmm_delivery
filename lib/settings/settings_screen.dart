import 'package:flutter/material.dart';

import '../models/auto_deliver.dart';
import '../services/business_profile_store.dart';
import '../state/auth_state.dart';
import '../theme/app_colors.dart';
import '../widgets/section_label.dart';
import 'cards/account_card.dart';
import 'cards/auto_deliver_card.dart';
import 'cards/business_card.dart';
import 'cards/driver_alerts_card.dart';
import 'cards/each_driver_alerts_card.dart';
import 'cards/invitation_deadline_card.dart';
import 'cards/save_setting.dart';
import 'cards/stop_time_card.dart';
import 'cards/switch_setting_card.dart';
import 'settings_store.dart';
import '../util/app_log.dart';
import '../util/app_version.dart';

/// Reached from the owner's hamburger menu: their account, and every setting,
/// one card each (`cards/`), grouped under a label. The settings themselves
/// are read and written by [SettingsStore], including each driver's alerts
/// (also on that driver's page). The driver roster is not here: it is the
/// Drivers tab.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.authState});

  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsStore(authState);
    final ownerUid = authState.ownerUid;
    final business = ownerUid == null ? null : BusinessProfileStore(ownerUid);
    return Scaffold(
      backgroundColor: AppColors.surfaceMuted,
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AccountCard(authState: authState),
          const SizedBox(height: 24),
          if (business != null) ...[
            const SectionLabel('Business'),
            const SizedBox(height: 8),
            BusinessCard(store: business),
            const SizedBox(height: 24),
            const SectionLabel('Deliveries'),
            const SizedBox(height: 8),
            SwitchSettingCard(
              title: 'Photo at every stop',
              subtitle:
                  'Drivers must take a photo to mark a stop delivered. Driving away without marking '
                  'a stop asks for the photo instead of confirming it by itself.',
              value: business.watch().map((profile) => profile.requirePhoto),
              onChanged: business.setRequirePhoto,
              what: 'photo at every stop',
            ),
            const SizedBox(height: 12),
            StreamBuilder(
              stream: business.watch(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  AppLog.owner.error('nearby stops stream failed', snapshot.error, snapshot.stackTrace);
                }
                return AutoDeliverCard(
                  subtitle:
                      'When a driver drives away from a stop without marking it, unmarked stops within this '
                      'distance of it are marked delivered too. A driver can choose their own in their Settings.',
                  meters: AutoDeliver.resolve(business: snapshot.data?.autoDeliverMeters),
                  onChanged: snapshot.hasData
                      ? (meters) => saveSetting(
                          context,
                          'nearby stops',
                          () => business.setAutoDeliverMeters(meters ?? AutoDeliver.fallbackMeters),
                        )
                      : null,
                );
              },
            ),
            const SizedBox(height: 24),
          ],
          const SectionLabel('Notifications'),
          const SizedBox(height: 8),
          DriverAlertsCard(settings: settings),
          const SizedBox(height: 24),
          const SectionLabel('Each driver'),
          const SizedBox(height: 8),
          EachDriverAlertsCard(authState: authState, settings: settings),
          const SizedBox(height: 24),
          const SectionLabel('Delivery times'),
          const SizedBox(height: 8),
          StopTimeCard(settings: settings),
          const SizedBox(height: 24),
          const SectionLabel('Driver invitations'),
          const SizedBox(height: 8),
          InvitationDeadlineCard(settings: settings),
          const SizedBox(height: 24),
          const AppVersionText(),
        ],
      ),
    );
  }
}
