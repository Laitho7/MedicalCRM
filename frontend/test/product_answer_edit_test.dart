import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/product_questions/answer_dialog.dart';
import 'package:frontend/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const question = <String, dynamic>{
  'id': 1,
  'report': 1,
  'question_text': 'Original question',
  'asking_representative_name': 'Original Sender',
  'answer_text': 'Current answer',
  'status': 'answered',
  'answer_version': 3,
  'answer_edited_at': '2026-11-30',
  'report_details': <String, dynamic>{'customer_name': 'Customer'},
};

void main() {
  testWidgets('edit prepopulates; cancel never saves; save sends version', (
    tester,
  ) async {
    var calls = 0;
    Future<int> save(String text, int version) async {
      calls++;
      expect(text, 'Changed answer');
      expect(version, 3);
      return 200;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => AnswerDialog(question: question, save: save),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Current answer'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Discard');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Current answer'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Changed answer');
    await tester.tap(find.text('Save answer'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.byType(AnswerDialog), findsNothing);
  });

  for (final status in [500, 409]) {
    testWidgets('failed save $status retains draft', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnswerDialog(
              question: question,
              save: (_, _) async => status,
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'Unsaved draft');
      await tester.tap(find.text('Save answer'));
      await tester.pumpAndSettle();
      expect(find.text('Unsaved draft'), findsOneWidget);
      expect(find.byType(AnswerDialog), findsOneWidget);
      if (status == 409) {
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
      }
    });
  }

  testWidgets(
    'inbox and details show sender and Edited at narrow RTL large text',
    (tester) async {
      final original = apiClient;
      apiClient = ApiClient(
        client: MockClient(
          (request) async => http.Response(
            request.url.path.endsWith('/product-questions/')
                ? jsonEncode([question])
                : '{}',
            200,
          ),
        ),
      );
      addTearDown(() {
        apiClient.close();
        apiClient = original;
      });
      tester.view.resetPhysicalSize();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.6)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: const ProductManagerHomePage(signedInName: 'PM'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Original Sender'), findsOneWidget);
      expect(find.textContaining('Edited'), findsOneWidget);
      expect(find.byTooltip('Edit answer'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Original question'));
      await tester.pumpAndSettle();
      expect(find.text('Original Sender'), findsOneWidget);
      expect(find.text('Edited'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
