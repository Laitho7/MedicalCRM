import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('doctor not specified support status stays null on save', (
    tester,
  ) async {
    final originalClient = apiClient;
    Map<String, dynamic>? submitted;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'id': 1,
              'name': 'Doctor',
              'rating': 'A',
              'is_supportive': null,
              'interested_in_social_media': false,
            }),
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
        home: EditDoctorInfoPage(doctorId: 1, doctorName: 'Doctor'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Not specified'), findsOneWidget);
    await tester.tap(find.text('Save Doctor Info'));
    await tester.pumpAndSettle();

    expect(submitted?['is_supportive'], isNull);
    expect(
      find.text('Reason is required when the doctor is not supportive.'),
      findsNothing,
    );
  });

  testWidgets('pharmacy not specified support status stays null on save', (
    tester,
  ) async {
    final originalClient = apiClient;
    Map<String, dynamic>? submitted;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'id': 1,
              'name': 'Pharmacy',
              'rating': 'A',
              'is_supportive': null,
              'interested_in_social_media': false,
            }),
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
        home: EditPharmacistInfoPage(pharmacyId: 1, pharmacistName: 'Pharmacy'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Not specified'), findsOneWidget);
    await tester.tap(find.text('Save Pharmacist Info'));
    await tester.pumpAndSettle();

    expect(submitted?['is_supportive'], isNull);
    expect(
      find.text('Reason is required when the pharmacy is not supportive.'),
      findsNothing,
    );
  });
}
