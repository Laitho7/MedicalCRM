import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:frontend/main.dart';

void main() {
  testWidgets('Product Manager linked report is read-only and shows customer context', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ProductQuestionReportPage(report: {
        'customer_name': 'Dr. Shared',
        'customer_type': 'doctor',
        'customer_area_name': 'Damascus',
        'representative_name': 'Representative One',
        'visit_date': '2026-10-18',
        'report': 'Submitted visit details',
      }),
    ));
    expect(find.text('Dr. Shared'), findsOneWidget);
    expect(find.text('Submitted visit details'), findsOneWidget);
    expect(find.text('Linked report (read-only)'), findsOneWidget);
  });
}
