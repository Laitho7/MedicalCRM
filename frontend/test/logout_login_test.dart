import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:frontend/features/push_notifications/push_notification_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'push_notification_service_test.dart' show FakePushProvider;

void main() {
  for (final scenario in [
    'login',
    'cleanup failure',
    'stored session',
    'stored session timeout',
  ]) {
    final cleanupFails = scenario == 'cleanup failure';
    final storedSession = scenario.startsWith('stored session');
    var networkFails = scenario == 'stored session timeout';
    testWidgets(
      '$scenario launch logout login clears auth and replaces the navigator',
      (tester) async {
        final originalClient = apiClient;
        final originalPush = pushNotificationService;
        final provider = FakePushProvider();
        String? storedToken = storedSession ? 'session-1' : null;
        var logins = storedSession ? 1 : 0;
        var loggedOut = false;
        final requests = <String>[];
        const storage = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          storage,
          (call) async {
            if (call.method == 'read') return storedToken;
            if (call.method == 'write') {
              storedToken = call.arguments['value'] as String;
            }
            if (call.method == 'delete') storedToken = null;
            return null;
          },
        );
        apiClient = ApiClient(
          client: MockClient((request) async {
            final path = request.url.path;
            requests.add(path);
            if (path.endsWith('/auth/me/')) {
              expect(request.headers['Authorization'], 'Token session-1');
              if (networkFails) {
                return Future<http.Response>.delayed(
                  const Duration(seconds: 30),
                  () => http.Response('{}', 200),
                );
              }
              return http.Response(
                jsonEncode({
                  'user': {'role': 'manager', 'username': 'tester'},
                }),
                200,
              );
            }
            if (path.endsWith('/auth/login/')) {
              logins++;
              loggedOut = false;
              return http.Response(
                jsonEncode({
                  'success': true,
                  'token': 'session-$logins',
                  'user': {'role': 'manager', 'username': 'tester'},
                }),
                200,
              );
            }
            if (path.endsWith('/auth/logout/')) loggedOut = true;
            if (cleanupFails && path.endsWith('/push/devices/unregister/')) {
              throw http.ClientException('push cleanup unavailable');
            }
            if (path.endsWith('/push/devices/unregister/') && loggedOut) {
              return http.Response('{}', 401);
            }
            return http.Response('{}', 200);
          }),
          onUnauthorized: appSessionController.invalidate,
        );
        pushNotificationService = PushNotificationService(
          apiClient: apiClient,
          provider: provider,
          enabled: true,
          platformSupported: true,
          onSessionEnded: notificationTapNavigation.clearSession,
        );
        addTearDown(() async {
          await pushNotificationService.dispose();
          await provider.close();
          apiClient.close();
          apiClient = originalClient;
          pushNotificationService = originalPush;
          AppSession.clear();
          notificationTapNavigation.resetNavigator();
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            storage,
            null,
          );
        });
        await tester.pumpWidget(const MedicalCrmApp());
        await tester.pumpAndSettle();
        if (networkFails) {
          expect(find.byType(AdminDashboardPage), findsNothing);
          await tester.pump(const Duration(seconds: 26));
          await tester.pumpAndSettle();
          expect(
            find.text(
              'The request timed out. Please check your connection and try again.',
            ),
            findsOneWidget,
          );
          expect(storedToken, 'session-1');
          expect(provider.permissionCalls, 0);
          networkFails = false;
          await tester.tap(find.text('Retry'));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 5));
        }
        Future<void> login() async {
          await tester.enterText(find.byType(TextField).at(0), 'tester');
          await tester.enterText(find.byType(TextField).at(1), 'test-password');
          await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
          await tester.pumpAndSettle();
          expect(find.byType(AdminDashboardPage), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        if (storedSession) {
          expect(find.byType(AdminDashboardPage), findsOneWidget);
          expect(AppSession.token, 'session-1');
          expect(storedToken, 'session-1');
          expect(requests.where((p) => p.endsWith('/auth/login/')), isEmpty);
          expect(tester.takeException(), isNull);
        } else {
          await login();
        }
        final previousNavigator =
            notificationTapNavigation.navigatorKey.currentState;
        var completed = false;
        final logout =
            confirmLogout(tester.element(find.byType(AdminDashboardPage))).then(
              (_) {
                completed = true;
              },
            );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Sign Out'));
        await tester.runAsync(() async {
          for (var i = 0; i < 100 && !completed; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        });
        await tester.pumpAndSettle();
        expect(
          completed,
          isTrue,
          reason: 'Logout must not deadlock in unauthorized teardown',
        );
        await logout;
        expect(find.byType(LoginPage), findsOneWidget);
        expect(apiClient.token, isNull);
        expect(AppSession.token, isNull);
        expect(storedToken, isNull);
        expect(
          notificationTapNavigation.navigatorKey.currentState,
          isNot(same(previousNavigator)),
        );
        expect(
          requests.where((p) => p.endsWith('/push/devices/unregister/')),
          hasLength(1),
        );
        await pushNotificationService.endAuthenticatedSession();
        expect(
          requests.where((p) => p.endsWith('/push/devices/unregister/')),
          hasLength(1),
        );
        await login();
        expect(AppSession.token, 'session-2');
        expect(storedToken, 'session-2');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
