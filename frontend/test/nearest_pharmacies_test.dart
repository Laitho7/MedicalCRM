import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('representative can search, add multiple pharmacies, and remove one',
      (tester) async {
    final originalClient = apiClient;
    Map<String, dynamic>? submitted;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/representatives/')) {
          return http.Response('[]', 200);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/areas/')) {
          return http.Response('[]', 200);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/pharmacies/')) {
          return http.Response(
            jsonEncode([
              {'id': 11, 'name': 'Alpha Pharmacy', 'area_name': 'Central'},
              {'id': 12, 'name': 'Beta Pharmacy', 'area_name': 'Central'},
            ]),
            200,
          );
        }
        if (request.method == 'PATCH') {
          submitted = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{}', 200);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: EditAdminEntityPage(
          entityType: 'Doctor',
          entity: {
            'id': 1,
            'name': 'Doctor',
            'area_name': 'Central',
            'rating': 'A',
            'related_pharmacies': [],
          },
          representativeOnly: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final search = find.byWidgetPredicate(
      (widget) => widget is TextField &&
          widget.decoration?.labelText == 'Search nearest pharmacies (optional)',
    );
    await tester.enterText(search, 'Alpha');
    await tester.pump();
    await tester.tap(find.byTooltip('Add pharmacy'));
    await tester.enterText(search, 'Beta');
    await tester.pump();
    await tester.tap(find.byTooltip('Add pharmacy'));
    await tester.pump();

    expect(find.text('Alpha Pharmacy'), findsOneWidget);
    expect(find.text('Beta Pharmacy'), findsOneWidget);
    expect(find.byTooltip('Add pharmacy'), findsNothing);

    await tester.tap(find.byIcon(Icons.cancel).last);
    await tester.tap(find.text('Save Doctor'));
    await tester.pumpAndSettle();
    expect(submitted?['related_pharmacy_ids'], [11]);
  });
}
