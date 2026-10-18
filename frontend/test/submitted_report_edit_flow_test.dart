import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/report_history/report_history_page.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status);

void main() {
  testWidgets(
    'representative My Reports opens editable submitted report and saves PATCH',
    (tester) async {
      final originalClient = apiClient;
      var listLoads = 0;
      Map<String, dynamic>? patchBody;
      final summary = {
        'id': 41,
        'doctor': 7,
        'pharmacy': null,
        'representative': 3,
        'visit_date': '2026-10-01',
        'report': 'Original submitted text',
        'customer_name': 'Doctor One',
        'customer_type': 'doctor',
        'is_draft': false,
        'created_at': '2026-10-01T09:00:00Z',
      };
      Map<String, dynamic> detail({
        String date = '2026-10-01',
        String text = 'Original submitted text',
      }) => {
        ...summary,
        'visit_date': date,
        'report': text,
        'representative_name': 'Rep One',
        'updated_at': '${date}T10:00:00Z',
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
              request.url.path.endsWith('/reports/')) {
            listLoads++;
            return _json(200, [summary]);
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/reports/41/')) {
            return _json(
              200,
              detail(
                date: patchBody?['visit_date']?.toString() ?? '2026-10-01',
                text: patchBody?['report']?.toString() ??
                    'Original submitted text',
              ),
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/product-managers/')) {
            return _json(200, []);
          }
          if (request.method == 'PATCH' &&
              request.url.path.endsWith('/reports/41/')) {
            patchBody = jsonDecode(request.body) as Map<String, dynamic>;
            return _json(
              200,
              detail(
                date: patchBody!['visit_date'].toString(),
                text: patchBody!['report'].toString(),
              ),
            );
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
          home: Builder(
            builder: (context) => MyReportsPage(
              client: apiClient,
              onOpenReport: (report) => openCompletedReport(context, report),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Original submitted text'), findsOneWidget);
      await tester.tap(find.text('Original submitted text'));
      await tester.pumpAndSettle();

      expect(find.text('Edit report'), findsOneWidget);
      await tester.tap(find.text('Edit report'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Visit Report'), findsOneWidget);
      expect(find.text('2026-10-01'), findsOneWidget);

      await tester.enterText(find.bySemanticsLabel('Report'), 'Edited text');
      await tester.tap(find.bySemanticsLabel('Visit date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('5').last);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit Report'));
      await tester.pumpAndSettle();

      expect(patchBody?['is_draft'], false);
      expect(patchBody?['report'], 'Edited text');
      expect(patchBody?['visit_date'], isNot('2026-10-01'));
      expect(listLoads, greaterThan(1));
    },
  );
}
