import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/main.dart';

void main() {
  test('PHI theme uses the intended brand palette', () {
    final theme = buildPhiTheme();

    expect(kAppTitle, 'PHI+ CRM');
    expect(theme.colorScheme.primary, kBrandCharcoal);
    expect(theme.colorScheme.secondary, kBrandSilver);
    expect(theme.appBarTheme.backgroundColor, kBrandCharcoal);
    expect(theme.appBarTheme.foregroundColor, Colors.white);
    expect(theme.colorScheme.error, isNot(kBrandCharcoal));
  });

  testWidgets('login renders PHI branding and preserves validation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: buildPhiTheme(), home: const LoginPage()),
    );

    expect(find.text('PHI+ CRM'), findsOneWidget);
    expect(find.text('PHI PLUS Cosmetic Industry'), findsOneWidget);
    final logo = tester.widget<Image>(find.byType(Image));
    expect(
      (logo.image as AssetImage).assetName,
      'assets/branding/phi_logo.png',
    );
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.tap(find.text('Sign In'));
    await tester.pump();
    expect(find.text('Username and password are required'), findsOneWidget);
  });

  testWidgets('Flutter application exposes the PHI+ CRM title', (tester) async {
    await tester.pumpWidget(const MedicalCrmApp());

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'PHI+ CRM');
    expect(app.theme?.colorScheme.primary, kBrandCharcoal);
  });
}
