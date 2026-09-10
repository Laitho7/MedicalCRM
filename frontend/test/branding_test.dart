import 'dart:async';

import 'package:flutter/services.dart';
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
    expect(theme.colorScheme.primary, const Color(0xFF231F20));
    expect(theme.scaffoldBackgroundColor, const Color(0xFFF4F4F4));
    expect(theme.colorScheme.surface, Colors.white);
    expect(theme.colorScheme.surfaceTint, Colors.transparent);
    for (final color in [
      theme.colorScheme.surfaceContainerLowest,
      theme.colorScheme.surfaceContainerLow,
      theme.colorScheme.surfaceContainer,
      theme.colorScheme.surfaceContainerHigh,
      theme.colorScheme.surfaceContainerHighest,
      theme.colorScheme.primaryContainer,
      theme.colorScheme.secondaryContainer,
      theme.colorScheme.tertiaryContainer,
      theme.colorScheme.outline,
      theme.colorScheme.outlineVariant,
    ]) {
      expect(color.r, color.g);
      expect(color.g, color.b);
    }
    expect(theme.colorScheme.error, const Color(0xFFB3261E));
  });

  testWidgets('session loading shows artwork until login is ready', (
    tester,
  ) async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final token = Completer<String?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'read' ? await token.future : null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(theme: buildPhiTheme(), home: const AuthGate()),
    );
    final artwork = find.image(
      const AssetImage('assets/branding/splash_logo.png'),
    );
    expect(artwork, findsOneWidget);
    expect(tester.widget<Image>(artwork).fit, BoxFit.cover);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      kBrandSilver,
    );
    expect(tester.getSize(artwork), const Size(320, 568));
    expect(tester.widget<Image>(artwork).alignment, Alignment.center);
    final overlay = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first,
    );
    expect(overlay.value.statusBarColor, kBrandSilver);
    expect(overlay.value.systemNavigationBarColor, kBrandSilver);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoginPage), findsNothing);

    token.complete(null);
    await tester.pumpAndSettle();
    expect(artwork, findsNothing);
    expect(find.byType(LoginPage), findsOneWidget);
    expect(tester.takeException(), isNull);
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
