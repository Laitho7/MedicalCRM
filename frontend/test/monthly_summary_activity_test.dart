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

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    final classification = request.url.queryParameters['classification'];
    if (classification == 'A+' && delayAPlus) {
      delayAPlus = false;
      return delayedAPlus.future;
    }
    return _jsonResponse(_summary(classification));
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
      {'week_start': '2026-11-01', 'week_end': '2026-11-07', 'count': classification == 'A+' ? 2 : 4},
    ],
    'daily_visit_counts': [
      {'date': '2026-11-01', 'count': classification == 'A+' ? 0 : 1},
      {'date': '2026-11-02', 'count': classification == 'A+' ? 2 : 2},
    ],
    'weekly_visit_counts': [
      {'week_start': '2026-11-01', 'week_end': '2026-11-07', 'count': classification == 'A+' ? 2 : 3},
    ],
  },
  'coverage': {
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
        'customer_name': classification == 'A+' ? 'A+ stale doctor' : 'No recorded reports doctor',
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

Future<void> _selectDropdown(
  WidgetTester tester,
  int index,
  String label, {
  bool settleAfter = true,
  bool settleMenu = true,
}) async {
  final fields = find.byType(DropdownButtonFormField<String>);
  await tester.tap(fields.at(index));
  if (settleMenu) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  await tester.tap(find.text(label).last);
  if (settleAfter) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  testWidgets('summary sends server filters and shows zero-safe activity and coverage metrics', (
    tester,
  ) async {
    final client = _SummaryClient();
    apiClient = ApiClient(client: client)..token = 'manager-token';
    await tester.pumpWidget(
      const MaterialApp(home: AdminMonthlySummaryPage()),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1800));
    await tester.pumpAndSettle();

    expect(find.text('Activity & Coverage Summary'), findsOneWidget);
    expect(find.text('Distinct doctors with submitted-report visits'), findsOneWidget);
    expect(find.text('Submitted-report visits'), findsOneWidget);
    expect(find.text('No recorded reports'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 1800));
    await tester.pumpAndSettle();

    await _selectDropdown(tester, 4, 'A+');
    await tester.pumpAndSettle();
    expect(
      client.requests.any(
        (uri) => uri.path == '/api/dashboard/monthly-reports/' &&
            uri.queryParameters['classification'] == 'A+',
      ),
      isTrue,
    );
  });

  testWidgets('summary ignores a delayed stale classification response', (tester) async {
    final client = _SummaryClient();
    apiClient = ApiClient(client: client)..token = 'manager-token';
    await tester.pumpWidget(
      const MaterialApp(home: AdminMonthlySummaryPage()),
    );
    await tester.pumpAndSettle();

    client.delayAPlus = true;
    await _selectDropdown(tester, 4, 'A+', settleAfter: false);
    await tester.pump();
    await _selectDropdown(
      tester,
      4,
      'Unrated',
      settleAfter: false,
      settleMenu: false,
    );
    await tester.pump(const Duration(milliseconds: 100));
    client.delayedAPlus.complete(_jsonResponse(_summary('A+')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('No recorded reports doctor'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('No recorded reports doctor'), findsOneWidget);
    expect(find.text('A+ stale doctor'), findsNothing);
  });

  testWidgets('summary controls remain readable on narrow screens', (tester) async {
    final client = _SummaryClient();
    apiClient = ApiClient(client: client)..token = 'manager-token';
    addTearDown(() {
      apiClient.close();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
      for (final width in [320.0, 375.0, 390.0, 430.0]) {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.25)),
            child: Directionality(
              textDirection: direction,
              child: const MaterialApp(home: AdminMonthlySummaryPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Date range and filters'), findsOneWidget);
        expect(find.text('Current classification'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });
}
