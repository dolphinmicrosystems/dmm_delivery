import 'package:flutter/material.dart';

import '../models/auto_deliver.dart';
import '../services/business_profile_store.dart';
import '../state/auth_state.dart';
import '../theme/app_colors.dart';
import '../widgets/section_label.dart';
import 'cards/auto_deliver_card.dart';
import 'cards/reminder_card.dart';
import 'cards/save_setting.dart';
import 'cards/switch_setting_card.dart';
import 'settings_store.dart';
import '../util/app_log.dart';
import '../util/app_version.dart';

/// The driver's settings, from their menu. Smaller than the owner's
/// SettingsScreen: when to be reminded of a run, the voice while driving, and
/// how far around a stop others are marked with it.
class DriverSettingsScreen extends StatelessWidget {
  const DriverSettingsScreen({super.key, required this.authState});

  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsStore(authState);
    final ownerUid = authState.ownerUid;
    return Scaffold(
      backgroundColor: AppColors.surfaceMuted,
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionLabel('Reminders'),
          const SizedBox(height: 8),
          ReminderCard(settings: settings),
          const SizedBox(height: 24),
          const SectionLabel('Driving'),
          const SizedBox(height: 8),
          SwitchSettingCard(
            title: 'Voice prompts',
            subtitle: 'Speaks the next stop, and what to deliver as you get close. '
                'Also a mute button while driving.',
            value: settings.voicePrompts(),
            onChanged: settings.setVoicePrompts,
            what: 'voice prompts',
          ),
          if (ownerUid != null) ...[
            const SizedBox(height: 12),
            StreamBuilder(
              stream: BusinessProfileStore(ownerUid).watch(),
              builder: (context, business) => StreamBuilder(
                stream: settings.autoDeliverMeters(),
                builder: (context, own) {
                  final error = business.error ?? own.error;
                  if (error != null) AppLog.auth.error('nearby stops stream failed', error);
                  // An unset distance is null data, so hasData can't say it loaded.
                  final loaded = business.hasData && own.connectionState == ConnectionState.active;
                  return AutoDeliverCard(
                    subtitle:
                        'When you drive away from a stop without marking it, unmarked stops within this '
                        'distance of it are marked delivered too. You are always asked first.',
                    meters: own.data,
                    business: AutoDeliver.resolve(business: business.data?.autoDeliverMeters),
                    onChanged: loaded && !own.hasError
                        ? (meters) =>
                              saveSetting(context, 'nearby stops', () => settings.setAutoDeliverMeters(meters))
                        : null,
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 24),
          const AppVersionText(),
        ],
      ),
    );
  }
}
