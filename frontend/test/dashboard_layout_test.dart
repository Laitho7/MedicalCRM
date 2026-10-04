import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('representative seven-day dashboard count parses the API field', () {
    expect(parseReportsLast7DaysCount({'reports_last_7_days_count': 4}), 4);
  });

  testWidgets('dashboard overview cards fit a narrow phone layout', (
    tester,
  ) async {
    final originalClient = apiClient;
    final originalFlutterError = FlutterError.onError;
    final errors = <FlutterErrorDetails>[];
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/dashboard/')) {
          return http.Response(
            jsonEncode({
              'role': 'general_manager',
              'representatives_count': 2,
              'doctors_count': 4,
              'pharmacies_count': 3,
              'monthly_reports_count': 5,
              'due_recurring_gifts_count': 1,
              'active_or_upcoming_leaves_count': 1,
              'today_reports_count': 0,
              'draft_reports_count': 0,
              'upcoming_events_count': 0,
              'supportive_doctors_count': 0,
              'non_supportive_doctors_count': 0,
              'supportive_pharmacies_count': 0,
              'non_supportive_pharmacies_count': 0,
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    FlutterError.onError = errors.add;
    addTearDown(() {
      FlutterError.onError = originalFlutterError;
      apiClient.close();
      apiClient = originalClient;
    });

    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: AdminDashboardPage(
          role: 'general_manager',
          signedInName: 'General Manager',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    FlutterError.onError = originalFlutterError;
    expect(find.text('Active / Upcoming Leaves'), findsOneWidget);
    expect(
      errors.where(
        (details) => details.exception.toString().contains('overflowed'),
      ),
      isEmpty,
    );
  });
}
