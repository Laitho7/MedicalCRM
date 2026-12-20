import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/main.dart';

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status);

class _ManagementApiClient extends http.BaseClient {
  final List<Uri> requests = [];
  final Map<String, Completer<void>> delays = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    final path = request.url.path;
    final query = request.url.queryParameters['search'] ?? '';
    await delays[query]?.future;
    dynamic body;
    if (path.endsWith('/doctors/')) {
      body = {
        'count': query == 'newest' ? 10 : 2,
        'next': null,
        'previous': null,
        'results': [
          {
            'id': 1,
            'name': 'Rama Kabbani',
            'rating': 'A',
            'phone': '(099) 123-456',
            'is_supportive': true,
            'operational_status': 'ACTIVE',
            'representative': 7,
            'area': 9,
            'area_name': 'Mazza',
            'days_since_last_qualifying_visit': 3,
          },
        ],
      };
    } else if (path.endsWith('/pharmacies/')) {
      body = {
        'count': 1,
        'next': null,
        'previous': null,
        'results': [
          {
            'id': 2,
            'name': 'Al Noor Pharmacy',
            'rating': '',
            'phone': '099123457',
            'is_supportive': false,
            'operational_status': 'ACTIVE',
            'representative': 7,
            'area': 9,
            'area_name': 'Mazza',
          },
        ],
      };
    } else if (path.endsWith('/representatives/')) {
      body = {
        'count': 1,
        'results': [
          {
            'id': 7,
            'first_name': 'Rama',
            'last_name': 'Kabbani',
            'governorate': 'Damascus',
          },
        ],
      };
    } else if (path.endsWith('/areas/')) {
      body = {
        'count': 1,
        'results': [
          {'id': 9, 'name': 'Mazza', 'governorate': 'Damascus'},
        ],
      };
    } else if (path.endsWith('/doctors/1/')) {
      body = {
        'id': 1,
        'name': 'Rama Kabbani',
        'related_pharmacies': [],
        'doctor_profile': null,
      };
    } else if (path.endsWith('/reports/') || path.endsWith('/gifts/')) {
      body = [];
    } else if (path.endsWith('/relationships/')) {
      body = {'relationships': []};
    } else {
      body = {};
    }
    final encoded = utf8.encode(jsonEncode(body));
    return http.StreamedResponse(
      Stream.value(encoded),
      200,
      contentLength: encoded.length,
      request: request,
    );
  }
}

