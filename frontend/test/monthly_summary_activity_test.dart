import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart' show AdminMonthlySummaryPage;
import 'package:http/http.dart' as http;

class _SummaryClient extends http.BaseClient {
  final List<Uri> requests = <Uri>[];
  final Completer<http.StreamedResponse> delayedAPlus =
      Completer<http.StreamedResponse>();
  bool delayAPlus = false;
  bool fail = false;
  bool duplicateNames = false;
  bool longPeriod = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    if (fail) {
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 500);
    }
    final classification = request.url.queryParameters['classification'];
    if (classification == 'A+' && delayAPlus) {
      delayAPlus = false;
      return delayedAPlus.future;
    }
    final data = _summary(classification);
    final coverage = data['coverage'] as Map;
    coverage['details_loaded'] =
        request.url.queryParameters['include_coverage_details'] == '1';
    coverage['coverage_view'] = request.url.queryParameters['coverage_view'];
    coverage['not_visited_days'] = int.parse(
      request.url.queryParameters['not_visited_days'] ?? '30',
    );
    coverage['count'] = coverage[coverage['coverage_view']];
    if (duplicateNames) {
      data['results'] = [
        ...(data['results'] as List),
        <String, dynamic>{
          ...((data['results'] as List).first as Map),
          'representative_id': 4,
          'representative_username': 'rep-two',
        },
      ];
    }
    if (longPeriod) {
      final metrics = data['metrics'] as Map;
      for (final kind in ['report', 'visit']) {
        metrics['daily_${kind}_counts'] = [
          for (var day = 1; day <= 30; day++)
            {
              'date': '2026-11-${day.toString().padLeft(2, '0')}',
              'count': day % 4,
            },
        ];
      }
    }
    return _jsonResponse(data);
  }
}

Map<String, dynamic> _summary(String? classification) => {
  'year': 2026,
  'month': 11,
  'start_date': '2026-11-01',
  'end_date': '2026-11-29',
  'reference_date': '2026-11-29',
  'results': [
    {
      'representative_id': 3,
      'representative_name': 'Representative',
      'representative_username': 'rep-one',
      'manager_name': 'Manager',
      'completed_reports_count': classification == 'A+' ? 2 : 4,
      'completed_visits_count': classification == 'A+' ? 2 : 3,
      'draft_reports_count': 1,
    },
  ],
  'metrics': {
    'start_date': '2026-11-01',
    'end_date': '2026-11-29',
    'total_reports': classification == 'A+' ? 2 : 4,
    'submitted_report_count': classification == 'A+' ? 2 : 4,
    'completed_reports': classification == 'A+' ? 2 : 4,
    'draft_reports': 1,
    'submitted_visit_count': classification == 'A+' ? 2 : 3,
    'doctor_visit_count': classification == 'A+' ? 2 : 2,
    'pharmacy_visit_count': classification == 'A+' ? 0 : 1,
    'doctor_submitted_report_count': classification == 'A+' ? 2 : 3,
    'pharmacy_submitted_report_count': 1,
    'distinct_doctors_with_submitted_reports': 1,
    'distinct_pharmacies_with_submitted_reports': 1,
    'distinct_doctors_with_submitted_visits': 1,
    'distinct_pharmacies_with_submitted_visits': 1,
    'eligible': 3,
    'reported_in_period': 1,
    'not_recorded_in_period': 2,
    'no_recorded_for_days': 2,
    'no_recorded_reports': 1,
    'daily_report_counts': [
      {'date': '2026-11-01', 'count': classification == 'A+' ? 0 : 1},
      {'date': '2026-11-02', 'count': classification == 'A+' ? 2 : 3},
    ],
    'weekly_report_counts': [
      {
        'week_start': '2026-11-01',
        'week_end': '2026-11-07',
        'count': classification == 'A+' ? 2 : 4,
      },
    ],
    'daily_visit_counts': [
      {'date': '2026-11-01', 'count': classification == 'A+' ? 0 : 1},
      {'date': '2026-11-02', 'count': classification == 'A+' ? 2 : 2},
    ],
    'weekly_visit_counts': [
      {
        'week_start': '2026-11-01',
        'week_end': '2026-11-07',
        'count': classification == 'A+' ? 2 : 3,
      },
    ],
  },
  'coverage': {
    'details_loaded': false,
    'eligible': 3,
    'reported_in_period': 1,
    'not_recorded_in_period': 2,
    'no_recorded_for_days': 2,
    'no_recorded_reports': 1,
    'reference_date': '2026-11-29',
    'included_operational_statuses': ['ACTIVE'],
    'coverage_view': 'no_recorded_for_days',
    'not_visited_days': 30,
    'page': 1,
    'page_size': 25,
    'num_pages': 1,
    'results': [
      {
        'customer_name': classification == 'A+'
            ? 'A+ stale doctor'
            : 'No recorded reports doctor',
        'customer_type': 'doctor',
        'classification': 'UNRATED',
        'representative_name': 'Representative',
        'area': 'Central',
        'last_qualifying_report_date': null,
        'days_since_last_report': null,
        'no_recorded_reports': true,
      },
    ],
  },
  'filter_options': {
    'governorates': ['Damascus'],
    'classifications': ['A+', 'A', 'B', 'C', 'UNRATED'],
    'operational_statuses': ['ACTIVE', 'CLOSED'],
  },
};

