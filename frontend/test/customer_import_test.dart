import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/core/api_response_parser.dart';
import 'package:frontend/features/customer_import/customer_import_models.dart';
import 'package:frontend/features/customer_import/customer_import_page.dart';
import 'package:http/http.dart' as http;

class _ImportClient extends http.BaseClient {
  _ImportClient(this.handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _jsonResponse(int status, Object body) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status);

Map<String, dynamic> _preview({
  bool canImport = true,
  List<Map<String, dynamic>>? pharmacies,
  List<Map<String, dynamic>>? errors,
}) => {
  'success': canImport,
  'can_import': canImport,
  'file_name': 'customers.xlsx',
  'summary': {
    'pharmacies': {
      'total': pharmacies?.length ?? 1,
      'ready': canImport ? pharmacies?.length ?? 1 : 0,
      'existing': 0,
    },
    'doctors': {'total': 0, 'ready': 0, 'existing': 0},
  },
  'new_areas': ['North'],
  'rows': {
    'pharmacies':
        pharmacies ??
        [
          {
            'source_row': 2,
            'data': {
              'name': 'Care Pharmacy',
              'area': 'North',
              'representative_username': 'rep-one',
            },
            'status': canImport ? 'ready' : 'invalid',
          },
        ],
    'doctors': [],
  },
  'errors': errors ?? [],
};

SelectedImportFile _file(String name) =>
    SelectedImportFile(name: name, bytes: Uint8List.fromList([1, 2, 3]));

void main() {
  group('customer import response parsing', () {
    test('parses successful preview', () {
      final preview = CustomerImportPreview.fromBody(jsonEncode(_preview()));
      expect(preview.canImport, isTrue);
      expect(preview.pharmacies.ready, 1);
      expect(preview.pharmacyRows.single.name, 'Care Pharmacy');
      expect(preview.newAreas, ['North']);
    });

    test('parses structured 400 validation response', () {
      final body = _preview(
        canImport: false,
        errors: [
          {
            'sheet': 'Doctors',
            'row': 8,
            'column': 'representative_username',
            'message': 'Representative does not exist.',
          },
        ],
      );
      final preview = CustomerImportPreview.fromBody(jsonEncode(body));
      expect(preview.canImport, isFalse);
      expect(
        preview.errors.single.location,
        'Doctors • row 8 • representative_username',
      );
      expect(preview.errors.single.message, 'Representative does not exist.');
    });

    test('parses successful commit result', () {
      final result = CustomerImportResult.fromBody(
        jsonEncode({
          'success': true,
          'created': {'areas': 3, 'pharmacies': 42, 'doctors': 118},
          'skipped_existing': {'pharmacies': 2, 'doctors': 5},
        }),
      );
      expect(result.areasCreated, 3);
      expect(result.pharmaciesCreated, 42);
      expect(result.doctorsCreated, 118);
      expect(result.pharmaciesSkipped, 2);
      expect(result.doctorsSkipped, 5);
    });

    test('rejects malformed preview response safely', () {
      expect(
        () => CustomerImportPreview.fromBody('{broken'),
        throwsA(isA<ApiResponseFormatException>()),
      );
      expect(
        () => CustomerImportPreview.fromBody('{"success":true}'),
        throwsA(isA<ApiResponseFormatException>()),
      );
    });
  });

  testWidgets('dashboard entry is GM-only', (tester) async {
    Future<void> pump(String role) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomerImportDashboardEntry(role: role, onTap: () {}),
        ),
      ),
    );

