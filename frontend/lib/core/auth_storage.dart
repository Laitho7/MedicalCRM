import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AuthStorage {
  const AuthStorage._();

  static const FlutterSecureStorage _storage =
      FlutterSecureStorage();

  static const String _tokenKey = 'auth_token';

  static Future<void> saveToken(String token) {
    return _storage.write(
      key: _tokenKey,
      value: token,
    );
  }

  static Future<String?> readToken() {
    return _storage.read(
      key: _tokenKey,
    );
  }

  static Future<void> deleteToken() {
    return _storage.delete(
      key: _tokenKey,
    );
  }
}