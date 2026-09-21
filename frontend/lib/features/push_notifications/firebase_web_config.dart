import 'package:firebase_core/firebase_core.dart';

class FirebaseWebConfig {
  const FirebaseWebConfig._();

  static const apiKey = String.fromEnvironment('FIREBASE_WEB_API_KEY');
  static const appId = String.fromEnvironment('FIREBASE_WEB_APP_ID');
  static const messagingSenderId = String.fromEnvironment(
    'FIREBASE_WEB_MESSAGING_SENDER_ID',
  );
  static const projectId = String.fromEnvironment('FIREBASE_WEB_PROJECT_ID');
  static const authDomain = String.fromEnvironment('FIREBASE_WEB_AUTH_DOMAIN');
  static const storageBucket = String.fromEnvironment(
    'FIREBASE_WEB_STORAGE_BUCKET',
  );
  static const measurementId = String.fromEnvironment(
    'FIREBASE_WEB_MEASUREMENT_ID',
  );
  static const vapidKey = String.fromEnvironment('FIREBASE_WEB_VAPID_KEY');

  static FirebaseOptions get options {
    final required = <String, String>{
      'FIREBASE_WEB_API_KEY': apiKey,
      'FIREBASE_WEB_APP_ID': appId,
      'FIREBASE_WEB_MESSAGING_SENDER_ID': messagingSenderId,
      'FIREBASE_WEB_PROJECT_ID': projectId,
    };
    final missing = required.entries
        .where((entry) => entry.value.isEmpty)
        .map((entry) => entry.key)
        .toList();
    if (missing.isNotEmpty) {
      throw StateError(
        'Missing Firebase web build configuration: ${missing.join(', ')}',
      );
    }
    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: messagingSenderId,
      projectId: projectId,
      authDomain: authDomain.isEmpty ? null : authDomain,
      storageBucket: storageBucket.isEmpty ? null : storageBucket,
      measurementId: measurementId.isEmpty ? null : measurementId,
    );
  }

  static String get requiredVapidKey {
    if (vapidKey.isEmpty) {
      throw StateError(
        'FIREBASE_WEB_VAPID_KEY is required for browser push builds.',
      );
    }
    return vapidKey;
  }
}
