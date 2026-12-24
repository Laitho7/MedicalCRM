import 'dart:async';
import 'dart:js_interop';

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
  Future<bool> hasPermission() async {
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized;
  }

  @override
  Future<String> getInstallationId() => FirebaseInstallations.instance.getId();

  @override
  Future<String?> getRegistrationToken() => FirebaseMessaging.instance.getToken(
    vapidKey: FirebaseWebConfig.requiredVapidKey,
    serviceWorkerScriptPath: 'firebase-messaging-sw.js',
  );

  @override
  Future<void> deleteRegistrationToken() async {
    await FirebaseMessaging.instance.deleteToken();
    await FirebaseInstallations.instance.delete();
  }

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
            '_notification_title': message.notification!.title!
          else if (message.data['notification_title'] != null)
            '_notification_title': message.data['notification_title']!,
          if (message.notification?.body != null)
            '_notification_body': message.notification!.body!
          else if (message.data['notification_body'] != null)
            '_notification_body': message.data['notification_body']!,
        },
      );

  @override
  Stream<Map<String, dynamic>> get openedMessages => const Stream.empty();

  @override
  Future<void> showForegroundNotification(Map<String, dynamic> data) async {
    if (!await hasPermission()) return;
    // Reuse the existing root-scope registration used by getToken(). Sending
    // through the worker lets it deduplicate messages from multiple tabs.
    final registration = await web.window.navigator.serviceWorker
        .getRegistration(Uri.base.resolve('firebase-messaging-sw.js').toString())
        .toDart;
    registration?.active?.postMessage({
      'type': 'MEDICALCRM_FOREGROUND_NOTIFICATION',
      'data': data,
    }.jsify());
  }

  @override
  void setLocalNotificationOpenedCallback(PushMessageCallback callback) {}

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
