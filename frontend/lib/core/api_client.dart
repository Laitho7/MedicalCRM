import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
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
  int _tokenGeneration = 0;
  int? _invalidatedGeneration;
  final Map<int, Future<void>> _invalidationsInFlight = {};

  String? get token => _token;

  set token(String? value) {
    if (_token != value) {
      _tokenGeneration++;
      _invalidatedGeneration = null;
    }
    _token = value;
  }

  Future<void> _invalidateToken(String token, int generation) {
    final existing = _invalidationsInFlight[generation];
    if (existing != null) return existing;

    late Future<void> operation;
    operation =
        Future<void>.sync(() async {
          await onUnauthorized?.call();
          if (_token == token && _tokenGeneration == generation) {
            _invalidatedGeneration = generation;
          }
        }).whenComplete(() {
          if (identical(_invalidationsInFlight[generation], operation)) {
            _invalidationsInFlight.remove(generation);
          }
        });
    _invalidationsInFlight[generation] = operation;
    return operation;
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

  Map<String, String> _headersForToken(String token) => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'Authorization': 'Token $token',
  };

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
    required String method,
    String? explicitAuthToken,
    bool awaitUnauthorized = true,
  }) async {
    final requestToken = explicitAuthToken ?? (includeAuth ? _token : null);
    final requestGeneration = requestToken != null && _token == requestToken
        ? _tokenGeneration
        : null;
    final wasAuthenticated = requestToken != null && requestToken.isNotEmpty;

    final stopwatch = Stopwatch()..start();
    try {
      final response = await request().timeout(requestTimeout);
      if (response.statusCode == 401 &&
          wasAuthenticated &&
          requestGeneration != null &&
          _token == requestToken &&
          _tokenGeneration == requestGeneration &&
          _invalidatedGeneration != requestGeneration) {
        final invalidation = _invalidateToken(requestToken, requestGeneration);
        if (awaitUnauthorized) {
          await invalidation;
        } else {
          unawaited(invalidation.catchError((Object _, StackTrace __) {}));
        }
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
    } finally {
      if (kDebugMode) {
        debugPrint('[api] $method ${stopwatch.elapsedMilliseconds}ms');
      }
    }
  }

  Future<http.Response> get(String path, {bool includeAuth = true}) {
    return _send(
      () => _client.get(
        _buildUri(path),
        headers: _headers(includeAuth: includeAuth),
      ),
      includeAuth: includeAuth,
      method: 'GET',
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
      method: 'POST',
    );
  }

  Future<http.Response> postWithAuthToken(
    String path, {
    required String authToken,
    Object? body,
  }) {
    return _send(
      () => _client.post(
        _buildUri(path),
        headers: _headersForToken(authToken),
        body: body == null ? null : jsonEncode(body),
      ),
      includeAuth: false,
      method: 'POST',
      explicitAuthToken: authToken,
      // A push request can be tracked by session teardown. Awaiting teardown's
      // invalidation callback here would make both futures wait on each other.
      awaitUnauthorized: false,
    );
  }

  Future<http.Response> multipartPost(
    String path, {
    required String filename,
    required List<int> bytes,
    String fieldName = 'file',
    bool includeAuth = true,
  }) {
    return _send(
      () async {
        final request = http.MultipartRequest('POST', _buildUri(path));
        request.headers.addAll(_multipartHeaders(includeAuth: includeAuth));
        request.files.add(
          http.MultipartFile.fromBytes(fieldName, bytes, filename: filename),
        );
        return http.Response.fromStream(await _client.send(request));
      },
      includeAuth: includeAuth,
      method: 'MULTIPART',
    );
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
      method: 'PATCH',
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
      method: 'PUT',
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
      method: 'DELETE',
    );
  }

  void clearToken() {
    token = null;
  }

  void close() {
    _client.close();
  }
}

ApiClient apiClient = ApiClient();