    await pump('general_manager');
    expect(find.text('Import Data'), findsOneWidget);
    await pump('manager');
    expect(find.text('Import Data'), findsNothing);
  });

  testWidgets('invalid preview shows errors and no confirm action', (
    tester,
  ) async {
    final client = ApiClient(
      client: _ImportClient(
        (request) async => _jsonResponse(
          400,
          _preview(
            canImport: false,
            errors: [
              {
                'sheet': 'Doctors',
                'row': 8,
                'column': 'representative_username',
                'message': 'Representative does not exist.',
              },
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async => _file('customers.xlsx'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('choose-excel-file-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('preview-import-button')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('customer-import-scroll-view')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();

    expect(find.text('Representative does not exist.'), findsOneWidget);
    expect(find.byKey(const Key('confirm-import-button')), findsNothing);
  });

  testWidgets('selecting another file invalidates the old preview', (
    tester,
  ) async {
    var selection = 0;
    final client = ApiClient(
      client: _ImportClient((request) async => _jsonResponse(200, _preview())),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async =>
              _file(selection++ == 0 ? 'first.xlsx' : 'second.xlsx'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('choose-excel-file-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('preview-import-button')));
    await tester.pumpAndSettle();
    expect(find.text('Summary'), findsOneWidget);

    await tester.tap(find.text('Change'));
    await tester.pump();
    expect(find.text('second.xlsx'), findsOneWidget);
    expect(find.text('Summary'), findsNothing);
    expect(find.byKey(const Key('confirm-import-button')), findsNothing);
  });

  testWidgets('large preview is backed by a lazy sliver list', (tester) async {
    final rows = List.generate(
      1000,
      (index) => {
        'source_row': index + 2,
        'data': {
          'name': 'Pharmacy $index',
          'area': 'North',
          'representative_username': 'rep-one',
        },
        'status': 'ready',
      },
    );
    final client = ApiClient(
      client: _ImportClient(
        (request) async => _jsonResponse(200, _preview(pharmacies: rows)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async => _file('large.xlsx'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('choose-excel-file-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('preview-import-button')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('customer-import-scroll-view')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pharmacy-preview-list')), findsOneWidget);
    expect(find.text('Pharmacy 999'), findsNothing);
  });

  testWidgets('large validation-error collection is lazily rendered', (
    tester,
  ) async {
    final errors = List.generate(
      1000,
      (index) => {
        'sheet': 'Doctors',
        'row': index + 2,
        'column': 'name',
        'message': 'Error $index',
      },
    );
    final client = ApiClient(
      client: _ImportClient(
        (request) async =>
            _jsonResponse(400, _preview(canImport: false, errors: errors)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async => _file('errors.xlsx'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('choose-excel-file-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('preview-import-button')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('customer-import-scroll-view')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('validation-error-list')), findsOneWidget);
    expect(find.text('Error 999'), findsNothing);
  });

  testWidgets('successful commit reuses file and prevents repeat commit', (
    tester,
  ) async {
    final requests = <({String path, String filename, List<int> bytes})>[];
    final selected = SelectedImportFile(
      name: 'same-file.xlsx',
      bytes: Uint8List.fromList([7, 8, 9, 10]),
    );
    final client = ApiClient(
      client: _ImportClient((request) async {
        final multipart = request as http.MultipartRequest;
        final file = multipart.files.single;
        final bytes = await file.finalize().expand((part) => part).toList();
        requests.add((
          path: request.url.path,
          filename: file.filename!,
          bytes: bytes,
        ));
        if (request.url.path.endsWith('/preview/')) {
          return _jsonResponse(200, _preview());
        }
        return _jsonResponse(201, {
          'success': true,
          'created': {'areas': 3, 'pharmacies': 42, 'doctors': 118},
          'skipped_existing': {'pharmacies': 2, 'doctors': 5},
        });
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async => selected,
        ),
      ),
    );
    await _selectPreviewAndConfirm(tester);

    expect(requests, hasLength(2));
    expect(requests[0].path, '/api/imports/customers/preview/');
    expect(requests[1].path, '/api/imports/customers/commit/');
    expect(requests[0].filename, selected.name);
    expect(requests[1].filename, selected.name);
    expect(requests[0].bytes, selected.bytes);
    expect(requests[1].bytes, selected.bytes);

    await _scrollToTop(tester);
    expect(find.text('Import completed successfully'), findsOneWidget);
    expect(find.text('Areas: 3'), findsOneWidget);
    expect(find.text('Pharmacies: 42'), findsOneWidget);
    expect(find.text('Doctors: 118'), findsOneWidget);
    expect(find.text('Pharmacies: 2'), findsOneWidget);
    expect(find.text('Doctors: 5'), findsOneWidget);
    expect(find.byKey(const Key('confirm-import-button')), findsNothing);
    expect(requests, hasLength(2));
  });

  testWidgets('commit-time validation errors remain structured', (
    tester,
  ) async {
    var requestCount = 0;
    final client = ApiClient(
      client: _ImportClient((request) async {
        requestCount++;
        if (request.url.path.endsWith('/preview/')) {
          return _jsonResponse(200, _preview());
        }
        return _jsonResponse(
          400,
          _preview(
            canImport: false,
            errors: [
              {
                'sheet': 'Doctors',
                'row': 8,
                'column': 'representative_username',
                'message': 'Representative became inactive.',
              },
            ],
          ),
        );
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async => _file('changed.xlsx'),
        ),
      ),
    );
    await _selectPreviewAndConfirm(tester);
    await _scrollToTop(tester);
    await tester.drag(
      find.byKey(const Key('customer-import-scroll-view')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();

    expect(requestCount, 2);
    expect(find.text('Representative became inactive.'), findsOneWidget);
    expect(find.text('Import completed successfully'), findsNothing);
    expect(find.textContaining('Could not connect'), findsNothing);
  });

  testWidgets('Import Another File clears completed import state', (
    tester,
  ) async {
    final client = ApiClient(
      client: _ImportClient((request) async {
        if (request.url.path.endsWith('/preview/')) {
          return _jsonResponse(200, _preview());
        }
        return _jsonResponse(201, {
          'success': true,
          'created': {'areas': 1, 'pharmacies': 1, 'doctors': 0},
          'skipped_existing': {'pharmacies': 0, 'doctors': 0},
        });
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerImportPage(
          client: client,
          filePicker: () async => _file('complete.xlsx'),
        ),
      ),
    );
    await _selectPreviewAndConfirm(tester);
    await _scrollToTop(tester);
    await tester.tap(find.byKey(const Key('import-another-file-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('choose-excel-file-button')), findsOneWidget);
    expect(find.text('complete.xlsx'), findsNothing);
    expect(find.text('Summary'), findsNothing);
    expect(find.text('Import completed successfully'), findsNothing);
    expect(find.byKey(const Key('confirm-import-button')), findsNothing);
  });
}

Future<void> _selectPreviewAndConfirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('choose-excel-file-button')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('preview-import-button')));
  await tester.pumpAndSettle();
  await tester.drag(
    find.byKey(const Key('customer-import-scroll-view')),
    const Offset(0, -650),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('confirm-import-button')));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
  await tester.tap(find.widgetWithText(FilledButton, 'Import'));
  await tester.pumpAndSettle();
}

Future<void> _scrollToTop(WidgetTester tester) async {
  await tester.drag(
    find.byKey(const Key('customer-import-scroll-view')),
    const Offset(0, 1200),
  );
  await tester.pumpAndSettle();
}
