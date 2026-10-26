import 'api_response_parser.dart';

class ApiPage {
  const ApiPage({
    required this.items,
    required this.hasMore,
    required this.total,
    this.filteredTotal,
    this.viewerUnreadCount,
    this.loadedCount,
    this.bookmarkedCount,
    this.governorates = const <Map<String, dynamic>>[],
    this.hasServerCounters = false,
  });

  final List<Map<String, dynamic>> items;
  final bool hasMore;
  final int? total;
  final int? filteredTotal;
  final int? viewerUnreadCount;
  final int? loadedCount;
  final int? bookmarkedCount;
  final List<Map<String, dynamic>> governorates;
  final bool hasServerCounters;
}

ApiPage decodeApiPage(String responseBody) {
  final decoded = decodeApiJson(responseBody);
  if (decoded is List) {
    return ApiPage(
      items: decoded.map(asApiMap).toList(),
      hasMore: false,
      total: null,
    );
  }
  if (decoded is! Map || decoded['results'] is! List) {
    throw const ApiResponseFormatException();
  }
  final items = (decoded['results'] as List).map(asApiMap).toList();
  final next = decoded['next'];
  final total = apiInt(decoded['count']);
  final filteredTotal = apiInt(decoded['filtered_total']) ?? total;
  final viewerUnreadCount = apiInt(
    decoded['viewer_unread_count'] ?? decoded['filtered_unread_count'],
  );
  final loadedCount = apiInt(decoded['loaded_count']) ?? items.length;
  final rawGovernorates = decoded['governorates'];
  final governorates = rawGovernorates is List
      ? rawGovernorates.map(asApiMap).toList()
      : const <Map<String, dynamic>>[];
  return ApiPage(
    items: items,
    hasMore: next != null && items.isNotEmpty,
    total: total,
    filteredTotal: filteredTotal,
    viewerUnreadCount: viewerUnreadCount,
    loadedCount: loadedCount,
    bookmarkedCount: apiInt(decoded['bookmarked_count']),
    governorates: governorates,
    hasServerCounters:
        decoded.containsKey('filtered_total') ||
        decoded.containsKey('viewer_unread_count') ||
        decoded.containsKey('loaded_count'),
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
