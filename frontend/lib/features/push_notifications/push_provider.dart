import 'dart:async';

typedef PushMessageCallback = void Function(Map<String, dynamic> data);

abstract class PushProvider {
  String get platform => 'android';

  Future<void> initialize();
  Future<bool> requestPermission();
  Future<bool> hasPermission();
  Future<String> getInstallationId();
  Future<String?> getRegistrationToken();
  Future<void> deleteRegistrationToken() async {}
  Future<Map<String, dynamic>?> getInitialMessage();
  Stream<String> get installationIdChanges;
  Stream<String> get registrationTokenChanges;
  Stream<Map<String, dynamic>> get foregroundMessages;
  Stream<Map<String, dynamic>> get openedMessages;

  Future<void> showForegroundNotification(Map<String, dynamic> data) async {}

  void setLocalNotificationOpenedCallback(PushMessageCallback callback) {}
}
