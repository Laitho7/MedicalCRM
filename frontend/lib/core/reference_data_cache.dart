import 'dart:convert';

import 'api_client.dart';

/// Per-session cache for reference data that is scoped by the authenticated
/// token. The cache is deliberately in memory only and is invalidated when the
/// authenticated user changes or when a caller creates/updates an area.
class AreaReferenceDataCache {
  Future<List<Map<String, dynamic>>>? _pending;
  String? _token;

  Future<List<Map<String, dynamic>>> load(ApiClient client) {
    final token = client.token;
    if (_pending != null && _token == token) return _pending!;
    _token = token;
    final future = _fetch(client);
    _pending = future;
    return future;
  }

  void invalidate() {
    _pending = null;
    _token = null;
  }

  Future<List<Map<String, dynamic>>> _fetch(ApiClient client) async {
    final response = await client.get('/areas/');
    if (response.statusCode != 200) {
      throw Exception('Could not load areas: ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    final raw = decoded is Map && decoded['results'] is List
        ? decoded['results'] as List
        : decoded is List
        ? decoded
        : const <dynamic>[];
    return raw
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }
}

final areaReferenceDataCache = AreaReferenceDataCache();
