String normalizeSmartSearch(Object? value) {
  var text = (value ?? '').toString().trim();
  const arabic = {
    'أ': 'ا',
    'إ': 'ا',
    'آ': 'ا',
    'ٱ': 'ا',
    'ى': 'ي',
    'ئ': 'ي',
    'ؤ': 'و',
    'ة': 'ه',
    'ۀ': 'ه',
    'ـ': '',
  };
  const digits = {
    '٠': '0',
    '١': '1',
    '٢': '2',
    '٣': '3',
    '٤': '4',
    '٥': '5',
    '٦': '6',
    '٧': '7',
    '٨': '8',
    '٩': '9',
    '۰': '0',
    '۱': '1',
    '۲': '2',
    '۳': '3',
    '۴': '4',
    '۵': '5',
    '۶': '6',
    '۷': '7',
    '۸': '8',
    '۹': '9',
  };
  const accents = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ä': 'a',
    'ã': 'a',
    'å': 'a',
    'ç': 'c',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'ö': 'o',
    'õ': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'Á': 'A',
    'À': 'A',
    'Â': 'A',
    'Ä': 'A',
    'Ç': 'C',
    'É': 'E',
    'È': 'E',
    'Ê': 'E',
    'Ë': 'E',
    'Í': 'I',
    'Ì': 'I',
    'Î': 'I',
    'Ï': 'I',
    'Ñ': 'N',
    'Ó': 'O',
    'Ò': 'O',
    'Ô': 'O',
    'Ö': 'O',
    'Ú': 'U',
    'Ù': 'U',
    'Û': 'U',
    'Ü': 'U',
    'Ý': 'Y',
  };
  final out = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (rune == 0x200b ||
        (rune >= 0x200c && rune <= 0x200f) ||
        rune == 0x061c ||
        rune == 0xfeff ||
        (rune >= 0x064b && rune <= 0x065f)) {
      continue;
    }
    out.write(digits[char] ?? arabic[char] ?? accents[char] ?? char);
  }
  text = out.toString().toLowerCase();
  text = text.replaceAll(RegExp(r'[+\-_–—/\\.,،؛:()\[\]{}]+'), ' ');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String normalizePhoneSearch(Object? value) => (value ?? '')
    .toString()
    .split('')
    .map((char) => normalizeSmartSearch(char))
    .join()
    .replaceAll(RegExp(r'\D'), '');

bool smartSearchMatches(Iterable<Object?> values, String query) {
  final normalizedQuery = normalizeSmartSearch(query);
  if (normalizedQuery.isEmpty) return true;
  final haystack = values.map(normalizeSmartSearch).join(' ');
  if (haystack.contains(normalizedQuery)) return true;
  // Numbers, dates and identifiers must never enter the typo matcher.
  if (RegExp(r'[0-9]').hasMatch(normalizedQuery)) return false;
  if (haystack
      .replaceAll(' ', '')
      .contains(normalizedQuery.replaceAll(' ', ''))) {
    return true;
  }
  final queryTokens = normalizedQuery
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList();
  final haystackTokens = haystack
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList();
  if (queryTokens.length > 1 &&
      queryTokens.every(
        (queryToken) => haystackTokens.any((token) {
          if (token.contains(queryToken)) return true;
          if (queryToken.length < 4 || token.length < 4) return false;
          if (RegExp(r'[0-9]').hasMatch(token)) return false;
          return _oneEditAway(token, queryToken);
        }),
      )) {
    return true;
  }
  if (queryTokens.length != 1 ||
      normalizedQuery.length < 4 ||
      normalizedQuery.length > 32) {
    return false;
  }
  return haystackTokens.any(
    (token) =>
        token.length >= 4 &&
        !RegExp(r'[0-9]').hasMatch(token) &&
        _oneEditAway(token, normalizedQuery),
  );
}

bool _oneEditAway(String left, String right) {
  if ((left.length - right.length).abs() > 1) return false;
  var indexLeft = 0;
  var indexRight = 0;
  var edits = 0;
  while (indexLeft < left.length && indexRight < right.length) {
    if (left[indexLeft] == right[indexRight]) {
      indexLeft++;
      indexRight++;
      continue;
    }
    edits++;
    if (edits > 1) return false;
    if (left.length > right.length) {
      indexLeft++;
    } else if (right.length > left.length) {
      indexRight++;
    } else {
      if (indexLeft + 1 < left.length &&
          left[indexLeft] == right[indexRight + 1] &&
          left[indexLeft + 1] == right[indexRight]) {
        indexLeft += 2;
        indexRight += 2;
        continue;
      }
      indexLeft++;
      indexRight++;
    }
  }
  return edits + (left.length - indexLeft) + (right.length - indexRight) <= 1;
}

int smartSearchRelevance(Iterable<Object?> values, String query) {
  final fields = values.toList();
  if (fields.any((value) => value?.toString() == query.trim())) return 0;
  final normalizedQuery = normalizeSmartSearch(query);
  if (normalizedQuery.isEmpty) return 0;
  final normalized = fields.map(normalizeSmartSearch).join(' ');
  if (fields.any((value) => normalizeSmartSearch(value) == normalizedQuery)) {
    return 1;
  }
  if (normalized.startsWith(normalizedQuery)) return 2;
  if (normalized.contains(normalizedQuery)) return 3;
  final tokens = normalized.split(' ');
  if (normalizedQuery
          .split(' ')
          .every(
            (queryToken) => tokens.any((token) => token.contains(queryToken)),
          ) ||
      normalized
          .replaceAll(' ', '')
          .contains(normalizedQuery.replaceAll(' ', ''))) {
    return 4;
  }
  return smartSearchMatches(fields, query) ? 5 : 6;
}
