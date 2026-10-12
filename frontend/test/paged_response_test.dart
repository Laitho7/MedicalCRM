import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/paged_response.dart';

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
}
