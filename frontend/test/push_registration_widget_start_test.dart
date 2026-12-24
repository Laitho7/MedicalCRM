import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/core/api_client.dart';
import 'package:frontend/features/push_notifications/push_notification_service.dart';

import 'push_notification_service_test.dart' show FakePushProvider;

void main() {
  testWidgets(
    'first registration starts across the widget runAsync boundary',
    (tester) async {
      final provider = FakePushProvider();
      final registrationRequests = <http.Request>[];
      final client = ApiClient(
        client: MockClient((request) async {
          if (request.url.path == '/api/push/devices/register/') {
            registrationRequests.add(request);
            return http.Response('{"success":true}', 200);
          }
          return http.Response('{}', 200);
        }),
      );
      final service = PushNotificationService(
        apiClient: client,
        provider: provider,
        enabled: true,
        platformSupported: true,
      );

      await tester.runAsync(() async {
        await service.startAuthenticatedSession();
      });

      expect(registrationRequests, hasLength(1));
      expect(registrationRequests.single.method, 'POST');
      expect(
        registrationRequests.single.url.path,
        '/api/push/devices/register/',
      );
      expect(provider.hasPermissionCalls, 1);

      await tester.runAsync(service.dispose);
      await tester.runAsync(provider.close);
    },
  );
}
