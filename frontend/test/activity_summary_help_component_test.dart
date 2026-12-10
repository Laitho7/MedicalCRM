import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/activity_summary/activity_summary_help.dart';

void main() {
  for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
    for (final width in [320.0, 375.0, 390.0, 430.0, 1280.0]) {
      testWidgets('all Arabic dialogs: $direction, width $width, 2x text', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var adjacentActions = 0;
        for (final entry in summaryHelpCopy.entries) {
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: Directionality(textDirection: direction, child: child!),
              ),
              home: Scaffold(
                body: SummaryHelp(
                  id: entry.key,
                  value: '2026-11-01 – 2026-11-29; 30',
                  child: TextButton(
                    onPressed: () => adjacentActions++,
                    child: const Text('Adjacent action'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.byKey(ValueKey('summary-help-${entry.key}')));
          await tester.pumpAndSettle();
          expect(find.text(entry.value.title), findsOneWidget);
          expect(find.text(entry.value.body), findsOneWidget);
          expect(
            Directionality.of(tester.element(find.text(entry.value.body))),
            TextDirection.rtl,
          );
          expect(tester.takeException(), isNull, reason: entry.key);
          final close = find.text('إغلاق');
          expect(
            close.hitTestable(),
            findsOneWidget,
            reason: 'Close must stay reachable even with long copy.',
          );
          await tester.tap(close);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(adjacentActions, 0, reason: entry.key);
          expect(tester.takeException(), isNull, reason: entry.key);
        }
      });
    }
  }
}
