import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/push_notifications/push_notification_service.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'push_notification_service_test.dart' show FakePushProvider;

void main() {
  test('Product Manager role routes only to the Product Manager home', () {
    final page = authenticatedHomeForRole(
      role: 'product_manager',
      signedInName: 'Reham Halloum',
    );
    expect(page, isA<ProductManagerHomePage>());
    expect(authenticatedHomeForRole(role: 'unknown', signedInName: 'Unknown'), isNull);
  });

  testWidgets('login routes a Product Manager to the assigned-question inbox', (tester) async {
    final originalClient = apiClient;
    final originalPush = pushNotificationService;
    final provider = FakePushProvider();
    const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, (call) async => null);
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/login/')) {
          return http.Response(jsonEncode({
            'success': true,
            'token': 'pm-session',
            'user': {'role': 'product_manager', 'username': 'reham.halloum', 'full_name': 'Reham Halloum'},
          }), 200);
        }
        if (request.url.path.endsWith('/product-questions/')) return http.Response('[]', 200);
        return http.Response('{}', 200);
      }),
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
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, null);
    });

    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    await tester.enterText(find.byType(TextField).at(0), 'reham.halloum');
    await tester.enterText(find.byType(TextField).at(1), 'password');
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductManagerHomePage), findsOneWidget);
    expect(find.text('No assigned questions.'), findsOneWidget);
  });
}
