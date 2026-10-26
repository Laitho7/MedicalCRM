import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('shared authenticated routing preserves every supported role', () {
    expect(
      authenticatedHomeForRole(
        role: 'representative',
        signedInName: 'Representative',
      ),
      isA<DoctorListPage>(),
    );
    expect(
      authenticatedHomeForRole(
        role: 'product_manager',
        signedInName: 'Product Manager',
      ),
      isA<ProductManagerHomePage>(),
    );

    for (final role in ['manager', 'general_manager', 'report_monitor']) {
      final page = authenticatedHomeForRole(role: role, signedInName: role);
      expect(page, isA<AdminDashboardPage>());
      expect((page! as AdminDashboardPage).role, role);
    }

    expect(
      authenticatedHomeForRole(role: 'unknown', signedInName: 'Unknown'),
      isNull,
    );
  });

  testWidgets('direct login routes a successful report_monitor response', (
    tester,
  ) async {
    final originalClient = apiClient;
    const storage = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storage,
      (call) async => null,
    );
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/login/')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'token': 'local-report-monitor-token',
              'user': {
                'username': 'mansor.altaoil',
                'full_name': 'Mansor Altaoil',
                'role': 'report_monitor',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );

    addTearDown(() async {
      apiClient.close();
      apiClient = originalClient;
      AppSession.clear();
      notificationTapNavigation.resetNavigator();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        storage,
        null,
      );
    });

    await tester.pumpWidget(
      MaterialApp(theme: buildPhiTheme(), home: const LoginPage()),
    );
    await tester.enterText(find.byType(TextField).at(0), 'mansor.altaoil');
    await tester.enterText(find.byType(TextField).at(1), 'local-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign In'));
    await tester.pumpAndSettle();

    expect(find.byType(AdminDashboardPage), findsOneWidget);
    expect(
      find.text('This account does not have a valid CRM role.'),
      findsNothing,
    );
    expect(AppSession.user?['role'], 'report_monitor');
  });

  testWidgets('restored report_monitor session uses the shared router', (
    tester,
  ) async {
    final originalClient = apiClient;
    const storage = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(storage, (
      call,
    ) async {
      if (call.method == 'read') return 'stored-report-monitor-token';
      return null;
    });
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/me/')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'user': {
                'username': 'mansor.altaoil',
                'full_name': 'Mansor Altaoil',
                'role': 'report_monitor',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );

    addTearDown(() async {
      apiClient.close();
      apiClient = originalClient;
      AppSession.clear();
      notificationTapNavigation.resetNavigator();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        storage,
        null,
      );
    });

    await tester.pumpWidget(const MedicalCrmApp());
    await tester.pumpAndSettle();

    expect(find.byType(AdminDashboardPage), findsOneWidget);
    expect(
      tester.widget<AdminDashboardPage>(find.byType(AdminDashboardPage)).role,
      'report_monitor',
    );
    expect(find.byType(LoginPage), findsNothing);
  });
}
