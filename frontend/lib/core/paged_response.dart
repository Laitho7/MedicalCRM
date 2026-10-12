import 'api_response_parser.dart';

class ApiPage {
  const ApiPage({
    required this.items,
    required this.hasMore,
    required this.total,
  });

  final List<Map<String, dynamic>> items;
  final bool hasMore;
  final int? total;
}

ApiPage decodeApiPage(String responseBody) {
  final decoded = decodeApiJson(responseBody);
  if (decoded is! Map || decoded['results'] is! List) {
    throw const ApiResponseFormatException();
  }
  final items = (decoded['results'] as List).map(asApiMap).toList();
  final next = decoded['next'];
  final total = apiInt(decoded['count']);
  return ApiPage(
    items: items,
    hasMore: next != null && items.isNotEmpty,
    total: total,
  );
}

List<Map<String, dynamic>> appendUniqueById(
  List<Map<String, dynamic>> existing,
  Iterable<Map<String, dynamic>> incoming,
) {
  final result = List<Map<String, dynamic>>.from(existing);
  final ids = result.map((item) => apiInt(item['id'])).whereType<int>().toSet();
  for (final item in incoming) {
    final id = apiInt(item['id']);
    if (id == null || ids.add(id)) result.add(item);
  }
  return result;
}
