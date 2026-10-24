import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/main.dart';

void main() {
  test('Report Monitor role routes to the read-only monitoring dashboard', () {
    final page = authenticatedHomeForRole(
      role: 'report_monitor',
      signedInName: 'Mansor Altaoil',
    );

    expect(page, isA<AdminDashboardPage>());
    expect((page! as AdminDashboardPage).role, 'report_monitor');
    expect(
      authenticatedHomeForRole(role: 'unknown', signedInName: 'Unknown'),
      isNull,
    );
  });
}
