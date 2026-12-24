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
  PushMessageCallback? _localNotificationOpened;

  @override
  String get platform => defaultTargetPlatform == TargetPlatform.iOS
      ? 'ios'
      : 'android';

  @override
  Future<void> initialize() async {
    await Firebase.initializeApp();
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      return;
    }
    await _localNotifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: (response) {
        final notificationId = response.payload;
        if (notificationId != null && notificationId.isNotEmpty) {
          _localNotificationOpened?.call({
            'notification_id': notificationId,
            '_message_id': 'local:$notificationId',
          });
        }
      },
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
  void setLocalNotificationOpenedCallback(PushMessageCallback callback) {
    _localNotificationOpened = callback;
  }

  @override
  Future<bool> requestPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<bool> hasPermission() async {
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String> getInstallationId() => FirebaseInstallations.instance.getId();

  @override
  Future<String?> getRegistrationToken() =>
      FirebaseMessaging.instance.getToken();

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
      FirebaseMessaging.instance.onTokenRefresh;

  @override
  Stream<Map<String, dynamic>> get foregroundMessages =>
      FirebaseMessaging.onMessage.map(
        (message) => {
          ...message.data,
          if (message.notification?.title != null)
            '_notification_title': message.notification!.title!,
          if (message.data['notification_title'] != null)
            '_notification_title': message.data['notification_title']!,
          if (message.notification?.body != null)
            '_notification_body': message.notification!.body!,
          if (message.data['notification_body'] != null)
            '_notification_body': message.data['notification_body']!,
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
    final rawId = data['notification_id']?.toString();
    final notificationId = int.tryParse(rawId ?? '') ??
        ((rawId?.hashCode ?? DateTime.now().millisecondsSinceEpoch) & 0x7fffffff);
    await _localNotifications.show(
      notificationId,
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
