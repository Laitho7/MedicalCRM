import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

typedef UnauthorizedHandler = Future<void> Function();

class ApiNetworkException implements Exception {
  const ApiNetworkException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({
    http.Client? client,
    this.onUnauthorized,
    this.requestTimeout = const Duration(seconds: 25),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration requestTimeout;
  UnauthorizedHandler? onUnauthorized;

  String? _token;
  String? _invalidatedToken;

  String? get token => _token;

  set token(String? value) {
    if (_token != value) {
      _invalidatedToken = null;
    }
    _token = value;
  }

  Uri _buildUri(String path) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('${ApiConfig.baseUrl}$normalizedPath');
  }

  Map<String, String> _headers({bool includeAuth = true}) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    if (includeAuth && _token != null && _token!.isNotEmpty) {
      headers['Authorization'] = 'Token $_token';
    }

    return headers;
  }

  Map<String, String> _multipartHeaders({bool includeAuth = true}) {
    final headers = <String, String>{'Accept': 'application/json'};
    if (includeAuth && _token != null && _token!.isNotEmpty) {
      headers['Authorization'] = 'Token $_token';
    }
    return headers;
  }

  Future<http.Response> _send(
    Future<http.Response> Function() request, {
    required bool includeAuth,
  }) async {
    final requestToken = includeAuth ? _token : null;
    final wasAuthenticated = requestToken != null && requestToken.isNotEmpty;

    try {
      final response = await request().timeout(requestTimeout);
      if (response.statusCode == 401 &&
          wasAuthenticated &&
          _token == requestToken &&
          _invalidatedToken != requestToken) {
        _invalidatedToken = requestToken;
        await onUnauthorized?.call();
      }
      return response;
    } on TimeoutException {
      throw const ApiNetworkException(
        'The request timed out. Please check your connection and try again.',
      );
    } on http.ClientException {
      throw const ApiNetworkException(
        'Could not connect to the server. Please check your connection.',
      );
    } catch (error) {
      // Avoid importing dart:io so this client remains compatible with web.
      if (error.runtimeType.toString() == 'SocketException') {
        throw const ApiNetworkException(
          'Could not connect to the server. Please check your connection.',
        );
      }
      rethrow;
    }
  }

  Future<http.Response> get(String path, {bool includeAuth = true}) {
    return _send(
      () => _client.get(
        _buildUri(path),
        headers: _headers(includeAuth: includeAuth),
      ),
      includeAuth: includeAuth,
    );
  }

  Future<http.Response> post(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _send(
      () => _client.post(
        _buildUri(path),
        headers: _headers(includeAuth: includeAuth),
        body: body == null ? null : jsonEncode(body),
      ),
      includeAuth: includeAuth,
    );
  }

  Future<http.Response> multipartPost(
    String path, {
    required String filename,
    required List<int> bytes,
    String fieldName = 'file',
    bool includeAuth = true,
  }) {
    return _send(() async {
      final request = http.MultipartRequest('POST', _buildUri(path));
      request.headers.addAll(_multipartHeaders(includeAuth: includeAuth));
      request.files.add(
        http.MultipartFile.fromBytes(fieldName, bytes, filename: filename),
      );
      return http.Response.fromStream(await _client.send(request));
    }, includeAuth: includeAuth);
  }

  Future<http.Response> patch(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _send(
      () => _client.patch(
        _buildUri(path),
        headers: _headers(includeAuth: includeAuth),
        body: body == null ? null : jsonEncode(body),
      ),
      includeAuth: includeAuth,
    );
  }

  Future<http.Response> put(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _send(
      () => _client.put(
        _buildUri(path),
        headers: _headers(includeAuth: includeAuth),
        body: body == null ? null : jsonEncode(body),
      ),
      includeAuth: includeAuth,
    );
  }

  Future<http.Response> delete(
    String path, {
    Object? body,
    bool includeAuth = true,
  }) {
    return _send(
      () => _client.delete(
        _buildUri(path),
        headers: _headers(includeAuth: includeAuth),
        body: body == null ? null : jsonEncode(body),
      ),
      includeAuth: includeAuth,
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
