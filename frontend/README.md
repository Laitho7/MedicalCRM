# MedicalCRM Flutter frontend

Debug builds may use the `http://127.0.0.1:8000/api` fallback. Release builds
require an explicit API URL; if it is omitted, the application fails when the
API configuration is first used, before successful API communication.
Production APIs must use HTTPS.

Build Android and web releases with the deployed API endpoint:

```text
flutter build apk --dart-define=API_BASE_URL=https://api.example.com/api
flutter build web --dart-define=API_BASE_URL=https://api.example.com/api
```

The backend must allow the Flutter web origin through `CORS_ALLOWED_ORIGINS`.

## Web push and PWA release

The web build uses Firebase Cloud Messaging separately from the native Android
provider. Browser push requires an HTTPS origin and a generated worker at
`/firebase-messaging-sw.js`; it does not work from `file://` or a plain HTTP
production origin.

In Firebase Console, create or select the Web app and record these public Web
App configuration values:

```text
apiKey
appId
messagingSenderId
projectId
authDomain
storageBucket
measurementId (optional)
```

In Firebase Console > Project settings > Cloud Messaging > Web Push
certificates, generate or select the public VAPID key. Also choose the exact
Firebase JavaScript SDK version used by the generated worker. The Firebase
service-account JSON is not a web value: keep it only in the Django server's
secret environment as `FIREBASE_SERVICE_ACCOUNT_JSON`.

From `frontend/`, set the public configuration in the build environment and
build the Flutter app. `API_BASE_URL` and `ENABLE_FIREBASE_PUSH` are Dart
defines; the worker values are consumed by the generator and are written only
to the release output:

```text
flutter build web --release `
  --dart-define=API_BASE_URL=https://api.example.com/api `
  --dart-define=ENABLE_FIREBASE_PUSH=true `
  --dart-define=FIREBASE_WEB_API_KEY=$env:FIREBASE_WEB_API_KEY `
  --dart-define=FIREBASE_WEB_APP_ID=$env:FIREBASE_WEB_APP_ID `
  --dart-define=FIREBASE_WEB_MESSAGING_SENDER_ID=$env:FIREBASE_WEB_MESSAGING_SENDER_ID `
  --dart-define=FIREBASE_WEB_PROJECT_ID=$env:FIREBASE_WEB_PROJECT_ID `
  --dart-define=FIREBASE_WEB_AUTH_DOMAIN=$env:FIREBASE_WEB_AUTH_DOMAIN `
  --dart-define=FIREBASE_WEB_STORAGE_BUCKET=$env:FIREBASE_WEB_STORAGE_BUCKET `
  --dart-define=FIREBASE_WEB_MEASUREMENT_ID=$env:FIREBASE_WEB_MEASUREMENT_ID `
  --dart-define=FIREBASE_WEB_VAPID_KEY=$env:FIREBASE_WEB_VAPID_KEY
dart run tool/generate_web_push_worker.dart
```

The equivalent POSIX command uses `${FIREBASE_WEB_API_KEY}`-style environment
expansion. `FIREBASE_WEB_SDK_VERSION` must also be set before running the
generator. Do not put any of these values in Git-generated source files; the
Firebase Web configuration and VAPID public key are client-visible values, but
the server service account is not.

### Staging browser-push test

Use a deployed HTTPS staging origin and a non-production test account. A local
Flutter build is not sufficient for this verification.

1. Android Chrome: open the HTTPS origin, sign in, grant notification
   permission, install the PWA, and verify the backend registers `platform=web`.
   Test foreground, background, closed-PWA delivery, token refresh, logout,
   stale-token replacement, and notification-click navigation.
2. iPhone Safari: open the HTTPS origin in Safari, choose Share > Add to Home
   Screen, launch from the Home Screen icon, grant notification permission from
   a user action, and test foreground/background/closed-app delivery and click
   navigation. A Safari tab alone is not the iPhone Home Screen web-app case.
3. Use both an FCM Console test message and an application-generated test
   notification. Confirm one inbox row, one browser delivery, no duplicate
   device rows, and safe behavior after logout.

Real browser-push verification requires deployed HTTPS and real Android/iPhone
devices. Existing native Android push tests do not prove browser push.