void main() {
  late ApiClient client;
  late _ManagementApiClient transport;

  setUp(() {
    transport = _ManagementApiClient();
    client = ApiClient(client: transport);
    apiClient = client;
  });

  testWidgets('stale search responses cannot replace the latest server total', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: AdminEntitiesPage(role: 'general_manager')),
    );
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('management-search'));
    transport.delays['older'] = Completer<void>();
    await tester.enterText(search, 'older');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(search, 'newest');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('11 Results'), findsOneWidget);
    transport.delays['older']!.complete();
    await tester.pumpAndSettle();
    expect(find.text('11 Results'), findsOneWidget);
    expect(tester.widget<TextField>(search).controller!.text, 'newest');
  });

  testWidgets('search and classification survive customer detail navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: AdminEntitiesPage(role: 'general_manager')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('management-search')),
      'Rama',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Advanced Filters'));
    await tester.pump();
    await tester.tap(find.text('A'));
    await tester.scrollUntilVisible(
      find.text('Apply Filters'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Apply Filters'));
    await tester.pumpAndSettle();
    final card = find.descendant(
      of: find.byType(AdminEntityCard),
      matching: find.text('Rama Kabbani'),
    );
    await tester.scrollUntilVisible(
      card,
      300,
      maxScrolls: 50,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(AdminEntityDetailsPage), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    final request = transport.requests.lastWhere(
      (uri) => uri.path.endsWith('/doctors/'),
    );
    expect(request.queryParameters['classification'], 'A');
    expect(request.queryParameters['search'], 'Rama');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('management-search')),
      -300,
      maxScrolls: 50,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('management-search')))
          .controller!
          .text,
      'Rama',
    );
  });

  testWidgets(
    'management list combines search, filters, chips and server totals',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: AdminEntitiesPage(role: 'general_manager')),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 Results'), findsOneWidget);
      // The API returns two visible rows but three matching records.
      expect(transport.requests.first.queryParameters['page_size'], '100');
      await tester.enterText(find.byType(TextField).first, '099 123-456');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Advanced Filters'));
      await tester.pumpAndSettle();
      expect(find.text('Classification'), findsOneWidget);
      final requestsBeforeDraft = transport.requests.length;
      await tester.tap(find.text('A+'));
      await tester.pump();
      expect(transport.requests.length, requestsBeforeDraft);
      await tester.scrollUntilVisible(
        find.text('Apply Filters'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Apply Filters'));
      await tester.pumpAndSettle();
      final request = transport.requests.lastWhere(
        (uri) => uri.path.endsWith('/doctors/'),
      );
      expect(request.queryParameters['search'], '099 123-456');
      expect(request.queryParameters['classification'], 'A+');
      expect(find.textContaining('active filters'), findsOneWidget);
      await tester.tap(find.text('Reset Filters'));
      await tester.pumpAndSettle();
      expect(
        transport.requests
            .lastWhere((uri) => uri.path.endsWith('/doctors/'))
            .queryParameters
            .containsKey('classification'),
        isFalse,
      );
    },
  );

  testWidgets(
    'management layout preserves focus and supports RTL and text scaling',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: const AdminEntitiesPage(role: 'manager'),
        ),
      );
      await tester.pumpAndSettle();
      final search = find.byType(TextField).first;
      await tester.tap(search);
      await tester.enterText(search, 'Rama');
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      editable.controller.selection = const TextSelection.collapsed(offset: 2);
      final focus = editable.focusNode;
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(editable.controller.text, 'Rama');
      expect(editable.controller.selection.baseOffset, 2);
      expect(tester.takeException(), isNull);
      focus.unfocus();
      await tester.tap(find.text('Advanced Filters'));
      await tester.pumpAndSettle();
      for (final width in [320.0, 375.0, 390.0, 430.0, 1280.0]) {
        await tester.binding.setSurfaceSize(Size(width, 900));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Reset all filters'),
          300,
          maxScrolls: 60,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width $width, RTL, 2x');
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('management-search')),
          -300,
          maxScrolls: 60,
          scrollable: find.byType(Scrollable).first,
        );
      }
    },
  );

  testWidgets('classification sorting uses the server global order', (
    tester,
  ) async {
    final originalClient = apiClient;
    final requests = <Uri>[];
    final sortedDoctors = [
      {'id': 11, 'name': 'Aplus Alpha', 'rating': 'A+'},
      {'id': 12, 'name': 'A Doctor', 'rating': 'A'},
      {'id': 13, 'name': 'B Doctor', 'rating': 'B'},
      {'id': 14, 'name': 'C Doctor', 'rating': 'C'},
      {'id': 15, 'name': 'Unrated Doctor', 'rating': ''},
    ];
    apiClient = ApiClient(
      client: MockClient((request) async {
        requests.add(request.url);
        if (request.url.path.endsWith('/doctors/')) {
          final ordered = request.url.queryParameters['ordering'] == 'rating';
          final rows = ordered
              ? sortedDoctors
              : [...sortedDoctors.reversed];
          return _json(200, {
            'count': rows.length,
            'results': rows,
          });
        }
        if (request.url.path.endsWith('/pharmacies/')) {
          return _json(200, {'count': 0, 'results': []});
        }
        if (request.url.path.endsWith('/representatives/') ||
            request.url.path.endsWith('/areas/')) {
          return _json(200, {'count': 0, 'results': []});
        }
        return _json(200, []);
      }),
    );
    await tester.binding.setSurfaceSize(const Size(1200, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() {
      apiClient.close();
      apiClient = originalClient;
    });

    await tester.pumpWidget(
      const MaterialApp(home: AdminEntitiesPage(role: 'general_manager')),
    );
    await tester.pumpAndSettle();
    final managementList = find.byKey(
      const ValueKey('management-customer-results'),
    );
    expect(managementList, findsOneWidget);
    final managementScrollable = find.descendant(
      of: managementList,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable &&
            widget.axisDirection == AxisDirection.down,
      ),
    );
    expect(managementScrollable, findsOneWidget);
    // ListView lazily builds this control below the filter controls. Open the
    // actual list position first, then interact with its rendered label.
    final sortLabel = find.text('Sort by');
    await tester.dragUntilVisible(
      sortLabel,
      managementScrollable,
      const Offset(0, -300),
      maxIteration: 20,
    );
    expect(sortLabel, findsOneWidget);
    final sortField = find.ancestor(
      of: sortLabel,
      matching: find.byType(DropdownButtonFormField<String>),
    );
    expect(sortField, findsOneWidget);
    final sortDropdown = find.descendant(
      of: sortField,
      matching: find.byWidgetPredicate(
        (widget) => widget is DropdownButton<String> && widget.value == 'name',
      ),
    );
    expect(sortDropdown, findsOneWidget);
    await tester.tap(sortDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Classification').last);
    await tester.pumpAndSettle();

    final sortRequest = requests.lastWhere(
      (uri) => uri.path.endsWith('/doctors/'),
    );
    expect(sortRequest.queryParameters['ordering'], 'rating');
    tester.state<ScrollableState>(managementScrollable).position.jumpTo(0);
    await tester.pump();
    for (final doctor in sortedDoctors) {
      final name = doctor['name'] as String;
      final customer = find.text(name);
      if (customer.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          customer,
          300,
          maxScrolls: 20,
          scrollable: managementScrollable,
        );
      }
      expect(customer, findsOneWidget);
    }
    final customerPositions = [
      for (final doctor in sortedDoctors)
        tester.getTopLeft(find.text(doctor['name'] as String)).dy,
    ];
    for (var i = 1; i < customerPositions.length; i++) {
      expect(
        customerPositions[i - 1],
        lessThan(customerPositions[i]),
        reason: 'classification order must be A+, A, B, C, Unrated',
      );
    }
  });

  testWidgets(
    'pharmacy detail shows multiple backend-authorized doctors and navigates to one',
    (tester) async {
      final originalClient = apiClient;
      final requestedPaths = <String>[];
      apiClient = ApiClient(
        client: MockClient((request) async {
          requestedPaths.add(request.url.path);
          if (request.url.path.endsWith('/pharmacies/2/')) {
            return _json(200, {
              'id': 2,
              'name': 'Central Pharmacy',
              'rating': 'A',
              'area_name': 'Central',
              // The backend has already removed the unauthorized doctor.
              'related_doctors': [
                {
                  'id': 10,
                  'name': 'Visible Doctor One',
                  'classification': 'A+',
                  'specialty': 'Cardiology',
                  'area_name': 'Central',
                },
                {
                  'id': 11,
                  'name': 'Visible Doctor Two',
                  'classification': 'B',
                  'specialty': 'Dermatology',
                  'area_name': 'North',
                },
              ],
            });
          }
          if (request.url.path.endsWith('/doctors/10/')) {
            return _json(200, {
              'id': 10,
              'name': 'Visible Doctor One',
              'specialty': 'Cardiology',
              'rating': 'A+',
              'related_pharmacies': [],
            });
          }
          return _json(200, []);
        }),
      );
      addTearDown(() {
        apiClient.close();
        apiClient = originalClient;
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: PharmacistDetailsPage(
            pharmacyId: 2,
            pharmacistName: 'Central Pharmacy',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Visible Doctor One'), findsOneWidget);
      expect(find.text('Visible Doctor Two'), findsOneWidget);
      expect(find.text('Unauthorized Doctor'), findsNothing);
      expect(find.textContaining('Specialty: Cardiology'), findsOneWidget);

      final visibleDoctorOne = find.text('Visible Doctor One');
      await tester.ensureVisible(visibleDoctorOne);
      await tester.pumpAndSettle();
      await tester.tap(visibleDoctorOne);
      await tester.pumpAndSettle();
      expect(find.byType(DoctorDetailsPage), findsOneWidget);
      final doctorDetails = tester.widget<DoctorDetailsPage>(
        find.byType(DoctorDetailsPage),
      );
      expect(doctorDetails.doctorId, 10);
      expect(
        requestedPaths.any((path) => path.endsWith('/doctors/10/')),
        isTrue,
      );
    },
  );
}
