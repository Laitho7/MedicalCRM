import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/push_notifications/push_notification_service.dart';

class FakePushProvider implements PushProvider {
  String platformValue = 'android';
  bool permissionGranted = true;
  bool failInitialize = false;
  bool failTokenLookup = false;
  int initializeCalls = 0;
  int hasPermissionCalls = 0;
  int permissionCalls = 0;
  int installationListeners = 0;
  int tokenListeners = 0;
  String installationId = 'fid-one';
  String? token = 'token-one';
  PushMessageCallback? localNotificationOpened;
  int deleteRegistrationTokenCalls = 0;
  int foregroundNotificationCalls = 0;
  void Function()? onDeleteRegistrationToken;
  Future<Map<String, dynamic>?>? initialMessage;

  @override
  String get platform => platformValue;

  @override
  Future<Map<String, dynamic>?> getInitialMessage() async =>
      initialMessage == null ? null : await initialMessage;
  final installationController = StreamController<String>.broadcast();
  final tokenController = StreamController<String>.broadcast();
  final foregroundController =
      StreamController<Map<String, dynamic>>.broadcast();
  final openedController = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (failInitialize) throw Exception('not configured');
  }

  @override
  Future<bool> requestPermission() async {
    permissionCalls++;
    return permissionGranted;
  }

  @override
  Future<bool> hasPermission() async {
    hasPermissionCalls++;
    return permissionGranted;
  }

  @override
  Future<String> getInstallationId() async => installationId;

  @override
  Future<String?> getRegistrationToken() async {
    if (failTokenLookup) throw Exception('token lookup failed');
    return token;
  }

  @override
  Stream<String> get installationIdChanges {
    installationListeners++;
    return installationController.stream;
  }

  @override
  Stream<String> get registrationTokenChanges {
    tokenListeners++;
    return tokenController.stream;
  }

  @override
  Stream<Map<String, dynamic>> get foregroundMessages =>
      foregroundController.stream;

  @override
  Stream<Map<String, dynamic>> get openedMessages => openedController.stream;

  @override
  Future<void> showForegroundNotification(Map<String, dynamic> data) async {
    foregroundNotificationCalls++;
  }

  @override
  void setLocalNotificationOpenedCallback(PushMessageCallback callback) {
    localNotificationOpened = callback;
  }

  @override
  Future<void> deleteRegistrationToken() async {
    deleteRegistrationTokenCalls++;
    onDeleteRegistrationToken?.call();
  }

  Future<void> close() async {
    await installationController.close();
    await tokenController.close();
    await foregroundController.close();
    await openedController.close();
  }
}

Future<void> waitUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

