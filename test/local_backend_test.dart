import 'dart:convert';

import 'package:dmm_delivery/config/infra_config.dart';
import 'package:dmm_delivery/config/local_backend.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a normal build uses the deployed project, untouched', () {
    // Tests run without --dart-define=USE_EMULATORS, like every release build.
    expect(LocalBackend.enabled, isFalse);
    expect(Backend.runSheetsBucket, InfraConfig.runSheetsBucket);
    expect(Backend.podPhotosBucket, InfraConfig.podPhotosBucket);
    expect(Backend.driverAccessUrl, InfraConfig.driverAccessUrl);
  });

  test('the local stand-ins match the backend repo\'s local setup', () {
    // tool/local_backend.py and firebase.local.json use these exact names.
    expect(LocalBackend.runSheetsBucket, 'gs://demo-milkandmore-run-sheets');
    expect(LocalBackend.podPhotosBucket, 'gs://demo-milkandmore-pod-photos');
    expect(LocalBackend.accounts.map((a) => a.email), ['owner@demo.test', 'driver@demo.test']);
  });

  test('the emulator sign-in names the account in an unsigned token', () {
    final credential =
        LocalBackend.credential(email: ' Driver@Demo.Test ', name: 'Demo Driver') as OAuthCredential;
    expect(credential.providerId, 'google.com');
    final token = jsonDecode(credential.idToken!) as Map<String, dynamic>;
    expect(token, {
      'sub': 'driver@demo.test',
      'email': 'driver@demo.test',
      'email_verified': true,
      'name': 'Demo Driver',
    });
  });

  test('tells an emulator session from a real one by the token header', () {
    String token(Map<String, Object> header) =>
        '${base64Url.encode(utf8.encode(jsonEncode(header))).replaceAll('=', '')}.payload.signature';
    expect(LocalBackend.isEmulatorToken(token({'alg': 'none', 'typ': 'JWT'})), isTrue);
    expect(LocalBackend.isEmulatorToken(token({'alg': 'RS256', 'kid': 'k1', 'typ': 'JWT'})), isFalse);
    expect(LocalBackend.isEmulatorToken('not a token'), isNull);
    expect(LocalBackend.isEmulatorToken(null), isNull);
  });
}
