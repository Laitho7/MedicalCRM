import 'dart:async';

import 'package:firebase_app_installations/firebase_app_installations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';

const bool firebasePushEnabled = bool.fromEnvironment(
  'ENABLE_FIREBASE_PUSH',
  defaultValue: false,
);

typedef PushMessageCallback = void Function(Map<String, dynamic> data);

abstract class PushProvider {
  Future<void> initialize();
  Future<bool> requestPermission();
  Future<String> getInstallationId();
  Future<String?> getRegistrationToken();
  Stream<String> get installationIdChanges;
  Stream<String> get registrationTokenChanges;
  Stream<Map<String, dynamic>> get foregroundMessages;
  Stream<Map<String, dynamic>> get openedMessages;
}

class FirebasePushProvider implements PushProvider {
  @override
  Future<void> initialize() => Firebase.initializeApp();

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
      FirebaseMessaging.onMessage.map((message) => message.data);

  @override
  Stream<Map<String, dynamic>> get openedMessages =>
      FirebaseMessaging.onMessageOpenedApp.map((message) => message.data);
}

class PushNotificationService {
  PushNotificationService({
    required this.apiClient,
    PushProvider? provider,
    this.enabled = firebasePushEnabled,
    bool? platformSupported,
    this.onForegroundMessage,
    this.onNotificationOpened,
  }) : provider = provider ?? FirebasePushProvider(),
       platformSupported =
           platformSupported ??
           (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  final ApiClient apiClient;
  final PushProvider provider;
  final bool enabled;
  final bool platformSupported;
  final PushMessageCallback? onForegroundMessage;
  final PushMessageCallback? onNotificationOpened;

  bool _initialized = false;
  bool _permissionGranted = false;
  bool _permissionCheckedForSession = false;
  bool _listenersAttached = false;
  bool _sessionActive = false;
  int _sessionGeneration = 0;
  String? _installationId;
  String? _registrationToken;
  String? _sessionAuthToken;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Set<Future<void>> _registrationsInFlight = {};
  Future<void>? _sessionEnd;

  Future<void> startAuthenticatedSession() async {
    if (!enabled || !platformSupported) return;
    final endingSession = _sessionEnd;
    if (endingSession != null) await endingSession;

    if (_sessionActive && _sessionAuthToken != apiClient.token) {
      await endAuthenticatedSession();
    }

    if (!_sessionActive) {
      _sessionActive = true;
      _sessionGeneration++;
      _sessionAuthToken = apiClient.token;
    }
    final generation = _sessionGeneration;
    try {
      if (!_initialized) {
        await provider.initialize();
        if (!_isCurrent(generation)) return;
        _initialized = true;
      }
      if (!_permissionCheckedForSession) {
        _permissionGranted = await provider.requestPermission();
        if (!_isCurrent(generation)) return;
        _permissionCheckedForSession = true;
      }
      if (!_permissionGranted) {
        final installationId = await provider.getInstallationId();
        if (_isCurrent(generation)) _installationId = installationId;
        return;
      }
      _attachListenersOnce(generation);
      await _refreshIdentifiersAndRegister(generation);
    } catch (_) {
      // Push is best-effort and must never block authenticated app use.
    }
  }

  bool _isCurrent(int generation) =>
      _sessionActive && generation == _sessionGeneration;

  void _attachListenersOnce(int generation) {
    if (_listenersAttached) return;
    _listenersAttached = true;
    _subscriptions.add(
      provider.installationIdChanges.listen((installationId) {
        if (!_isCurrent(generation)) return;
        _installationId = installationId;
        unawaited(_registerCurrentIdentifiers(generation));
      }, onError: (_) {}),
    );
    _subscriptions.add(
      provider.registrationTokenChanges.listen((token) {
        if (!_isCurrent(generation)) return;
        _registrationToken = token;
        unawaited(_registerCurrentIdentifiers(generation));
      }, onError: (_) {}),
    );
    _subscriptions.add(
      provider.foregroundMessages.listen((data) {
        if (_isCurrent(generation)) onForegroundMessage?.call(data);
      }, onError: (_) {}),
    );
    _subscriptions.add(
      provider.openedMessages.listen((data) {
        if (_isCurrent(generation)) onNotificationOpened?.call(data);
      }, onError: (_) {}),
    );
  }

  Future<void> _refreshIdentifiersAndRegister(int generation) async {
    final installationId = await provider.getInstallationId();
    if (!_isCurrent(generation)) return;
    _installationId = installationId;
    final registrationToken = await provider.getRegistrationToken();
    if (!_isCurrent(generation)) return;
    _registrationToken = registrationToken;
    await _registerCurrentIdentifiers(generation);
  }

  Future<void> _registerCurrentIdentifiers(int generation) async {
    if (!_isCurrent(generation)) return;
    final installationId = _installationId;
    if (installationId == null || installationId.isEmpty) return;
    final operation = _sendRegistration(
      generation: generation,
      installationId: installationId,
      registrationToken: _registrationToken,
    );
    _registrationsInFlight.add(operation);
    try {
      await operation;
    } finally {
      _registrationsInFlight.remove(operation);
    }
  }

  Future<void> _sendRegistration({
    required int generation,
    required String installationId,
    required String? registrationToken,
  }) async {
    if (!_isCurrent(generation)) return;
    try {
      await _postForSession(
        '/push/devices/register/',
        body: {
          'firebase_installation_id': installationId,
          'fcm_registration_token': registrationToken,
          'platform': 'android',
        },
      );
    } catch (_) {
      // Registration is retried on the next session or identifier refresh.
    }
  }

  Future<void> _postForSession(String path, {required Object body}) async {
    final authToken = _sessionAuthToken;
    if (authToken != null && authToken.isNotEmpty) {
      await apiClient.postWithAuthToken(path, authToken: authToken, body: body);
      return;
    }
    await apiClient.post(path, body: body);
  }

  Future<void> endAuthenticatedSession() {
    if (!enabled || !platformSupported) return Future<void>.value();
    final existingEnd = _sessionEnd;
    if (existingEnd != null) return existingEnd;

    _sessionActive = false;
    _sessionGeneration++;
    final knownInstallationId = _installationId;
    final operation = _finishSession(knownInstallationId);
    _sessionEnd = operation;
    return operation.whenComplete(() {
      if (identical(_sessionEnd, operation)) _sessionEnd = null;
    });
  }

  Future<void> _finishSession(String? knownInstallationId) async {
    await _cancelSubscriptions();

    final pendingRegistrations = List<Future<void>>.from(
      _registrationsInFlight,
    );
    if (pendingRegistrations.isNotEmpty) {
      await Future.wait(pendingRegistrations);
    }

    var installationId = knownInstallationId;
    if ((installationId == null || installationId.isEmpty) && _initialized) {
      try {
        installationId = await provider.getInstallationId();
      } catch (_) {
        // A known ID is optional; logout must continue if Firebase is unavailable.
      }
    }
    if (installationId != null && installationId.isNotEmpty) {
      try {
        await _postForSession(
          '/push/devices/unregister/',
          body: {'firebase_installation_id': installationId},
        );
      } catch (_) {
        // Explicit logout must complete even when push cleanup fails.
      }
    }

    _installationId = null;
    _registrationToken = null;
    _permissionGranted = false;
    _permissionCheckedForSession = false;
    _sessionAuthToken = null;
  }

  Future<void> _cancelSubscriptions() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    _listenersAttached = false;
  }

  Future<void> unregisterCurrentInstallation() => endAuthenticatedSession();

  Future<void> dispose() => endAuthenticatedSession();
}

final pushNotificationService = PushNotificationService(apiClient: apiClient);
