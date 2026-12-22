import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'config/local_backend.dart';
import 'firebase_options.dart';
import 'notifications/notification_router.dart';
import 'notifications/push_notifications.dart';
import 'observability/crash_reporting.dart';
import 'screens/auth/auth_gate.dart';
import 'services/app_updater.dart';
import 'state/auth_state.dart';
import 'theme/app_theme.dart';
import 'util/app_log.dart';
import 'config/app_brand.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final options = DefaultFirebaseOptions.currentPlatform;
  await Firebase.initializeApp(options: options);
  // --dart-define=USE_EMULATORS=true: Auth, Firestore and Storage on the laptop instead.
  await LocalBackend.connect();
  // Crashes and caught errors from release builds (off in debug).
  await CrashReporting.start();
  // Before runApp, as Firebase requires: draws the live run notification
  // while the app is closed.
  if (!kIsWeb) FirebaseMessaging.onBackgroundMessage(pushBackgroundHandler);
  // Which environment a build is actually pointed at explains a whole class
  // of "works for me" auth/storage failures, so state it once at startup
  // rather than inferring it from a stack trace later.
  AppLog.auth('Firebase initialized', {
    'projectId': options.projectId,
    'appId': options.appId,
    'runSheetsBucket': Backend.runSheetsBucket,
    'localEmulators': LocalBackend.enabled,
  });
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  /// The app-wide ScaffoldMessenger, so AppUpdater's "new version" bar shows
  /// over whichever screen is open.
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppBrand.name,
      debugShowCheckedModeBanner: false,
      // So a tapped notification can open its run (NotificationRouter).
      navigatorKey: NotificationRouter.navigatorKey,
      scaffoldMessengerKey: messengerKey,
      // Above every screen: offers a new version from Google Play wherever
      // the person is.
      builder: (context, child) => AppUpdater(messengerKey: messengerKey, child: child!),
      theme: AppTheme.light,
      home: AuthGate(authState: AuthState()),
    );
  }
}
