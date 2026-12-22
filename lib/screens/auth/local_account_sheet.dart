import 'package:flutter/material.dart';

import '../../config/local_backend.dart';
import '../../theme/app_colors.dart';

/// Picks the account to sign in with on the local emulators, in place of
/// Google's account picker (only shown when [LocalBackend.enabled]).
///
/// The demo accounts come from the backend's `tool/local_seed.py`. Any other
/// address also signs in; the local backend then decides its role exactly as
/// the real sign-in would (owner allowlist, else a live invitation, else none),
/// so inviting a new driver and signing in as them can be tried end to end.
Future<({String email, String name})?> showLocalAccountSheet(BuildContext context, {required bool owner}) {
  return showModalBottomSheet<({String email, String name})>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _LocalAccountSheet(owner: owner),
  );
}

class _LocalAccountSheet extends StatefulWidget {
  const _LocalAccountSheet({required this.owner});

  final bool owner;

  @override
  State<_LocalAccountSheet> createState() => _LocalAccountSheetState();
}

class _LocalAccountSheetState extends State<_LocalAccountSheet> {
  final _email = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _useTyped() {
    final email = _email.text.trim().toLowerCase();
    if (!email.contains('@')) return;
    Navigator.pop(context, (email: email, name: email.split('@').first));
  }

  @override
  Widget build(BuildContext context) {
    final suggested = LocalBackend.accounts.where((a) => a.owner == widget.owner);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Local test account', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text(
              'Local emulators: no real Google account and no live data.',
              style: TextStyle(fontSize: 13, color: AppColors.inkMuted),
            ),
            const SizedBox(height: 12),
            for (final account in suggested)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(account.owner ? Icons.storefront_rounded : Icons.local_shipping_rounded),
                title: Text(account.name),
                subtitle: Text(account.email),
                onTap: () => Navigator.pop(context, (email: account.email, name: account.name)),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Or another email',
                hintText: 'newdriver@demo.test',
                suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _useTyped),
              ),
              onSubmitted: (_) => _useTyped(),
            ),
          ],
        ),
      ),
    );
  }
}
