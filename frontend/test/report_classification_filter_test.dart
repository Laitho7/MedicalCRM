import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart' show AdminRecentReportsPage;
import 'package:http/http.dart' as http;

class _ClassificationClient extends http.BaseClient {
  final List<Uri> requests = <Uri>[];
  final Completer<http.StreamedResponse> delayedAPlus =
      Completer<http.StreamedResponse>();
  bool delayAPlus = false;
  bool bulkReadCalled = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    final path = request.url.path;
    final classification = request.url.queryParameters['classification'];

    if (path == '/api/representatives/') {
      return _jsonResponse([
        {
          'id': 3,
          'full_name': 'Representative',
          'unread_report_count': classification == 'A+' ? 2 : 1,
        },
      ]);
    }
    if (path == '/api/reports/bulk-state/preview/') {
      expect(classification, 'A+');
      return _jsonResponse({'matching_count': 2, 'unread_count': 2});
    }
    if (path == '/api/reports/bulk-state/') {
      expect(classification, 'A+');
      bulkReadCalled = true;
      return _jsonResponse({
        'updated_count': 2,
        'updated_ids': [1, 2],
      });
    }
    if (path != '/api/reports/') {
      throw StateError('Unexpected request: ${request.url}');
    }

    if (classification == 'A+' && delayAPlus) {
      delayAPlus = false;
      return delayedAPlus.future;
    }
    if (classification == 'A+') {
      return _jsonResponse(
        _page([
          _report(1, 'A+ doctor', 'doctor', 'A+', false),
          _report(2, 'A+ pharmacy', 'pharmacy', 'A+', false),
        ], unread: bulkReadCalled ? 0 : 2),
      );
    }
    if (classification == 'UNRATED') {
      return _jsonResponse(
        _page([
          _report(3, 'Unrated doctor', 'doctor', 'UNRATED', true),
        ], unread: 0),
      );
    }
    return _jsonResponse(
      _page([
        _report(1, 'A+ doctor', 'doctor', 'A+', false),
        _report(4, 'B pharmacy', 'pharmacy', 'B', true),
      ], unread: 1),
    );
  }
}

Map<String, dynamic> _report(
  int id,
  String name,
  String type,
  String rating,
  bool isRead,
) => {
  'id': id,
  'doctor': type == 'doctor' ? id : null,
  'pharmacy': type == 'pharmacy' ? id : null,
  'customer_name': name,
  'customer_type': type,
  'customer_rating': rating,
  'representative': 3,
  'representative_name': 'Representative',
  'governorate': 'Damascus',
  'visit_date': '2026-10-01',
  'report': 'Report body',
  'is_draft': false,
  'is_read': isRead,
  'is_bookmarked': false,
};

Map<String, dynamic> _page(
  List<Map<String, dynamic>> rows, {
  required int unread,
}) => {
  'count': rows.length,
  'filtered_total': rows.length,
  'viewer_unread_count': unread,
  'loaded_count': rows.length,
  'bookmarked_count': 0,
  'governorates': [
    {'name': 'Damascus', 'unread_count': unread},
  ],
  'next': null,
  'previous': null,
  'results': rows,
};

http.StreamedResponse _jsonResponse(Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200);

Future<void> _chooseClassification(WidgetTester tester, String label) async {
  await tester.tap(
    find.byWidgetPredicate(
      (widget) => widget is DropdownButtonFormField<String>,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'classification options filter doctor and pharmacy reports and bulk scope',
    (tester) async {
      final client = _ClassificationClient();
      apiClient = ApiClient(client: client)..token = 'manager-token';

      await tester.pumpWidget(
        const MaterialApp(home: AdminRecentReportsPage()),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Customer classification'), findsOneWidget);
      expect(find.textContaining('linked rating'), findsOneWidget);

      await _chooseClassification(tester, 'A+');
      await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
      await tester.pumpAndSettle();
      expect(find.text('A+ doctor'), findsOneWidget);
      expect(find.text('A+ pharmacy'), findsOneWidget);
      expect(find.text('B pharmacy'), findsNothing);
      expect(
        client.requests.any(
          (uri) =>
              uri.path == '/api/reports/' &&
              uri.queryParameters['classification'] == 'A+',
        ),
        isTrue,
      );
      expect(
        client.requests.any(
          (uri) =>
              uri.path == '/api/representatives/' &&
              uri.queryParameters['classification'] == 'A+',
        ),
        isTrue,
      );

      await tester.tap(find.text('Mark all matching as read'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Mark matching as read'),
      );
      await tester.pumpAndSettle();
      expect(client.bulkReadCalled, isTrue);
      expect(find.textContaining('Viewer unread: 0'), findsOneWidget);
    },
  );

  testWidgets('classification changes reject delayed stale responses', (
    tester,
  ) async {
    final client = _ClassificationClient();
    apiClient = ApiClient(client: client)..token = 'manager-token';

    await tester.pumpWidget(const MaterialApp(home: AdminRecentReportsPage()));
    await tester.pumpAndSettle();

    await _chooseClassification(tester, 'A+');
    client.delayAPlus = true;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();

    await _chooseClassification(tester, 'Unrated');
    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('Unrated doctor'), findsOneWidget);

    client.delayedAPlus.complete(
      _jsonResponse(
        _page([
          _report(1, 'Stale A+ doctor', 'doctor', 'A+', false),
        ], unread: 1),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Stale A+ doctor'), findsNothing);
    expect(find.text('Unrated doctor'), findsOneWidget);
  });

  testWidgets(
    'report type and classification controls stay readable on narrow screens',
    (tester) async {
      final client = _ClassificationClient();
      apiClient = ApiClient(client: client)..token = 'manager-token';
      addTearDown(() {
        apiClient.close();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
        for (final width in [320.0, 375.0, 390.0, 430.0]) {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.25)),
                child: Directionality(textDirection: direction, child: child!),
              ),
              home: const AdminRecentReportsPage(),
            ),
          );
          await tester.pumpAndSettle();

          final typeControl = tester.getRect(
            find.byType(SegmentedButton<String>).at(1),
          );
          final classificationControl = tester.getRect(
            find.byType(DropdownButtonFormField<String>).first,
          );
          expect(typeControl.width, greaterThanOrEqualTo(width - 40));
          expect(classificationControl.width, greaterThanOrEqualTo(width - 40));
          expect(classificationControl.top, greaterThan(typeControl.bottom));
          expect(typeControl.height, lessThan(100));
          expect(find.text('Doctors'), findsOneWidget);
          expect(find.text('Pharmacies'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
