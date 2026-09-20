import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('representative form submits a null manager when unassigned', (
    tester,
  ) async {
    final originalClient = apiClient;
    Map<String, dynamic>? submitted;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/managers/')) {
          return http.Response('[]', 200);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/areas/')) {
          return http.Response('[{"id": 1, "name": "Aleppo"}]', 200);
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/representatives/')) {
          submitted = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"id": 4, "manager": null}', 201);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(home: AddAdminRepresentativePage()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Manager (optional)'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Unassigned');
    await tester.enterText(fields.at(1), 'Representative');
    await tester.enterText(fields.at(2), 'unassigned-rep');
    await tester.enterText(fields.at(3), 'safe-password');
    await tester.enterText(fields.at(5), '0500000000');
    await tester.tapAt(const Offset(400, 580));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aleppo').last);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Representative'));
    await tester.pumpAndSettle();

    expect(submitted?['manager'], isNull);
    expect(find.byType(AddAdminRepresentativePage), findsNothing);
  });

  testWidgets('representative deletion conflict directs the GM to disable', (
    tester,
  ) async {
    final originalClient = apiClient;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'id': 7,
              'username': 'rep-one',
              'full_name': 'Rep One',
              'email': '',
              'phone': '',
              'area_name': 'Aleppo',
              'manager_name': 'Manager One',
              'is_active': true,
            }),
            200,
          );
        }
        if (request.method == 'DELETE') {
          return http.Response(
            jsonEncode({
              'detail':
                  'This staff account has related business history and cannot be deleted. Disable the account instead.',
            }),
            409,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(home: AdminRepresentativeDetailsPage(representativeId: 7)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete Representative'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Disable the account instead'),
      findsOneWidget,
    );
  });
}
