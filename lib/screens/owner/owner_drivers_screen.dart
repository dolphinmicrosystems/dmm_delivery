import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../models/driver_invitation.dart';
import '../../models/driver_presence_status.dart';
import '../../models/driver_removal.dart';
import '../../models/route_assignment.dart';
import '../../services/driver_access_api.dart';
import '../../services/driver_inviter.dart';
import '../../settings/settings_store.dart';
import '../../state/auth_state.dart';
import '../../theme/app_colors.dart';
import '../../util/app_log.dart';
import '../../util/business_clock.dart';
import '../../widgets/pill_badge.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/section_label.dart';
import '../../widgets/surface_card.dart';
import 'driver_detail_screen.dart';

/// The Drivers tab: the roster - invite, resend, rename, remove and restore.
/// How long an invitation stays open is a setting, and lives in Settings.
///
/// A body, not a Scaffold - it is one of the owner shell's tabs, which hosts
/// the header, menu and bottom bar once for all of them. It used to be the
/// bulk of the Settings screen, two taps deep behind the menu, for the thing
/// an owner manages most after routes.
class OwnerDriversScreen extends StatelessWidget {
  const OwnerDriversScreen({super.key, required this.authState});

  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        const SectionLabel('Drivers'),
        const SizedBox(height: 8),
        PrimaryButton(
          label: 'Register driver',
          icon: Icons.person_add_alt_1_rounded,
          onPressed: () => showInviteDriverDialog(context, authState),
        ),
        const SizedBox(height: 16),
        _DriverList(authState: authState),
      ],
    );
  }
}

/// Only ever invites a **driver**. Each owner is a separate business, so
/// minting another owner is creating a company rather than adding a
/// colleague - that is Blue Dot's decision, and its mechanism is the
/// OWNER_EMAILS allowlist in Terraform, unreachable from any session here.
/// `firestore.rules` enforces it too: a client write may only say `rider`.
///
/// Shared by this screen's "Register driver" button and the Owner home
/// "Invite riders" quick action - the same invitation, reached from the two
/// places an owner looks for it.
///
/// There is no link and nothing for the driver to click. The invitation
/// document authorises the address on its next Google sign-in, so the email
/// is a courtesy: an owner can invite someone and tell them in person, and
/// acceptance works identically. The dialog says as much, because "invite
/// sent" otherwise implies something is in flight that has to arrive.
void showInviteDriverDialog(BuildContext context, AuthState authState) {
  showDialog<void>(
    context: context,
    builder: (_) => _InviteDriverDialog(authState: authState),
  );
}

class _InviteDriverDialog extends StatefulWidget {
  const _InviteDriverDialog({required this.authState});

  final AuthState authState;

  @override
  State<_InviteDriverDialog> createState() => _InviteDriverDialogState();
}

