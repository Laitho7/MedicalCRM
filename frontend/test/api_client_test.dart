import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:http/http.dart' as http;

class _HandlerClient extends http.BaseClient {
  _HandlerClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _response(int statusCode) {
  return http.StreamedResponse(const Stream<List<int>>.empty(), statusCode);
}

void main() {
  test('authenticated 401 invalidates the session once', () async {
    var invalidations = 0;
    late ApiClient client;
    client = ApiClient(
      client: _HandlerClient((request) async => _response(401)),
      onUnauthorized: () async {
        invalidations++;
        client.clearToken();
      },
    )..token = 'token';

    final response = await client.get('/protected/');

    expect(response.statusCode, 401);
    expect(invalidations, 1);
    expect(client.token, isNull);
  });

  test('unauthenticated login 401 does not invalidate the session', () async {
    var invalidations = 0;
    final client = ApiClient(
      client: _HandlerClient((request) async => _response(401)),
      onUnauthorized: () async => invalidations++,
    );

    final response = await client.post('/auth/login/', includeAuth: false);

    expect(response.statusCode, 401);
    expect(invalidations, 0);
  });

  test('explicit current auth token 401 invalidates once', () async {
    var invalidations = 0;
    late ApiClient client;
    client = ApiClient(
      client: _HandlerClient((request) async => _response(401)),
      onUnauthorized: () async {
        invalidations++;
        client.clearToken();
      },
    )..token = 'current-token';

    await client.postWithAuthToken(
      '/push/devices/register/',
      authToken: 'current-token',
    );
    await client.postWithAuthToken(
      '/push/devices/register/',
      authToken: 'current-token',
    );

    expect(invalidations, 1);
    expect(client.token, isNull);
  });

  test('explicit stale auth token 401 does not invalidate current session', () async {
    var invalidations = 0;
    final release = Completer<void>();
    final client = ApiClient(
      client: _HandlerClient((request) async {
        await release.future;
        return _response(401);
      }),
      onUnauthorized: () async => invalidations++,
    )..token = 'account-a';

    final oldRequest = client.postWithAuthToken(
      '/push/devices/unregister/',
      authToken: 'account-a',
    );
    client.token = 'account-b';
    release.complete();
    await oldRequest;

    expect(invalidations, 0);
    expect(client.token, 'account-b');
  });

  test('failed detached invalidation is handled and can retry', () async {
    final uncaughtErrors = <Object>[];
    var invalidations = 0;

    await runZonedGuarded(() async {
      final client = ApiClient(
        client: _HandlerClient((request) async => _response(401)),
        onUnauthorized: () async {
          invalidations++;
          if (invalidations == 1) throw StateError('cleanup failed');
        },
      )..token = 'current-token';

      expect(
        (await client.postWithAuthToken(
          '/push/devices/register/',
          authToken: 'current-token',
        )).statusCode,
        401,
      );
      await pumpEventQueue();
      expect(invalidations, 1);

      await client.postWithAuthToken(
        '/push/devices/register/',
        authToken: 'current-token',
      );
      await pumpEventQueue();
      expect(invalidations, 2);

      await client.postWithAuthToken(
        '/push/devices/register/',
        authToken: 'current-token',
      );
      await pumpEventQueue();
      expect(invalidations, 2);
    }, (error, _) {
      uncaughtErrors.add(error);
    });

    expect(uncaughtErrors, isEmpty);
  });

  test('concurrent detached 401s share one invalidation', () async {
    var invalidations = 0;
    final release = Completer<void>();
    final client = ApiClient(
      client: _HandlerClient((request) async => _response(401)),
      onUnauthorized: () async {
        invalidations++;
        await release.future;
      },
    )..token = 'current-token';

    await Future.wait([
      client.postWithAuthToken('/one/', authToken: 'current-token'),
      client.postWithAuthToken('/two/', authToken: 'current-token'),
    ]);
    expect(invalidations, 1);
    release.complete();
    await pumpEventQueue();

    await client.postWithAuthToken('/three/', authToken: 'current-token');
    await pumpEventQueue();
    expect(invalidations, 1);
  });

  test('403 remains a normal response and does not invalidate', () async {
    var invalidations = 0;
    final client = ApiClient(
      client: _HandlerClient((request) async => _response(403)),
      onUnauthorized: () async => invalidations++,
    )..token = 'token';

    final response = await client.get('/protected/');

    expect(response.statusCode, 403);
    expect(invalidations, 0);
    expect(client.token, 'token');
  });

  test('concurrent authenticated 401 responses invalidate once', () async {
    var invalidations = 0;
    final release = Completer<void>();
    final client = ApiClient(
      client: _HandlerClient((request) async {
        await release.future;
        return _response(401);
      }),
      onUnauthorized: () async {
        invalidations++;
        await Future<void>.delayed(Duration.zero);
      },
    )..token = 'token';

    final requests = [client.get('/one/'), client.get('/two/')];
    release.complete();
    await Future.wait(requests);

    expect(invalidations, 1);
  });

  test('timeout produces a stable network exception', () async {
    final client = ApiClient(
      client: _HandlerClient(
        (request) => Completer<http.StreamedResponse>().future,
      ),
      requestTimeout: const Duration(milliseconds: 10),
    );

    await expectLater(
      client.get('/slow/'),
      throwsA(
        isA<ApiNetworkException>().having(
          (error) => error.message,
          'message',
          'The request timed out. Please check your connection and try again.',
        ),
      ),
    );
  });

  test('multipart post uses API URL, auth, field name, and filename', () async {
    late http.MultipartRequest captured;
    final client = ApiClient(
      client: _HandlerClient((request) async {
        captured = request as http.MultipartRequest;
        await request.finalize().drain<void>();
        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
      }),
    )..token = 'secret-token';

    await client.multipartPost(
      '/imports/customers/preview/',
      filename: 'customers.xlsx',
      bytes: [1, 2, 3],
    );

    expect(captured.url.path, '/api/imports/customers/preview/');
    expect(captured.headers['Authorization'], 'Token secret-token');
    expect(captured.files.single.field, 'file');
    expect(captured.files.single.filename, 'customers.xlsx');
    expect(
      captured.headers['content-type'],
      contains('multipart/form-data; boundary='),
    );
  });
}
