// File generated normally by the FlutterFire CLI (`flutterfire configure`).
//
// This is a PLACEHOLDER checked in so the rest of the FCM wiring compiles
// and references a stable import path. It has no real Firebase project
// behind it -- replace this whole file by running:
//
//   dart pub global activate flutterfire_cli
//   flutterfire configure
//
// ...once a Firebase project exists and an Android app has been registered
// under this project's applicationId (see android/app/build.gradle.kts).
// That command overwrites this file with real, working values.

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions have not been configured for web - '
        'run `flutterfire configure` to generate real options.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        throw UnsupportedError(
          'iOS FCM setup is deferred - see the plan notes. '
          'Run `flutterfire configure` once ready to add it.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  // PLACEHOLDER VALUES - replace via `flutterfire configure`.
  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'REPLACE_ME',
    appId: 'REPLACE_ME',
    messagingSenderId: 'REPLACE_ME',
    projectId: 'REPLACE_ME',
  );
}
