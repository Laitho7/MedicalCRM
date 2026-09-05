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
