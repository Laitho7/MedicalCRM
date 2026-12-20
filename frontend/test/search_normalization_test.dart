import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/search_normalization.dart';

void main() {
  test('Arabic spelling, tashkeel, tatweel and compound spacing normalize', () {
    expect(normalizeSmartSearch('أَحْمَد'), 'احمد');
    expect(normalizeSmartSearch('فاطمـة'), 'فاطمه');
    expect(normalizeSmartSearch('محمد عبد الرحمن'), 'محمد عبد الرحمن');
    expect(smartSearchMatches(['محمد عبدالرحمن'], 'محمد عبد الرحمن'), isTrue);
  });

  test('Arabic and Persian digits normalize for date-like text', () {
    expect(normalizeSmartSearch('٢٠٢٦/٠٣/٠٧'), '2026 03 07');
    expect(normalizeSmartSearch('2026-03-07'), '2026 03 07');
  });

  test('English case, punctuation, accents and one-edit mistakes match', () {
    expect(smartSearchMatches(['Rama Kabbani'], 'rama kab bani'), isTrue);
    expect(smartSearchMatches(['José García'], 'jose garcia'), isTrue);
    expect(smartSearchMatches(['Muhammad'], 'Muhamad'), isTrue);
    expect(smartSearchMatches(['Alaa'], 'zzz'), isFalse);
  });

  test('short unrelated queries do not use fuzzy matching', () {
    expect(smartSearchMatches(['Alaa'], 'Ala'), isTrue);
    expect(smartSearchMatches(['Bob'], 'Bd'), isFalse);
  });

  test(
    'one-edit matching is symmetric, bounded and never fuzzy for digits',
    () {
      for (final query in ['Muhamad', 'Muhammadd', 'Muhammxd', 'Muhamamd']) {
        expect(smartSearchMatches(['Muhammad'], query), isTrue, reason: query);
      }
      expect(smartSearchMatches(['099123456'], '099123457'), isFalse);
      expect(smartSearchMatches(['Muhammad'], 'Muhaxxd'), isFalse);
      expect(
        smartSearchRelevance(['Muhamad'], 'Muhamad'),
        lessThan(smartSearchRelevance(['Muhammad'], 'Muhamad')),
      );
      expect(
        smartSearchRelevance(['Rama'], 'Rama'),
        lessThan(smartSearchRelevance(['RAMA'], 'Rama')),
      );
      expect(normalizePhoneSearch('(٠٩٩) ۱۲۳-456'), '099123456');
    },
  );
}
