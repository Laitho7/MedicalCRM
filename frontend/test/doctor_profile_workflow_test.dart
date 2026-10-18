import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  tearDown(() {
    AppSession.user = null;
  });

  testWidgets(
    'editing a standalone doctor links its location after confirmation',
    (tester) async {
      final originalClient = apiClient;
      Map<String, dynamic>? submitted;
      apiClient = ApiClient(
        client: MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/areas/')) {
            return http.Response('[]', 200);
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/pharmacies/')) {
            return http.Response('[]', 200);
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/doctor-profiles/')) {
            return http.Response(
              jsonEncode([
                {'id': 8, 'name': 'Shared Doctor'},
              ]),
              200,
            );
          }
          if (request.method == 'PATCH') {
            submitted = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(jsonEncode({'id': 3}), 200);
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
            representativeOnly: true,
            entity: {
              'id': 3,
              'name': 'Standalone Doctor',
              'rating': 'A',
              'clinic_hours': 'Sunday 09:00-13:00',
              'location_notes': 'Second floor',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Works at another location'));
      await tester.pump();
      final profileSearch = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Search shared doctor',
      );
      await tester.enterText(profileSearch, 'Shared');
      await tester.pump();
      await tester.tap(find.text('Shared Doctor').last);
      await tester.tap(find.text('Save Doctor'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'This links the current doctor location to the selected shared profile.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Link profile'));
      await tester.pumpAndSettle();

      expect(submitted?['doctor_profile'], 8);
      expect(submitted?['clinic_hours'], 'Sunday 09:00-13:00');
      expect(submitted?['location_notes'], 'Second floor');
    },
  );

  testWidgets(
    'editing an inverse relationship sends the stored orientation and refreshes',
    (tester) async {
      final originalClient = apiClient;
      var profileLoads = 0;
      Map<String, dynamic>? submitted;
      AppSession.user = {'role': 'general_manager'};
      apiClient = ApiClient(
        client: MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.contains('/doctor-profiles/9/')) {
            profileLoads++;
            return http.Response(
              jsonEncode({
                'id': 9,
                'name': 'Current Doctor',
                'locations': [],
                'relationships': [
                  {
                    'id': 4,
                    'related_profile': 10,
                    'related_profile_name': 'Parent Doctor',
                    'relation_type': 'child',
                    'inverse': true,
                    'note': 'Old note',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/doctor-profiles/')) {
            return http.Response(
              jsonEncode([
                {'id': 10, 'name': 'Parent Doctor'},
              ]),
              200,
            );
          }
          if (request.method == 'PATCH' &&
              request.url.path.endsWith('/doctor-profile-relationships/4/')) {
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
          home: DoctorProfilePage(profileId: 9, profileName: 'Current Doctor'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Updated note');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(submitted?['relation_type'], 'parent');
      expect(submitted?['note'], 'Updated note');
      expect(profileLoads, greaterThanOrEqualTo(2));
    },
  );

  testWidgets(
    'doctor screen searches another doctor and creates profiles through direct relationships',
    (tester) async {
      final originalClient = apiClient;
      Map<String, dynamic>? submitted;
      AppSession.user = {'role': 'general_manager'};
      apiClient = ApiClient(
        client: MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/relationships/')) {
            return http.Response(jsonEncode({'doctor_profile_id': null, 'relationships': []}), 200);
          }
          if (request.method == 'GET' && request.url.path.endsWith('/doctors/')) {
            return http.Response(jsonEncode([{'id': 2, 'name': 'Other Doctor'}]), 200);
          }
          if (request.method == 'POST' && request.url.path.endsWith('/relationships/')) {
            submitted = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(jsonEncode({'doctor_profile_id': 7, 'relationships': []}), 201);
          }
          return http.Response('{}', 200);
        }),
      );
      addTearDown(() {
        apiClient.close();
        apiClient = originalClient;
      });

      await tester.pumpWidget(const MaterialApp(home: DoctorRelationshipsPanel(doctorId: 1)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add relationship'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('doctor-relationship-search')), 'Other');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Other Doctor').last);
      await tester.pump();
      await tester.tap(find.text('Add').last);
      await tester.pumpAndSettle();

      expect(submitted?['related_doctor'], 2);
      expect(submitted?['relation_type'], 'colleague_partner');
    },
  );
}
