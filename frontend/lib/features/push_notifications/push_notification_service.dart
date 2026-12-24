import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/api_client.dart';
import 'firebase_push_provider_native.dart'
    if (dart.library.html) 'firebase_push_provider_web.dart';
import 'push_provider.dart';

export 'push_provider.dart';

const bool firebasePushEnabled = bool.fromEnvironment(
  'ENABLE_FIREBASE_PUSH',
  defaultValue: false,
);

class PushNotificationService {
  PushNotificationService({
    required this.apiClient,
    PushProvider? provider,
    this.enabled = firebasePushEnabled,
    bool? platformSupported,
    this.onForegroundMessage,
    this.onNotificationOpened,
    this.onSessionEnded,
    DateTime Function()? now,
  }) : provider = provider ?? FirebasePushProvider(),
       _now = now ?? DateTime.now,
       platformSupported =
           platformSupported ??
           (kIsWeb ||
               defaultTargetPlatform == TargetPlatform.android ||
               defaultTargetPlatform == TargetPlatform.iOS);

  final ApiClient apiClient;
  final PushProvider provider;
  final bool enabled;
  final bool platformSupported;
  final PushMessageCallback? onForegroundMessage;
  final PushMessageCallback? onNotificationOpened;
  final VoidCallback? onSessionEnded;
  final DateTime Function() _now;

  Future<void>? _initialization;
  StreamSubscription<Map<String, dynamic>>? _openedSubscription;
  bool _initialMessageRequested = false;
  int _tapGeneration = 0;
  int _logoutGeneration = 0;
  final Set<String> _handledMessages = {};

