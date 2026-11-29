import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/celebrations/report_celebration.dart';
import 'package:frontend/features/report_evaluation/report_evaluation_panel.dart';
import 'package:frontend/main.dart'
    show AdminRecentReportDetailsPage, AppSession;

http.Response jsonResponse(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> celebration(int id, {bool available = true}) => {
  'id': id,
  'report_id': id * 10,
  'report_available': available,
  if (available) ...{
    'customer_name': 'Customer $id',
    'customer_type': id.isEven ? 'pharmacy' : 'doctor',
    'visit_date': '2026-11-${id.toString().padLeft(2, '0')}',
    'report_excerpt': 'Submitted report $id',
  },
};

void main() {
  testWidgets(
    'evaluation is editable for GM and read-only for representative',
    (tester) async {
      final requests = <http.Request>[];
      final client = ApiClient(
        client: MockClient((request) async {
          requests.add(request);
          return jsonResponse(200, {
            'evaluation_rating': 5,
            'evaluation_evaluator_name': 'General Manager',
            'evaluation_evaluated_at': '2026-11-29T10:00:00Z',
          });
        }),
      );
      final report = <String, dynamic>{
        'evaluation_rating': null,
        'evaluation_evaluator_name': null,
        'evaluation_evaluated_at': null,
      };

      await tester.pumpWidget(
        MaterialApp(
          home: ReportEvaluationPanel(
            reportId: 7,
            report: report,
            apiClient: client,
            canEdit: true,
          ),
        ),
      );
      expect(find.text('Not evaluated'), findsOneWidget);
      await tester.tap(find.byKey(const Key('report-evaluation-star-5')));
      await tester.pump();
      expect(requests.single.url.path, '/api/reports/7/evaluation/');
      expect(jsonDecode(requests.single.body)['rating'], 5);
      expect(find.text('5 of 5 stars'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: ReportEvaluationPanel(
            reportId: 7,
            report: {'evaluation_rating': 4},
            apiClient: client,
            canEdit: false,
          ),
        ),
      );
      expect(
        find.text('Only the general manager can change this evaluation.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const Key('report-evaluation-star-1')),
            )
            .onPressed,
        isNull,
      );
      expect(find.byKey(const Key('report-evaluation-clear')), findsNothing);
    },
  );

  testWidgets('evaluation failure shows a safe server message', (tester) async {
    final client = ApiClient(
      client: MockClient(
        (_) async => jsonResponse(500, {'detail': 'internal database details'}),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReportEvaluationPanel(
          reportId: 7,
          report: const {'evaluation_rating': null},
          apiClient: client,
          canEdit: true,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('report-evaluation-star-5')));
    await tester.pumpAndSettle();

    expect(
      find.text('The server could not complete this action. Please try again.'),
      findsOneWidget,
    );
    expect(find.text('internal database details'), findsNothing);
  });

  testWidgets('celebration failure shows a safe server message', (tester) async {
    final originalClient = apiClient;
    Map<String, dynamic>? celebrationBody;
    apiClient = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return jsonResponse(200, {
            'id': 5727,
            'doctor': 7,
            'pharmacy': null,
            'representative': 3,
            'representative_name': 'Rep One',
            'customer_name': 'Doctor One',
            'customer_type': 'doctor',
            'customer_area_name': 'Central',
            'governorate': 'Damascus',
            'visit_date': '2026-10-01',
            'created_at': '2026-10-01T09:00:00Z',
            'updated_at': '2026-10-01T09:00:00Z',
            'report': 'Report body',
            'is_draft': false,
            'is_read': false,
            'is_bookmarked': false,
            'product_questions': [],
          });
        }
        celebrationBody = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse(400, {'detail': 'This report has no valid recipient.'});
      }),
    );
    AppSession.user = {'role': 'general_manager'};
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
      AppSession.clear();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AdminRecentReportDetailsPage(
          reportId: 5727,
          onStateChanged: ({bool? isRead, bool? isBookmarked}) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('send-report-celebration')),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('send-report-celebration')));
    await tester.pumpAndSettle();

    expect(celebrationBody?['idempotency_key'], isA<String>());
    expect(find.text('This report has no valid recipient.'), findsOneWidget);
  });

  testWidgets(
    'representative sees a celebration, opens exact report, then acknowledges',
    (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final opened = <int>[];
      final posted = <String>[];
      final api = ApiClient(
        client: MockClient((request) async {
          if (request.method == 'GET') {
            return jsonResponse(200, [celebration(3)]);
          }
          posted.add(request.url.path);
          return jsonResponse(200, {
            'id': 3,
            'acknowledged_at': '2026-11-29T10:00:00Z',
          });
        }),
      )..token = 'rep-token';
      final service = ReportCelebrationService(
        apiClient: api,
        navigatorKeyProvider: () => navigatorKey,
        onViewReport: (context, reportId) async => opened.add(reportId),
      );

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      service.startSession('rep-token', 'representative');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const Key('report-celebration-dialog')),
        findsOneWidget,
      );
      expect(find.text('Customer 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('celebration-view-report')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(opened, [30]);
      expect(posted, ['/api/celebrations/3/acknowledge/']);
      service.endSession();
    },
  );

  testWidgets('multiple pending celebrations are presented sequentially', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    var getCount = 0;
    final api = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          return jsonResponse(200, [celebration(1), celebration(2)]);
        }
        return jsonResponse(200, {'id': 1, 'acknowledged_at': 'now'});
      }),
    )..token = 'rep-token';
    final service = ReportCelebrationService(
      apiClient: api,
      navigatorKeyProvider: () => navigatorKey,
      onViewReport: (_, _) async {},
    );
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    service.startSession('rep-token', 'representative');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Customer 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('celebration-dismiss')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Customer 2'), findsOneWidget);
    expect(getCount, 1);
    service.endSession();
  });

  testWidgets('acknowledgement failure keeps the event queued', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final api = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') return jsonResponse(200, [celebration(4)]);
        return jsonResponse(500, {'detail': 'temporary failure'});
      }),
    )..token = 'rep-token';
    final service = ReportCelebrationService(
      apiClient: api,
      navigatorKeyProvider: () => navigatorKey,
      onViewReport: (_, _) async {},
    );
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    service.startSession('rep-token', 'representative');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('celebration-dismiss')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('report-celebration-dialog')), findsOneWidget);
    service.endSession();
  });

  testWidgets('stale pending response is ignored after account change', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final pending = Completer<http.Response>();
    var getCount = 0;
    final api = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          return getCount == 1 ? pending.future : jsonResponse(200, []);
        }
        return jsonResponse(200, {});
      }),
    )..token = 'old-token';
    final service = ReportCelebrationService(
      apiClient: api,
      navigatorKeyProvider: () => navigatorKey,
      onViewReport: (_, _) async {},
    );
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    service.startSession('old-token', 'representative');
    service.startSession('new-token', 'representative');
    pending.complete(jsonResponse(200, [celebration(9)]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('report-celebration-dialog')), findsNothing);
    expect(getCount, 2);
    service.endSession();
  });

  testWidgets('foreground resume checks pending celebrations again', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    var getCount = 0;
    final api = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          return jsonResponse(200, []);
        }
        return jsonResponse(200, {});
      }),
    )..token = 'rep-token';
    final service = ReportCelebrationService(
      apiClient: api,
      navigatorKeyProvider: () => navigatorKey,
      onViewReport: (_, _) async {},
    );
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    service.startSession('rep-token', 'representative');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final afterSessionStart = getCount;
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(getCount, afterSessionStart + 1);
    service.endSession();
  });

  testWidgets('reduced motion keeps the celebration card without animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: ReportCelebrationDialog(
              event: {
                'id': 8,
                'report_id': 80,
                'report_available': true,
                'customer_name': 'Reduced Motion Customer',
                'customer_type': 'doctor',
                'visit_date': '2026-11-08',
                'report_excerpt': 'A concise report',
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('Reduced Motion Customer'), findsOneWidget);
    expect(find.byKey(const Key('celebration-view-report')), findsOneWidget);
    expect(find.byKey(const Key('celebration-dismiss')), findsOneWidget);
  });
}
