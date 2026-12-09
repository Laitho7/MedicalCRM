import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('operational status labels do not reinterpret rating X', () {
    expect(operationalStatusLabel('ACTIVE'), 'Active');
    expect(operationalStatusLabel('CLOSED'), 'Closed');
    expect(operationalStatusLabel('DECEASED'), 'Deceased');
    expect(operationalStatusLabel('X'), 'Unknown status (X)');
    expect(operationalStatusLabel(null), 'Not provided');
    expect(operationalStatusLabel(''), 'Not provided');
  });

  testWidgets(
    'management cards distinguish classification from every stored or missing status',
    (tester) async {
      for (final status in [
        ...operationalStatusValues,
        null,
        '',
        'UNRECOGNIZED',
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AdminEntityCard(
                entity: {
                  '_entity_type': 'Doctor',
                  'name': 'Doctor',
                  'rating': 'A+',
                  'operational_status': status,
                },
                onTap: () {},
              ),
            ),
          ),
        );
        expect(find.textContaining('Rating: A+'), findsOneWidget);
        expect(
          find.textContaining('Status: ${operationalStatusLabel(status)}'),
          findsOneWidget,
        );
        if (status == null || status == '' || status == 'UNRECOGNIZED') {
          expect(find.textContaining('Status: Active'), findsNothing);
        }
      }
    },
  );

  testWidgets('customer form submits status and note without changing rating', (
    tester,
  ) async {
    final originalClient = apiClient;
    Map<String, dynamic>? submitted;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/areas/')) {
          return http.Response('[]', 200);
        }
        if (request.method == 'PATCH') {
          submitted = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{}', 200);
        }
        return http.Response('[]', 200);
      }),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: EditAdminEntityPage(
          entityType: 'Pharmacy',
          entity: {
            'id': 4,
            'name': 'Pharmacy',
            'area_name': 'Central',
            'rating': 'B',
            'operational_status': 'ACTIVE',
            'operational_status_note': '',
          },
          representativeOnly: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final statusDropdown = find.byWidgetPredicate(
      (widget) =>
          widget is DropdownButtonFormField<String> &&
          widget.decoration.labelText == 'Operational status',
    );
    await tester.ensureVisible(statusDropdown);
    await tester.pumpAndSettle();
    await tester.tap(statusDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Closed').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Status note'),
      'مغلق',
    );
    await tester.ensureVisible(find.text('Save Pharmacy'));
    await tester.tap(find.text('Save Pharmacy'));
    await tester.pumpAndSettle();

    expect(submitted?['operational_status'], 'CLOSED');
    expect(submitted?['operational_status_note'], 'مغلق');
    expect(submitted?['rating'], 'B');
  });
}
