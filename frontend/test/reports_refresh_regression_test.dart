import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart'
    show AdminRecentReportsPage, AdminEntitiesPage;
import 'package:http/http.dart' as http;

class _ReportsClient extends http.BaseClient {
  _ReportsClient({this.filterResponse = false});

  final bool filterResponse;
  Completer<void>? delaySearch;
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

    if (request.url.queryParameters.containsKey('search')) {
      await delaySearch?.future;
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

class _BackNavigationClient extends http.BaseClient {
  _BackNavigationClient({required this.customerType});

  final String customerType;
  final List<Uri> requests = <Uri>[];
  bool persistedIsRead = false;
  int statePatchRequests = 0;
  int mainPageRequests = 0;
  bool delayNextMainResponse = false;
  final Completer<http.StreamedResponse> staleMainResponse =
      Completer<http.StreamedResponse>();

  String get customerName =>
      customerType == 'pharmacy' ? 'Pharmacy One' : 'Doctor One';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    final path = request.url.path;
    if (request.method == 'PATCH' && path.endsWith('/reports/1/state/')) {
      statePatchRequests++;
      final body =
          jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      persistedIsRead = body['is_read'] as bool;
      return _jsonResponse({
        'is_read': persistedIsRead,
        'is_bookmarked': false,
      });
    }
    if (path.endsWith('/reports/1/')) {
      return _jsonResponse(
        _backNavigationReport(
          isRead: persistedIsRead,
          customerType: customerType,
        ),
      );
    }
    if (path.endsWith('/reports/bulk-state/preview/')) {
      return _jsonResponse({
        'matching_count': 1,
        'unread_count': persistedIsRead ? 0 : 1,
      });
    }
    if (path.endsWith('/reports/')) {
      final unread = persistedIsRead ? 0 : 1;
      final report = _backNavigationReport(
        isRead: persistedIsRead,
        customerType: customerType,
      );
      final isMainReportsRequest = request.url.queryParameters.containsKey(
        'view',
      );
      if (isMainReportsRequest) {
        mainPageRequests++;
        if (delayNextMainResponse && mainPageRequests == 2) {
          delayNextMainResponse = false;
          return staleMainResponse.future;
        }
      }
      return _jsonResponse(
        isMainReportsRequest
            ? _page([report], hasMore: false, total: 1, unread: unread)
            : [report],
      );
    }
    if (path.endsWith('/representatives/')) {
      return _jsonResponse([
        {'id': 3, 'full_name': 'Representative', 'unread_report_count': 1},
      ]);
    }
    if (path.endsWith('/doctors/') || path.endsWith('/pharmacies/')) {
      final doctor = path.endsWith('/doctors/');
      return _jsonResponse(
        doctor == (customerType == 'doctor')
            ? [
                {'id': doctor ? 7 : 9, 'name': customerName},
              ]
            : [],
      );
    }
    if (path.endsWith('/areas/')) {
      return _jsonResponse(const []);
    }
    if (path.endsWith('/doctors/7/')) {
      return _jsonResponse({
        'id': 7,
        'name': customerName,
        'doctor_profile': null,
        'related_pharmacies': const [],
      });
    }
    if (path.endsWith('/pharmacies/9/')) {
      return _jsonResponse({
        'id': 9,
        'name': customerName,
        'related_doctors': const [],
      });
    }
    if (path.endsWith('/doctors/7/relationships/')) {
      return _jsonResponse({'relationships': const []});
    }
    if (path.endsWith('/gifts/')) {
      return _jsonResponse(const []);
    }
    throw StateError('Unexpected request: ${request.method} ${request.url}');
  }
}

Map<String, dynamic> _backNavigationReport({
  required bool isRead,
  required String customerType,
}) => {
  'id': 1,
  'doctor': customerType == 'doctor' ? 7 : null,
  'pharmacy': customerType == 'pharmacy' ? 9 : null,
  'customer_name': customerType == 'pharmacy' ? 'Pharmacy One' : 'Doctor One',
  'customer_type': customerType,
  'representative': 3,
  'representative_name': 'Representative',
  'governorate': 'Damascus',
  'visit_date': '2026-10-01',
  'created_at': '2026-10-01T09:00:00Z',
  'updated_at': '2026-10-01T09:00:00Z',
  'report': 'Report body',
  'is_draft': false,
  'is_read': isRead,
  'is_bookmarked': false,
};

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

Future<void> _exerciseCustomerBackNavigation(
  WidgetTester tester, {
  required String customerType,
}) async {
  final client = _BackNavigationClient(customerType: customerType);
  apiClient = ApiClient(client: client)..token = 'local-test-token';
  final customerName = client.customerName;

  await tester.pumpWidget(
    MaterialApp(home: AdminRecentReportsPage(key: ValueKey(customerType))),
  );
  await tester.pumpAndSettle();

  client.delayNextMainResponse = true;
  await tester.pump(const Duration(seconds: 30));
  await tester.pump();
  expect(client.mainPageRequests, 2);
  expect(client.staleMainResponse.isCompleted, isFalse);

  await tester.tap(find.text(customerName).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(customerName).last);
  await tester.pumpAndSettle();

  final readStateKey = const Key('report-read-state-1');
  expect(find.text('Could not load reports.'), findsNothing);
  for (
    var attempt = 0;
    attempt < 12 && find.byKey(readStateKey).evaluate().isEmpty;
    attempt++
  ) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pump();
  }
  expect(find.byKey(readStateKey), findsOneWidget);
  await tester.ensureVisible(find.byKey(readStateKey));
  await tester.pump();
  await tester.tap(find.byKey(readStateKey));
  await tester.pumpAndSettle();

