import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/report_history/report_history_models.dart';
import 'package:frontend/features/report_history/report_history_page.dart';
import 'package:http/http.dart' as http;

class _HistoryClient extends http.BaseClient {
  _HistoryClient(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _jsonResponse(int status, Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status);

Map<String, dynamic> _report(
  int id,
  String date,
  String text, {
  bool draft = false,
  String? createdAt,
  bool isRead = false,
}) => {
  'id': id,
  'doctor': 7,
  'pharmacy': null,
  'representative': 3,
  'visit_date': date,
  'report': text,
  'customer_name': id == 2 ? 'Pharmacy Two' : 'Doctor One',
  'customer_type': id == 2 ? 'pharmacy' : 'doctor',
  'is_draft': draft,
  'created_at': createdAt ?? '${date}T09:00:00Z',
  'updated_at': createdAt ?? '${date}T09:00:00Z',
  'is_read': isRead,
};

Future<void> _pumpHistory(
  WidgetTester tester, {
  required List<Map<String, dynamic>> reports,
  ReportHistoryTarget target = const ReportHistoryTarget.doctor(
    id: 7,
    customerName: 'Dr Test',
  ),
  DateTime Function()? now,
  ReportDateRangePicker? picker,
  OpenCompletedReport? onOpen,
}) async {
  final client = ApiClient(
    client: _HistoryClient((request) async => _jsonResponse(200, reports)),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: ReportHistoryPage(
        target: target,
        client: client,
        now: now,
        dateRangePicker: picker,
        onOpenReport: onOpen ?? (_) async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'My Reports shows only completed reports newest first and opens details',
    (tester) async {
      final client = ApiClient(
        client: _HistoryClient(
          (request) async => _jsonResponse(200, [
            _report(1, '2026-09-01', 'older'),
            _report(2, '2026-09-07', 'newest'),
            _report(3, '2026-09-08', 'draft', draft: true),
          ]),
        ),
      );
      await tester.pumpWidget(MaterialApp(home: MyReportsPage(client: client)));
      await tester.pumpAndSettle();
      expect(find.text('Pharmacy Two • Pharmacy'), findsOneWidget);
      expect(find.text('Doctor One • Doctor'), findsOneWidget);
      expect(find.text('newest'), findsOneWidget);
      expect(find.text('draft'), findsNothing);
      await tester.tap(find.text('Pharmacy Two • Pharmacy'));
      await tester.pumpAndSettle();
      expect(find.text('Report Details'), findsOneWidget);
      expect(find.text('newest'), findsOneWidget);
    },
  );

  testWidgets('report previews show Read more only after two lines', (
    tester,
  ) async {
    final report = CompletedVisitReport(
      id: 1,
      visitDate: DateTime(2026, 9, 7),
      createdAt: null,
      text: 'A short report',
      customerName: 'Doctor',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReportHistoryListTile(report: report, onTap: () {}),
        ),
      ),
    );
    expect(find.text('Read more…'), findsNothing);

    final longReport = CompletedVisitReport(
      id: 2,
      visitDate: DateTime(2026, 9, 7),
      createdAt: null,
      text: List.filled(30, 'A detailed report entry').join(' '),
      customerName: 'Doctor',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReportHistoryListTile(report: longReport, onTap: () {}),
        ),
      ),
    );
    expect(find.text('Read more…'), findsOneWidget);
  });

  group('latest reports cards', () {
    final unorderedBody = jsonEncode([
      _report(1, '2026-08-01', 'older'),
      _report(
        2,
        '2026-09-05',
        'same date early',
        createdAt: '2026-09-05T08:00:00Z',
      ),
      _report(3, '2026-09-06', 'newest'),
      _report(
        4,
        '2026-09-05',
        'same date late',
        createdAt: '2026-09-05T18:00:00Z',
      ),
      _report(5, '2026-07-01', 'oldest'),
      _report(6, '2026-09-07', 'draft newest', draft: true),
    ]);

    for (final target in [
      const ReportHistoryTarget.doctor(id: 17, customerName: 'Doctor One'),
      const ReportHistoryTarget.pharmacy(id: 29, customerName: 'Pharmacy One'),
    ]) {
      testWidgets(
        '${target.isDoctor ? 'doctor' : 'pharmacy'} shows sorted latest 3 and correct total',
        (tester) async {
          final reports = parseCompletedReportsBody(unorderedBody);
          var viewAllTapped = false;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: LatestReportsCard(
                  title: 'Reports',
                  reports: Future.value(reports),
                  target: target,
                  onOpenReport: (_) async {},
                  onViewAll: () => viewAllTapped = true,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('newest'), findsOneWidget);
          expect(find.text('same date late'), findsOneWidget);
          expect(find.text('same date early'), findsOneWidget);
          expect(find.text('older'), findsNothing);
          expect(find.text('draft newest'), findsNothing);
          expect(find.text('View all reports (5)'), findsOneWidget);
          await tester.tap(find.text('View all reports (5)'));
          expect(viewAllTapped, isTrue);
        },
      );
    }

    testWidgets('latest report still opens report details callback', (
      tester,
    ) async {
      CompletedVisitReport? opened;
      final report = CompletedVisitReport(
        id: 1,
        visitDate: DateTime(2026, 9, 7),
        createdAt: null,
        text: 'Open me',
        customerName: 'Customer',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LatestReportsCard(
              title: 'Reports',
              reports: Future.value([report]),
              target: const ReportHistoryTarget.doctor(
                id: 7,
                customerName: 'Customer',
              ),
              onOpenReport: (value) async => opened = value,
              onViewAll: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open me'));
      expect(opened, same(report));
    });

    testWidgets('doctor and pharmacy cards filter state and bulk-read only their target', (
      tester,
    ) async {
      for (final target in [
        const ReportHistoryTarget.doctor(id: 17, customerName: 'Doctor One'),
        const ReportHistoryTarget.pharmacy(id: 29, customerName: 'Pharmacy One'),
      ]) {
        final requests = <http.BaseRequest>[];
        final client = ApiClient(
          client: _HistoryClient((request) async {
            requests.add(request);
            if (request.url.path.endsWith('/bulk-state/preview/')) {
              return _jsonResponse(200, {
                'matching_count': 5,
                'unread_count': 4,
              });
            }
            if (request.url.path.endsWith('/bulk-state/')) {
              return _jsonResponse(200, {
                'updated_count': 5,
                'updated_ids': [1, 2, 3, 4, 5],
                'states': const [],
              });
            }
            return _jsonResponse(200, {
              'count': 5,
              'next': null,
              'previous': null,
              'results': [
                _report(1, '2026-09-07', 'unread one'),
              ],
              'viewer_unread_count': 4,
            });
          }),
        );
        final reports = [
          _report(1, '2026-09-07', 'unread one'),
          _report(2, '2026-09-06', 'read one', isRead: true),
          _report(3, '2026-09-05', 'unread two'),
        ].map(CompletedVisitReport.fromJson).toList();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LatestReportsCard(
                key: ValueKey(target.reportsPath),
                title: 'Reports',
                reports: Future.value(reports),
                target: target,
                client: client,
                onOpenReport: (_) async {},
                onViewAll: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('4 unread reports'), findsOneWidget);
        expect(find.text('Mark all as read'), findsOneWidget);
        expect(find.text('Read'), findsNWidgets(2));
        expect(find.text('Unread'), findsNWidgets(3));

        await tester.tap(find.text('Unread').first);
        await tester.pump();
        expect(find.text('unread one'), findsOneWidget);
        expect(find.text('read one'), findsNothing);

        await tester.tap(find.text('Mark all as read'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('including reports not currently loaded.'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Mark all as read'));
        await tester.pumpAndSettle();

        final post = requests.lastWhere(
          (request) => request.method == 'POST' &&
              request.url.path.endsWith('/bulk-state/'),
        );
        expect(post.url.queryParameters[target.isDoctor ? 'doctor_id' : 'pharmacy_id'],
            target.isDoctor ? '17' : '29');
        expect(post.url.queryParameters.containsKey('page'), isFalse);
        expect(find.text('0 unread reports'), findsOneWidget);
      }
    });

    testWidgets(
      'doctor and pharmacy card read controls toggle both ways and update filters',
      (tester) async {
        for (final target in [
          const ReportHistoryTarget.doctor(id: 17, customerName: 'Doctor One'),
          const ReportHistoryTarget.pharmacy(
            id: 29,
            customerName: 'Pharmacy One',
          ),
        ]) {
          final requests = <http.BaseRequest>[];
          final readStates = <int, bool>{1: false, 2: true, 3: false};
          final stateChanges = <ReportReadStateChange>[];
          final client = ApiClient(
            client: _HistoryClient((request) async {
              requests.add(request);
              if (request.url.path.endsWith('/bulk-state/preview/')) {
                return _jsonResponse(200, {
                  'matching_count': 3,
                  'unread_count': readStates.values.where((read) => !read).length,
                });
              }
              if (request.method == 'PATCH' &&
                  request.url.path.contains('/reports/')) {
                final id = int.parse(
                  request.url.path.split('/reports/').last.split('/').first,
                );
                final body = jsonDecode((request as http.Request).body)
                    as Map<String, dynamic>;
                final isRead = body['is_read'] as bool;
                readStates[id] = isRead;
                return _jsonResponse(200, {
                  'is_read': isRead,
                  'is_bookmarked': false,
                });
              }
              return _jsonResponse(200, {
                'count': 3,
                'next': null,
                'previous': null,
                'results': const [],
                'viewer_unread_count':
                    readStates.values.where((read) => !read).length,
              });
            }),
          );
          final reports = [
            _report(1, '2026-09-07', 'unread one'),
            _report(2, '2026-09-06', 'read one', isRead: true),
            _report(3, '2026-09-05', 'unread two'),
          ].map(CompletedVisitReport.fromJson).toList();
          var opened = 0;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: LatestReportsCard(
                  key: ValueKey('toggle-${target.reportsPath}'),
                  title: 'Reports',
                  reports: Future.value(reports),
                  target: target,
                  client: client,
                  onOpenReport: (_) async => opened++,
                  onViewAll: () {},
                  onReportReadStateChanged: stateChanges.add,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final expectedUnreadColor = Theme.of(
            tester.element(find.byType(LatestReportsCard)),
          ).colorScheme.primaryContainer.withValues(alpha: 0.35);
          final unreadRow = tester.widget<Material>(
            find.byKey(const Key('report-row-1')),
          );
          final readRow = tester.widget<Material>(
            find.byKey(const Key('report-row-2')),
          );
          expect(unreadRow.color, expectedUnreadColor);
          expect(
            readRow.color,
            Theme.of(
              tester.element(find.byType(LatestReportsCard)),
            ).colorScheme.surface,
          );

          await tester.tap(find.byKey(const Key('report-read-state-1')));
          await tester.pumpAndSettle();
          expect(readStates[1], isTrue);
          expect(
            stateChanges.single,
            const ReportReadStateChange(reportId: 1, isRead: true),
          );
          expect(find.text('1 unread report'), findsOneWidget);
          expect(find.byKey(const Key('report-read-state-1')), findsOneWidget);
          expect(
            (tester.widget<ActionChip>(
              find.byKey(const Key('report-read-state-1')),
            ).label as Text).data,
            'Read',
          );
          expect(opened, 0);
          expect(find.text('Read'), findsNWidgets(3));

          await tester.tap(find.text('Unread').first);
          await tester.pump();
          expect(find.text('unread two'), findsOneWidget);
          expect(find.text('unread one'), findsNothing);
          expect(find.text('read one'), findsNothing);

          await tester.tap(find.byKey(const Key('report-read-state-3')));
          await tester.pumpAndSettle();
          expect(readStates[3], isTrue);
          expect(find.text('No reports in this filter.'), findsOneWidget);

          await tester.tap(find.text('Read').first);
          await tester.pump();
          expect(find.text('unread one'), findsOneWidget);
          expect(find.text('read one'), findsOneWidget);
          expect(find.text('unread two'), findsOneWidget);

          await tester.tap(find.byKey(const Key('report-read-state-2')));
          await tester.pumpAndSettle();
          expect(readStates[2], isFalse);
          expect(find.text('read one'), findsNothing);

          await tester.tap(find.text('Unread').first);
          await tester.pump();
          expect(find.text('read one'), findsOneWidget);
          expect(find.text('1 unread report'), findsOneWidget);
          expect(
            requests.where((request) => request.method == 'PATCH'),
            hasLength(3),
          );
        }
      },
    );

    testWidgets('card read toggle keeps the old state after a failed request', (
      tester,
    ) async {
      final client = ApiClient(
        client: _HistoryClient((request) async {
          if (request.url.path.endsWith('/bulk-state/preview/')) {
            return _jsonResponse(200, {'matching_count': 1, 'unread_count': 1});
          }
          if (request.method == 'PATCH') return _jsonResponse(500, {});
          return _jsonResponse(200, {
            'count': 1,
            'results': const [],
            'viewer_unread_count': 1,
          });
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LatestReportsCard(
              title: 'Reports',
              reports: Future.value([
                CompletedVisitReport.fromJson(
                  _report(1, '2026-09-07', 'still unread'),
                ),
              ]),
              target: const ReportHistoryTarget.doctor(
                id: 17,
                customerName: 'Doctor One',
              ),
              client: client,
              onOpenReport: (_) async {},
              onViewAll: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('report-read-state-1')));
      await tester.pumpAndSettle();
      expect(find.text('still unread'), findsOneWidget);
      expect(find.text('1 unread report'), findsOneWidget);
      expect(find.text('Could not update report state.'), findsOneWidget);
    });
  });

  group('date filters', () {
    final reports = [
      _report(1, '2026-09-07', 'today'),
      _report(2, '2026-09-08', 'future'),
      _report(3, '2026-09-01', 'month start'),
      _report(4, '2026-07-01', 'three month boundary'),
      _report(5, '2026-06-30', 'before three months'),
      _report(6, '2026-01-01', 'year boundary'),
      _report(7, '2025-12-31', 'last year'),
      _report(8, '2026-09-07', 'draft', draft: true),
    ];

    testWidgets('All shows every completed report and excludes drafts', (
      tester,
    ) async {
      await _pumpHistory(
        tester,
        reports: reports,
        now: () => DateTime(2026, 9, 7),
      );
      expect(find.text('today'), findsOneWidget);
      expect(find.text('draft'), findsNothing);
      await tester.drag(
        find.byKey(const Key('report-history-list')),
        const Offset(0, -500),
      );
      await tester.pump();
      expect(find.text('last year'), findsOneWidget);
    });

    testWidgets('This month is inclusive through today', (tester) async {
      await _pumpHistory(
        tester,
        reports: reports,
        now: () => DateTime(2026, 9, 7, 23),
      );
      await tester.tap(find.text('This month'));
      await tester.pump();
      expect(find.text('today'), findsOneWidget);
      expect(find.text('month start'), findsOneWidget);
      expect(find.text('future'), findsNothing);
      expect(find.text('three month boundary'), findsNothing);
    });

    testWidgets('Last 3 months includes July 1 through today', (tester) async {
      await _pumpHistory(
        tester,
        reports: reports,
        now: () => DateTime(2026, 9, 7),
      );
      await tester.tap(find.text('Last 3 months'));
      await tester.pump();
      expect(find.text('three month boundary'), findsOneWidget);
      expect(find.text('before three months'), findsNothing);
      expect(find.text('future'), findsNothing);
    });

    testWidgets('This year includes January 1 through today', (tester) async {
      await _pumpHistory(
        tester,
        reports: reports,
        now: () => DateTime(2026, 9, 7),
      );
      await tester.tap(find.text('This year'));
      await tester.pump();
      expect(find.text('year boundary'), findsOneWidget);
      expect(find.text('last year'), findsNothing);
      expect(find.text('future'), findsNothing);
    });

    testWidgets('Custom includes both boundaries and excludes outside dates', (
      tester,
    ) async {
      await _pumpHistory(
        tester,
        reports: reports,
        now: () => DateTime(2026, 9, 7),
        picker: (_, _) async => DateTimeRange(
          start: DateTime(2026, 7, 1),
          end: DateTime(2026, 9, 1),
        ),
      );
      await tester.tap(find.text('Custom'));
      await tester.pump();
      expect(find.text('three month boundary'), findsOneWidget);
      expect(find.text('month start'), findsOneWidget);
      expect(find.text('today'), findsNothing);
      expect(find.text('2026-07-01 – 2026-09-01'), findsOneWidget);
    });

    testWidgets('empty filtered range has a useful state', (tester) async {
      await _pumpHistory(
        tester,
        reports: reports,
        picker: (_, _) async => DateTimeRange(
          start: DateTime(2024, 1, 1),
          end: DateTime(2024, 1, 2),
        ),
      );
      await tester.tap(find.text('Custom'));
      await tester.pump();
      expect(find.text('No reports in this date range.'), findsOneWidget);
    });

    testWidgets('cancelling Custom preserves the current filter', (
      tester,
    ) async {
      await _pumpHistory(
        tester,
        reports: reports,
        now: () => DateTime(2026, 9, 7),
        picker: (_, _) async => null,
      );
      await tester.tap(find.text('This month'));
      await tester.pump();
      await tester.tap(find.text('Custom'));
      await tester.pump();
      final thisMonth = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'This month'),
      );
      expect(thisMonth.selected, isTrue);
      expect(find.text('three month boundary'), findsNothing);
    });
  });

  testWidgets('history requests exactly the selected customer target', (
    tester,
  ) async {
    final paths = <String>[];
    Future<void> pump(ReportHistoryTarget target) async {
      final client = ApiClient(
        client: _HistoryClient((request) async {
          paths.add(
            request.url.path +
                (request.url.hasQuery ? '?${request.url.query}' : ''),
          );
          return _jsonResponse(200, []);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ReportHistoryPage(
            key: ValueKey(target.reportsPath),
            target: target,
            client: client,
            onOpenReport: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(
      const ReportHistoryTarget.doctor(id: 11, customerName: 'Doctor'),
    );
    await pump(
      const ReportHistoryTarget.pharmacy(id: 22, customerName: 'Pharmacy'),
    );
    expect(paths, [
      '/api/reports/?doctor_id=11',
      '/api/reports/?pharmacy_id=22',
    ]);
  });

  testWidgets(
    'doctor and pharmacy history cards toggle read state and background in place',
    (tester) async {
      for (final target in [
        const ReportHistoryTarget.doctor(id: 11, customerName: 'Doctor'),
        const ReportHistoryTarget.pharmacy(id: 22, customerName: 'Pharmacy'),
      ]) {
        final reports = [
          _report(1, '2026-09-07', 'report one'),
          _report(2, '2026-09-06', 'report two', isRead: true),
        ];
        var getCount = 0;
        var patchCount = 0;
        var opened = 0;
        final stateChanges = <ReportReadStateChange>[];
        final client = ApiClient(
          client: _HistoryClient((request) async {
            if (request.method == 'GET') {
              getCount++;
              return _jsonResponse(200, reports);
            }
            patchCount++;
            final id = int.parse(
              request.url.path.split('/reports/').last.split('/').first,
            );
            final body = jsonDecode((request as http.Request).body)
                as Map<String, dynamic>;
            final isRead = body['is_read'] as bool;
            final row = reports.firstWhere((report) => report['id'] == id);
            row['is_read'] = isRead;
            return _jsonResponse(200, {
              'is_read': isRead,
              'is_bookmarked': false,
            });
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ReportHistoryPage(
              key: ValueKey('history-toggle-${target.reportsPath}'),
              target: target,
              client: client,
              onOpenReport: (_) async => opened++,
              onReportReadStateChanged: stateChanges.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final expectedUnreadColor = Theme.of(
          tester.element(find.byType(ReportHistoryPage)),
        ).colorScheme.primaryContainer.withValues(alpha: 0.35);
        expect(
          tester.widget<Card>(
            find.byKey(const Key('report-history-card-1')),
          ).color,
          expectedUnreadColor,
        );
        expect(
          tester.widget<Card>(
            find.byKey(const Key('report-history-card-2')),
          ).color,
          isNull,
        );

        await tester.tap(find.byKey(const Key('report-read-state-1')));
        await tester.pumpAndSettle();
        expect(reports[0]['is_read'], isTrue);
        expect(
          tester.widget<Card>(
            find.byKey(const Key('report-history-card-1')),
          ).color,
          isNull,
        );
        expect(opened, 0);
        expect(getCount, 1);
        expect(patchCount, 1);
        expect(
          stateChanges.single,
          const ReportReadStateChange(reportId: 1, isRead: true),
        );

        await tester.tap(find.text('Read').first);
        await tester.pump();
        expect(find.text('report one'), findsOneWidget);
        expect(find.text('report two'), findsOneWidget);

        await tester.tap(find.byKey(const Key('report-read-state-2')));
        await tester.pumpAndSettle();
        expect(reports[1]['is_read'], isFalse);
        expect(find.text('report two'), findsNothing);

        await tester.tap(find.text('All').last);
        await tester.pump();
        expect(
          tester.widget<Card>(
            find.byKey(const Key('report-history-card-2')),
          ).color,
          expectedUnreadColor,
        );
        expect(find.text('report two'), findsOneWidget);
        expect(opened, 0);
        expect(getCount, 1);
        expect(patchCount, 2);
        expect(
          stateChanges.last,
          const ReportReadStateChange(reportId: 2, isRead: false),
        );

        await tester.tap(find.text('Unread').first);
        await tester.pump();
        expect(find.text('report one'), findsNothing);
        expect(find.text('report two'), findsOneWidget);
      }
    },
  );

  testWidgets('large history uses a lazy report list', (tester) async {
    final reports = List.generate(
      1000,
      (index) => _report(index, '2026-09-07', 'Report $index'),
    );
    await _pumpHistory(tester, reports: reports);
    expect(find.byKey(const Key('report-history-list')), findsOneWidget);
    expect(find.text('Report 999'), findsNothing);
  });

  testWidgets('load error offers Retry and succeeds without raw errors', (
    tester,
  ) async {
    var attempts = 0;
    final client = ApiClient(
      client: _HistoryClient((request) async {
        attempts++;
        return attempts == 1
            ? _jsonResponse(500, {'detail': 'private server detail'})
            : _jsonResponse(200, [_report(1, '2026-09-07', 'Recovered')]);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReportHistoryPage(
          target: const ReportHistoryTarget.doctor(
            id: 7,
            customerName: 'Doctor',
          ),
          client: client,
          onOpenReport: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Could not load report history.'), findsOneWidget);
    expect(find.textContaining('private server detail'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered'), findsOneWidget);
    expect(attempts, 2);
  });
}
