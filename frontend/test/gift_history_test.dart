import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/gift_history/gift_history_models.dart';
import 'package:frontend/features/gift_history/gift_history_page.dart';
import 'package:http/http.dart' as http;

class _GiftClient extends http.BaseClient {
  _GiftClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _jsonResponse(int status, Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status);

Map<String, dynamic> _gift(
  int id,
  String date,
  String name, {
  bool delivered = false,
  String? createdAt,
  bool periodic = false,
  bool cancelled = false,
}) => {
  'id': id,
  'gift_type': name,
  'gift_date': date,
  'created_at': createdAt ?? '${date}T09:00:00Z',
  'delivered': delivered,
  'is_periodic': periodic,
  'recurrence_frequency': periodic ? 'monthly' : 'none',
  'recurrence_display': periodic ? 'Monthly' : 'No recurrence',
  'notes': '',
  'cancelled': cancelled,
};

ApiClient _clientFor(List<Map<String, dynamic>> gifts, {List<String>? paths}) {
  return ApiClient(
    client: _GiftClient((request) async {
      paths?.add(
        request.url.path +
            (request.url.hasQuery ? '?${request.url.query}' : ''),
      );
      return _jsonResponse(200, gifts);
    }),
  );
}

Future<void> _pumpHistory(
  WidgetTester tester, {
  required List<Map<String, dynamic>> gifts,
  GiftHistoryTarget target = const GiftHistoryTarget.doctor(
    id: 7,
    customerName: 'Dr Test',
  ),
  DateTime Function()? now,
  GiftDateRangePicker? picker,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: GiftHistoryPage(
        target: target,
        client: _clientFor(gifts),
        now: now,
        dateRangePicker: picker,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _selectDate(
  WidgetTester tester,
  GiftHistoryDateFilter filter,
) async {
  await tester.tap(find.byKey(Key('gift-date-${filter.name}')));
  await tester.pump();
}

Future<void> _selectStatus(
  WidgetTester tester,
  GiftHistoryStatusFilter filter,
) async {
  await tester.tap(find.byKey(Key('gift-status-${filter.name}')));
  await tester.pump();
}

void main() {
  group('doctor and pharmacy latest gifts', () {
    final unordered = parseGiftOccurrencesBody(
      jsonEncode([
        _gift(1, '2026-08-01', 'older'),
        _gift(
          2,
          '2026-09-05',
          'same date early',
          createdAt: '2026-09-05T08:00:00Z',
        ),
        _gift(3, '2026-09-06', 'newest', delivered: true),
        _gift(
          4,
          '2026-09-05',
          'same date late',
          createdAt: '2026-09-05T18:00:00Z',
        ),
        _gift(5, '2026-07-01', 'oldest'),
      ]),
    );

    for (final target in [
      const GiftHistoryTarget.doctor(id: 17, customerName: 'Doctor One'),
      const GiftHistoryTarget.pharmacy(id: 29, customerName: 'Pharmacy One'),
    ]) {
      testWidgets(
        '${target.isDoctor ? 'doctor' : 'pharmacy'} shows sorted latest 3 and total',
        (tester) async {
          var opened = false;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: LatestGiftsCard(
                  gifts: Future.value(unordered),
                  target: target,
                  client: _clientFor(const []),
                  onChanged: () {},
                  onViewAll: () => opened = true,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('newest'), findsOneWidget);
          expect(find.text('same date late'), findsOneWidget);
          expect(find.text('same date early'), findsOneWidget);
          expect(find.text('older'), findsNothing);
          expect(find.text('oldest'), findsNothing);
          expect(find.text('View all gifts (5)'), findsOneWidget);
          await tester.tap(find.text('View all gifts (5)'));
          expect(opened, isTrue);
        },
      );
    }

    testWidgets('zero and fewer than three gifts have correct states', (
      tester,
    ) async {
      const target = GiftHistoryTarget.doctor(id: 1, customerName: 'Doctor');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LatestGiftsCard(
              gifts: Future.value(const []),
              target: target,
              client: _clientFor(const []),
              onChanged: () {},
              onViewAll: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No gifts yet.'), findsOneWidget);
      expect(find.textContaining('View all gifts'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LatestGiftsCard(
              gifts: Future.value([
                GiftOccurrence.fromJson(_gift(1, '2026-09-01', 'one')),
                GiftOccurrence.fromJson(_gift(2, '2026-09-02', 'two')),
              ]),
              target: target,
              client: _clientFor(const []),
              onChanged: () {},
              onViewAll: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('one'), findsOneWidget);
      expect(find.text('two'), findsOneWidget);
      expect(find.text('View all gifts (2)'), findsOneWidget);
    });

    testWidgets('latest gift card shows cancel only for pending gifts', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LatestGiftsCard(
              gifts: Future.value([
                GiftOccurrence.fromJson(_gift(1, '2026-09-01', 'pending')),
                GiftOccurrence.fromJson(
                  _gift(2, '2026-09-01', 'delivered', delivered: true),
                ),
                GiftOccurrence.fromJson(
                  _gift(3, '2026-09-01', 'cancelled', cancelled: true),
                ),
              ]),
              target: const GiftHistoryTarget.doctor(
                id: 1,
                customerName: 'Doctor',
              ),
              client: _clientFor(const []),
              onChanged: () {},
              onViewAll: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cancel Gift'), findsOneWidget);
    });

    test('same-date sorting falls back to descending ID', () {
      final gifts = [
        GiftOccurrence.fromJson({
          ..._gift(1, '2026-09-01', 'first'),
          'created_at': null,
        }),
        GiftOccurrence.fromJson({
          ..._gift(3, '2026-09-01', 'third'),
          'created_at': null,
        }),
        GiftOccurrence.fromJson({
          ..._gift(2, '2026-09-01', 'second'),
          'created_at': null,
        }),
      ];
      sortGiftOccurrences(gifts);
      expect(gifts.map((gift) => gift.id), [3, 2, 1]);
    });
  });

  group('history loading and rendering', () {
    testWidgets('loads all gifts for the selected doctor and pharmacy', (
      tester,
    ) async {
      final paths = <String>[];
      Future<void> pump(GiftHistoryTarget target) async {
        await tester.pumpWidget(
          MaterialApp(
            home: GiftHistoryPage(
              key: ValueKey(target.giftsPath),
              target: target,
              client: ApiClient(
                client: _GiftClient((request) async {
                  paths.add(
                    request.url.path +
                        (request.url.hasQuery ? '?${request.url.query}' : ''),
                  );
                  return _jsonResponse(200, [
                    _gift(1, '2026-09-01', 'Gift one', delivered: true),
                    _gift(2, '2026-08-01', 'Gift two', periodic: true),
                  ]);
                }),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Gift one'), findsOneWidget);
        expect(find.text('Gift two'), findsOneWidget);
        expect(find.text('Delivered'), findsWidgets);
        expect(find.text('Pending'), findsWidgets);
        expect(find.text('Recurrence: Monthly'), findsOneWidget);
      }

      await pump(
        const GiftHistoryTarget.doctor(id: 11, customerName: 'Doctor Eleven'),
      );
      expect(find.text('Gifts - Doctor Eleven'), findsOneWidget);
      await pump(
        const GiftHistoryTarget.pharmacy(
          id: 22,
          customerName: 'Pharmacy Twenty Two',
        ),
      );
      expect(find.text('Gifts - Pharmacy Twenty Two'), findsOneWidget);
      expect(paths, ['/api/gifts/?doctor_id=11', '/api/gifts/?pharmacy_id=22']);
    });

    testWidgets('View all opens the selected customer gift history', (
      tester,
    ) async {
      const target = GiftHistoryTarget.pharmacy(
        id: 44,
        customerName: 'History Pharmacy',
      );
      final client = _clientFor([_gift(1, '2026-09-01', 'History gift')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: LatestGiftsCard(
                gifts: Future.value([
                  GiftOccurrence.fromJson(
                    _gift(1, '2026-09-01', 'Latest gift'),
                  ),
                ]),
                target: target,
                client: client,
                onChanged: () {},
                onViewAll: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        GiftHistoryPage(target: target, client: client),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('View all gifts (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Gifts - History Pharmacy'), findsOneWidget);
      expect(find.text('History gift'), findsOneWidget);
    });

    testWidgets('history uses a lazy list and keeps mark delivered action', (
      tester,
    ) async {
      final requests = <String>[];
      var delivered = false;
      final client = ApiClient(
        client: _GiftClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.method == 'PATCH') {
            delivered = true;
            return _jsonResponse(200, {});
          }
          return _jsonResponse(200, [
            for (var id = 1; id <= 30; id++)
              _gift(
                id,
                '2026-09-${id.toString().padLeft(2, '0')}',
                'Gift $id',
                delivered: delivered,
              ),
          ]);
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GiftHistoryPage(
            target: const GiftHistoryTarget.doctor(
              id: 1,
              customerName: 'Doctor',
            ),
            client: client,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsOneWidget);
      expect(find.text('Gift 30'), findsOneWidget);
      expect(find.text('Gift 1'), findsNothing);
      await tester.tap(find.text('Mark Delivered').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm').last);
      await tester.pumpAndSettle();
      expect(requests, contains('PATCH /api/gifts/30/'));
      expect(find.text('Delivered'), findsWidgets);
    });

    testWidgets('pending gift can be moved to recycle bin after confirmation', (
      tester,
    ) async {
      final requests = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: GiftHistoryPage(
            target: const GiftHistoryTarget.doctor(
              id: 1,
              customerName: 'Doctor',
            ),
            client: ApiClient(
              client: _GiftClient((request) async {
                requests.add('${request.method} ${request.url.path}');
                if (request.method == 'DELETE') return _jsonResponse(204, {});
                return _jsonResponse(200, [
                  _gift(44, '2026-12-01', 'Pending gift'),
                ]);
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel Gift'));
      await tester.pumpAndSettle();
      expect(find.text('Move gift to Recycle Bin?'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(requests.where((r) => r.startsWith('DELETE')).isEmpty, isTrue);
    });
  });

  group('date and status filters', () {
    final gifts = [
      _gift(1, '2026-09-07', 'today pending'),
      _gift(2, '2026-09-08', 'future delivered', delivered: true),
      _gift(3, '2026-09-01', 'month start delivered', delivered: true),
      _gift(4, '2026-07-01', 'three month boundary pending'),
      _gift(5, '2026-06-30', 'before three months delivered', delivered: true),
      _gift(6, '2026-01-01', 'year boundary pending'),
      _gift(7, '2025-12-31', 'last year delivered', delivered: true),
    ];

    testWidgets('All includes every gift occurrence', (tester) async {
      await _pumpHistory(tester, gifts: gifts, now: () => DateTime(2026, 9, 7));
      expect(find.text('future delivered'), findsOneWidget);
      await tester.drag(
        find.byKey(const Key('gift-history-list')),
        const Offset(0, -600),
      );
      await tester.pump();
      expect(find.text('last year delivered'), findsOneWidget);
    });

    testWidgets('calendar date filters use inclusive safe boundaries', (
      tester,
    ) async {
      await _pumpHistory(
        tester,
        gifts: gifts,
        now: () => DateTime(2026, 9, 7, 23),
      );
      await _selectDate(tester, GiftHistoryDateFilter.thisMonth);
      expect(find.text('today pending'), findsOneWidget);
      expect(find.text('month start delivered'), findsOneWidget);
      expect(find.text('future delivered'), findsNothing);

      await _selectDate(tester, GiftHistoryDateFilter.lastThreeMonths);
      expect(find.text('three month boundary pending'), findsOneWidget);
      expect(find.text('before three months delivered'), findsNothing);

      await _selectDate(tester, GiftHistoryDateFilter.thisYear);
      await tester.drag(
        find.byKey(const Key('gift-history-list')),
        const Offset(0, -500),
      );
      await tester.pump();
      expect(find.text('year boundary pending'), findsOneWidget);
      expect(find.text('last year delivered'), findsNothing);
    });

    testWidgets('Custom includes both start and end dates', (tester) async {
      await _pumpHistory(
        tester,
        gifts: gifts,
        picker: (_, _) async => GiftDateRange(
          start: DateTime(2026, 7, 1),
          end: DateTime(2026, 9, 1),
        ),
      );
      await _selectDate(tester, GiftHistoryDateFilter.custom);
      expect(find.text('three month boundary pending'), findsOneWidget);
      expect(find.text('month start delivered'), findsOneWidget);
      expect(find.text('today pending'), findsNothing);
      expect(find.text('2026-07-01 – 2026-09-01'), findsOneWidget);
    });

    testWidgets('status filters show All, Delivered, and Pending', (
      tester,
    ) async {
      await _pumpHistory(tester, gifts: gifts);
      await _selectStatus(tester, GiftHistoryStatusFilter.delivered);
      expect(find.text('month start delivered'), findsOneWidget);
      expect(find.text('today pending'), findsNothing);
      await _selectStatus(tester, GiftHistoryStatusFilter.pending);
      expect(find.text('today pending'), findsOneWidget);
      expect(find.text('month start delivered'), findsNothing);
      await _selectStatus(tester, GiftHistoryStatusFilter.all);
      expect(find.text('today pending'), findsOneWidget);
      expect(find.text('month start delivered'), findsOneWidget);
    });

    testWidgets('Overdue filter excludes delivered and cancelled gifts', (
      tester,
    ) async {
      await _pumpHistory(
        tester,
        gifts: [
          _gift(1, '2026-08-01', 'overdue', cancelled: false),
          _gift(2, '2026-08-01', 'delivered overdue', delivered: true),
          _gift(3, '2026-08-01', 'cancelled overdue', cancelled: true),
        ],
        now: () => DateTime(2026, 9, 10),
      );
      await _selectStatus(tester, GiftHistoryStatusFilter.overdue);
      expect(find.text('overdue'), findsOneWidget);
      expect(find.text('delivered overdue'), findsNothing);
      expect(find.text('cancelled overdue'), findsNothing);
    });

    testWidgets('date and status filters combine', (tester) async {
      await _pumpHistory(tester, gifts: gifts, now: () => DateTime(2026, 9, 7));
      await _selectDate(tester, GiftHistoryDateFilter.thisMonth);
      await _selectStatus(tester, GiftHistoryStatusFilter.delivered);
      expect(find.text('month start delivered'), findsOneWidget);
      expect(find.text('today pending'), findsNothing);
      await _selectStatus(tester, GiftHistoryStatusFilter.pending);
      expect(find.text('today pending'), findsOneWidget);
      expect(find.text('month start delivered'), findsNothing);
    });

    testWidgets('cancel and invalid custom ranges preserve current filters', (
      tester,
    ) async {
      var invalid = false;
      await _pumpHistory(
        tester,
        gifts: gifts,
        now: () => DateTime(2026, 9, 7),
        picker: (_, _) async => invalid
            ? GiftDateRange(
                start: DateTime(2026, 9, 2),
                end: DateTime(2026, 9, 1),
              )
            : null,
      );
      await _selectDate(tester, GiftHistoryDateFilter.thisMonth);
      await _selectDate(tester, GiftHistoryDateFilter.custom);
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('gift-date-thisMonth')))
            .selected,
        isTrue,
      );
      invalid = true;
      await _selectDate(tester, GiftHistoryDateFilter.custom);
      await tester.pumpAndSettle();
      expect(find.text('Start date must be before end date.'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('gift-date-thisMonth')))
            .selected,
        isTrue,
      );
    });
  });
}
