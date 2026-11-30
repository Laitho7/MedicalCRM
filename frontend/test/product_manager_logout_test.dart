import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/core/reference_data_cache.dart';
import 'package:frontend/features/push_notifications/push_notification_service.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'push_notification_service_test.dart' show FakePushProvider;

void main() {
  for (final scenario in ['mobile', 'desktop', 'cleanup failure']) {
    testWidgets('PM $scenario logout clears session and rejects late data', (
      tester,
    ) async {
      final originalClient = apiClient;
      final originalPush = pushNotificationService;
      final provider = FakePushProvider();
      final lateQuestions = Completer<http.Response>();
      final lateAreas = Completer<http.Response>();
      String? storedToken;
      var logins = 0;
      var questionReads = 0;
      var areaReads = 0;
      final cleanupRequests = <String>[];
      const storage = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, (
        call,
      ) async {
        if (call.method == 'read') return storedToken;
        if (call.method == 'write') {
          storedToken = call.arguments['value'] as String;
        }
        if (call.method == 'delete') storedToken = null;
        return null;
      });
      apiClient = ApiClient(
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/login/')) {
            logins++;
            return http.Response(
              jsonEncode({
                'success': true,
                'token': 'pm-session-$logins',
                'user': {'role': 'product_manager', 'username': 'pm-$logins'},
              }),
              200,
            );
          }
          if (path.endsWith('/product-questions/')) {
            questionReads++;
            if (questionReads == 2) return lateQuestions.future;
            return http.Response(
              jsonEncode([
                {
                  'id': logins,
                  'question_text': 'Session $logins question',
                  'asking_representative_name': 'Recorded Sender',
                  'status': 'answered',
                  'answer_text': 'Saved answer',
                  'answer_version': 1,
                  'answer_edited_at': '2026-11-30',
                  'report_details': <String, dynamic>{},
                },
              ]),
              200,
            );
          }
          if (path.endsWith('/areas/')) {
            areaReads++;
            if (areaReads == 1) return lateAreas.future;
            return http.Response('[{"id":2,"name":"New account area"}]', 200);
          }
          if (path.endsWith('/push/devices/unregister/') ||
              path.endsWith('/auth/logout/')) {
            expect(
              request.headers['Authorization'],
              'Token pm-session-$logins',
            );
            cleanupRequests.add(path);
            if (scenario == 'cleanup failure') {
              throw http.ClientException('Offline');
            }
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
      tester.view.physicalSize = Size(scenario == 'desktop' ? 1280 : 360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() async {
        if (!lateQuestions.isCompleted) {
          lateQuestions.complete(http.Response('[]', 200));
        }
        if (!lateAreas.isCompleted) {
          lateAreas.complete(http.Response('[]', 200));
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await pushNotificationService.dispose();
        await provider.close();
        apiClient.close();
        apiClient = originalClient;
        pushNotificationService = originalPush;
        AppSession.clear();
        notificationTapNavigation.resetNavigator();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          storage,
          null,
        );
      });
      await tester.pumpWidget(const MedicalCrmApp());
      await tester.pumpAndSettle();
      Future<void> login() async {
        await tester.enterText(find.byType(TextField).at(0), 'pm');
        await tester.enterText(find.byType(TextField).at(1), 'password');
        await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
        await tester.pumpAndSettle();
        expect(find.byType(ProductManagerHomePage), findsOneWidget);
      }

      await login();
      expect(find.text('Recorded Sender'), findsOneWidget);
      expect(find.byTooltip('Edit answer'), findsOneWidget);
      expect(find.textContaining('Edited'), findsOneWidget);
      expect(find.text('Logout').hitTestable(), findsOneWidget);

      // Cancelling uses the shared dialog and retains the current session.
      await tester.tap(find.text('Logout'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(apiClient.token, 'pm-session-1');
      expect(cleanupRequests, isEmpty);

      final oldAreaRequest = areaReferenceDataCache.load(apiClient);
      await tester.tap(find.byTooltip('Refresh questions'));
      await tester.pump();
      await tester.tap(find.text('Logout'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign Out'));
      await tester.runAsync(() async {
        for (var i = 0; i < 100 && AppSession.token != null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      });
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
      expect(apiClient.token, isNull);
      expect(AppSession.token, isNull);
      expect(AppSession.user, isNull);
      expect(storedToken, isNull);
      expect(
        cleanupRequests.map(
          (p) => p.split('/').where((s) => s.isNotEmpty).last,
        ),
        ['unregister', 'logout'],
      );
      expect(
        notificationTapNavigation.navigatorKey.currentState!.canPop(),
        isFalse,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ProductManagerHomePage), findsNothing);

      // Cache clearing also applies when the next request has the same token.
      apiClient.token = 'pm-session-1';
      final freshAreas = await areaReferenceDataCache.load(apiClient);
      expect(freshAreas.single['name'], 'New account area');
      apiClient.clearToken();
      await login();
      lateQuestions.complete(
        http.Response(
          '[{"id":99,"question_text":"STALE PRIVATE QUESTION"}]',
          200,
        ),
      );
      lateAreas.complete(
        http.Response('[{"id":99,"name":"Old account area"}]', 200),
      );
      await oldAreaRequest;
      await tester.pumpAndSettle();
      expect(find.text('Session 2 question'), findsOneWidget);
      expect(find.text('STALE PRIVATE QUESTION'), findsNothing);
      expect(apiClient.token, 'pm-session-2');
      expect(
        (await areaReferenceDataCache.load(apiClient)).single['name'],
        'New account area',
      );
      expect(tester.takeException(), isNull);
    });
  }
}
