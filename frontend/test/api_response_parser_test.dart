import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/core/api_response_parser.dart';

void main() {
  group('API response parsing', () {
    test('valid JSON object succeeds', () {
      expect(decodeApiMap('{"id": 7, "name": "Doctor"}'), {
        'id': 7,
        'name': 'Doctor',
      });
    });

    test('valid JSON list succeeds', () {
      expect(decodeApiListBody('[{"id": 1}, {"id": "2"}]'), [
        {'id': 1},
        {'id': '2'},
      ]);
    });

    test('malformed JSON produces controlled exception', () {
      expect(() => decodeApiMap('{broken'), throwsApiResponseFormatException);
    });

    test('HTML body produces controlled exception', () {
      expect(
        () => decodeApiMap('<html>Server error</html>'),
        throwsApiResponseFormatException,
      );
    });

    test('wrong top-level types are rejected', () {
      expect(() => decodeApiMap('[]'), throwsApiResponseFormatException);
      expect(
        () => decodeApiListBody('{}'),
        throwsApiResponseFormatException,
      );
    });

    test('wrapped results require explicit opt-in', () {
      const body = '{"results":[{"id":1}]}';

      expect(() => decodeApiListBody(body), throwsApiResponseFormatException);
      expect(decodeApiListBody(body, allowWrappedResults: true), [
        {'id': 1},
      ]);
    });

    test('non-map list rows are rejected', () {
      expect(
        () => decodeApiListBody('[{"id": 1}, "bad row"]'),
        throwsApiResponseFormatException,
      );
    });

    test('API integers accept int, numeric string, and null', () {
      expect(apiInt(12), 12);
      expect(apiInt(' 12 '), 12);
      expect(apiInt(null), isNull);
    });

    test('invalid required numeric ID can be rejected safely', () {
      final data = decodeApiMap('{"id": "not-a-number"}');
      expect(requiredApiInt(12), 12);
      expect(requiredApiInt('12'), 12);
      expect(apiInt(data['id']), isNull);
      expect(
        () => requiredApiInt(data['id']),
        throwsApiResponseFormatException,
      );
      expect(() => requiredApiInt(null), throwsApiResponseFormatException);
    });

    test('format and network failures remain distinct', () {
      const formatError = ApiResponseFormatException();
      const networkError = ApiNetworkException('connection failed');

      expect(formatError, isNot(isA<ApiNetworkException>()));
      expect(networkError, isNot(isA<ApiResponseFormatException>()));
      expect(formatError.toString(), ApiResponseFormatException.message);
    });

    test('auth-shaped object validates nested user and ID safely', () {
      final response = decodeApiMap(
        '{"success":true,"token":"token","user":{"id":"4"}}',
      );
      final user = asApiMap(response['user']);

      expect(response['token'], 'token');
      expect(apiInt(user['id']), 4);
    });

    test('server errors expose safe API details without HTML or internals', () {
      expect(
        safeApiErrorMessage(
          400,
          '{"detail":"This report has no valid representative recipient."}',
          fallback: 'fallback',
        ),
        'This report has no valid representative recipient.',
      );
      expect(
        safeApiErrorMessage(
          500,
          '<html>Traceback: secret database details</html>',
          fallback: 'fallback',
        ),
        'The server could not complete this action. Please try again.',
      );
    });
  });
}

final throwsApiResponseFormatException = throwsA(
  isA<ApiResponseFormatException>().having(
    (error) => error.toString(),
    'message',
    ApiResponseFormatException.message,
  ),
);
