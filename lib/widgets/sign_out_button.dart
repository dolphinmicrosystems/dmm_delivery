import 'package:flutter/material.dart';

import '../state/auth_state.dart';
import '../util/app_log.dart';

/// Sign out, at the foot of both hamburger menus (owner and driver), on its
/// own rather than inside Settings: it is the one thing in the menu that
/// isn't a setting, and the first thing someone handing the phone on looks for.
class SignOutButton extends StatelessWidget {
  const SignOutButton({super.key, required this.authState, required this.who});

  final AuthState authState;

  /// For the log line: 'owner' or 'driver'.
  final String who;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: () {
            AppLog.auth('$who menu -> sign out');
            Navigator.of(context).pop();
            authState.signOut();
          },
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('Sign out'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
    );
  }
}