class _InviteDriverDialogState extends State<_InviteDriverDialog> {
  final _emailController = TextEditingController();
  final _nameController = TextEditingController();
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _emailController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit(int ttlDays) async {
    final emailError = InviteForm.emailError(_emailController.text);
    final nameError = InviteForm.nameError(_nameController.text);
    if (emailError != null || nameError != null) {
      setState(() => _error = emailError ?? nameError);
      return;
    }

    setState(() {
      _error = null;
      _sending = true;
    });

    try {
      await DriverInviter.invite(
        email: _emailController.text,
        ownerUid: widget.authState.user!.uid,
        ttlDays: ttlDays,
        name: InviteForm.nameToSubmit(_nameController.text),
      );
      if (mounted) Navigator.pop(context);
    } on FirebaseException catch (error, stack) {
      AppLog.owner.error('driver invite failed', error, stack);
      if (mounted) {
        setState(() {
          _error = DriverInviter.errorMessage(error);
          _sending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // The validity is read live rather than passed in, so the dialog quotes
    // the window the owner set moments ago on the screen behind it.
    return StreamBuilder<int>(
      stream: SettingsStore(widget.authState).invitationTtlDays(),
      builder: (context, snapshot) {
        final ttlDays = snapshot.data ?? InvitationTtl.fallback;

        return AlertDialog(
          // Scrolls so the keyboard can never squeeze it into an overflow.
          scrollable: true,
          title: const Text('Register driver'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _emailController,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Driver\'s Gmail address'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Their name (optional)',
                  // Without a name the roster row is an email address, which
                  // tells the owner nothing about who they invited until the
                  // driver signs in and Google supplies one.
                  helperText: 'Shown in your driver list straight away',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'They accept by signing in to the app with that Google account. '
                'Valid for ${InvitationTtl.label(ttlDays)}.',
                style: const TextStyle(fontSize: 12, color: AppColors.inkMuted, height: 1.4),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: _sending ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: _sending ? null : () => _submit(ttlDays),
              child: Text(_sending ? 'Sending…' : 'Send invite'),
            ),
          ],
        );
      },
    );
  }
}

/// The roster: everyone invited, whatever state they are in.
///
/// One list rather than a filtered one. An owner looking here is asking "who
/// drives for me and is anything stuck?", and the answer to the second half
/// lives entirely in the rows a filtered list would have hidden.
class _DriverList extends StatelessWidget {
  const _DriverList({required this.authState});

  final AuthState authState;

  @override
  Widget build(BuildContext context) {
    // Who has the app open right now (DriverPresence), for the dot and the
    // "Online now" / "Last seen" line on each row. Optional: if it fails to
    // load, the roster still shows, just without it.
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('driver_presence')
          .where('owner_uid', isEqualTo: authState.ownerUid)
          .snapshots(),
      builder: (context, presenceSnap) {
        if (presenceSnap.hasError) {
          AppLog.owner.error('presence stream failed', presenceSnap.error, presenceSnap.stackTrace);
        }
        final presence = {
          for (final doc in presenceSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
            doc.id: DriverPresenceStatus.fromMap(doc.data()),
        };
        return _roster(context, presence);
      },
    );
  }

  Widget _roster(BuildContext context, Map<String, DriverPresenceStatus> presence) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: authState.invitations(),
      builder: (context, snapshot) {
        // Same trap as the circuits stream: a rules rejection would
        // otherwise render as the benign "No drivers yet" empty state.
        if (snapshot.hasError) {
          AppLog.owner.error('invitations stream failed', snapshot.error, snapshot.stackTrace);
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
          );
        }

        // One clock for the whole list, taken once per build: rows computed
        // against slightly different `now`s could disagree about which side
        // of midnight an expiry falls on.
        final now = BusinessClock.now();
        final invitations = [
          for (final doc in snapshot.data?.docs ?? const []) DriverInvitation.fromDoc(doc, now: now),
        ]..sort(DriverInvitation.compare);

        AppLog.owner('invitations snapshot', {
          'total': invitations.length,
          'expired': invitations.where((i) => i.status == InvitationStatus.expired).length,
        });

        // Split rather than sorted-to-the-bottom. Former staff are a different
        // question from current ones, and a roster that runs straight from
        // "Active driver" into "Removed" invites the owner to act on a row
        // that no longer means anything.
        bool isOnline(DriverInvitation i) =>
            i.status == InvitationStatus.accepted && (presence[i.acceptedUid]?.online ?? false);
        // Online drivers first; otherwise the roster's own order.
        final working = invitations.where((i) => !i.isRemoved).toList()
          ..sort((a, b) {
            final byOnline = (isOnline(b) ? 1 : 0) - (isOnline(a) ? 1 : 0);
            return byOnline != 0 ? byOnline : DriverInvitation.compare(a, b);
          });
        final drivers = working.where((i) => i.status == InvitationStatus.accepted && !i.isOwnerInvite);
        final onlineCount = drivers.where(isOnline).length;
        final removed = invitations.where((i) => i.isRemoved).toList();

        if (invitations.isEmpty) {
          return const SurfaceCard(
            padding: EdgeInsets.all(16),
            child: Text(
              'No drivers yet. Register one, and they appear here as soon as you invite '
              'them — the row becomes active once they sign in.',
              style: TextStyle(color: AppColors.inkMuted, fontSize: 13),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (working.isEmpty)
              const SurfaceCard(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Nobody drives for you at the moment. Everyone you have invited has been '
                  'removed — restore one below, or invite somebody new.',
                  style: TextStyle(color: AppColors.inkMuted, fontSize: 13),
                ),
              )
            else ...[
              if (drivers.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Row(
                    children: [
                      const _PresenceDot(online: true, size: 9),
                      const SizedBox(width: 6),
                      Text(
                        '$onlineCount online',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(width: 14),
                      const _PresenceDot(online: false, size: 9),
                      const SizedBox(width: 6),
                      Text(
                        '${drivers.length - onlineCount} offline',
                        style: const TextStyle(fontSize: 12.5, color: AppColors.inkMuted, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              SurfaceCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final invitation in working)
                      _DriverRow(
                        invitation: invitation,
                        authState: authState,
                        presence: invitation.status == InvitationStatus.accepted
                            ? (presence[invitation.acceptedUid] ?? DriverPresenceStatus.unknown)
                            : null,
                      ),
                  ],
                ),
              ),
            ],
            // Kept on screen rather than tidied away: nothing is deleted, the
            // rounds these people drove still point at them, and restoring
            // somebody is the only way they get back in.
            if (removed.isNotEmpty) ...[
              const SizedBox(height: 20),
              const SectionLabel('Removed'),
              const SizedBox(height: 8),
              SurfaceCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final invitation in removed)
                      _DriverRow(invitation: invitation, authState: authState),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

enum _DriverAction { rename, resend, remove, restore }

class _DriverRow extends StatefulWidget {
  const _DriverRow({required this.invitation, required this.authState, this.presence});

  final DriverInvitation invitation;
  final AuthState authState;

  /// Whether they have the app open; null for anyone who hasn't signed in
  /// (or was removed), who can't be online.
  final DriverPresenceStatus? presence;

  @override
  State<_DriverRow> createState() => _DriverRowState();
}

class _DriverRowState extends State<_DriverRow> {
  bool _busy = false;

  /// One client per row rather than a shared static: it holds an http.Client,
  /// and a row disposed mid-request should take its connection with it.
  final _api = DriverAccessApi();

  DriverInvitation get _invitation => widget.invitation;

  ({Color color, Color background}) get _tone => switch (_invitation.status) {
    InvitationStatus.accepted => (color: AppColors.success, background: AppColors.brandSoft),
    InvitationStatus.pending => (color: AppColors.inkMuted, background: AppColors.surfaceMuted),
    // The only row that is actually stuck, and the only one coloured to say so.
    InvitationStatus.expired => (color: AppColors.warning, background: Color(0x1AE4A83A)),
    // Deliberately the quietest of the four. A removed driver needs nothing
    // done about them; the row is here so the record is visible, not so it
    // competes with the people who are actually working.
    InvitationStatus.removed => (color: AppColors.inkMuted, background: AppColors.surfaceMuted),
  };

  @override
  Widget build(BuildContext context) {
    final tone = _tone;

    return ListTile(
      // The way into everything about one driver: record, routes, vehicle.
      onTap: () {
        AppLog.owner('open DriverDetailScreen', {'status': _invitation.status.name});
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DriverDetailScreen(authState: widget.authState, invitation: _invitation),
          ),
        );
      },
      leading: SizedBox(
        width: 40,
        height: 40,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: Icon(
                switch (_invitation.status) {
                  InvitationStatus.accepted => Icons.local_shipping_rounded,
                  InvitationStatus.removed => Icons.person_off_outlined,
                  _ => Icons.mark_email_unread_outlined,
                },
                color: switch (_invitation.status) {
                  InvitationStatus.expired => AppColors.warning,
                  InvitationStatus.removed => AppColors.inkMuted,
                  _ => AppColors.brand,
                },
              ),
            ),
            // Green while they have the app open, grey otherwise.
            if (widget.presence case final presence?)
              Positioned(right: 0, bottom: 2, child: _PresenceDot(online: presence.online, size: 12, ringed: true)),
          ],
        ),
      ),
      title: Text(
        _invitation.displayName,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 2),
          Text(
            _invitation.email,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.inkMuted),
          ),
          if (widget.presence case final presence?) ...[
            const SizedBox(height: 2),
            Text(
              presence.label(BusinessClock.now()),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: presence.online ? AppColors.success : AppColors.inkMuted,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              PillBadge(label: _invitation.statusLabel, background: tone.background, foreground: tone.color),
              // Shown for an owner in every state, not just once accepted: a
              // pending owner invitation is the row most worth noticing, and
              // 'Invited' alone says nothing about what was invited.
              if (_invitation.isOwnerInvite) ...[const SizedBox(width: 6), const PillBadge(label: 'Owner')],
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _invitation.detailLabel,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppColors.inkMuted),
                ),
              ),
            ],
          ),
        ],
      ),
      isThreeLine: true,
      trailing: _busy
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : PopupMenuButton<_DriverAction>(
              tooltip: 'Driver options',
              onSelected: _run,
              // A removed row offers one thing. Rename and Resend are both
              // edits to a live invitation, and neither means anything for
              // somebody who no longer works here.
              itemBuilder: (context) => _invitation.canRestore
                  ? [const PopupMenuItem(value: _DriverAction.restore, child: Text('Restore'))]
                  : [
                      PopupMenuItem(
                        value: _DriverAction.rename,
                        enabled: _invitation.canRename,
                        child: const Text('Rename'),
                      ),
                      PopupMenuItem(
                        value: _DriverAction.resend,
                        // A resend aimed at an accepted driver would write their
                        // acceptance back to null. The rules refuse it; disabling
                        // it here stops the app offering a button that can't work.
                        //
                        // The rate-limit policy layers two more refusals on top:
                        // at least 1 day between consecutive invites, and at most
                        // 14 in any rolling 14-day window. When disabled for one of
                        // those reasons, show when the next resend is available.
                        enabled: _invitation.canResend,
                        child: Text(
                          _invitation.resendAvailableAt != null
                              ? 'Resend invite (${_resendCountdown(_invitation.resendAvailableAt!)})'
                              : 'Resend invite',
                        ),
                      ),
                      const PopupMenuItem(value: _DriverAction.remove, child: Text('Remove')),
                    ],
            ),
    );
  }

  Future<void> _run(_DriverAction action) async {
    switch (action) {
      case _DriverAction.rename:
        await _rename();
      case _DriverAction.resend:
        await _resend();
      case _DriverAction.remove:
        await _remove();
      case _DriverAction.restore:
        await _restore();
    }
  }

  Future<void> _rename() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _DriverNameDialog(current: _invitation.driverName),
    );
    if (name == null || !mounted) return;

    await _guard(() => DriverInviter.rename(email: _invitation.email, name: name));
  }

  Future<void> _resend() async {
    final ttlDays = await SettingsStore(widget.authState).invitationTtlDays().first;
    if (!mounted) return;

    await _guard(
      () => DriverInviter.resend(
        invitation: _invitation,
        ownerUid: widget.authState.user!.uid,
        ttlDays: ttlDays,
      ),
      success: 'Invite resent — valid for ${InvitationTtl.label(ttlDays)}.',
    );
  }

  /// Human-readable countdown for the "Resend invite (in 7h)" subtitle.
  /// Mirrors the day/hour grain the rest of this screen uses; sub-hour
  /// precision would change between page loads and read as flicker.
  String _resendCountdown(DateTime when) {
    final delta = when.difference(_invitation.now);
    if (delta.isNegative) return 'now';
    if (delta.inHours >= 24) return 'in ${delta.inDays}d';
    if (delta.inHours >= 1) return 'in ${delta.inHours}h';
    return 'in <1h';
  }

  /// The routes standing in the way of removing this driver; empty if none.
  ///
  /// Read once, at the moment of asking, rather than streamed into every row:
  /// it only matters when someone taps Remove.
  Future<List<String>> _routesInTheWay() async {
    final uid = _invitation.acceptedUid;
    if (uid == null) return const [];
    final assignments = await widget.authState.routeAssignments().first;
    final circuits = await FirebaseFirestore.instance
        .collection('circuits')
        .where('owner_uid', isEqualTo: widget.authState.ownerUid)
        .get();
    return DriverRemoval.routesInTheWay(
      driverUid: uid,
      assignments: [for (final doc in assignments.docs) RouteAssignment.fromDoc(doc)],
      routeNames: {for (final doc in circuits.docs) doc.id: doc.data()['round'] as String? ?? 'Route'},
      now: BusinessClock.now(),
    );
  }

  Future<void> _remove() async {
    final List<String> blocking;
    setState(() => _busy = true);
    try {
      blocking = await _routesInTheWay();
    } on FirebaseException catch (error, stack) {
      AppLog.owner.error('checking routes before removal failed', error, stack, {'code': error.code});
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(DriverInviter.errorMessage(error))));
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (blocking.isNotEmpty) {
      AppLog.owner('removal blocked: driver still scheduled', {'routes': blocking.length});
      final openPage = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text('Can\'t remove ${_invitation.displayName} yet'),
          content: Text(DriverRemoval.blockedMessage(_invitation.displayName, blocking)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Close')),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text('Open ${_invitation.displayName}\'s page'),
            ),
          ],
        ),
      );
      if (openPage == true && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DriverDetailScreen(authState: widget.authState, invitation: _invitation),
          ),
        );
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${_invitation.displayName}?'),
        content: Text(
          // Both branches used to over-promise, in opposite directions. The
          // pending one claimed they "won't be able to sign in" while an
          // uninvited account still became an owner; the accepted one admitted
          // the role claim could not be taken back at all. Removal now disables
          // the Firebase account, so the honest version is neither - it works,
          // with an hour of slack.
          _invitation.status == InvitationStatus.accepted
              ? 'Their account is switched off and they lose access within the hour. '
                    'Nothing is deleted — their rounds stay on record, and you can restore '
                    'them later.'
              : 'Their invitation is withdrawn, so they can\'t sign in. Nothing is '
                    'deleted — you can restore them later.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _guard(() async {
      final result = await _api.remove(_invitation.email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          // Says what actually happened rather than one sentence for two
          // different events. A pending driver had no account to switch off,
          // and telling their owner they were "signed out" would be describing
          // something that never occurred.
          content: Text(
            result.accountChanged
                ? '${_invitation.displayName} removed — they lose access within the hour.'
                : 'Invitation for ${_invitation.displayName} withdrawn.',
          ),
        ),
      );
    });
  }

  /// The only way a removed driver gets back in - their account is disabled,
  /// so they cannot sign in to ask. No confirmation: restoring is the
  /// reversible direction, and the row says plainly what it does.
  Future<void> _restore() async {
    await _guard(() async {
      final result = await _api.restore(_invitation.email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.accountChanged
                ? '${_invitation.displayName} restored — they can sign in again.'
                : 'Invitation for ${_invitation.displayName} restored.',
          ),
        ),
      );
    });
  }

  /// Runs a write with the spinner, the mounted checks and the one error
  /// translation every action on this row needs, so three call sites don't
  /// each grow their own half of it.
  Future<void> _guard(Future<void> Function() write, {String? success}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await write();
      if (success != null) messenger.showSnackBar(SnackBar(content: Text(success)));
    } on FirebaseException catch (error, stack) {
      AppLog.owner.error('driver action failed', error, stack, {'code': error.code});
      messenger.showSnackBar(SnackBar(content: Text(DriverInviter.errorMessage(error))));
    } on DriverAccessException catch (error, stack) {
      // Remove and restore go over HTTP, not Firestore, so they fail with a
      // different type entirely - and one whose message is already written
      // for a person to read.
      AppLog.owner.error('driver access failed', error, stack);
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      // The row survives the write - the stream rebuilds it rather than
      // replacing it - so the spinner has to be cleared explicitly.
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// Renaming a driver. Pops the normalized name, or null if nothing changed -
/// so a dialog dismissed with the same text writes nothing.
class _DriverNameDialog extends StatefulWidget {
  const _DriverNameDialog({required this.current});

  final String? current;

  @override
  State<_DriverNameDialog> createState() => _DriverNameDialogState();
}

class _DriverNameDialogState extends State<_DriverNameDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.current ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final error = InviteForm.nameError(_controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final name = InviteForm.nameToSubmit(_controller.text);
    if (name == null) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    // Not raw text inequality: respacing a name, or typing it back exactly,
    // is not a change worth a write.
    Navigator.pop(context, InviteForm.isRenameOf(name, widget.current) ? name : null);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // Scrolls so the keyboard can never squeeze it into an overflow.
      scrollable: true,
      title: const Text('Rename driver'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 8),
          const Text(
            'This is what you call them. Signing in won\'t overwrite it.',
            style: TextStyle(fontSize: 12, color: AppColors.inkMuted),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}


/// The online dot: green while a driver has the app open, grey otherwise.
/// [ringed] adds a white ring, for sitting on top of an icon.
class _PresenceDot extends StatelessWidget {
  const _PresenceDot({required this.online, required this.size, this.ringed = false});

  final bool online;
  final double size;
  final bool ringed;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: online ? AppColors.success : const Color(0xFFB8C0CC),
        shape: BoxShape.circle,
        border: ringed ? Border.all(color: Colors.white, width: 2) : null,
        boxShadow: online
            ? [BoxShadow(color: AppColors.success.withValues(alpha: 0.45), blurRadius: 6)]
            : null,
      ),
    );
  }
}