  Future<void> _initialize() async {
    try {
      await (_initialization ??= provider.initialize());
      provider.setLocalNotificationOpenedCallback(_handleOpened);
      _initialized = true;
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  // Listen before authentication so a signed-out launch keeps the normal login
  // flow while retaining only an intent to open the current user's inbox.
  Future<void> initializeTapHandling() async {
    if (!enabled || !platformSupported) return;
    final generation = _logoutGeneration;
    try {
      await _initialize();
      if (generation != _logoutGeneration) return;
      _listenForTaps();
      if (_initialMessageRequested) return;
      _initialMessageRequested = true;
      final data = await provider.getInitialMessage();
      if (generation == _logoutGeneration && data != null) _handleOpened(data);
    } catch (_) {
      // Tap handling must not interrupt login or registration.
    }
  }

  void _listenForTaps() {
    if (_openedSubscription != null) return;
    final generation = _tapGeneration;
    final authToken = apiClient.token;
    _openedSubscription = provider.openedMessages.listen((data) {
      if (generation != _tapGeneration ||
          (authToken != null && authToken != apiClient.token)) {
        return;
      }
      _handleOpened(data);
    }, onError: (_) {});
  }

  void _handleOpened(Map<String, dynamic> data) {
    final id = data['_message_id'] ?? data['notification_id'];
    if (id != null && !_handledMessages.add(id.toString())) return;
    onNotificationOpened?.call(data);
  }

  void _resetTapListener() {
    _tapGeneration++;
    final subscription = _openedSubscription;
    _openedSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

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
  Future<void>? _reconciliation;
  String? _reconciliationAuth;
  Future<void>? _registrationTail;
  String? _lastRegisteredKey;
  DateTime? _lastRegisteredAt;
  DateTime? _lastResumeAttempt;
  bool _renewing = false;
  final Set<String> _foregroundMessages = {};

  Future<void> startAuthenticatedSession() => _reconcile();

  // Resume never prompts. Recheck permission and server registration even
  // when the cached token has not changed, with a short resume throttle.
  Future<void> reconcileOnResume() {
    if (!_sessionActive || _sessionAuthToken != apiClient.token) {
      return Future<void>.value();
    }
    final previous = _lastResumeAttempt;
    if (previous != null && _now().difference(previous) < const Duration(minutes: 5)) {
      return Future<void>.value();
    }
    _lastResumeAttempt = _now();
    return _reconcile(allowPrompt: false, forceRegistration: true);
  }

  Future<void> _reconcile({bool allowPrompt = true, bool forceRegistration = false}) {
    final pending = _reconciliation;
    if (pending != null && _reconciliationAuth == apiClient.token) return pending;
    _reconciliationAuth = apiClient.token;
    final operation = _startSession(allowPrompt: allowPrompt, forceRegistration: forceRegistration);
    _reconciliation = operation;
    return operation.whenComplete(() {
      if (identical(_reconciliation, operation)) _reconciliation = null;
    });
  }

  Future<void> _startSession({required bool allowPrompt, required bool forceRegistration}) async {
    if (!enabled || !platformSupported) return;
    final endingSession = _sessionEnd;
    if (endingSession != null) await endingSession;

    if (_sessionActive && _sessionAuthToken != apiClient.token) {
      await endAuthenticatedSession();
    }

    if (!_sessionActive) {
      _resetTapListener();
      _sessionActive = true;
      _sessionGeneration++;
      _sessionAuthToken = apiClient.token;
    }
    final generation = _sessionGeneration;
    try {
      if (!_initialized) {
        await _initialize();
        if (!_isCurrent(generation)) return;
        _initialized = true;
      }
      // Do not let a slow initial-message lookup block token registration.
      unawaited(initializeTapHandling());
      _permissionGranted = await provider.hasPermission();
      if (!_isCurrent(generation)) return;
      if (!_permissionGranted && allowPrompt && !_permissionCheckedForSession) {
        _permissionCheckedForSession = true;
        _permissionGranted = await provider.requestPermission();
        if (!_isCurrent(generation)) return;
      }
      if (!_permissionGranted) {
        final installationId = await provider.getInstallationId();
        if (_isCurrent(generation)) _installationId = installationId;
        return;
      }
      _attachListenersOnce(generation);
      await _refreshIdentifiersAndRegister(generation, force: forceRegistration);
    } catch (_) {
      // Push is best-effort and must never block authenticated app use.
    }
  }

  bool _isCurrent(int generation) =>
      _sessionActive && generation == _sessionGeneration &&
      _sessionAuthToken == apiClient.token;

  void _attachListenersOnce(int generation) {
    if (_listenersAttached) return;
    _listenersAttached = true;
    _subscriptions.add(
      provider.installationIdChanges.listen((installationId) {
        if (!_isCurrent(generation) || _renewing || !_permissionGranted) return;
        _installationId = installationId;
        unawaited(_registerCurrentIdentifiers(generation));
      }, onError: (_) {}),
    );
    _subscriptions.add(
      provider.registrationTokenChanges.listen((token) {
        if (!_isCurrent(generation) || _renewing || !_permissionGranted) return;
        _registrationToken = token;
        unawaited(_registerCurrentIdentifiers(generation));
      }, onError: (_) {}),
    );
    _subscriptions.add(
      provider.foregroundMessages.listen((data) {
        if (_isCurrent(generation)) {
          final id = data['notification_id'] ?? data['_message_id'];
          if (id != null && !_foregroundMessages.add(id.toString())) return;
          if (_foregroundMessages.length > 256) {
            _foregroundMessages.remove(_foregroundMessages.first);
          }
          onForegroundMessage?.call(data);
          unawaited(provider.showForegroundNotification(data).catchError((Object _) {}));
        }
      }, onError: (_) {}),
    );
  }

  Future<void> _refreshIdentifiersAndRegister(int generation, {bool force = false}) async {
    final installationId = await provider.getInstallationId();
    if (!_isCurrent(generation)) return;
    _installationId = installationId;
    final registrationToken = await provider.getRegistrationToken();
    if (!_isCurrent(generation)) return;
    _registrationToken = registrationToken;
    await _registerCurrentIdentifiers(generation, force: force);
  }

  Future<void> _registerCurrentIdentifiers(int generation, {bool force = false}) async {
    if (!_isCurrent(generation)) return;
    final installationId = _installationId;
    if (installationId == null || installationId.isEmpty) return;
    // Serialize rotations so an older response cannot restore an older token.
    // The first registration starts directly. Chaining it through a
    // pre-completed Future can strand the callback across Flutter's
    // fakeAsync/runAsync boundary before the first API request is made.
    final previous = _registrationTail;
    final operation = () async {
      if (previous != null) await previous;
      await _sendRegistration(generation: generation, force: force);
    }();
    _registrationTail = operation.catchError((Object _) {});
    _registrationsInFlight.add(operation);
    try {
      await operation;
    } finally {
      _registrationsInFlight.remove(operation);
    }
  }

  Future<void> _sendRegistration({
    required int generation,
    required bool force,
  }) async {
    if (!_isCurrent(generation) || !_permissionGranted) return;
    try {
      final installationId = _installationId;
      final registrationToken = _registrationToken;
      if (installationId == null || installationId.isEmpty) return;
      final key = jsonEncode([installationId, registrationToken]);
      if (!force && key == _lastRegisteredKey && _lastRegisteredAt != null &&
          _now().difference(_lastRegisteredAt!) < const Duration(minutes: 5)) {
        return;
      }
      final response = await _postForSession(
        '/push/devices/register/',
        body: {
          'firebase_installation_id': installationId,
          'fcm_registration_token': registrationToken,
          'platform': provider.platform,
        },
      );
      if (!_isCurrent(generation) || response.statusCode != 200) return;
      final body = jsonDecode(response.body);
      if (body is Map && body['refresh_required'] == true) {
        // Renew only this installation. Never rotate healthy registrations
        // merely because a request failed or the app resumed.
        _renewing = true;
        try {
          final oldInstallationId = installationId;
          await provider.deleteRegistrationToken();
          if (!_isCurrent(generation)) return;
          _installationId = await provider.getInstallationId();
          if (!_isCurrent(generation)) return;
          _registrationToken = await provider.getRegistrationToken();
          if (!_isCurrent(generation)) return;
          final renewed = await _postForSession('/push/devices/register/', body: {
            'firebase_installation_id': _installationId,
            'fcm_registration_token': _registrationToken,
            'platform': provider.platform,
          });
          if (!_isCurrent(generation) || renewed.statusCode != 200) return;
          final renewedBody = jsonDecode(renewed.body);
          if (renewedBody is Map && renewedBody['refresh_required'] == true) return;
          if (_installationId != oldInstallationId) {
            try {
              await _postForSession(
                '/push/devices/unregister/',
                body: {'firebase_installation_id': oldInstallationId},
              );
            } catch (_) {
              // The old row is already inactive when refresh_required was
              // returned; cleanup is best-effort and never blocks the new row.
            }
          }
          _lastRegisteredKey = jsonEncode([_installationId, _registrationToken]);
        } finally {
          _renewing = false;
        }
      } else {
        _lastRegisteredKey = key;
      }
      _lastRegisteredAt = _now();
    } catch (_) {
      // A later resume/startup can recover. Failures never count as success.
    }
  }

  Future<http.Response> _postForSession(String path, {required Object body}) async {
    final authToken = _sessionAuthToken;
    if (authToken != null && authToken.isNotEmpty) {
      return apiClient.postWithAuthToken(path, authToken: authToken, body: body);
    }
    return apiClient.post(path, body: body);
  }

  Future<void> endAuthenticatedSession() {
    if (!enabled || !platformSupported) return Future<void>.value();
    onSessionEnded?.call();
    _logoutGeneration++;
    _resetTapListener();
    final existingEnd = _sessionEnd;
    if (existingEnd != null) return existingEnd;
    if (!_sessionActive) return Future<void>.value();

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
    try {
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
      try {
        // If the unregister request was lost, deleting the FCM registration
        // and Firebase installation still prevents future delivery to the
        // logged-out account. A later login obtains fresh identifiers.
        await provider.deleteRegistrationToken();
      } catch (_) {
        // Logout remains best-effort when Firebase is unavailable.
      }
    } finally {
      _installationId = null;
      _registrationToken = null;
      _permissionGranted = false;
      _permissionCheckedForSession = false;
      _sessionAuthToken = null;
      _lastRegisteredKey = null;
      _lastRegisteredAt = null;
      _lastResumeAttempt = null;
      _foregroundMessages.clear();
    }
  }

  Future<void> _cancelSubscriptions() async {
    for (final subscription in _subscriptions) {
      try {
        await subscription.cancel();
      } catch (_) {
        // Continue cancelling other listeners; generations reject stale events.
      }
    }
    _subscriptions.clear();
    _listenersAttached = false;
  }

  Future<void> unregisterCurrentInstallation() => endAuthenticatedSession();

  Future<void> dispose() => endAuthenticatedSession();
}
