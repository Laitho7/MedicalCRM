import 'dart:async';

import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:web/web.dart' as web;

import 'firebase_web_config.dart';
import 'push_provider.dart';

class FirebasePushProvider implements PushProvider {
  @override
  String get platform => 'web';

  @override
  Future<void> initialize() =>
      Firebase.initializeApp(options: FirebaseWebConfig.options);

  @override
  Future<bool> requestPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String> getInstallationId() => FirebaseInstallations.instance.getId();

  @override
  Future<String?> getRegistrationToken() => FirebaseMessaging.instance.getToken(
    vapidKey: FirebaseWebConfig.requiredVapidKey,
    serviceWorkerScriptPath: 'firebase-messaging-sw.js',
  );

  @override
  Stream<String> get installationIdChanges =>
      FirebaseInstallations.instance.onIdChange;

  @override
  Stream<String> get registrationTokenChanges =>
      Stream.periodic(const Duration(minutes: 5))
          .asyncMap((_) => getRegistrationToken())
          .where((token) => token != null)
          .cast<String>()
          .distinct();

  @override
  Stream<Map<String, dynamic>> get foregroundMessages =>
      FirebaseMessaging.onMessage.map(
        (message) => {
          ...message.data,
          if (message.notification?.title != null)
            '_notification_title': message.notification!.title!,
          if (message.notification?.body != null)
            '_notification_body': message.notification!.body!,
        },
      );

  @override
  Stream<Map<String, dynamic>> get openedMessages => const Stream.empty();

  @override
  Future<void> showForegroundNotification(Map<String, dynamic> data) async {}

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async {
    final uri = Uri.parse(web.window.location.href);
    final notificationId = uri.queryParameters['notification_id'];
    if (notificationId == null || notificationId.isEmpty) return null;

    final data = <String, dynamic>{
      'notification_id': notificationId,
      if (uri.queryParameters['notification_type'] != null)
        'notification_type': uri.queryParameters['notification_type'],
      '_message_id': notificationId,
    };
    final remaining = Map<String, String>.from(uri.queryParameters)
      ..remove('notification_id')
      ..remove('notification_type');
    web.window.history.replaceState(
      null,
      '',
      uri.replace(queryParameters: remaining).toString(),
    );
    return data;
  }
}