  expect(client.persistedIsRead, isTrue);
  expect(client.statePatchRequests, 1);

  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();

  expect(find.textContaining('Viewer unread: 0'), findsOneWidget);
  final mainCard = tester.widget<Card>(
    find
        .ancestor(of: find.text(customerName), matching: find.byType(Card))
        .first,
  );
  expect(mainCard.color, isNull);

  client.staleMainResponse.complete(
    _jsonResponse(
      _page(
        [_backNavigationReport(isRead: false, customerType: customerType)],
        hasMore: false,
        total: 1,
        unread: 1,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.textContaining('Viewer unread: 0'), findsOneWidget);

  final mainMenu = find.byType(PopupMenuButton<String>).first;
  await tester.ensureVisible(mainMenu);
  await tester.pump();
  await tester.tap(mainMenu);
  await tester.pumpAndSettle();
  expect(find.text('Mark as unread'), findsOneWidget);
}

class _SearchClient extends http.BaseClient {
  final pending = <String, List<Completer<http.StreamedResponse>>>{};
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/representatives/')) {
      return _jsonResponse([]);
    }
    final query = request.url.queryParameters['search'] ?? '';
    final response = Completer<http.StreamedResponse>();
    pending.putIfAbsent(query, () => []).add(response);
    return response.future;
  }

  void complete(String query, {bool fail = false}) {
    pending[query]!
        .firstWhere((c) => !c.isCompleted)
        .complete(
          fail
              ? http.StreamedResponse(Stream.value(utf8.encode('{}')), 500)
              : _jsonResponse(
                  _page(
                    [_report(1, 'Server result $query', isRead: false)],
                    hasMore: false,
                    total: 1,
                    unread: 1,
                  ),
                ),
        );
  }
}

void main() {
  for (final role in ['manager', 'general_manager']) {
    for (final customerType in ['doctor', 'pharmacy']) {
      testWidgets(
        '$role management $customerType read updates mounted Reports counters',
        (tester) async {
          final client = _BackNavigationClient(customerType: customerType);
          apiClient = ApiClient(client: client);
          await tester.pumpWidget(
            MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: AdminRecentReportsPage(role: role),
                  floatingActionButton: FloatingActionButton(
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AdminEntitiesPage(role: role),
                      ),
                    ),
                    child: const Icon(Icons.people),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byType(FloatingActionButton));
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text(client.customerName),
            300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.tap(find.text(client.customerName));
          await tester.pumpAndSettle();
          expect(client.statePatchRequests, 0);
          final toggle = find.byKey(const Key('report-read-state-1'));
          await tester.scrollUntilVisible(
            toggle,
            300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(toggle);
          await tester.pumpAndSettle();
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(client.persistedIsRead, isTrue);
          await tester.tap(find.byIcon(Icons.arrow_back).first);
          await tester.pumpAndSettle();
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.textContaining('Viewer unread: 0'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'multi-character typing rejects stale replies, polling and failures preserve input',
    (tester) async {
      final client = _SearchClient();
      apiClient = ApiClient(
        client: client,
        requestTimeout: const Duration(minutes: 2),
      );
      await tester.pumpWidget(
        const MaterialApp(home: AdminRecentReportsPage()),
      );
      client.complete('');
      await tester.pumpAndSettle();
      final field = find.byType(TextField).first;
      await tester.tap(field);
      Future<void> type(String text, int cursor) async {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: cursor),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
      }

      await type('a', 1);
      await type('ab', 2);
      await type('abc', 1);
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      final controller = editable.controller;
      client.complete('abc');
      await tester.pumpAndSettle();
      client.complete('ab');
      client.complete('a', fail: true);
      await tester.pumpAndSettle();
      expect(controller.text, 'abc');
      expect(controller.selection.baseOffset, 1);
      expect(editable.focusNode.hasFocus, isTrue);
      expect(find.text('Could not load reports.'), findsNothing);
      // A poll starts with the settled query, then typing invalidates it.
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      await type('abcd', 2);
      client.complete('abc');
      client.complete('abcd', fail: true);
      await tester.pumpAndSettle();
      expect(controller.text, 'abcd');
      expect(controller.selection.baseOffset, 2);
      expect(editable.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.text('Could not load reports.'), findsOneWidget);
      await type('', 0);
      client.complete('');
      await tester.pumpAndSettle();
      expect(controller.text, isEmpty);
      expect(
        identical(
          controller,
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .controller,
        ),
        isTrue,
      );
      expect(find.text('Could not load reports.'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'search remains mounted with text focus and cursor during reload',
    (tester) async {
      final client = _ReportsClient();
      await _pumpReports(tester, client);
      final field = find.byType(TextField).first;
      await tester.tap(field);
      client.delaySearch = Completer<void>();
      await tester.enterText(field, 'Customer');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Customer',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editable.controller.text, 'Customer');
      expect(editable.controller.selection.baseOffset, 3);
      expect(editable.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      client.delaySearch!.complete();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('doctor card state propagates through real back navigation', (
    tester,
  ) async {
    await _exerciseCustomerBackNavigation(tester, customerType: 'doctor');
  });

  testWidgets('pharmacy card state propagates through real back navigation', (
    tester,
  ) async {
    await _exerciseCustomerBackNavigation(tester, customerType: 'pharmacy');
  });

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
