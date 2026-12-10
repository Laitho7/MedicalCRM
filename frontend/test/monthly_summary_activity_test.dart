import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/activity_summary/activity_summary_help.dart';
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
  bool emptyRows = false;
  bool repeatRows = false;
  bool forceNoDetails = false;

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
        !forceNoDetails &&
        request.url.queryParameters['include_coverage_details'] == '1';
    coverage['coverage_view'] = request.url.queryParameters['coverage_view'];
    coverage['not_visited_days'] = int.parse(
      request.url.queryParameters['not_visited_days'] ?? '30',
    );
    coverage['count'] = coverage[coverage['coverage_view']];
    if (repeatRows) {
      coverage['results'] = [
        ...(coverage['results'] as List),
        {
          ...((coverage['results'] as List).first as Map),
          'customer_id': 8,
          'customer_name': 'Second customer',
          'operational_status': 'CLOSED',
          'last_qualifying_report_date': '2026-11-20',
          'days_since_last_report': 9,
        },
      ];
    }
    if (emptyRows) coverage['results'] = [];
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
  'generated_at': '2026-11-29T12:34:00Z',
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
  testWidgets(
    'complete Arabic help inventory, repeated fields and no side effects',
    (tester) async {
      final client = await _setup(
        tester,
        supplied: _SummaryClient()..repeatRows = true,
      );
      Navigator.of(tester.element(find.byType(AdminMonthlySummaryPage))).push(
        MaterialPageRoute<void>(
          builder: (_) => const AdminMonthlySummaryPage(),
        ),
      );
      await tester.pumpAndSettle();
      final seen = <String>{};

      Future<void> audit({Set<String>? only}) async {
        final buttons = find.byType(SummaryHelpButton);
        // Every page-owned informational leaf has local help, not just a
        // catalog entry that happens to be exercised elsewhere.
        for (final textElement
            in find
                .descendant(
                  of: find.byType(AdminMonthlySummaryPage),
                  matching: find.byType(Text),
                )
                .evaluate()) {
          final leaf = find.byElementPredicate(
            (element) => identical(element, textElement),
          );
          final card = find.ancestor(of: leaf, matching: find.byType(Card));
          final metricHelp = find.descendant(
            of: card,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is SummaryHelp &&
                  [
                    'reports',
                    'visits',
                    'doctors',
                    'pharmacies',
                  ].contains(widget.id) &&
                  widget.value == (textElement.widget as Text).data,
            ),
          );
          if (metricHelp.evaluate().length == 1)
            continue; // One label icon also explains the card number.
          expect(
            find.ancestor(
              of: find.byElementPredicate(
                (element) => identical(element, textElement),
              ),
              matching: find.byType(SummaryHelp),
            ),
            findsWidgets,
            reason:
                'Missing adjacent help for ${(textElement.widget as Text).data}',
          );
        }
        final count = buttons.evaluate().length;
        for (var index = 0; index < count; index++) {
          final finder = buttons.at(index);
          final button = tester.widget<SummaryHelpButton>(finder);
          if (only != null && !only.contains(button.id)) continue;
          seen.add(button.id);
          final copy = summaryHelpCopy[button.id]!;
          expect(copy.title, matches(RegExp(r'[\u0600-\u06ff]')));
          expect(copy.body, matches(RegExp(r'[\u0600-\u06ff]')));
          await tester.ensureVisible(finder);
          await tester.pump(const Duration(milliseconds: 300));
          final scroll = tester
              .widget<SingleChildScrollView>(
                find.byKey(const PageStorageKey('activity-summary-scroll')),
              )
              .controller!;
          final offset = scroll.offset;
          final tab = tester.widget<TabBar>(find.byType(TabBar)).controller!;
          final tabIndex = tab.index;
          final fields = tester
              .widgetList<DropdownButtonFormField<String>>(
                find.byType(DropdownButtonFormField<String>),
              )
              .map((field) => field.initialValue)
              .toList();
          final requests = client.requests.length;
          final expanded = find.byKey(const PageStorageKey('summary-details'));
          final secondaryBefore = find
              .textContaining('Submitted + draft records:')
              .evaluate()
              .length;
          final pageElement = tester.element(
            find.byType(AdminMonthlySummaryPage),
          );
          await tester.tap(finder);
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byType(AlertDialog), findsOneWidget, reason: button.id);
          expect(find.text(copy.title), findsOneWidget);
          expect(find.text(copy.body), findsOneWidget);
          expect(
            Directionality.of(tester.element(find.text(copy.body))),
            TextDirection.rtl,
          );
          if (button.value != null) {
            final valueText = find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(button.value!),
            );
            expect(valueText, findsOneWidget);
            expect(
              tester.widget<Text>(valueText).textDirection,
              TextDirection.ltr,
            );
          }
          await tester.tap(find.text('إغلاق'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(client.requests.length, requests, reason: button.id);
          expect(scroll.offset, offset, reason: button.id);
          expect(tab.index, tabIndex, reason: button.id);
          expect(
            tester.element(find.byType(AdminMonthlySummaryPage)),
            same(pageElement),
          );
          expect(
            tester
                .widgetList<DropdownButtonFormField<String>>(
                  find.byType(DropdownButtonFormField<String>),
                )
                .map((field) => field.initialValue)
                .toList(),
            fields,
          );
          if (expanded.evaluate().isNotEmpty) {
            expect(
              find
                  .textContaining('Submitted + draft records:')
                  .evaluate()
                  .length,
              secondaryBefore,
            );
          }
          expect(tester.takeException(), isNull, reason: button.id);
        }
      }

      await audit();
      await press(tester, 'More details');
      await tester.pumpAndSettle();
      await press(tester, 'How visits are counted');
      await tester.pumpAndSettle();
      await audit();
      await select(tester, 'range', 'Custom dates');
      await audit(only: {'start_date', 'end_date', 'pending'});
      // Help beside the inactive Coverage tab must not select it or request details.
      await audit(only: {'coverage'});
      await press(tester, 'Coverage');
      await tester.pumpAndSettle();
      for (final id in [
        'customer_name',
        'customer_type_field',
        'customer_classification',
        'customer_rep',
        'area',
        'status',
        'last_visit',
        'elapsed',
        'open_customer',
      ]) {
        expect(
          find.byKey(ValueKey('summary-help-$id')),
          findsNWidgets(2),
          reason: id,
        );
      }
      expect(find.text('Status: Not available'), findsOneWidget);
      expect(
        find.text('Days since recorded visit: Not available'),
        findsOneWidget,
      );
      expect(find.text('Days since recorded visit: 9'), findsOneWidget);
      await audit();
      await press(tester, 'No recorded visit for 30 days');
      await tester.pumpAndSettle();
      await audit(only: {'overlap_note', 'coverage_context', 'reference_date'});
      client.emptyRows = true;
      await press(tester, 'Refresh results');
      await tester.pumpAndSettle();
      await audit(only: {'empty'});
      client.forceNoDetails = true;
      await press(tester, 'Refresh results');
      await tester.pumpAndSettle();
      await audit(only: {'load_details'});
      client.fail = true;
      await press(tester, 'Refresh results');
      await tester.pumpAndSettle();
      await audit(only: {'error', 'results'});
      client.fail = false;
      client.delayAPlus = true;
      await select(tester, 'classification', 'A+');
      await press(tester, 'Show results');
      await audit(only: {'loading', 'pending', 'results'});
      client.delayedAPlus.complete(_jsonResponse(_summary('A+')));
      await tester.pumpAndSettle();
      expect(
        seen,
        summaryHelpCopy.keys.toSet(),
        reason:
            'Every catalog entry must be exercised on the real page, including conditional states.',
      );
    },
  );

  testWidgets(
    'Arabic help is keyboard accessible and has a 48 pixel named target',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SummaryHelpButton(id: 'reports', value: '42'),
          ),
        ),
      );
      final help = find.byKey(const ValueKey('summary-help-reports'));
      expect(tester.getSize(help).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(help).height, greaterThanOrEqualTo(48));
      expect(find.byTooltip('مساعدة: التقارير'), findsOneWidget);
      expect(tester.getSemantics(help).label, contains('مساعدة: التقارير'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(summaryHelpCopy['reports']!.body), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      semantics.dispose();
    },
  );

  test('Arabic copy preserves the non-interchangeable metric meanings', () {
    expect(summaryHelpCopy['reports']!.body, contains('لا يشمل المسودات'));
    expect(summaryHelpCopy['visits']!.body, contains('نفس نوع العميل'));
    expect(summaryHelpCopy['visits']!.body, contains('يوم الزيارة'));
    expect(summaryHelpCopy['doctors']!.body, contains('مرة واحدة'));
    expect(
      summaryHelpCopy['classification']!.body,
      contains('وليس بالضرورة تصنيفه وقت الزيارة'),
    );
    expect(summaryHelpCopy['weekly']!.body, contains('الاثنين إلى الأحد'));
    expect(
      summaryHelpCopy['overlap_note']!.body,
      contains('لا تجمع الفئات الأربع'),
    );
    expect(summaryHelpCopy['elapsed']!.body, contains('وليس صفراً'));
    expect(
      summaryHelpCopy['status']!.body,
      contains('لا يُعامل تلقائياً كنشط'),
    );
    expect(
      summaryHelpCopy['no_recorded_reports']!.body,
      contains('في أو قبل التاريخ المرجعي'),
    );
    expect(
      summaryHelpCopy['ownership_note']!.body,
      contains('قبل إعادة التعيين'),
    );
  });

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
      expect(
        find.textContaining('Unrated • Roster status: Active'),
        findsOneWidget,
      );
      client.fail = true;
      await select(tester, 'classification', 'B');
      await press(tester, 'Show results');
      await tester.pumpAndSettle();
      expect(find.text('Previous results'), findsOneWidget);
      expect(
        find.textContaining('Unrated • Roster status: Active'),
        findsOneWidget,
      );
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
