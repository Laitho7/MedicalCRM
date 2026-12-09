import 'dart:convert';

import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart'
    show AdminRecentReportsPage, DraftReportsPage, representativeSelectionLabel;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Client extends http.BaseClient {
  _Client(this.onRequest);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      onRequest(request);
}

http.StreamedResponse _response(Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200);

void main() {
  test('representative selection keeps zero unread counts visible', () {
    expect(
      representativeSelectionLabel({
        'full_name': 'Alaa Alashkar',
        'unread_report_count': 0,
      }),
      'Alaa Alashkar · 0 unread',
    );
  });

  test('report state action is a private read/bookmark PATCH', () async {
    late http.BaseRequest request;
    final client = ApiClient(
      client: _Client((incoming) async {
        request = incoming;
        return _response({'is_read': true, 'is_bookmarked': true});
      }),
    )..token = 'manager-token';

    final response = await client.patch(
      '/reports/42/state/',
      body: {'is_read': true, 'is_bookmarked': true},
    );

    expect(response.statusCode, 200);
    expect(request.method, 'PATCH');
    expect(request.url.path, '/api/reports/42/state/');
    expect(request.headers['authorization'], 'Token manager-token');
    expect(jsonDecode((request as http.Request).body), {
      'is_read': true,
      'is_bookmarked': true,
    });
  });

  testWidgets(
    'details read toggle synchronizes parent card and unread count in both directions',
    (tester) async {
      var isRead = false;
      final stateRequests = <bool>[];
      Map<String, String>? reportQuery;
      Map<String, String>? metadataQuery;
      final client = ApiClient(
        client: _Client((incoming) async {
          final path = incoming.url.path;
          if (incoming.method == 'PATCH') {
            final body =
                jsonDecode((incoming as http.Request).body)
                    as Map<String, dynamic>;
            isRead = body['is_read'] as bool;
            stateRequests.add(isRead);
            return _response({'is_read': isRead, 'is_bookmarked': false});
          }
          if (path == '/api/reports/42/') {
            return _response({
              'id': 42,
              'doctor': 7,
              'pharmacy': null,
              'customer_name': 'Customer',
              'customer_type': 'doctor',
              'customer_rating': 'A+',
              'representative': 3,
              'representative_name': 'Alaa Alashkar',
              'governorate': 'Damascus',
              'visit_date': '2026-10-01',
              'report': 'Report body',
              'is_draft': false,
              'is_read': isRead,
              'is_bookmarked': false,
            });
          }
          if (path == '/api/reports/') {
            reportQuery = incoming.url.queryParameters;
            return _response([
              {
                'id': 42,
                'customer_name': 'Customer',
                'customer_type': 'doctor',
                'customer_rating': 'A+',
                'representative': 3,
                'representative_name': 'Alaa Alashkar',
                'governorate': 'Damascus',
                'visit_date': '2026-10-01',
                'report': 'Report body',
                'is_draft': false,
                'is_read': isRead,
                'is_bookmarked': false,
              },
            ]);
          }
          if (path == '/api/representatives/') {
            return _response([
              {
                'id': 3,
                'full_name': 'Alaa Alashkar',
                'unread_report_count': isRead ? 0 : 1,
              },
            ]);
          }
          if (path == '/api/reports/metadata/') {
            metadataQuery = incoming.url.queryParameters;
            return _response({
              'total_count': 1,
              'unread_count': isRead ? 0 : 1,
              'bookmarked_count': 0,
              'governorates': [
                {'name': 'Damascus', 'unread_count': isRead ? 0 : 1},
              ],
            });
          }
          throw StateError('Unexpected request: $path');
        }),
      )..token = 'manager-token';
      apiClient = client;

      await tester.pumpWidget(
        const MaterialApp(home: AdminRecentReportsPage()),
      );
      await tester.pumpAndSettle();
      expect(reportQuery?['view'], 'recent');
      expect(metadataQuery?['view'], 'recent');
      expect(reportQuery?['customer_type'], metadataQuery?['customer_type']);
      expect(
        find.text(
          'Filtered total: 1  ·  Viewer unread: 1  ·  Loaded/displayed: 1',
        ),
        findsOneWidget,
      );
      expect(find.text('A+'), findsOneWidget);
      await tester.tap(find.text('Customer'));
      await tester.pumpAndSettle();
      expect(find.text('Customer rating'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Mark as read'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Mark as read'));
      await tester.pumpAndSettle();
      expect(find.text('Mark as unread'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Viewer unread: 0'), findsOneWidget);

      await tester.tap(find.text('Customer'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Mark as unread'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Mark as unread'));
      await tester.pumpAndSettle();
      expect(find.text('Mark as read'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Viewer unread: 1'), findsOneWidget);
      expect(stateRequests, [true, false]);
    },
  );

  testWidgets('pharmacy report cards and details omit doctor rating', (
    tester,
  ) async {
    var profileRequested = false;
    final client = ApiClient(
      client: _Client((incoming) async {
        final path = incoming.url.path;
        if (path == '/api/reports/') {
          return _response([
            {
              'id': 43,
              'pharmacy': 29,
              'customer_name': 'Pharmacy',
              'customer_type': 'pharmacy',
              'customer_rating': 'B',
              'customer_area_name': 'North',
              'representative': 3,
              'representative_name': 'Alaa Alashkar',
              'visit_date': '2026-10-01',
              'report': 'Pharmacy report',
              'is_draft': false,
              'is_read': true,
              'is_bookmarked': false,
            },
          ]);
        }
        if (path == '/api/representatives/') {
          return _response([
            {'id': 3, 'full_name': 'Alaa Alashkar', 'unread_report_count': 0},
          ]);
        }
        if (path == '/api/reports/metadata/') {
          return _response({
            'unread_count': 0,
            'bookmarked_count': 0,
            'governorates': <Object>[],
          });
        }
        if (path == '/api/reports/43/') {
          return _response({
            'id': 43,
            'pharmacy': 29,
            'customer_name': 'Pharmacy',
            'customer_type': 'pharmacy',
            'customer_rating': 'B',
            'customer_area_name': 'North',
            'representative': 3,
            'representative_name': 'Alaa Alashkar',
            'visit_date': '2026-10-01',
            'report': 'Pharmacy report',
            'is_draft': false,
            'is_read': true,
            'is_bookmarked': false,
          });
        }
        if (path == '/api/pharmacies/29/') {
          profileRequested = true;
          return _response({
            'id': 29,
            'name': 'Pharmacy',
            'area_name': 'North',
          });
        }
        if (path.startsWith('/api/reports/?pharmacy_id=')) return _response([]);
        if (profileRequested) return _response([]);
        throw StateError('Unexpected request: $path');
      }),
    )..token = 'manager-token';
    apiClient = client;

    await tester.pumpWidget(const MaterialApp(home: AdminRecentReportsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Pharmacy'), findsOneWidget);
    expect(find.text('Customer rating'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('Area: North'), findsOneWidget);
    await tester.tap(find.text('Pharmacy').last);
    await tester.pumpAndSettle();
    expect(find.text('Customer rating'), findsOneWidget);
    expect(find.text('North'), findsOneWidget);
    await tester.tap(find.byType(InkWell).first);
    await tester.pumpAndSettle();
    expect(profileRequested, isTrue);
  });

  testWidgets(
    'General Manager marks all matching reports and synchronizes counts',
    (tester) async {
      late Map<String, dynamic> bulkBody;
      var isRead = false;
      final client = ApiClient(
        client: _Client((incoming) async {
          final path = incoming.url.path;
          if (path == '/api/reports/bulk-state/preview/') {
            return _response({'matching_count': 1, 'unread_count': 1});
          }
          if (path == '/api/reports/bulk-state/') {
            bulkBody =
                jsonDecode((incoming as http.Request).body)
                    as Map<String, dynamic>;
            isRead = bulkBody['is_read'] as bool;
            return _response({
              'updated_count': 1,
              'updated_ids': [42],
            });
          }
          if (path == '/api/reports/') {
            return _response([
              {
                'id': 42,
                'customer_name': 'Unread doctor',
                'customer_type': 'doctor',
                'representative': 3,
                'representative_name': 'Alaa Alashkar',
                'governorate': 'Damascus',
                'visit_date': '2026-10-01',
                'report': 'Body',
                'is_draft': false,
                'is_read': isRead,
                'is_bookmarked': false,
              },
            ]);
          }
          if (path == '/api/representatives/') {
            return _response([
              {
                'id': 3,
                'full_name': 'Alaa Alashkar',
                'unread_report_count': isRead ? 0 : 1,
              },
            ]);
          }
          if (path == '/api/reports/metadata/') {
            return _response({
              'unread_count': isRead ? 0 : 1,
              'bookmarked_count': 0,
              'governorates': [
                {'name': 'Damascus', 'unread_count': isRead ? 0 : 1},
              ],
            });
          }
          throw StateError('Unexpected request: $path');
        }),
      )..token = 'general-manager-token';
      apiClient = client;

      await tester.pumpWidget(
        const MaterialApp(
          home: AdminRecentReportsPage(role: 'general_manager'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark all matching as read'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This will mark 1 unread report as read out of 1 report matching the current filters, including reports not loaded on this page.',
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Mark matching as read'),
      );
      await tester.pumpAndSettle();
      expect(bulkBody, {'scope': 'matching', 'is_read': true});
      expect(find.textContaining('Viewer unread: 0'), findsOneWidget);
    },
  );

  testWidgets('Manager selects all loaded reports and can mark them unread', (
    tester,
  ) async {
    late Map<String, dynamic> bulkBody;
    var isRead = true;
    final client = ApiClient(
      client: _Client((incoming) async {
        final path = incoming.url.path;
        if (path == '/api/reports/bulk-state/') {
          bulkBody =
              jsonDecode((incoming as http.Request).body)
                  as Map<String, dynamic>;
          isRead = bulkBody['is_read'] as bool;
          return _response({
            'updated_count': 2,
            'updated_ids': [42, 43],
          });
        }
        if (path == '/api/reports/') {
          return _response([
            {
              'id': 42,
              'customer_name': 'First selected report',
              'customer_type': 'doctor',
              'representative': 3,
              'representative_name': 'Alaa Alashkar',
              'governorate': 'Damascus',
              'visit_date': '2026-10-01',
              'report': 'Body 1',
              'is_draft': false,
              'is_read': isRead,
              'is_bookmarked': true,
            },
            {
              'id': 43,
              'customer_name': 'Second selected report',
              'customer_type': 'pharmacy',
              'representative': 3,
              'representative_name': 'Alaa Alashkar',
              'governorate': 'Damascus',
              'visit_date': '2026-10-01',
              'report': 'Body 2',
              'is_draft': false,
              'is_read': isRead,
              'is_bookmarked': false,
            },
          ]);
        }
        if (path == '/api/representatives/') {
          return _response([
            {
              'id': 3,
              'full_name': 'Alaa Alashkar',
              'unread_report_count': isRead ? 0 : 2,
            },
          ]);
        }
        if (path == '/api/reports/metadata/') {
          return _response({
            'unread_count': isRead ? 0 : 2,
            'bookmarked_count': 1,
            'governorates': [
              {'name': 'Damascus', 'unread_count': isRead ? 0 : 2},
            ],
          });
        }
        throw StateError('Unexpected request: $path');
      }),
    )..token = 'manager-token';
    apiClient = client;

    await tester.pumpWidget(
      const MaterialApp(home: AdminRecentReportsPage(role: 'manager')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select reports'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all loaded reports'));
    await tester.pumpAndSettle();
    expect(find.text('2 loaded reports selected'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark selected as unread'));
    await tester.pumpAndSettle();

    expect(bulkBody, {
      'scope': 'selected',
      'report_ids': [42, 43],
      'is_read': false,
    });
    expect(find.text('Select reports'), findsOneWidget);
    expect(find.textContaining('Viewer unread: 2'), findsOneWidget);
  });

  testWidgets(
    'successful report deletion removes the card and updates counts',
    (tester) async {
      var deleted = false;
      final client = ApiClient(
        client: _Client((incoming) async {
          final path = incoming.url.path;
          if (incoming.method == 'DELETE') {
            deleted = true;
            return _response({});
          }
          if (path == '/api/reports/') {
            return _response(
              deleted
                  ? []
                  : [
                      {
                        'id': 42,
                        'customer_name': 'Customer',
                        'customer_type': 'doctor',
                        'representative': 3,
                        'representative_name': 'Alaa Alashkar',
                        'governorate': 'Damascus',
                        'visit_date': '2026-10-01',
                        'report': 'Report body',
                        'is_draft': false,
                        'is_read': false,
                        'is_bookmarked': false,
                      },
                    ],
            );
          }
          if (path == '/api/representatives/') {
            return _response([
              {
                'id': 3,
                'full_name': 'Alaa Alashkar',
                'unread_report_count': deleted ? 0 : 1,
              },
            ]);
          }
          if (path == '/api/reports/metadata/') {
            return _response({
              'unread_count': deleted ? 0 : 1,
              'bookmarked_count': 0,
              'governorates': [
                {'name': 'Damascus', 'unread_count': deleted ? 0 : 1},
              ],
            });
          }
          throw StateError('Unexpected request: $path');
        }),
      )..token = 'manager-token';
      apiClient = client;

      await tester.pumpWidget(
        const MaterialApp(home: AdminRecentReportsPage()),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete report'));
      await tester.pumpAndSettle();
      expect(find.text('Delete report?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(deleted, isTrue);
      expect(find.text('Customer'), findsNothing);
      expect(find.textContaining('Viewer unread: 0'), findsOneWidget);
    },
  );

  testWidgets(
    'representative draft deletion removes the draft and updates its count',
    (tester) async {
      var deleted = false;
      final client = ApiClient(
        client: _Client((incoming) async {
          final path = incoming.url.path;
          if (incoming.method == 'DELETE') {
            deleted = true;
            return http.StreamedResponse(Stream.value(const <int>[]), 204);
          }
          if (path == '/api/reports/drafts/') {
            return _response(
              deleted
                  ? <Object>[]
                  : [
                      {
                        'id': 91,
                        'customer_name': 'Draft customer',
                        'customer_type': 'doctor',
                        'doctor': 7,
                        'pharmacy': null,
                        'visit_date': '2026-10-07',
                        'report': 'Unfinished report',
                        'updated_at': '2026-10-07T10:00:00Z',
                      },
                    ],
            );
          }
          throw StateError('Unexpected request: $path');
        }),
      )..token = 'representative-token';
      apiClient = client;

      await tester.pumpWidget(const MaterialApp(home: DraftReportsPage()));
      await tester.pumpAndSettle();
      expect(find.text('1 Draft Reports'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete Draft'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(deleted, isTrue);
      expect(find.text('Draft customer'), findsNothing);
      expect(find.text('0 Draft Reports'), findsOneWidget);
    },
  );

  testWidgets(
    'refresh displays a newly submitted report with its counters in one cycle',
    (tester) async {
      var cycle = 0;
      final client = ApiClient(
        client: _Client((incoming) async {
          final path = incoming.url.path;
          if (path == '/api/reports/') {
            cycle++;
            final id = cycle == 1 ? 51 : 52;
            return _response([
              {
                'id': id,
                'customer_name': cycle == 1 ? 'First report' : 'New report',
                'customer_type': 'doctor',
                'representative': 3,
                'representative_name': 'Alaa Alashkar',
                'governorate': 'Damascus',
                'visit_date': '2026-10-01',
                'report': 'Body',
                'is_draft': false,
                'is_read': false,
                'is_bookmarked': false,
              },
            ]);
          }
          if (path == '/api/representatives/') {
            return _response([
              {
                'id': 3,
                'full_name': 'Alaa Alashkar',
                'unread_report_count': cycle,
              },
            ]);
          }
          if (path == '/api/reports/metadata/') {
            return _response({
              'total_count': cycle,
              'unread_count': cycle,
              'bookmarked_count': 0,
              'governorates': [
                {'name': 'Damascus', 'unread_count': cycle},
              ],
            });
          }
          throw StateError('Unexpected request: $path');
        }),
      )..token = 'manager-token';
      apiClient = client;

      await tester.pumpWidget(
        const MaterialApp(home: AdminRecentReportsPage()),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Filtered total: 1  ·  Viewer unread: 1  ·  Loaded/displayed: 1',
        ),
        findsOneWidget,
      );

      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('New report'), findsOneWidget);
      expect(
        find.text(
          'Filtered total: 2  ·  Viewer unread: 2  ·  Loaded/displayed: 1',
        ),
        findsOneWidget,
      );
    },
  );
}