http.StreamedResponse _jsonResponse(Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), 200);

Future<void> select(WidgetTester tester, String field, String value) async {
  final finder = find.byKey(ValueKey('filter-$field'));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pump();
}

Future<void> press(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<_SummaryClient> _setup(
  WidgetTester tester, {
  _SummaryClient? supplied,
}) async {
  final client = supplied ?? _SummaryClient();
  apiClient = ApiClient(client: client)..token = 'manager-token';
  await tester.pumpWidget(const MaterialApp(home: AdminMonthlySummaryPage()));
  await tester.pumpAndSettle();
  return client;
}

void main() {
  testWidgets('duplicate names use authorized usernames, never numeric IDs', (
    tester,
  ) async {
    final client = await _setup(
      tester,
      supplied: _SummaryClient()..duplicateNames = true,
    );
    await select(tester, 'representative', 'Representative (rep-two)');
    expect(client.requests.length, 1);
    await press(tester, 'Show results');
    await tester.pumpAndSettle();
    expect(client.requests.last.queryParameters['representative'], '4');
  });

  testWidgets(
    'applying from mid-page preserves mounted fields and clamps shorter content',
    (tester) async {
      final client = await _setup(
        tester,
        supplied: _SummaryClient()..longPeriod = true,
      );
      final field = find.byKey(const ValueKey('filter-classification'));
      final element = tester.element(field);
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const PageStorageKey('activity-summary-scroll')),
          )
          .controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent - 60);
      await tester.pump();
      final before = scroll.offset;
      tester.widget<DropdownButtonFormField<String>>(field).onChanged!('A+');
      await tester.pump();
      client.delayAPlus = true;
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Show results'),
          )
          .onPressed!();
      await tester.pump();
      expect(scroll.offset, before);
      expect(tester.element(field), same(element));
      client.delayedAPlus.complete(_jsonResponse(_summary('A+')));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(scroll.offset, lessThanOrEqualTo(scroll.position.maxScrollExtent));
      expect(tester.element(field), same(element));
    },
  );

  testWidgets('weekly choice survives coverage controls and refresh', (
    tester,
  ) async {
    final client = await _setup(tester);
    await tester.ensureVisible(find.text('Weekly'));
    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    expect(find.text('2026-11-01 – 2026-11-07'), findsOneWidget);
    expect(client.requests.length, 1);
    await press(tester, 'Coverage');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('60 days'));
    await tester.tap(find.text('60 days'));
    await tester.pumpAndSettle();
    expect(client.requests.last.queryParameters['not_visited_days'], '60');
    await press(tester, 'Activity');
    await tester.pumpAndSettle();
    expect(find.text('2026-11-01 – 2026-11-07'), findsOneWidget);
    expect(client.requests.length, 3);
  });
  testWidgets(
    'named options; several draft edits make one request; reset is draft only',
    (tester) async {
      final client = await _setup(tester);
      await select(tester, 'representative', 'Representative');
      await select(tester, 'classification', 'A+');
      expect(client.requests.length, 1);
      expect(
        find.text('Selections changed — not applied to displayed results.'),
        findsOneWidget,
      );
      await press(tester, 'Show results');
      await tester.pumpAndSettle();
      expect(client.requests.length, 2);
      expect(client.requests.last.queryParameters['representative'], '3');
      expect(client.requests.last.queryParameters['classification'], 'A+');
      expect(
        client.requests.last.queryParameters['include_coverage_details'],
        '0',
      );
      await press(tester, 'Reset filters');
      expect(client.requests.length, 2);
      await press(tester, 'Refresh results');
      await tester.pumpAndSettle();
      expect(client.requests.last.queryParameters['classification'], 'A+');
    },
  );

  testWidgets(
    'retains scope on failure; ignores stale response and blocks duplicate apply',
    (tester) async {
      final client = await _setup(tester);
      client.delayAPlus = true;
      await select(tester, 'classification', 'A+');
      await press(tester, 'Show results');
      expect(find.text('Previous results'), findsOneWidget);
      await press(tester, 'Show results');
      expect(client.requests.length, 2);
      // Menus animate while the request spinner runs; do not settle that spinner.
      final field = find.byKey(const ValueKey('filter-classification'));
      await tester.ensureVisible(field);
      await tester.tap(field);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Unrated').last);
      await tester.pump(const Duration(milliseconds: 400));
      await press(tester, 'Show results');
      await tester.pump(const Duration(milliseconds: 400));
      client.delayedAPlus.complete(_jsonResponse(_summary('A+')));
      await tester.pumpAndSettle();
      expect(client.requests.length, 3);
      expect(find.textContaining('All classifications'), findsNothing);
      expect(find.textContaining('Unrated • Roster status: Active'), findsOneWidget);
      client.fail = true;
      await select(tester, 'classification', 'B');
      await press(tester, 'Show results');
      await tester.pumpAndSettle();
      expect(find.text('Previous results'), findsOneWidget);
      expect(find.textContaining('Unrated • Roster status: Active'), findsOneWidget);
      expect(find.textContaining('Could not load results.'), findsOneWidget);
    },
  );

  testWidgets(
    'scroll controller and tab survive refresh, coverage loads on demand',
    (tester) async {
      final client = await _setup(tester);
      await press(tester, 'Coverage');
      await tester.pumpAndSettle();
      expect(client.requests.length, 2);
      expect(
        client.requests.last.queryParameters['include_coverage_details'],
        '1',
      );
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const PageStorageKey('activity-summary-scroll')),
          )
          .controller!;
      scroll.jumpTo(300);
      await tester.pump();
      final before = scroll.offset;
      final refresh = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Refresh results'),
      );
      refresh.onPressed!();
      await tester.pumpAndSettle();
      expect(scroll.offset, before);
      expect(find.textContaining('Eligible roster:'), findsOneWidget);
      expect(client.requests.length, 3);
    },
  );

  testWidgets('mobile, desktop, RTL and 2x text have no layout errors', (
    tester,
  ) async {
    final client = _SummaryClient();
    apiClient = ApiClient(client: client)..token = 'manager-token';
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      for (final width in [320.0, 375.0, 390.0, 430.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('$direction-$width'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: Directionality(textDirection: direction, child: child!),
            ),
            home: const AdminMonthlySummaryPage(),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '$direction $width activity',
        );
        await press(tester, 'Coverage');
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '$direction $width coverage',
        );
        await tester.ensureVisible(find.text('More details'));
        await tester.tap(find.text('More details'));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: '$direction $width details',
        );
      }
    }
  });
}
