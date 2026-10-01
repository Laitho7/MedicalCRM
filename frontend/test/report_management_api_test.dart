import 'dart:convert';

import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart' show representativeSelectionLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Client extends http.BaseClient {
  _Client(this.onRequest);
  final Future<http.StreamedResponse> Function(http.BaseRequest) onRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => onRequest(request);
}

http.StreamedResponse _response(Object body) => http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
    );

void main() {
  test('representative selection keeps zero unread counts visible', () {
    expect(
      representativeSelectionLabel({
        'full_name': 'Alaa Alashkar',
        'unread_report_count': 0,
      }),
      'Alaa Alashkar · 0 unread',
    );
  });

  test('report state action is a private read/bookmark PATCH', () async {
    late http.BaseRequest request;
    final client = ApiClient(
      client: _Client((incoming) async {
        request = incoming;
        return _response({'is_read': true, 'is_bookmarked': true});
      }),
    )..token = 'manager-token';

    final response = await client.patch(
      '/reports/42/state/',
      body: {'is_read': true, 'is_bookmarked': true},
    );

    expect(response.statusCode, 200);
    expect(request.method, 'PATCH');
    expect(request.url.path, '/api/reports/42/state/');
    expect(request.headers['authorization'], 'Token manager-token');
    expect(jsonDecode((request as http.Request).body), {
      'is_read': true,
      'is_bookmarked': true,
    });
  });
}