void main() {
  test('foreground local-notification taps reach the authenticated handler', () async {
    final provider = FakePushProvider();
    final opened = <Map<String, dynamic>>[];
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
      onNotificationOpened: opened.add,
    );

    await service.startAuthenticatedSession();
    provider.localNotificationOpened!({
      'notification_id': '42',
      '_message_id': 'local:42',
    });
    expect(opened, [
      {'notification_id': '42', '_message_id': 'local:42'},
    ]);
    await service.dispose();
    await provider.close();
  });

  test('logout invalidates the current FCM token after unregistering', () async {
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
    );

    await service.startAuthenticatedSession();
    await service.endAuthenticatedSession();
    expect(provider.deleteRegistrationTokenCalls, 1);
    await provider.close();
  });

  test(
    'signed-out tap listener keeps intent during session restoration',
    () async {
      final provider = FakePushProvider();
      final client = ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      final opened = <Map<String, dynamic>>[];
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
        onNotificationOpened: opened.add,
      );
      await service.initializeTapHandling();
      client.token = 'restoring-session';
      provider.openedController.add({'_message_id': 'restore-tap'});
      await waitUntil(() => opened.length == 1);
      await service.startAuthenticatedSession();
      expect(opened.single['_message_id'], 'restore-tap');
      await service.dispose();
      await provider.close();
    },
  );

  test('cold start and background duplicate are handled once', () async {
    final provider = FakePushProvider()
      ..initialMessage = Future.value({'_message_id': 'cold'});
    final opened = <Map<String, dynamic>>[];
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
      provider: provider,
      enabled: true,
      platformSupported: true,
      onNotificationOpened: opened.add,
    );
    await service.initializeTapHandling();
    provider.openedController.add({'_message_id': 'cold'});
    provider.openedController.add({'_message_id': 'background'});
    await waitUntil(() => opened.length == 2);
    await service.initializeTapHandling();
    expect(opened.map((data) => data['_message_id']), ['cold', 'background']);
    await service.dispose();
    await provider.close();
  });

  test(
    'initial lookup survives first login but not logout or account switch',
    () async {
      for (final invalidate in [false, true]) {
        final initial = Completer<Map<String, dynamic>?>();
        final provider = FakePushProvider()..initialMessage = initial.future;
        final client = ApiClient(
          client: MockClient((_) async => http.Response('{}', 200)),
        );
        final opened = <Map<String, dynamic>>[];
        final service = PushNotificationService(
          apiClient: client,
          provider: provider,
          enabled: true,
          platformSupported: true,
          onNotificationOpened: opened.add,
        );
        final startup = service.initializeTapHandling();
        await waitUntil(() => provider.openedController.hasListener);
        client.token = 'account-a';
        await service.startAuthenticatedSession();
        if (invalidate) {
          await service.endAuthenticatedSession();
          client.token = 'account-b';
          await service.startAuthenticatedSession();
        }
        initial.complete({'_message_id': 'initial'});
        await startup;
        expect(opened.length, invalidate ? 0 : 1);
        await service.dispose();
        await provider.close();
      }
    },
  );

  test(
    'queued old-session taps are ignored and signed-out taps can resume',
    () async {
      final provider = FakePushProvider();
      final client = ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      )..token = 'account-a';
      final opened = <Map<String, dynamic>>[];
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
        onNotificationOpened: opened.add,
      );
      await service.startAuthenticatedSession();
      provider.openedController.add({'_message_id': 'stale'});
      await service.endAuthenticatedSession();
      expect(opened, isEmpty);
      client.clearToken();
      await service.initializeTapHandling();
      provider.openedController.add({'_message_id': 'login-intent'});
      await waitUntil(() => opened.isNotEmpty);
      client.token = 'account-b';
      provider.openedController.add({'_message_id': 'old-listener'});
      await service.startAuthenticatedSession();
      provider.openedController.add({'_message_id': 'new-session'});
      await waitUntil(() => opened.length == 2);
      expect(opened.map((data) => data['_message_id']), [
        'login-intent',
        'new-session',
      ]);
      await service.dispose();
      await provider.close();
    },
  );

  test('disabled and unsupported environments do nothing', () async {
    final provider = FakePushProvider();
    final client = ApiClient(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final disabled = PushNotificationService(
      apiClient: client,
      provider: provider,
      enabled: false,
      platformSupported: true,
    );
    await disabled.startAuthenticatedSession();
    await disabled.initializeTapHandling();
    final unsupported = PushNotificationService(
      apiClient: client,
      provider: provider,
      enabled: true,
      platformSupported: false,
    );
    await unsupported.startAuthenticatedSession();
    await unsupported.initializeTapHandling();
    expect(provider.initializeCalls, 0);
    await provider.close();
  });

  test(
    'authenticated registration sends FID token and Android platform',
    () async {
      final requests = <http.Request>[];
      final provider = FakePushProvider();
      final client = ApiClient(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"success":true}', 200);
        }),
      )..token = 'auth-token';
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
      );
      await service.startAuthenticatedSession();
      expect(requests.single.url.path, '/api/push/devices/register/');
      expect(requests.single.headers['Authorization'], 'Token auth-token');
      expect(jsonDecode(requests.single.body), {
        'firebase_installation_id': 'fid-one',
        'fcm_registration_token': 'token-one',
        'platform': 'android',
      });
      await service.dispose();
      await provider.close();
    },
  );

  test(
    'web provider lifecycle initializes and registers the web platform',
    () async {
      final requests = <http.Request>[];
      final provider = FakePushProvider()..platformValue = 'web';
      final client = ApiClient(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"success":true}', 200);
        }),
      )..token = 'web-auth-token';
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
      );

      await service.startAuthenticatedSession();
      expect(provider.initializeCalls, 1);
      expect(jsonDecode(requests.single.body), {
        'firebase_installation_id': 'fid-one',
        'fcm_registration_token': 'token-one',
        'platform': 'web',
      });

      await service.endAuthenticatedSession();
      expect(requests.last.url.path, '/api/push/devices/unregister/');
      expect(jsonDecode(requests.last.body), {
        'firebase_installation_id': 'fid-one',
      });
      await provider.close();
    },
  );

  test('web token refresh re-registers the replacement token', () async {
    final bodies = <Map<String, dynamic>>[];
    final provider = FakePushProvider()..platformValue = 'web';
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((request) async {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('{}', 200);
        }),
      ),
      provider: provider,
      enabled: true,
      platformSupported: true,
    );

    await service.startAuthenticatedSession();
    provider.tokenController.add('web-token-rotated');
    await Future<void>.delayed(Duration.zero);

    expect(bodies.last['platform'], 'web');
    expect(bodies.last['fcm_registration_token'], 'web-token-rotated');
    await service.dispose();
    await provider.close();
  });

  test(
    'permission denial and initialization failure do not register',
    () async {
      var requests = 0;
      final client = ApiClient(
        client: MockClient((_) async {
          requests++;
          return http.Response('{}', 200);
        }),
      );
      final denied = FakePushProvider()..permissionGranted = false;
      await PushNotificationService(
        apiClient: client,
        provider: denied,
        enabled: true,
        platformSupported: true,
      ).startAuthenticatedSession();
      final failing = FakePushProvider()..failInitialize = true;
      await PushNotificationService(
        apiClient: client,
        provider: failing,
        enabled: true,
        platformSupported: true,
      ).startAuthenticatedSession();
      expect(requests, 0);
      await denied.close();
      await failing.close();
    },
  );

  test(
    'identifier and token rotation re-register without duplicate listeners',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final provider = FakePushProvider();
      final service = PushNotificationService(
        apiClient: ApiClient(
          client: MockClient((request) async {
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response('{}', 200);
          }),
        ),
        provider: provider,
        enabled: true,
        platformSupported: true,
      );
      await service.startAuthenticatedSession();
      await service.startAuthenticatedSession();
      provider.tokenController.add('token-two');
      await Future<void>.delayed(Duration.zero);
      provider.installationController.add('fid-two');
      await Future<void>.delayed(Duration.zero);
      expect(
        bodies
            .where((body) => body['fcm_registration_token'] == 'token-two')
            .length,
        2,
      );
      expect(bodies.last['firebase_installation_id'], 'fid-two');
      await service.dispose();
      await provider.close();
    },
  );

  test(
    'logout unregisters installation and tolerates backend failure',
    () async {
      final paths = <String>[];
      final provider = FakePushProvider();
      final service = PushNotificationService(
        apiClient: ApiClient(
          client: MockClient((request) async {
            paths.add(request.url.path);
            if (request.url.path.endsWith('/unregister/')) {
              throw Exception('offline');
            }
            return http.Response('{}', 200);
          }),
        ),
        provider: provider,
        enabled: true,
        platformSupported: true,
      );
      await service.startAuthenticatedSession();
      await service.unregisterCurrentInstallation();
      expect(paths, contains('/api/push/devices/unregister/'));
      await service.dispose();
      await provider.close();
    },
  );

  test(
    'account switching performs a fresh authenticated registration',
    () async {
      final authorization = <String?>[];
      final provider = FakePushProvider();
      final client = ApiClient(
        client: MockClient((request) async {
          if (request.url.path.endsWith('/register/')) {
            authorization.add(request.headers['Authorization']);
          }
          return http.Response('{}', 200);
        }),
      )..token = 'first-account';
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
      );
      await service.startAuthenticatedSession();
      client.token = 'second-account';
      await service.startAuthenticatedSession();
      expect(authorization, ['Token first-account', 'Token second-account']);
      await service.dispose();
      await provider.close();
    },
  );

  test('foreground and opened message callbacks are safe', () async {
    final foreground = <Map<String, dynamic>>[];
    final opened = <Map<String, dynamic>>[];
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
      provider: provider,
      enabled: true,
      platformSupported: true,
      onForegroundMessage: foreground.add,
      onNotificationOpened: opened.add,
    );
    await service.startAuthenticatedSession();
    provider.foregroundController.add({'notification_id': '1'});
    provider.openedController.add({'notification_id': '2'});
    await Future<void>.delayed(Duration.zero);
    expect(foreground.single['notification_id'], '1');
    expect(opened.single['notification_id'], '2');
    await service.dispose();
    await provider.close();
  });

  test('in-flight registration settles before logout unregisters', () async {
    final registerResponse = Completer<http.Response>();
    final paths = <String>[];
    final provider = FakePushProvider();
    final client = ApiClient(
      client: MockClient((request) {
        paths.add(request.url.path);
        if (request.url.path.endsWith('/register/')) {
          return registerResponse.future;
        }
        return Future.value(http.Response('{}', 200));
      }),
    )..token = 'account-a';
    final service = PushNotificationService(
      apiClient: client,
      provider: provider,
      enabled: true,
      platformSupported: true,
    );

    final start = service.startAuthenticatedSession();
    await waitUntil(() => paths.length == 1);
    final logout = service.endAuthenticatedSession();
    await Future<void>.delayed(Duration.zero);
    expect(paths, ['/api/push/devices/register/']);
    registerResponse.complete(http.Response('{}', 200));
    await start;
    await logout;
    expect(paths, [
      '/api/push/devices/register/',
      '/api/push/devices/unregister/',
    ]);
    await provider.close();
  });

  test('current-token registration 401 cannot deadlock invalidation', () async {
    final paths = <String>[];
    final provider = FakePushProvider();
    final invalidationDone = Completer<void>();
    var invalidations = 0;
    late PushNotificationService service;
    final client = ApiClient(
      client: MockClient((request) async {
        paths.add(request.url.path);
        return http.Response('{}', 401);
      }),
      onUnauthorized: () async {
        invalidations++;
        await service.endAuthenticatedSession();
        invalidationDone.complete();
      },
    )..token = 'account-a';
    service = PushNotificationService(
      apiClient: client,
      provider: provider,
      enabled: true,
      platformSupported: true,
    );

    await service.startAuthenticatedSession().timeout(
      const Duration(seconds: 1),
    );
    await invalidationDone.future.timeout(const Duration(seconds: 1));
    expect(invalidations, 1);
    expect(paths, [
      '/api/push/devices/register/',
      '/api/push/devices/unregister/',
    ]);

    provider.tokenController.add('late-token');
    provider.installationController.add('late-fid');
    await Future<void>.delayed(Duration.zero);
    expect(paths.where((path) => path.endsWith('/register/')).length, 1);
    await provider.close();
  });

  test('post-logout identifier callbacks cannot register', () async {
    final paths = <String>[];
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((request) async {
          paths.add(request.url.path);
          return http.Response('{}', 200);
        }),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
    );
    await service.startAuthenticatedSession();
    await service.endAuthenticatedSession();
    paths.clear();
    provider.tokenController.add('late-token');
    provider.installationController.add('late-fid');
    await Future<void>.delayed(Duration.zero);
    expect(paths, isEmpty);
    expect(provider.tokenController.hasListener, isFalse);
    expect(provider.installationController.hasListener, isFalse);
    await provider.close();
  });

  test('permission denial still leaves logout able to unregister', () async {
    final paths = <String>[];
    final provider = FakePushProvider()..permissionGranted = false;
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((request) async {
          paths.add(request.url.path);
          return http.Response('{}', 200);
        }),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
    );
    await service.startAuthenticatedSession();
    await service.endAuthenticatedSession();
    expect(paths, ['/api/push/devices/unregister/']);
    await provider.close();
  });

  test(
    'startup failure after FID lookup still unregisters known FID',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final provider = FakePushProvider()..failTokenLookup = true;
      final service = PushNotificationService(
        apiClient: ApiClient(
          client: MockClient((request) async {
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response('{}', 200);
          }),
        )..token = 'account-a',
        provider: provider,
        enabled: true,
        platformSupported: true,
      );
      await service.startAuthenticatedSession();
      await service.endAuthenticatedSession();
      expect(bodies.single['firebase_installation_id'], 'fid-one');
      await provider.close();
    },
  );

  test(
    'account switch waits out stale callback and uses session auth',
    () async {
      final delayedRegistration = Completer<http.Response>();
      final requests = <http.Request>[];
      var registrations = 0;
      final provider = FakePushProvider();
      final client = ApiClient(
        client: MockClient((request) {
          requests.add(request);
          if (request.url.path.endsWith('/register/')) {
            registrations++;
            if (registrations == 2) return delayedRegistration.future;
          }
          return Future.value(http.Response('{}', 200));
        }),
      )..token = 'account-a';
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
      );
      await service.startAuthenticatedSession();
      provider.tokenController.add('late-a-token');
      await waitUntil(() => registrations == 2);

      final logoutA = service.endAuthenticatedSession();
      client.token = 'account-b';
      final loginB = service.startAuthenticatedSession();
      delayedRegistration.complete(http.Response('{}', 200));
      await logoutA;
      await loginB;

      expect(
        requests.map((request) => request.headers['Authorization']).toList(),
        [
          'Token account-a',
          'Token account-a',
          'Token account-a',
          'Token account-b',
        ],
      );
      expect(requests[2].url.path, '/api/push/devices/unregister/');
      expect(requests.last.url.path, '/api/push/devices/register/');
      await service.endAuthenticatedSession();
      await provider.close();
    },
  );

  test('repeated sessions replace rather than accumulate listeners', () async {
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
    );
    await service.startAuthenticatedSession();
    await service.startAuthenticatedSession();
    expect(provider.installationListeners, 1);
    expect(provider.tokenListeners, 1);
    await service.endAuthenticatedSession();
    await service.startAuthenticatedSession();
    expect(provider.installationListeners, 2);
    expect(provider.tokenListeners, 2);
    await service.endAuthenticatedSession();
    expect(provider.installationController.hasListener, isFalse);
    expect(provider.tokenController.hasListener, isFalse);
    await provider.close();
  });

  test('resume reconciles once and does not prompt or duplicate listeners', () async {
    final requests = <http.Request>[];
    var clock = DateTime(2026, 12, 23, 10);
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{"success":true}', 200);
        }),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
      now: () => clock,
    );
    await service.startAuthenticatedSession();
    final initialRequests = requests.length;
    await service.reconcileOnResume();
    await service.reconcileOnResume();
    expect(requests.length, initialRequests + 1);
    expect(provider.permissionCalls, 0);
    expect(provider.installationListeners, 1);
    expect(provider.tokenListeners, 1);
    clock = clock.add(const Duration(minutes: 5, seconds: 1));
    await service.reconcileOnResume();
    expect(requests.length, initialRequests + 2);
    expect(provider.installationListeners, 1);
    await service.dispose();
    await provider.close();
  });

  test('stale registration is renewed once and old row is cleaned up', () async {
    final paths = <String>[];
    final provider = FakePushProvider();
    provider.onDeleteRegistrationToken = () {
      provider.installationId = 'fresh-fid';
      provider.token = 'fresh-token';
    };
    var registrations = 0;
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path.endsWith('/register/')) {
            registrations++;
            return http.Response(
              registrations == 1
                  ? '{"success":true,"refresh_required":true}'
                  : '{"success":true}',
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
    );
    await service.startAuthenticatedSession();
    expect(registrations, 2);
    expect(provider.deleteRegistrationTokenCalls, 1);
    expect(paths, [
      '/api/push/devices/register/',
      '/api/push/devices/register/',
      '/api/push/devices/unregister/',
    ]);
    await service.dispose();
    await provider.close();
  });

  test('network registration failure is recovered on a later resume', () async {
    var clock = DateTime(2026, 12, 23, 10);
    var attempts = 0;
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async {
          attempts++;
          if (attempts == 1) throw Exception('offline');
          return http.Response('{"success":true}', 200);
        }),
      )..token = 'account-a',
      provider: provider,
      enabled: true,
      platformSupported: true,
      now: () => clock,
    );
    await service.startAuthenticatedSession();
    expect(attempts, 1);
    clock = clock.add(const Duration(minutes: 5, seconds: 1));
    await service.reconcileOnResume();
    expect(attempts, 2);
    await service.dispose();
    await provider.close();
  });

  test('foreground event is displayed once per notification id', () async {
    final foreground = <Map<String, dynamic>>[];
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
      provider: provider,
      enabled: true,
      platformSupported: true,
      onForegroundMessage: foreground.add,
    );
    await service.startAuthenticatedSession();
    provider.foregroundController.add({'notification_id': '543'});
    provider.foregroundController.add({'notification_id': '543'});
    provider.foregroundController.add({'notification_id': '544'});
    await waitUntil(() => provider.foregroundNotificationCalls == 2);
    expect(foreground.map((data) => data['notification_id']), ['543', '544']);
    await service.dispose();
    await provider.close();
  });
}
