import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status);

void main() {
  testWidgets('doctor and pharmacy Add Gift forms stay inside SafeArea', (
    tester,
  ) async {
    final originalClient = apiClient;
    apiClient = ApiClient(
      client: MockClient((_) async => _json(201, {'id': 1})),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    for (final page in [
      const AddGiftPage(doctorId: 1, customerName: 'Doctor'),
      const AddGiftPage(pharmacyId: 2, customerName: 'Pharmacy'),
    ]) {
      await tester.pumpWidget(MaterialApp(home: page));
      expect(find.byType(SafeArea), findsOneWidget);
      expect(find.text('Save Gift'), findsOneWidget);
    }
  });

  testWidgets('representative can edit submitted report text and date', (
    tester,
  ) async {
    final originalClient = apiClient;
    Map<String, dynamic>? patchBody;
    final report = <String, dynamic>{
      'id': 41,
      'doctor': 7,
      'pharmacy': null,
      'representative': 3,
      'representative_name': 'Rep One',
      'visit_date': '2026-10-01',
      'report': 'Original text',
      'customer_name': 'Doctor One',
      'customer_type': 'doctor',
      'is_draft': false,
      'created_at': '2026-10-01T09:00:00Z',
      'updated_at': '2026-10-01T09:00:00Z',
      'product_questions': [
        {
          'id': 9,
          'assigned_product_manager': 5,
          'question_text': 'Question',
          'answer_text': 'Existing answer',
          'status': 'answered',
        },
      ],
    };
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/reports/41/')) {
          return _json(200, report);
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/product-managers/')) {
          return _json(200, []);
        }
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/reports/41/')) {
          patchBody = jsonDecode(request.body) as Map<String, dynamic>;
          return _json(200, {
            ...report,
            'visit_date': patchBody!['visit_date'],
            'report': patchBody!['report'],
          });
        }
        return _json(200, {});
      }),
    );
    AppSession.user = {'role': 'representative'};
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
      AppSession.clear();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AdminRecentReportDetailsPage(
          reportId: 41,
          allowEdit: true,
          onStateChanged: ({bool? isRead, bool? isBookmarked}) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit report'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Visit Report'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Report'));
    await tester.enterText(find.bySemanticsLabel('Report'), 'Edited text');
    await tester.tap(find.text('Visit date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit Report'));
    await tester.pumpAndSettle();

    expect(patchBody?['is_draft'], false);
    expect(patchBody?['report'], 'Edited text');
    expect(patchBody?['visit_date'], isNot('2026-10-01'));
  });

  testWidgets('manager customer detail exposes scoped delete action', (
    tester,
  ) async {
    final originalClient = apiClient;
    var deleted = false;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return _json(200, {
            'id': 12,
            'name': 'Scoped Doctor',
            'specialty': 'Dermatology',
            'representative_name': 'Rep One',
            'is_supportive': true,
          });
        }
        if (request.method == 'DELETE') {
          deleted = true;
          return http.Response('', 204);
        }
        return _json(200, {});
      }),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: AdminEntityDetailsPage(
          entityType: 'Doctor',
          entityId: 12,
          role: 'manager',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delete Doctor'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete Doctor'));
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
  });

  testWidgets('doctor detail shows stored clinic hours and hides blank hours', (
    tester,
  ) async {
    final originalClient = apiClient;
    var clinicHours = 'Sunday 09:00-13:00';
    apiClient = ApiClient(
      client: MockClient((request) async {
        return _json(200, {
          'id': 12,
          'name': 'Scoped Doctor',
          'specialty': 'Dermatology',
          'area_name': 'North',
          'representative_name': 'Rep One',
          'clinic_hours': clinicHours,
          'is_supportive': true,
        });
      }),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: AdminEntityDetailsPage(
          entityType: 'Doctor',
          entityId: 12,
          role: 'representative',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Clinic hours'), findsOneWidget);
    expect(find.text(clinicHours), findsOneWidget);

    clinicHours = '   ';
    await tester.pumpWidget(
      const MaterialApp(
        home: AdminEntityDetailsPage(
          entityType: 'Doctor',
          entityId: 12,
          role: 'representative',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Clinic hours'), findsNothing);
  });
}
