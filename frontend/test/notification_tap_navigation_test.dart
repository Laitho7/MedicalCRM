import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/push_notifications/notification_tap_navigation.dart';
import 'package:frontend/features/push_notifications/push_notification_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'push_notification_service_test.dart' show FakePushProvider;

Widget app(NotificationTapNavigation navigation) => MaterialApp(
  navigatorKey: navigation.navigatorKey,
  navigatorObservers: [navigation],
  home: const Scaffold(body: Text('Login or home')),
);

void main() {
  testWidgets('changed credentials cannot use previous session readiness', (
    tester,
  ) async {
    var currentSession = 'account-a';
    final navigation = NotificationTapNavigation(
      isSessionCurrent: (session) => session == currentSession,
      pageBuilder: (_) => const Scaffold(body: Text('Inbox')),
    );
    await tester.pumpWidget(app(navigation));
    navigation.authenticated('account-a');
    navigation.notificationOpened({});
    currentSession = 'account-b';
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsNothing);
    navigation.authenticated('account-b');
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsNothing);
  });

  testWidgets('logout rebuild discards the previous navigator stack', (
    tester,
  ) async {
    final navigation = NotificationTapNavigation(
      pageBuilder: (_) => const Scaffold(body: Text('Inbox')),
    );
    await tester.pumpWidget(app(navigation));
    navigation.authenticated('account-a');
    navigation.notificationOpened({});
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
    final previous = navigation.navigatorKey.currentState;
    navigation.clearSession();
    navigation.resetNavigator();
    await tester.pumpWidget(app(navigation));
    await tester.pumpAndSettle();
    expect(navigation.navigatorKey.currentState, isNot(same(previous)));
    expect(find.text('Inbox'), findsNothing);
    expect(find.text('Login or home'), findsOneWidget);
  });

  testWidgets(
    'cold tap waits for login and navigator then opens current inbox',
    (tester) async {
      var user = 'signed out';
      final navigation = NotificationTapNavigation(
        pageBuilder: (_) => Scaffold(body: Text('Inbox for $user')),
      );
      final provider = FakePushProvider()
        ..initialMessage = Future.value({
          '_message_id': 'cold',
          'body': 'previous account content',
          'route': '/private-resource',
        });
      final service = PushNotificationService(
        apiClient: ApiClient(
          client: MockClient((_) async => http.Response('{}', 200)),
        ),
        provider: provider,
        enabled: true,
        platformSupported: true,
        onNotificationOpened: navigation.notificationOpened,
        onSessionEnded: navigation.clearSession,
      );
      await service.initializeTapHandling();
      await tester.pumpWidget(app(navigation));
      await tester.pumpAndSettle();
      expect(find.text('Login or home'), findsOneWidget);
      expect(find.textContaining('Inbox'), findsNothing);
      user = 'current user';
      navigation.authenticated('current-session');
      await tester.pumpAndSettle();
      expect(find.text('Inbox for current user'), findsOneWidget);
      expect(find.text('previous account content'), findsNothing);
      await tester.runAsync(service.dispose);
      await tester.runAsync(provider.close);
    },
  );

  testWidgets('authenticated tap waits for navigator attachment', (
    tester,
  ) async {
    final navigation = NotificationTapNavigation(
      pageBuilder: (_) => const Scaffold(body: Text('Inbox')),
    );
    navigation.authenticated('session');
    navigation.notificationOpened({});
    await tester.pump();
    expect(navigation.navigatorKey.currentState, isNull);
    await tester.pumpWidget(app(navigation));
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
  });

  testWidgets('background taps deduplicate and reuse a manually opened inbox', (
    tester,
  ) async {
    final navigation = NotificationTapNavigation(
      pageBuilder: (_) => const Scaffold(body: Text('Inbox')),
    );
    final provider = FakePushProvider();
    final service = PushNotificationService(
      apiClient: ApiClient(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
      provider: provider,
      enabled: true,
      platformSupported: true,
      onNotificationOpened: navigation.notificationOpened,
    );
    await tester.runAsync(service.startAuthenticatedSession);
    navigation.authenticated('session');
    await tester.pumpWidget(app(navigation));
    final state = navigation.navigatorKey.currentState!;
    unawaited(
      state.push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(
            name: NotificationTapNavigation.routeName,
          ),
          builder: (_) => const Scaffold(body: Text('Manual inbox')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(
      state.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Other page')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    provider.openedController.add({'_message_id': 'tap'});
    await tester.pumpAndSettle();
    expect(find.text('Manual inbox'), findsOneWidget);
    expect(find.text('Inbox'), findsNothing);
    state.pop();
    await tester.pumpAndSettle();
    expect(find.text('Login or home'), findsOneWidget);
    provider.openedController.add({'_message_id': 'tap'});
    await tester.pumpAndSettle();
    expect(find.text('Login or home'), findsOneWidget);
    provider.openedController.add({'_message_id': 'different'});
    provider.openedController.add({'_message_id': 'another'});
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
    state.pop();
    await tester.pumpAndSettle();
    expect(find.text('Login or home'), findsOneWidget);
    await tester.runAsync(service.dispose);
    await tester.runAsync(provider.close);
  });

  testWidgets('logout and account change discard scheduled session intents', (
    tester,
  ) async {
    final navigation = NotificationTapNavigation(
      pageBuilder: (_) => const Scaffold(body: Text('Inbox')),
    );
    await tester.pumpWidget(app(navigation));
    navigation.authenticated('account-a');
    navigation.notificationOpened({});
    navigation.clearSession();
    navigation.authenticated('account-b');
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsNothing);
    navigation.notificationOpened({});
    navigation.authenticated('account-c');
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsNothing);
    navigation.notificationOpened({});
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
  });

  testWidgets('tap waits for resumed lifecycle', (tester) async {
    final navigation = NotificationTapNavigation(
      pageBuilder: (_) => const Scaffold(body: Text('Inbox')),
    );
    tester.binding.addObserver(navigation);
    addTearDown(() => tester.binding.removeObserver(navigation));
    await tester.pumpWidget(app(navigation));
    navigation.authenticated('session');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    navigation.notificationOpened({});
    await tester.pump();
    expect(find.text('Inbox'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
  });
}
