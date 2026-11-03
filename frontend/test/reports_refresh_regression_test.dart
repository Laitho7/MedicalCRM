import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart' show AdminRecentReportsPage;
import 'package:http/http.dart' as http;

class _ReportsClient extends http.BaseClient {
  _ReportsClient({this.filterResponse = false});

  final bool filterResponse;
  int pageOneRequests = 0;
  int statePatchRequests = 0;
  final List<Uri> requests = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    final path = request.url.path;
    if (request.method == 'PATCH') {
      statePatchRequests++;
      return _jsonResponse({'is_read': true, 'is_bookmarked': false});
    }
    if (path == '/api/representatives/') {
      return _jsonResponse([
        {'id': 3, 'full_name': 'Representative', 'unread_report_count': 8},
      ]);
    }
    if (path != '/api/reports/') {
      throw StateError('Unexpected request: ${request.url}');
    }

    final customerType = request.url.queryParameters['customer_type'];
    if (filterResponse && customerType == 'pharmacy') {
      return _jsonResponse(
        _page(
          [
            {
              ..._report(201, 'Filtered pharmacy report', isRead: true),
              'customer_type': 'pharmacy',
            },
          ],
          hasMore: false,
          total: 1,
          unread: 0,
        ),
      );
    }

    final page = int.tryParse(request.url.queryParameters['page'] ?? '1') ?? 1;
    if (page == 1) {
      pageOneRequests++;
      if (pageOneRequests == 1) {
        return _jsonResponse(
          _page(
            [
              _report(1, 'Customer 1', isRead: false),
              _report(2, 'Customer 2', isRead: true),
              _report(3, 'Customer 3', isRead: false),
              _report(4, 'Customer 4', isRead: true),
            ],
            hasMore: true,
            total: 8,
            unread: 4,
          ),
        );
      }
      return _jsonResponse(
        _page(
          [
            _report(99, 'New report', isRead: false),
            _report(1, 'Customer 1 updated', isRead: false),
            _report(2, 'Customer 2', isRead: true),
            _report(3, 'Customer 3', isRead: false),
          ],
          hasMore: true,
          total: 9,
          unread: 5,
        ),
      );
    }
    return _jsonResponse(
      _page(
        [
          _report(5, 'Customer 5', isRead: false),
          _report(6, 'Customer 6', isRead: false),
          _report(7, 'Customer 7', isRead: true),
          _report(8, 'Customer 8', isRead: true),
        ],
        hasMore: false,
        total: 8,
        unread: 4,
      ),
    );
  }
}

Map<String, dynamic> _report(int id, String customer, {required bool isRead}) =>
    {
      'id': id,
      'doctor': 7,
      'pharmacy': null,
      'customer_name': customer,
      'customer_type': 'doctor',
      'representative': 3,
      'representative_name': 'Representative',
      'governorate': 'Damascus',
      'visit_date': '2026-10-01',
      'report': 'Report body for $customer',
      'is_draft': false,
      'is_read': isRead,
      'is_bookmarked': false,
    };

Map<String, dynamic> _page(
  List<Map<String, dynamic>> rows, {
  required bool hasMore,
  required int total,
  required int unread,
}) => {
  'count': total,
  'filtered_total': total,
  'viewer_unread_count': unread,
  'loaded_count': rows.length,
  'bookmarked_count': 0,
  'governorates': [
    {'name': 'Damascus', 'unread_count': unread},
  ],
  'next': hasMore ? 'https://example.test/reports/?page=next' : null,
  'previous': null,
  'results': rows,
};

http.StreamedResponse _jsonResponse(Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200);

Future<void> _pumpReports(WidgetTester tester, _ReportsClient client) async {
  apiClient = ApiClient(client: client)..token = 'local-test-token';
  await tester.pumpWidget(const MaterialApp(home: AdminRecentReportsPage()));
  await tester.pumpAndSettle();
}

Future<void> _loadSecondPage(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Customer 6'),
    500,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'same-filter polling preserves a loaded report viewport position',
    (tester) async {
      final client = _ReportsClient();
      await _pumpReports(tester, client);
      await _loadSecondPage(tester);

      final before = tester.getTopLeft(find.text('Customer 6')).dy;
      final list = tester.widget<ListView>(find.byType(ListView).first);
      final offsetBefore = list.controller!.offset;

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();

      final after = tester.getTopLeft(find.text('Customer 6')).dy;
      final offsetAfter = tester
          .widget<ListView>(find.byType(ListView).first)
          .controller!
          .offset;
      expect(after, closeTo(before, 0.5));
      expect(offsetAfter, closeTo(offsetBefore, 0.5));
      expect(find.text('Customer 5'), findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, 5000));
      await tester.pump();
      expect(find.textContaining('Filtered total: 9'), findsOneWidget);
    },
  );

  testWidgets(
    'new reports wait behind a stable banner until explicitly accepted',
    (tester) async {
      final client = _ReportsClient();
      await _pumpReports(tester, client);
      await _loadSecondPage(tester);
      await tester.drag(find.byType(ListView).first, const Offset(0, -250));
      await tester.pump();

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-reports-button')), findsOneWidget);
      expect(find.text('New report'), findsNothing);
      expect(tester.getTopLeft(find.text('Customer 6')).dy, greaterThan(0));

      await tester.tap(find.byKey(const Key('new-reports-button')));
      await tester.pumpAndSettle();
      expect(find.text('New report'), findsOneWidget);
      expect(find.byKey(const Key('new-reports-button')), findsNothing);
      expect(
        tester.widget<ListView>(find.byType(ListView).first).controller!.offset,
        0,
      );
    },
  );

  testWidgets(
    'polling preserves selection and confirmed read state without state writes',
    (tester) async {
      final client = _ReportsClient();
      await _pumpReports(tester, client);
      await tester.tap(find.text('Select reports'));
      await tester.drag(find.byType(ListView).first, const Offset(0, 5000));
      await tester.pump();
      await tester.tap(find.text('Select all loaded reports'));
      await tester.pump();

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Customer 1 updated'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .any((checkbox) => checkbox.value == true),
        isTrue,
      );
      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('Mark as read'), findsOneWidget);
      expect(client.statePatchRequests, 0);
    },
  );

  testWidgets('filter changes still reset pagination and scroll', (
    tester,
  ) async {
    final client = _ReportsClient(filterResponse: true);
    await _pumpReports(tester, client);
    await _loadSecondPage(tester);
    expect(
      tester.widget<ListView>(find.byType(ListView).first).controller!.offset,
      greaterThan(0),
    );

    await tester.drag(find.byType(ListView).first, const Offset(0, 5000));
    await tester.pump();
    await tester.tap(find.text('Pharmacies'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ListView>(find.byType(ListView).first).controller!.offset,
      0,
    );
    expect(
      client.requests.any(
        (uri) => uri.queryParameters['customer_type'] == 'pharmacy',
      ),
      isTrue,
    );
  });
}
