import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

class ApiClient {
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  String? token;

  Uri _buildUri(String path) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('${ApiConfig.baseUrl}$normalizedPath');
  }

  Map<String, String> _headers({bool includeAuth = true}) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    if (includeAuth && token != null && token!.isNotEmpty) {
      headers['Authorization'] = 'Token $token';
    }

    return headers;
  }

  Future<http.Response> get(
    String path, {
    bool includeAuth = true,
  }) {
    return _client.get(
      _buildUri(path),
      headers: _headers(includeAuth: includeAuth),
    );
  }

  Future<http.Response> post(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _client.post(
      _buildUri(path),
      headers: _headers(includeAuth: includeAuth),
      body: body == null ? null : jsonEncode(body),
    );
  }

  Future<http.Response> patch(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _client.patch(
      _buildUri(path),
      headers: _headers(includeAuth: includeAuth),
      body: body == null ? null : jsonEncode(body),
    );
  }

  Future<http.Response> delete(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _client.delete(
      _buildUri(path),
      headers: _headers(includeAuth: includeAuth),
      body: body == null ? null : jsonEncode(body),
    );
  }

  void clearToken() {
    token = null;
  }

  void close() {
    _client.close();
  }
}

final apiClient = ApiClient();