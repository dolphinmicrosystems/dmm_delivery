import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

import '../util/app_log.dart';
import 'infra_config.dart';

/// Local testing against the Firebase emulators on the developer's laptop.
///
/// Off unless the build says `--dart-define=USE_EMULATORS=true` (the
/// "Blue Dot - Local emulators" launch setting). Then the app talks to the
/// emulators started by the backend repo's `tool/local_up.sh`, and its
/// functions run in `tool/local_backend.py`, so nothing reaches the live
/// project. A release build never sets it.
///
/// The project id stays the live one (Android starts Firebase with it before
/// any Dart runs); what makes it local is that Auth, Firestore and Storage are
/// all pointed at the emulators here, before the first read. The buckets and
/// accounts are the backend's (`tool/local_backend.py`, `tool/local_seed.py`,
/// `firebase.local.json`); change them together.
class LocalBackend {
  LocalBackend._();

  static const enabled = bool.fromEnvironment('USE_EMULATORS');

  /// The laptop as the phone sees it: 10.0.2.2 from an Android emulator. A
  /// real phone on the same Wi-Fi needs the laptop's address instead.
  static const host = String.fromEnvironment('EMULATOR_HOST', defaultValue: '10.0.2.2');

  static const runSheetsBucket = 'gs://demo-milkandmore-run-sheets';
  static const podPhotosBucket = 'gs://demo-milkandmore-pod-photos';
  static const driverAccessUrl = 'http://$host:8085';

  /// The accounts `tool/local_seed.py` creates. Any other address works too:
  /// it signs in, and the local backend decides its role as the real one would.
  static const accounts = [
    (email: 'owner@demo.test', name: 'Demo Owner', owner: true),
    (email: 'driver@demo.test', name: 'Demo Driver', owner: false),
  ];

  /// Call once, right after Firebase.initializeApp and before any read.
  ///
  /// Also signs out a session saved by the other kind of build: the phone keeps
  /// the last signed-in account across installs of a debug build, so a local
  /// build would otherwise open as a real account (and a normal build as a
  /// test account the live project has never heard of).
  static Future<void> connect() async {
    if (enabled) {
      await FirebaseAuth.instance.useAuthEmulator(host, 9099);
      FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
      for (final bucket in [runSheetsBucket, podPhotosBucket]) {
        await FirebaseStorage.instanceFor(bucket: bucket).useStorageEmulator(host, 9199);
      }
      AppLog.auth('using the local emulators', {'host': host});
    }
    // Only debug builds can ever have held an emulator session; a release
    // build skips this (and the token read it costs at startup).
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !(enabled || kDebugMode)) return;
    final bool? fromEmulator;
    try {
      fromEmulator = isEmulatorToken(await user.getIdToken());
    } catch (e) {
      // A live session can't be refreshed by the emulator; that's an answer too.
      if (enabled) await FirebaseAuth.instance.signOut();
      AppLog.auth('saved session unreadable; signed out in local mode', {'local': enabled});
      return;
    }
    if (fromEmulator != null && fromEmulator != enabled) {
      AppLog.auth('saved session is from the other backend; signing out', {'local': enabled});
      await FirebaseAuth.instance.signOut();
    }
  }

  /// Whether an ID token was minted by the Auth emulator, which doesn't sign
  /// its tokens (`"alg": "none"`); real ones are RS256. Null if unreadable.
  static bool? isEmulatorToken(String? token) {
    if (token == null) return null;
    try {
      final header = token.split('.').first;
      final json = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(header))));
      return json is Map && json['alg'] == 'none';
    } catch (_) {
      return null;
    }
  }

  /// A Google sign-in the Auth emulator accepts: an unsigned token naming the
  /// account. The emulator creates the account the first time.
  static AuthCredential credential({required String email, required String name}) {
    final normalized = email.trim().toLowerCase();
    return GoogleAuthProvider.credential(
      idToken: jsonEncode({'sub': normalized, 'email': normalized, 'email_verified': true, 'name': name}),
    );
  }
}

/// The backend this build uses: the deployed project's generated
/// [InfraConfig], or the local emulators' stand-ins.
class Backend {
  Backend._();

  static String get runSheetsBucket =>
      LocalBackend.enabled ? LocalBackend.runSheetsBucket : InfraConfig.runSheetsBucket;
  static String get podPhotosBucket =>
      LocalBackend.enabled ? LocalBackend.podPhotosBucket : InfraConfig.podPhotosBucket;
  static String get driverAccessUrl =>
      LocalBackend.enabled ? LocalBackend.driverAccessUrl : InfraConfig.driverAccessUrl;
}
