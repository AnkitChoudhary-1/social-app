import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:social_app/core/auth_api.dart';
import 'package:social_app/core/session_store.dart';
import 'package:social_app/features/auth/auth_screen.dart';
import 'package:social_app/features/auth/zino_logo.dart';

class MemoryStore implements SessionStore {
  String? access, refresh;
  @override
  Future<String?> readAccessToken() async => access;
  @override
  Future<String?> readRefreshToken() async => refresh;
  @override
  Future<void> writeRefreshToken(String value) async {
    refresh = value;
  }

  @override
  Future<void> writeAccessToken(String value) async {
    access = value;
  }

  @override
  Future<void> clearAll() async {
    access = refresh = null;
  }
}

void main() {
  late MemoryStore store;
  late List<http.Request> calls;
  late AuthApi api;
  setUp(() {
    store = MemoryStore();
    calls = [];
    const profileJson =
        '{"user_id":"u1","username":"alice","display_name":"Alice","bio":"","follower_count":0,"following_count":0,"post_count":0,"is_following":false,"is_me":true}';
    api = AuthApi(
        baseUri: Uri.https('example.test'),
        sessions: store,
        client: MockClient((r) async {
          calls.add(r);
          if (r.url.path == '/v1/auth/login' ||
              r.url.path == '/v1/auth/refresh') {
            return http.Response(
                '{"access_token":"a","refresh_token":"r"}', 200);
          }
          switch (r.url.path) {
            case '/v1/auth/signup':
            case '/v1/auth/password-reset/request':
              return http.Response('{}', 202);
            case '/v1/auth/password-reset/complete':
            case '/v1/auth/verify-email':
              return http.Response('{}', 200);
            case '/v1/auth/logout':
              return http.Response('', 204);
          }
          if (r.headers['Authorization'] != 'Bearer a') {
            return http.Response('{"error":"unauthorized"}', 401);
          }
          switch (r.url.path) {
            case '/v1/auth/sessions':
              return http.Response(
                  '{"sessions":[{"id":"phone","user_agent":"Test phone","created_at":"2026-01-01"}]}',
                  200);
            case '/v1/auth/sessions/phone':
            case '/v1/auth/logout-all':
              return http.Response('', 204);
            case '/v1/feed':
            case '/v1/profiles/alice/posts':
              return http.Response('{"posts":[]}', 200);
            case '/v1/me':
              return http.Response(profileJson, 200);
            default:
              return http.Response('{}', 404);
          }
        }));
  });
  Future<void> start(WidgetTester t) async {
    await t.pumpWidget(CupertinoApp(home: AuthScreen(api: api)));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text);
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t, String key, String text) async {
    await t.enterText(find.byKey(ValueKey(key)), text);
    await t.pumpAndSettle();
  }

  testWidgets('signup awaits a separate verification submission', (t) async {
    await start(t);
    expect(find.byType(CupertinoTextField), findsNWidgets(2));
    await tap(t, 'Create an account');
    await enter(t, 'email', 'user@example.com');
    await enter(t, 'password', 'long test password');
    await tap(t, 'Create account');
    expect(calls.single.url.path, '/v1/auth/signup');
    await enter(t, 'code', 'sample-code');
    await tap(t, 'Verify code');
    expect(calls.last.method, 'POST');
    expect(calls.last.url.query, isEmpty);
    expect(jsonDecode(calls.last.body), {'token': 'sample-code'});
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('reset sends code and new password and returns to login',
      (t) async {
    await start(t);
    await tap(t, 'Forgot password?');
    await enter(t, 'email', 'user@example.com');
    await tap(t, 'Send reset code');
    await enter(t, 'code', 'sample-reset');
    await enter(t, 'password', 'new test password');
    await tap(t, 'Save new password');
    expect(calls.last.url.path, '/v1/auth/password-reset/complete');
    expect(jsonDecode(calls.last.body),
        {'token': 'sample-reset', 'password': 'new test password'});
    expect(find.text('Welcome back'), findsOneWidget);
    expect(store.access, isNull);
  });

  testWidgets('login opens feed, profile sessions, revoke and sign out',
      (t) async {
    await start(t);
    await enter(t, 'email', 'user@example.com');
    await enter(t, 'password', 'long test password');
    await tap(t, 'Sign in');
    expect(find.text('Your feed is empty'), findsOneWidget);
    expect(store.refresh, 'r');

    await t.tap(find.byIcon(LucideIcons.user));
    await t.pumpAndSettle();
    expect(find.text('@alice'), findsWidgets);

    await tap(t, 'Active sessions');
    expect(find.textContaining('Test phone'), findsOneWidget);
    await tap(t, 'Revoke session');
    await tap(t, 'Confirm');
    expect(
        calls
            .where((r) =>
                r.method == 'DELETE' && r.url.path == '/v1/auth/sessions/phone')
            .length,
        1);
    await tap(t, 'Sign out everywhere');
    await tap(t, 'Confirm');
    expect(store.refresh, isNull);
    expect(store.access, isNull);
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets(
      'restore renews expired access then profile sign out clears tokens',
      (t) async {
    store.refresh = 'old';
    store.access = 'expired';
    await start(t);
    expect(store.refresh, 'r');
    expect(find.text('Your feed is empty'), findsOneWidget);
    await t.tap(find.byIcon(LucideIcons.user));
    await t.pumpAndSettle();
    expect(find.text('@alice'), findsWidgets);
    await tap(t, 'Sign out');
    await tap(t, 'Confirm');
    expect(calls.last.url.path, '/v1/auth/logout');
    expect(store.refresh, isNull);
    expect(store.access, isNull);
    expect(find.text('Welcome back'), findsOneWidget);
  });

  testWidgets('interactive ZinoLogo tracks privacy, show toggle, and tap',
      (t) async {
    await start(t);
    ZinoLogo logo() => t.widget<ZinoLogo>(find.byKey(const ValueKey('zino-logo')));

    expect(logo().state, ZinoLogoState.idle);

    await t.tap(find.byKey(const ValueKey('password')));
    await t.pumpAndSettle();
    expect(logo().state, ZinoLogoState.privacy);

    await tap(t, 'Show');
    expect(logo().state, ZinoLogoState.idle);

    await tap(t, 'Hide');
    expect(logo().state, ZinoLogoState.privacy);

    await t.tap(find.byKey(const ValueKey('zino-logo')));
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('email')));
    await t.pumpAndSettle();
    expect(logo().state, ZinoLogoState.idle);
  });
}
