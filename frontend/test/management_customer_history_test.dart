import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/main.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/report_history/report_history_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final role in ['manager', 'general_manager']) {
    for (final type in ['Doctor', 'Pharmacy']) {
      testWidgets('$role management $type navigation uses scoped history', (
        tester,
      ) async {
        final requests = <Uri>[];
        final writes = <String>[];
        var read = false;
        final key = type == 'Doctor' ? 'doctor_id' : 'pharmacy_id';
        final entity = {
          'id': 7,
          'name': '$type One',
          'rating': 'A+',
          'operational_status': 'CLOSED',
        };
        apiClient = ApiClient(
          client: MockClient((request) async {
            requests.add(request.url);
            if (request.method != 'GET') writes.add(request.method);
            final path = request.url.path;
            Object body = [];
            if (path.endsWith('/doctors/')) {
              body = type == 'Doctor' ? [entity] : [];
            }
            if (path.endsWith('/pharmacies/')) {
              body = type == 'Pharmacy' ? [entity] : [];
            }
            if (path.endsWith('/7/')) body = entity;
            if (path.contains('/reports/')) {
              expect(request.url.queryParameters[key], '7');
              expect(
                request.url.queryParameters.containsKey(
                  type == 'Doctor' ? 'pharmacy_id' : 'doctor_id',
                ),
                isFalse,
              );
              if (path.endsWith('/bulk-state/')) {
                read = true;
                body = {
                  'updated_ids': [1],
                  'updated_count': 1,
                };
              } else if (path.endsWith('/preview/')) {
                body = {'matching_count': 1, 'unread_count': read ? 0 : 1};
              } else {
                body = {
                  'results': [
                    {
                      'id': 1,
                      'doctor': type == 'Doctor' ? 7 : null,
                      'pharmacy': type == 'Pharmacy' ? 7 : null,
                      'customer_type': type.toLowerCase(),
                      'customer_name': '$type One',
                      'visit_date': '2026-12-01',
                      'report': 'Visible history',
                      'is_draft': false,
                      'is_read': read,
                    },
                  ],
                  'count': 1,
                  'viewer_unread_count': read ? 0 : 1,
                };
              }
            }
            if (path.endsWith('/reports/') &&
                !request.url.queryParameters.containsKey('page')) {
              body = (body as Map)['results'];
            }
            return http.Response(jsonEncode(body), 200);
          }),
        )..token = '$role-token';
        await tester.pumpWidget(
          MaterialApp(home: AdminEntitiesPage(role: role)),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('$type One'),
          400,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('$type One'));
        await tester.pumpAndSettle();
        expect(find.byType(AdminEntityDetailsPage), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byType(LatestReportsCard),
          400,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Visible history'), findsOneWidget);
        expect(writes, isEmpty);
        await tester.ensureVisible(find.text('Mark all as read'));
        await tester.tap(find.text('Mark all as read'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Mark all as read'));
        await tester.pumpAndSettle();
        expect(read, isTrue);
        expect(writes, ['POST']);
        await tester.ensureVisible(find.textContaining('View all reports'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('View all reports'));
        await tester.pumpAndSettle();
        expect(find.byType(ReportHistoryPage), findsOneWidget);
        expect(find.text('This month'), findsOneWidget);
        expect(writes, ['POST']);
        await tester.pumpWidget(const SizedBox());
        apiClient.close();
      });
    }
  }

  for (final width in [320.0, 375.0, 390.0, 430.0, 1200.0]) {
    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      testWidgets('management status and history layout $width $direction', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        apiClient = ApiClient(
          client: MockClient((request) async {
            if (request.url.path.contains('/doctors/')) {
              return http.Response(
                jsonEncode({
                  'id': 7,
                  'name': 'Doctor',
                  'rating': 'A+',
                  'operational_status': 'AWAITING_NEW_LOCATION',
                }),
                200,
              );
            }
            if (request.url.path.contains('preview')) {
              return http.Response('{"unread_count":1}', 200);
            }
            return http.Response(
              jsonEncode([
                {
                  'id': 1,
                  'doctor': 7,
                  'customer_type': 'doctor',
                  'visit_date': '2026-12-01',
                  'report': 'History report',
                  'is_draft': false,
                  'is_read': false,
                },
              ]),
              200,
            );
          }),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: Directionality(textDirection: direction, child: child!),
            ),
            home: const AdminEntityDetailsPage(
              entityType: 'Doctor',
              entityId: 7,
              role: 'manager',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Awaiting new location'), findsOneWidget);
        expect(find.text('A+'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.textContaining('View all reports'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('View all reports'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        apiClient.close();
      });
    }
  }
}
