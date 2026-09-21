import 'dart:async';
import 'dart:io';

import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'push_provider.dart';

const String giftRemindersChannelId = 'gift_reminders';

class FirebasePushProvider implements PushProvider {
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  @override
  String get platform => 'android';

  @override
  Future<void> initialize() async {
    await Firebase.initializeApp();
    if (defaultTargetPlatform != TargetPlatform.android ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    await _localNotifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            giftRemindersChannelId,
            'Gift reminders',
            description: 'Gift reminder notifications',
            importance: Importance.defaultImportance,
          ),
        );
  }

  @override
  Future<bool> requestPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String> getInstallationId() => FirebaseInstallations.instance.getId();

  @override
  Future<String?> getRegistrationToken() =>
      FirebaseMessaging.instance.getToken();

  @override
  Stream<String> get installationIdChanges =>
      FirebaseInstallations.instance.onIdChange;

  @override
  Stream<String> get registrationTokenChanges =>
      FirebaseMessaging.instance.onTokenRefresh;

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
  Stream<Map<String, dynamic>> get openedMessages =>
      FirebaseMessaging.onMessageOpenedApp.map(_openedData);

  static Map<String, dynamic> _openedData(RemoteMessage message) => {
    ...message.data,
    if (message.messageId != null) '_message_id': message.messageId,
  };

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async {
    final message = await FirebaseMessaging.instance.getInitialMessage();
    return message == null ? null : _openedData(message);
  }

  @override
  Future<void> showForegroundNotification(Map<String, dynamic> data) async {
    if (defaultTargetPlatform != TargetPlatform.android ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final title = data['_notification_title']?.toString();
    final body = data['_notification_body']?.toString();
    if (title == null || body == null) return;
    await _localNotifications.show(
      data['notification_id']?.hashCode ??
          DateTime.now().millisecondsSinceEpoch,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          giftRemindersChannelId,
          'Gift reminders',
          channelDescription: 'Gift reminder notifications',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
      payload: data['notification_id']?.toString(),
    );
  }
}
