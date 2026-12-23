import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:social_app/core/auth_api.dart';
import 'package:social_app/core/session_store.dart';
import 'package:social_app/core/social_api.dart';
import 'package:social_app/features/social/feed_screen.dart';
import 'package:social_app/features/social/share_sheet.dart';

class _MemStore implements SessionStore {
  String? access = 'a', refresh = 'r';
  @override
  Future<String?> readAccessToken() async => access;
  @override
  Future<String?> readRefreshToken() async => refresh;
  @override
  Future<void> writeAccessToken(String value) async => access = value;
  @override
  Future<void> writeRefreshToken(String value) async => refresh = value;
  @override
  Future<void> clearAll() async {
    access = null;
    refresh = null;
  }
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Map<String, dynamic> _postJson({
  required bool isMe,
  int shareCount = 0,
  String caption = 'hello world',
}) =>
    {
      'id': 'p1',
      'caption': caption,
      'image_url': '/v1/posts/p1/image',
      'image_width': 1000,
      'image_height': 1000,
      'created_at': '2026-12-22T10:00:00Z',
      'author': {
        'user_id': isMe ? 'me' : 'alice',
        'username': isMe ? 'me_user' : 'alice_1',
        'display_name': isMe ? 'Me' : 'Alice',
        'is_following': true,
        'is_me': isMe,
      },
      'like_count': 0,
      'comment_count': 0,
      'share_count': shareCount,
      'liked': false,
      'bookmarked': false,
    };

void main() {
  testWidgets('owner menu shows edit, revoke (when shared), delete and cancel',
      (t) async {
    final calls = <String>[];
    String? patchedCaption;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: _MemStore(),
      client: MockClient((r) async {
        calls.add('${r.method} ${r.url.path}');
        if (r.url.path == '/v1/explore') {
          return http.Response(
            jsonEncode({'posts': [_postJson(isMe: true, shareCount: 2)]}),
            200,
          );
        }
        if (r.url.path == '/v1/posts/p1/image') {
          return http.Response.bytes(_png, 200);
        }
        if (r.method == 'PATCH' && r.url.path == '/v1/posts/p1') {
          patchedCaption = (jsonDecode(r.body) as Map)['caption'] as String?;
          return http.Response(
            jsonEncode(_postJson(
                isMe: true, shareCount: 2, caption: patchedCaption ?? '')),
            200,
          );
        }
        if (r.method == 'DELETE' && r.url.path == '/v1/posts/p1/share-links') {
          return http.Response('', 204);
        }
        if (r.method == 'DELETE' && r.url.path == '/v1/posts/p1') {
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();

    // Open menu: verify owner items and Cancel makes zero extra calls.
    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-action-share')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-action-edit')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('post-action-revoke-links')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-action-delete')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-action-report')), findsNothing);
    final beforeCancel = calls.length;
    await t.tap(find.byKey(const ValueKey('post-action-cancel')));
    await t.pumpAndSettle();
    expect(calls.length, beforeCancel);

    // Edit caption updates the card.
    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('post-action-edit')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('edit-caption')), 'new cap');
    await t.tap(find.byKey(const ValueKey('submit-post-text')));
    await t.pumpAndSettle();
    expect(patchedCaption, 'new cap');
    expect(find.textContaining('new cap'), findsOneWidget);

    // Revoke share links calls DELETE /v1/posts/p1/share-links.
    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('post-action-revoke-links')));
    await t.pumpAndSettle();
    await t.tap(find.text('Revoke'));
    await t.pumpAndSettle();
    expect(calls, contains('DELETE /v1/posts/p1/share-links'));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();

    // Delete post removes it from the feed.
    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('post-action-delete')));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(calls, contains('DELETE /v1/posts/p1'));
    expect(find.text('Your feed is empty'), findsOneWidget);
  });

  testWidgets('non-owner menu shows report and share, hides owner actions',
      (t) async {
    Map<String, dynamic>? reportBody;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: _MemStore(),
      client: MockClient((r) async {
        if (r.url.path == '/v1/explore') {
          return http.Response(
            jsonEncode({'posts': [_postJson(isMe: false, shareCount: 3)]}),
            200,
          );
        }
        if (r.url.path == '/v1/posts/p1/image') {
          return http.Response.bytes(_png, 200);
        }
        if (r.url.path == '/v1/me') {
          return http.Response(
            jsonEncode({
              'user_id': 'me',
              'username': 'me_user',
              'display_name': 'Me',
              'bio': '',
              'follower_count': 0,
              'following_count': 0,
              'post_count': 0,
              'is_following': false,
              'is_me': true,
            }),
            200,
          );
        }
        if (r.url.path == '/v1/profiles/me_user/following') {
          return http.Response(jsonEncode({'users': []}), 200);
        }
        if (r.method == 'POST' && r.url.path == '/v1/reports') {
          reportBody = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'status': 'reported'}), 201);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-action-share')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-action-report')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-action-edit')), findsNothing);
    expect(
        find.byKey(const ValueKey('post-action-revoke-links')), findsNothing);
    expect(find.byKey(const ValueKey('post-action-delete')), findsNothing);

    // Report submits to /v1/reports with exact payload.
    await t.tap(find.byKey(const ValueKey('post-action-report')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('edit-caption')), 'spam post');
    await t.tap(find.byKey(const ValueKey('submit-post-text')));
    await t.pumpAndSettle();
    expect(reportBody, {
      'target_type': 'post',
      'target_id': 'p1',
      'reason': 'spam post',
    });
    expect(find.text('Report submitted'), findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();

    // Share opens ShareSheet.
    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('post-action-share')));
    await t.pumpAndSettle();
    expect(find.byType(ShareSheet), findsOneWidget);
  });

  testWidgets('owner hides revoke share links when shareCount is 0', (t) async {
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: _MemStore(),
      client: MockClient((r) async {
        if (r.url.path == '/v1/explore') {
          return http.Response(
            jsonEncode({'posts': [_postJson(isMe: true, shareCount: 0)]}),
            200,
          );
        }
        if (r.url.path == '/v1/posts/p1/image') {
          return http.Response.bytes(_png, 200);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-action-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('post-action-revoke-links')), findsNothing);
    expect(find.byKey(const ValueKey('post-action-delete')), findsOneWidget);
  });
}
