import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/paged_response.dart';
import 'package:frontend/core/report_request_gate.dart';
import 'package:frontend/core/report_state_merge.dart';

void main() {
  test('paged response exposes continuation without requiring all rows', () {
    final page = decodeApiPage(
      '{"count":3,"next":"https://api.example.test/doctors/?page=2","previous":null,"results":[{"id":1}]}',
    );

    expect(page.total, 3);
    expect(page.hasMore, isTrue);
    expect(page.items, [
      {'id': 1},
    ]);
  });

  test('report page keeps filtered totals separate from loaded rows', () {
    final page = decodeApiPage(
      '{"count":30,"filtered_total":30,"viewer_unread_count":12,'
      '"loaded_count":25,"bookmarked_count":4,"next":"page-2",'
      '"previous":null,"governorates":[],"results":[{"id":1}]}',
    );

    expect(page.filteredTotal, 30);
    expect(page.viewerUnreadCount, 12);
    expect(page.loadedCount, 25);
    expect(page.items.length, 1);
    expect(page.hasServerCounters, isTrue);
  });

  test('appendUniqueById prevents duplicate rows across pages', () {
    final merged = appendUniqueById(
      [
        {'id': 1, 'name': 'first'},
        {'id': 2, 'name': 'second'},
      ],
      [
        {'id': 2, 'name': 'duplicate'},
        {'id': 3, 'name': 'third'},
      ],
    );

    expect(merged.map((row) => row['id']).toList(), [1, 2, 3]);
    expect(merged[1]['name'], 'second');
  });

  test('report state merge preserves confirmed state over stale pages', () {
    final store = ReportStateMergeStore();
    final requestVersion = store.captureVersion();
    store.mergePage([
      {'id': 7, 'report': 'full', 'is_read': false, 'is_bookmarked': false},
    ], reset: true, requestVersion: requestVersion);
    store.confirmLocalState(7, isRead: true);
    final merged = store.mergePage([
      {'id': 7, 'report': 'full', 'is_read': false, 'is_bookmarked': false},
      {'id': 8, 'report': 'next', 'is_read': false, 'is_bookmarked': false},
    ], reset: false, requestVersion: requestVersion);
    expect(merged.first['is_read'], isTrue);
    expect(merged.map((row) => row['id']), [7, 8]);
  });

  test('confirmed read survives refresh, load more, and returning to the page', () {
    final store = ReportStateMergeStore();
    store.mergePage([
      {'id': 10, 'is_read': false, 'is_bookmarked': false},
    ], reset: true, requestVersion: 0);
    store.confirmLocalState(10, isRead: true);

    final refreshVersion = store.captureVersion();
    store.mergePage([
      {'id': 10, 'is_read': true, 'is_bookmarked': false},
    ], reset: true, requestVersion: refreshVersion);
    expect(store.rows.single['is_read'], isTrue);

    final loadMoreVersion = store.captureVersion();
    store.mergePage([
      {'id': 10, 'is_read': true, 'is_bookmarked': false},
      {'id': 11, 'is_read': false, 'is_bookmarked': false},
    ], reset: false, requestVersion: loadMoreVersion);
    expect(store.rows.first['is_read'], isTrue);

    store.mergePage([
      {'id': 10, 'is_read': true, 'is_bookmarked': false},
    ], reset: true, requestVersion: store.captureVersion());
    expect(store.rows.single['is_read'], isTrue);
  });

  test('null state does not replace a previously confirmed state', () {
    final store = ReportStateMergeStore();
    store.mergePage([
      {'id': 9, 'is_read': true, 'is_bookmarked': false},
    ], reset: true, requestVersion: 0);
    store.mergePage([
      {'id': 9, 'is_read': null, 'is_bookmarked': null},
    ], reset: true, requestVersion: store.captureVersion());
    expect(store.rows.single['is_read'], isTrue);
  });

  test('read to unread survives a stale paginated response', () {
    final store = ReportStateMergeStore();
    store.mergePage([
      {'id': 12, 'is_read': true, 'is_bookmarked': false},
    ], reset: true, requestVersion: 0);
    final requestVersion = store.captureVersion();
    store.confirmLocalState(12, isRead: false);
    store.mergePage([
      {'id': 12, 'is_read': true, 'is_bookmarked': false},
    ], reset: true, requestVersion: requestVersion);
    expect(store.rows.single['is_read'], isFalse);
  });

  test('refresh replaces the active result set and drops stale rows', () {
    final store = ReportStateMergeStore();
    store.mergePage([
      {'id': 2, 'is_read': true},
      {'id': 3, 'is_read': false},
    ], reset: true, requestVersion: 0);

    final refreshed = store.mergePage([
      {'id': 1, 'is_read': false},
      {'id': 2, 'is_read': true},
    ], reset: true, requestVersion: 0);

    expect(refreshed.map((row) => row['id']).toList(), [1, 2]);
    expect(refreshed.last['is_read'], isTrue);
  });

  test('older refresh responses cannot become current after a newer request', () {
    final gate = ReportRequestGate();
    final older = gate.begin('view=recent&representative=1');
    final newer = gate.begin('view=all&representative=2');

    expect(gate.isCurrent(older, 'view=recent&representative=1'), isFalse);
    expect(gate.isCurrent(newer, 'view=all&representative=2'), isTrue);
    expect(gate.isCurrent(newer, 'view=recent&representative=1'), isFalse);
  });
}
