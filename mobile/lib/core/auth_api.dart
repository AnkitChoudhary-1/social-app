import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'session_store.dart';

class AuthApi {
  final Uri baseUri;
  final http.Client client;
  final SessionStore sessions;

  AuthApi({required this.baseUri, http.Client? client, SessionStore? sessions})
      : client = client ?? http.Client(),
        sessions = sessions ?? const SessionStore() {
    final local = kDebugMode &&
        baseUri.scheme == 'http' &&
        const ['localhost', '127.0.0.1', '10.0.2.2', '::1']
            .contains(baseUri.host);
    if ((!local && baseUri.scheme != 'https') ||
        baseUri.host.isEmpty ||
        baseUri.userInfo.isNotEmpty) {
      throw ArgumentError('Configure an HTTPS API_BASE_URL');
    }
  }

  Future<http.Response> _perform(
      http.BaseRequest request, Duration timeout) async {
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
    if (response.statusCode == 429)
      throw const AuthException('Too many attempts. Please try again later.');
    if (response.statusCode >= 500)
      throw const AuthException('Service unavailable. Please try again later.');
    return response;
  }

  Future<http.Response> _send(String method, String path,
      {String? access, Map<String, String>? body}) async {
    final request = http.Request(method, baseUri.resolve('/v1/auth/$path'))
      ..followRedirects = false;
    request.headers.addAll(_jsonHeaders);
    if (access != null) request.headers['Authorization'] = 'Bearer $access';
    if (body != null) request.body = jsonEncode(body);
    return _perform(request, const Duration(seconds: 16));
  }

  Future<http.Response> authorizedRequest(String method, String path,
      {Map<String, String>? headers,
      List<int>? bodyBytes,
      Duration timeout = const Duration(seconds: 16)}) {
    return _authorizedSend((access) {
      final request = http.Request(method, baseUri.resolve(path))
        ..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (bodyBytes != null &&
          !(headers?.keys.any((key) => key.toLowerCase() == 'content-type') ??
              false)) {
        request.headers['Content-Type'] = 'application/json';
      }
      if (headers != null) request.headers.addAll(headers);
      if (access != null) request.headers['Authorization'] = 'Bearer $access';
      if (bodyBytes != null) request.bodyBytes = bodyBytes;
      return request;
    }, timeout);
  }

  Future<http.Response> authorizedMultipart(String path,
      {String method = 'POST',
      required Map<String, String> fields,
      required String fileField,
      required List<int> fileBytes,
      required String filename,
      Duration timeout = const Duration(seconds: 30)}) {
    return _authorizedSend((access) {
      final request = http.MultipartRequest(method, baseUri.resolve(path))
        ..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (access != null) request.headers['Authorization'] = 'Bearer $access';
      request.fields.addAll(fields);
      request.files.add(http.MultipartFile.fromBytes(fileField, fileBytes,
          filename: filename));
      return request;
    }, timeout);
  }

  Future<http.Response> authorizedMultipartMany(
    String path, {
    String method = 'POST',
    required Map<String, String> fields,
    required String fileField,
    required List<({List<int> bytes, String filename})> files,
    Duration timeout = const Duration(seconds: 60),
  }) {
    return _authorizedSend((access) {
      final request = http.MultipartRequest(method, baseUri.resolve(path))
        ..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (access != null) request.headers['Authorization'] = 'Bearer $access';
      request.fields.addAll(fields);
      for (final file in files) {
        request.files.add(http.MultipartFile.fromBytes(
          fileField,
          file.bytes,
          filename: file.filename,
        ));
      }
      return request;
    }, timeout);
  }

  Future<http.Response> _authorizedSend(
      http.BaseRequest Function(String? access) build, Duration timeout) async {
    final previous = await sessions.readAccessToken();
    if (previous != null) {
      final response = await _perform(build(previous), timeout);
      if (response.statusCode != 401) return response;
    }
    final latest = await sessions.readAccessToken();
    final access = latest != null && latest != previous
        ? latest
        : await refreshAccessToken();
    final retry = await _perform(build(access), timeout);
    if (retry.statusCode == 401) {
      await sessions.clearAll();
      throw const SessionExpired();
    }
    return retry;
  }

