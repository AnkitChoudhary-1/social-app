import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SessionStore {
  static const _refreshTokenKey = 'auth.refresh_token';
  static const _accessTokenKey = 'auth.access_token';
  final FlutterSecureStorage _storage;

  const SessionStore(
      [FlutterSecureStorage storage = const FlutterSecureStorage()])
      : _storage = storage;

  Future<String?> readRefreshToken() => _storage.read(key: _refreshTokenKey);
  Future<void> writeRefreshToken(String token) =>
      _storage.write(key: _refreshTokenKey, value: token);
  Future<String?> readAccessToken() => _storage.read(key: _accessTokenKey);
  Future<void> writeAccessToken(String token) =>
      _storage.write(key: _accessTokenKey, value: token);
  Future<void> clearAll() async {
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _accessTokenKey);
  }
}
