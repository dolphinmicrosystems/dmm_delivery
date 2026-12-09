import 'package:dmm_delivery/models/driver_invitation.dart';
import 'package:dmm_delivery/settings/cards/each_driver_alerts_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 9, 9);
  final signedIn = now.subtract(const Duration(days: 3));

  DriverInvitation invite(
    String email, {
    String? name,
    String? uid,
    DateTime? acceptedAt,
    DateTime? removedAt,
    InvitationRole role = InvitationRole.rider,
  }) => DriverInvitation(
    email: email,
    now: now,
    role: role,
    driverName: name,
    acceptedUid: uid,
    acceptedAt: acceptedAt,
    removedAt: removedAt,
    expiresAt: now.add(const Duration(days: 5)),
  );

  test('only drivers who have signed in and are still on the roster, by name', () {
    final drivers = EachDriverAlertsCard.trackable([
      invite('sonia@x.com', name: 'Sonia', uid: 's', acceptedAt: signedIn),
      invite('ana@x.com', name: 'ana', uid: 'a', acceptedAt: signedIn),
      invite('waiting@x.com', name: 'Waiting'), // not signed in yet
      invite('gone@x.com', name: 'Gone', uid: 'g', acceptedAt: signedIn, removedAt: signedIn),
      invite('boss@x.com', name: 'Boss', uid: 'b', acceptedAt: signedIn, role: InvitationRole.owner),
    ]);

    expect([for (final d in drivers) d.displayName], ['ana', 'Sonia']);
  });
}