  Future<void> login(String email, String password) async {
    final response = await _send('POST', 'login',
        body: {'email': email.trim(), 'password': password});
    if (response.statusCode != 200) {
      // Surface a generic message; never display or log server internals.
      throw AuthException('Unable to sign in. Check your email and password.');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final refresh = body['refresh_token'];
    if (refresh is! String || refresh.isEmpty)
      throw AuthException('Unable to sign in.');
    await _saveTokens(body);
  }

  Future<void> signup(String email, String password) async {
    final response = await _send('POST', 'signup',
        body: {'email': email.trim(), 'password': password});
    if (response.statusCode != 202)
      throw AuthException('Unable to create the account right now.');
  }

  Future<void> verifyEmail(String token) async {
    final response =
        await _send('POST', 'verify-email', body: {'token': token.trim()});
    if (response.statusCode != 200)
      throw AuthException('That verification link is invalid or expired.');
  }

  Future<void> requestPasswordReset(String email) async {
    final response = await _send('POST', 'password-reset/request',
        body: {'email': email.trim()});
    if (response.statusCode != 202)
      throw AuthException('Password reset is temporarily unavailable.');
  }

  Future<void> completePasswordReset(String token, String password) async {
    final response = await _send('POST', 'password-reset/complete',
        body: {'token': token.trim(), 'password': password});
    if (response.statusCode != 200)
      throw AuthException('That reset link is invalid or expired.');
  }

  Future<List<Map<String, dynamic>>> sessionsList() async {
    final response = await _authorized('GET', 'sessions');
    if (response.statusCode != 200)
      throw AuthException('Unable to load active sessions.');
    return ((jsonDecode(response.body) as Map<String, dynamic>)['sessions']
            as List)
        .cast<Map<String, dynamic>>();
  }

  Future<void> revokeSession(String id) async {
    final response =
        await _authorized('DELETE', 'sessions/${Uri.encodeComponent(id)}');
    if (response.statusCode != 204)
      throw AuthException('Unable to revoke that session.');
  }

  Future<void> logoutAll() async {
    final response = await _authorized('POST', 'logout-all');
    if (response.statusCode != 204)
      throw AuthException('Unable to log out other sessions.');
    await sessions.clearAll();
  }

  Map<String, String> get _jsonHeaders =>
      {'Content-Type': 'application/json', 'Accept': 'application/json'};
  Future<void> logout() async {
    final refresh = await sessions.readRefreshToken();
    if (refresh != null) {
      final result =
          await _send('POST', 'logout', body: {'refresh_token': refresh});
      if (result.statusCode != 204)
        throw const AuthException('Sign out failed. Try again.');
    }
    await sessions.clearAll();
  }

  Future<String>? _refreshing;
  Future<String> _rotate() async {
    final refresh = await sessions.readRefreshToken();
    if (refresh == null) throw const SessionExpired();
    final response =
        await _send('POST', 'refresh', body: {'refresh_token': refresh});
    if (response.statusCode == 401) {
      await sessions.clearAll();
      throw const SessionExpired();
    }
    if (response.statusCode != 200)
      throw const AuthException('Unable to renew your session.');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    await _saveTokens(data);
    return data['access_token'] as String;
  }

  Future<http.Response> _authorized(String method, String path) async {
    final previous = await sessions.readAccessToken();
    if (previous != null) {
      final response = await _send(method, path, access: previous);
      if (response.statusCode != 401) return response;
    }
    final latest = await sessions.readAccessToken();
    final access = latest != null && latest != previous
        ? latest
        : await (_refreshing ??=
            _rotate().whenComplete(() => _refreshing = null));
    final retry = await _send(method, path, access: access);
    if (retry.statusCode == 401) {
      await sessions.clearAll();
      throw const SessionExpired();
    }
    return retry;
  }

  Future<String> refreshAccessToken() =>
      _refreshing ??= _rotate().whenComplete(() => _refreshing = null);

  Future<void> _saveTokens(Map<String, dynamic> body) async {
    final access = body['access_token'], refresh = body['refresh_token'];
    if (access is! String ||
        refresh is! String ||
        access.isEmpty ||
        refresh.isEmpty) throw const AuthException('Unable to sign in.');
    await sessions.writeRefreshToken(refresh);
    await sessions.writeAccessToken(access);
  }
}

class SessionExpired extends AuthException {
  const SessionExpired() : super('Your session ended. Sign in again.');
}

class AuthException implements Exception {
  final String message;
  const AuthException(this.message);
  @override
  String toString() => message;
}
