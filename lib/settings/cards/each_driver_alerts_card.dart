import 'package:flutter/material.dart';

import '../../models/driver_invitation.dart';
import '../../state/auth_state.dart';
import '../../theme/app_colors.dart';
import '../../util/app_log.dart';
import '../../widgets/surface_card.dart';
import '../settings_store.dart';
import 'save_setting.dart';

/// The per-driver notification choices, all in Settings: for each driver,
/// "Live track" and "Opens the app". The same switches (the same
/// user_settings fields) are on each driver's page; these are the owner's own,
/// not the business's.
class EachDriverAlertsCard extends StatelessWidget {
  const EachDriverAlertsCard({super.key, required this.authState, required this.settings});

  final AuthState authState;
  final SettingsStore settings;

  /// Drivers who can be tracked: signed in, not removed, drivers rather than
  /// owners, by name.
  static List<DriverInvitation> trackable(Iterable<DriverInvitation> invitations) =>
      invitations
          .where(
            (i) =>
                i.status == InvitationStatus.accepted &&
                !i.isOwnerInvite &&
                (i.acceptedUid ?? '').isNotEmpty,
          )
          .toList()
        ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: authState.invitations(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          AppLog.owner.error('drivers for settings failed', snapshot.error, snapshot.stackTrace);
        }
        final now = DateTime.now();
        final drivers = trackable([
          for (final doc in snapshot.data?.docs ?? const []) DriverInvitation.fromDoc(doc, now: now),
        ]);
        if (!snapshot.hasData) return const SizedBox.shrink();
        if (drivers.isEmpty) {
          return const SurfaceCard(
            padding: EdgeInsets.all(16),
            child: Text(
              'Once a driver has signed in, you can choose here to live track them and to hear when they '
              'open the app.',
              style: TextStyle(fontSize: 13, color: AppColors.inkMuted, height: 1.4),
            ),
          );
        }
        return SurfaceCard(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.only(right: 8, bottom: 4),
                child: Text(
                  'Live track: a live notification while they drive, and one for each stop delivered. '
                  'Opens the app: a notification when they open it after half an hour or more away.',
                  style: TextStyle(fontSize: 12, color: AppColors.inkMuted, height: 1.35),
                ),
              ),
              for (final driver in drivers) ...[
                const Divider(height: 16, color: AppColors.hairline),
                Text(driver.displayName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                _DriverSwitch(
                  label: 'Live track',
                  value: settings.liveTrackFor(driver.acceptedUid!),
                  onChanged: (on) => settings.setLiveTrackFor(driver.acceptedUid!, on),
                  what: 'live tracking',
                ),
                _DriverSwitch(
                  label: 'Opens the app',
                  value: settings.presenceAlertFor(driver.acceptedUid!),
                  onChanged: (on) => settings.setPresenceAlertFor(driver.acceptedUid!, on),
                  what: 'driver presence alert',
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _DriverSwitch extends StatelessWidget {
  const _DriverSwitch({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.what,
  });

  final String label;
  final Stream<bool> value;
  final Future<void> Function(bool on) onChanged;
  final String what;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: value,
      builder: (context, snapshot) {
        if (snapshot.hasError) AppLog.owner.error('$what stream failed', snapshot.error, snapshot.stackTrace);
        return SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          value: snapshot.data ?? false,
          onChanged: snapshot.hasData ? (on) => saveSetting(context, what, () => onChanged(on)) : null,
          title: Text(label, style: const TextStyle(fontSize: 13)),
        );
      },
    );
  }
}
