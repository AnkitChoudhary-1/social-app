import 'dart:convert';
import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:social_app/core/auth_api.dart';
import 'package:social_app/core/session_store.dart';
import 'package:social_app/core/social_api.dart';
import 'package:social_app/features/social/chat_screen.dart';
import 'package:social_app/features/social/comments_screen.dart';
import 'package:social_app/features/social/create_post_screen.dart';
import 'package:social_app/features/social/discover_screen.dart';
import 'package:social_app/features/social/feed_screen.dart';
import 'package:social_app/features/social/home_shell.dart';
import 'package:social_app/features/social/image_viewer_screen.dart';
import 'package:social_app/features/social/messages_screen.dart';
import 'package:social_app/features/social/notifications_screen.dart';
import 'package:social_app/features/social/people_screen.dart';
import 'package:social_app/features/social/post_detail_screen.dart';
import 'package:social_app/features/social/profile_screen.dart';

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
  test('feed retries after refreshing and parses posts', () async {
    final store = MemoryStore()
      ..access = 'old'
      ..refresh = 'refresh-old';
    final calls = <http.Request>[];
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        if (r.url.path == '/v1/feed' &&
            r.headers['Authorization'] == 'Bearer old') {
          return http.Response('{"error":"unauthorized"}', 401);
        }
        if (r.url.path == '/v1/auth/refresh') {
          expect(jsonDecode(r.body), {'refresh_token': 'refresh-old'});
          return http.Response(
              '{"access_token":"new-a","refresh_token":"new-r"}', 200);
        }
        if (r.url.path == '/v1/feed' &&
            r.headers['Authorization'] == 'Bearer new-a') {
          return http.Response(
              '{"posts":[{"id":"p1","caption":"hello","image_url":"https://media.test/a.png","created_at":"2026-12-22T10:00:00Z","author":{"user_id":"u1","username":"alice","display_name":"Alice"}}],"next_cursor":"next"}',
              200);
        }
        if (r.url.path == '/v1/posts' && r.method == 'POST') {
          return http.Response(
              '{"id":"p2","caption":"Sunset","image_url":"https://media.test/b.png","created_at":"2026-12-22T10:01:00Z","author":{"user_id":"u1","username":"alice","display_name":"Alice"}}',
              201);
        }
        if (r.url.path == '/v1/me' && r.method == 'PATCH') {
          return http.Response('{"error":"username_taken"}', 409);
        }
        return http.Response('{}', 404);
      }),
    ));

    final page = await api.feed();
    expect(page.posts.single.id, 'p1');
    expect(page.posts.single.authorUsername, 'alice');
    expect(page.nextCursor, 'next');
    expect(store.access, 'new-a');
    expect(store.refresh, 'new-r');

    await expectLater(
      api.updateProfile(username: 'taken'),
      throwsA(isA<SocialException>().having(
          (e) => e.message, 'message', 'That username is already taken.')),
    );

    final post = await api.createPost(
        imageBytes: [1, 2, 3], filename: 'photo.png', caption: 'Sunset');
    expect(post.id, 'p2');
    final upload = calls.last;
    expect(upload.url.path, '/v1/posts');
    expect(upload.headers['Authorization'], 'Bearer new-a');
    expect(upload.headers['content-type'], startsWith('multipart/form-data;'));
    final body = latin1.decode(upload.bodyBytes, allowInvalid: true);
    expect(body, contains('Sunset'));
    expect(body, contains('photo.png'));
  });

  test('post details, likes, images and follow requests use authenticated routes', () async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        Map<String, dynamic> post(String caption) => {
              'id': 'p1',
              'caption': caption,
              'image_url': '/v1/posts/p1/image',
              'author': {
                'user_id': 'me',
                'username': 'me_user',
                'display_name': 'Me',
              },
            };
        if (path == '/v1/me' && r.method == 'PATCH') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'user_id': 'me',
                'username': 'me_user',
                'display_name': 'Me',
                'follower_count': 0,
                'following_count': 0,
                'post_count': 1,
                'is_following': false,
                'is_me': true,
                'is_private': body['is_private'],
              }),
              200);
        }
        if (path == '/v1/posts/p1' && r.method == 'GET') {
          return http.Response(jsonEncode(post('old')), 200);
        }
        if (path == '/v1/posts/p1' && r.method == 'PATCH') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode(post(body['caption'] as String)), 200);
        }
        if (path == '/v1/posts/p1/image' && r.method == 'GET') {
          return http.Response.bytes([137, 80, 78, 71], 200,
              headers: {'content-type': 'image/png'});
        }
        if (path == '/v1/posts/p1/likes' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'users': [
                  {
                    'user_id': 'bob',
                    'username': 'bob_1',
                    'display_name': 'Bob',
                    'follower_count': 0,
                    'following_count': 0,
                    'post_count': 0,
                    'is_following': false,
                    'is_me': false,
                    'is_private': true,
                    'can_view_content': false,
                  }
                ],
                'next_cursor': 'cursor-2',
              }),
              200);
        }
        if (path == '/v1/follow-requests' && r.method == 'GET') {
          return http.Response(jsonEncode({'users': []}), 200);
        }
        if (path.startsWith('/v1/follow-requests/') &&
            (r.method == 'POST' || r.method == 'DELETE')) {
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    final updated = await api.updateProfile(isPrivate: true);
    expect(updated.isPrivate, isTrue);
    expect(jsonDecode(calls.last.body), {'is_private': true});

    final loaded = await api.post('p1');
    expect(loaded.caption, 'old');
    final edited = await api.updateCaption('p1', 'new');
    expect(edited.caption, 'new');
    final image = await api.postImage('p1');
    expect(image, [137, 80, 78, 71]);
    final likes = await api.postLikes('p1', cursor: 'cursor-1');
    expect(likes.users.single.username, 'bob_1');
    expect(likes.users.single.isPrivate, isTrue);
    expect(likes.users.single.canViewContent, isFalse);
    expect(likes.nextCursor, 'cursor-2');
    expect(calls.last.url.queryParameters['cursor'], 'cursor-1');
    await api.followRequests();
    await api.respondFollowRequest('bob', accept: true);
    await api.respondFollowRequest('bob', accept: false);
    expect(
        calls.any((r) =>
            r.method == 'POST' &&
            r.url.path == '/v1/follow-requests/bob' &&
            r.headers['Authorization'] == 'Bearer a'),
        isTrue);
    expect(
        calls.any((r) =>
            r.method == 'DELETE' &&
            r.url.path == '/v1/follow-requests/bob' &&
            r.headers['Authorization'] == 'Bearer a'),
        isTrue);
  });

  testWidgets('profile follows and edits profile', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    var following = false;
    var isPrivate = false;
    var myDisplayName = 'Me';
    final calls = <http.Request>[];
    Map<String, dynamic> profile({
      required String username,
      required String displayName,
      required bool isMe,
    }) =>
        {
          'user_id': isMe ? 'me' : 'other',
          'username': username,
          'display_name': displayName,
          'bio': 'Hello',
          'follower_count': following ? 1 : 0,
          'following_count': 0,
          'post_count': 0,
          'is_following': following,
          'is_me': isMe,
          'is_private': isMe ? isPrivate : false,
        };
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/profiles/alice/follow' && r.method == 'POST') {
          following = true;
          return http.Response('', 204);
        }
        if (path == '/v1/profiles/alice') {
          return http.Response(
              jsonEncode(profile(
                  username: 'alice', displayName: 'Alice A', isMe: false)),
              200);
        }
        if (path == '/v1/profiles/alice/posts' ||
            path == '/v1/profiles/me_user/posts') {
          return http.Response('{"posts":[]}', 200);
        }
        if (path == '/v1/me' && r.method == 'GET') {
          return http.Response(
              jsonEncode(
                   profile(username: 'me_user', displayName: myDisplayName, isMe: true)),
              200);
        }
        if (path == '/v1/me' && r.method == 'PATCH') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          myDisplayName = body['display_name'] as String;
          isPrivate = body['is_private'] as bool;
          return http.Response(
              jsonEncode(profile(
                  username: body['username'] as String,
                  displayName: body['display_name'] as String,
                  isMe: true)),
              200);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: ProfileScreen(
        api: api,
        username: 'alice',
        onSessionExpired: () {},
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('@alice'), findsWidgets);
    await t.tap(find.text('Follow'));
    await t.pumpAndSettle();
    expect(find.text('Following'), findsNWidgets(2));
    expect(find.text('1'), findsOneWidget);

    await t.pumpWidget(CupertinoApp(
      home: ProfileScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.text('Me'), findsOneWidget);
    await t.tap(find.text('Edit profile'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('profile-display-name')), 'New Name');
    await t.tap(find.byKey(const ValueKey('private-account')));
    await t.pump();
    await t.ensureVisible(find.byKey(const ValueKey('save-profile')));
    await t.tap(find.byKey(const ValueKey('save-profile')));
    await t.pumpAndSettle();
    expect(find.text('New Name'), findsOneWidget);
    expect(isPrivate, isTrue);
    final patch = calls.where((r) => r.method == 'PATCH').single;
    expect(jsonDecode(patch.body), containsPair('display_name', 'New Name'));
    expect(jsonDecode(patch.body), containsPair('is_private', true));
  });

  testWidgets('private profile requests access and hides posts', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    var requested = false;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        if (r.url.path == '/v1/profiles/alice' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'user_id': 'alice',
                'username': 'alice',
                'display_name': 'Alice',
                'bio': '',
                'follower_count': 1,
                'following_count': 0,
                'post_count': 2,
                'is_following': false,
                'is_me': false,
                'is_private': true,
                'follow_requested': requested,
                'can_view_content': false,
              }),
              200);
        }
        if (r.url.path == '/v1/profiles/alice/follow' &&
            r.method == 'POST') {
          requested = true;
          return http.Response('', 204);
        }
        if (r.url.path == '/v1/profiles/alice/follow' &&
            r.method == 'DELETE') {
          requested = false;
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));
    await t.pumpWidget(CupertinoApp(
      home: ProfileScreen(
          api: api, username: 'alice', onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.text('This account is private. Follow to request access.'),
        findsOneWidget);
    expect(find.text('Follow'), findsOneWidget);
    expect(calls.where((r) => r.url.path == '/v1/profiles/alice/posts'),
        isEmpty);

    await t.tap(find.text('Follow'));
    await t.pumpAndSettle();
    expect(find.text('Requested'), findsOneWidget);
    expect(calls.any((r) => r.url.path == '/v1/profiles/alice/posts'), isFalse);

    await t.tap(find.text('Requested'));
    await t.pumpAndSettle();
    expect(find.text('Follow'), findsOneWidget);
    expect(
        calls.any((r) =>
            r.method == 'DELETE' &&
            r.url.path == '/v1/profiles/alice/follow'),
        isTrue);
  });

  testWidgets('post detail edits caption, opens likers and streams photo', (t) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    var caption = 'old caption';
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    Map<String, dynamic> post() => {
          'id': 'p1',
          'caption': caption,
          'image_url': '/v1/posts/p1/image',
          'created_at': '2026-12-22T10:00:00Z',
          'author': {
            'user_id': 'me',
            'username': 'me_user',
            'display_name': 'Me',
            'is_me': true,
          },
          'like_count': 1,
          'comment_count': 0,
          'liked': false,
          'bookmarked': false,
        };
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/posts/p1' && r.method == 'GET') {
          return http.Response(jsonEncode(post()), 200);
        }
        if (path == '/v1/posts/p1' && r.method == 'PATCH') {
          caption = (jsonDecode(r.body) as Map<String, dynamic>)['caption']
              as String;
          return http.Response(jsonEncode(post()), 200);
        }
        if (path == '/v1/posts/p1/image') {
          return http.Response.bytes(png, 200,
              headers: {'content-type': 'image/png'});
        }
        if (path == '/v1/me' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'user_id': 'me',
                'username': 'me_user',
                'display_name': 'Me',
                'follower_count': 0,
                'following_count': 0,
                'post_count': 1,
                'is_following': false,
                'is_me': true,
              }),
              200);
        }
        if (path == '/v1/posts/p1/likes') {
          return http.Response(
              jsonEncode({
                'users': [
                  {
                    'user_id': 'bob',
                    'username': 'bob_1',
                    'display_name': 'Bob',
                    'follower_count': 0,
                    'following_count': 0,
                    'post_count': 0,
                    'is_following': false,
                    'is_me': false,
                  }
                ],
              }),
              200);
        }
        return http.Response('{}', 404);
      }),
    ));
    await t.pumpWidget(CupertinoApp(
      home: PostDetailScreen(
          api: api, postId: 'p1', onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.textContaining('old caption'), findsOneWidget);
    final imageRequest =
        calls.lastWhere((r) => r.url.path == '/v1/posts/p1/image');
    expect(imageRequest.headers['Authorization'], 'Bearer a');

    expect(calls.any((r) => r.url.path == '/v1/me'), isFalse);

    await t.tap(find.byKey(const ValueKey('post-menu-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('post-action-edit')));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('edit-caption')), 'new caption');
    await t.tap(find.text('Save caption'));
    await t.pumpAndSettle();
    expect(find.textContaining('new caption'), findsOneWidget);
    expect(find.textContaining('old caption'), findsNothing);
    final patch = calls.lastWhere(
        (r) => r.method == 'PATCH' && r.url.path == '/v1/posts/p1');
    expect(jsonDecode(patch.body), {'caption': 'new caption'});

    await t.ensureVisible(find.textContaining('View likes'));
    await t.tap(find.textContaining('View likes'));
    await t.pumpAndSettle();
    expect(find.text('@bob_1'), findsOneWidget);
    expect(calls.any((r) => r.url.path == '/v1/posts/p1/likes' &&
        r.headers['Authorization'] == 'Bearer a'), isTrue);
  });

  testWidgets('follow requests accept and decline', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        if (r.url.path == '/v1/follow-requests' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'users': [
                  {
                    'user_id': 'bob',
                    'username': 'bob_1',
                    'display_name': 'Bob',
                    'follower_count': 0,
                    'following_count': 0,
                    'post_count': 0,
                    'is_following': false,
                    'is_me': false,
                  },
                  {
                    'user_id': 'carol',
                    'username': 'carol_1',
                    'display_name': 'Carol',
                    'follower_count': 0,
                    'following_count': 0,
                    'post_count': 0,
                    'is_following': false,
                    'is_me': false,
                  },
                ],
              }),
              200);
        }
        if (r.url.path.startsWith('/v1/follow-requests/') &&
            (r.method == 'POST' || r.method == 'DELETE')) {
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));
    await t.pumpWidget(CupertinoApp(
      home: PeopleScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.text('@bob_1'), findsOneWidget);
    expect(find.text('@carol_1'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('accept-request-bob_1')));
    await t.pumpAndSettle();
    expect(find.text('@bob_1'), findsNothing);
    expect(find.text('@carol_1'), findsOneWidget);
    expect(
        calls.any((r) =>
            r.method == 'POST' &&
            r.url.path == '/v1/follow-requests/bob'),
        isTrue);

    await t.tap(find.byKey(const ValueKey('decline-request-carol_1')));
    await t.pumpAndSettle();
    expect(find.text('@carol_1'), findsNothing);
    expect(find.text('No pending follow requests.'), findsOneWidget);
    expect(
        calls.any((r) =>
            r.method == 'DELETE' &&
            r.url.path == '/v1/follow-requests/carol'),
        isTrue);
  });

  testWidgets('feed likes and comments on a post', (t) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    var liked = false;
    var comments = <Map<String, dynamic>>[
      {
        'id': 'c1',
        'post_id': 'p1',
        'body': 'first!',
        'created_at': '2026-12-22T10:05:00Z',
        'author': {
          'user_id': 'u2',
          'username': 'bob',
          'display_name': 'Bob'
        },
        'is_mine': false,
      }
    ];
    Map<String, dynamic> post() => {
          'id': 'p1',
          'caption': 'hello',
          'image_url': 'https://media.test/a.png',
          'created_at': '2026-12-22T10:00:00Z',
          'author': {
            'user_id': 'u1',
            'username': 'alice',
            'display_name': 'Alice'
          },
          'like_count': liked ? 3 : 2,
          'comment_count': comments.length,
          'liked': liked,
        };
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/feed') {
          return http.Response(jsonEncode({'posts': [post()]}), 200);
        }
        if (path == '/v1/posts/p1/like' && r.method == 'POST') {
          liked = true;
          return http.Response('', 204);
        }
        if (path == '/v1/posts/p1/like' && r.method == 'DELETE') {
          liked = false;
          return http.Response('', 204);
        }
        if (path == '/v1/posts/p1/comments' && r.method == 'GET') {
          return http.Response(jsonEncode({'comments': comments}), 200);
        }
        if (path == '/v1/posts/p1/comments' && r.method == 'POST') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          final created = {
            'id': 'c2',
            'post_id': 'p1',
            'body': body['body'],
            'created_at': '2026-12-22T10:06:00Z',
            'author': {
              'user_id': 'me',
              'username': 'me_user',
              'display_name': 'Me'
            },
            'is_mine': true,
          };
          comments.add(created);
          return http.Response(jsonEncode(created), 201);
        }
        if (path == '/v1/comments/c2' && r.method == 'DELETE') {
          comments.removeWhere((c) => c['id'] == 'c2');
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('like-p1')));
    await t.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    expect(calls.any((r) => r.method == 'POST' && r.url.path == '/v1/posts/p1/like'),
        isTrue);

    await t.tap(find.byKey(const ValueKey('like-p1')));
    await t.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(
        calls.any((r) => r.method == 'DELETE' && r.url.path == '/v1/posts/p1/like'),
        isTrue);

    await t.tap(find.byKey(const ValueKey('comments-p1')));
    await t.pumpAndSettle();
    expect(find.byType(CommentsScreen), findsOneWidget);
    expect(find.text('first!'), findsOneWidget);

    await t.enterText(find.byKey(const ValueKey('comment-input')), 'hello');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('send-comment')));
    await t.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
    final add = calls.lastWhere((r) =>
        r.method == 'POST' && r.url.path == '/v1/posts/p1/comments');
    expect(jsonDecode(add.body), {'body': 'hello'});

    await t.tap(find.byKey(const ValueKey('delete-comment-c2')));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(find.text('hello'), findsNothing);
    expect(find.text('first!'), findsOneWidget);

    Navigator.of(t.element(find.byType(CommentsScreen))).pop();
    await t.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('discover searches users and follows them', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    var following = false;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/search/users') {
          return http.Response(
              jsonEncode({
                'users': [
                  {
                    'user_id': 'other',
                    'username': 'alice_1',
                    'display_name': 'Alice',
                    'bio': 'Hello',
                    'follower_count': following ? 1 : 0,
                    'following_count': 0,
                    'post_count': 0,
                    'is_following': following,
                    'is_me': false,
                  },
                  {
                    'user_id': 'me',
                    'username': 'me_user',
                    'display_name': 'Me',
                    'bio': '',
                    'follower_count': 0,
                    'following_count': 0,
                    'post_count': 0,
                    'is_following': false,
                    'is_me': true,
                  },
                ],
                'next_cursor': '',
              }),
              200);
        }
        if (path == '/v1/profiles/alice_1/follow' && r.method == 'POST') {
          following = true;
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));
    var followChanges = 0;
    await t.pumpWidget(CupertinoApp(
      home: DiscoverScreen(
        api: api,
        onSessionExpired: () {},
        onFollowChanged: () => followChanges++,
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('Find people to follow'), findsOneWidget);

    await t.enterText(find.byKey(const ValueKey('discover-search')), 'ali');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    final searchCall =
        calls.lastWhere((r) => r.url.path == '/v1/search/users');
    expect(searchCall.url.queryParameters['q'], 'ali');
    expect(find.text('@alice_1'), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-follow-alice_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-follow-me_user')), findsNothing);

    await t.tap(find.byKey(const ValueKey('discover-follow-alice_1')));
    await t.pumpAndSettle();
    expect(find.text('Following'), findsOneWidget);
    expect(find.text('1 follower'), findsOneWidget);
    expect(
        calls.any((r) =>
            r.method == 'POST' && r.url.path == '/v1/profiles/alice_1/follow'),
        isTrue);
    expect(followChanges, 1);
  });

  testWidgets('create post picks an image and shares it', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    http.Request? upload;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        upload = r;
        return http.Response(
            '{"id":"p1","caption":"Sunset","image_url":"https://media.test/a.png","created_at":"2026-12-22T10:00:00Z","author":{"user_id":"u1","username":"alice","display_name":"Alice"}}',
            201);
      }),
    ));
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    var posted = 0;
    await t.pumpWidget(CupertinoApp(
      home: CreatePostScreen(
        api: api,
        onPosted: () => posted++,
        onSessionExpired: () {},
        pickImage: () async => PickedImage(Uint8List.fromList(png), 'test.png'),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('Choose photo'));
    await t.pumpAndSettle();
    expect(find.text('Change photo'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('caption')), 'Sunset');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('share-post')));
    await t.pumpAndSettle();
    expect(posted, 1);
    expect(upload, isNotNull);
    expect(upload!.url.path, '/v1/posts');
    expect(upload!.headers['Authorization'], 'Bearer a');
    final body = latin1.decode(upload!.bodyBytes, allowInvalid: true);
    expect(body, contains('Sunset'));
    expect(body, contains('test.png'));
  });

  testWidgets('notifications render, mark one and all read', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final readBodies = <String>[];
    var readAll = false;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        final path = r.url.path;
        if (path == '/v1/notifications' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'notifications': [
                  {
                    'id': 'n1',
                    'type': 'like',
                    'actor': {
                      'user_id': 'u1',
                      'username': 'alice_1',
                      'display_name': 'Alice'
                    },
                    'post': {
                      'id': 'p1',
                      'image_url': '',
                      'caption': 'Sunset'
                    },
                    'read': readAll,
                    'created_at': '2026-12-22T10:00:00Z',
                  },
                  {
                    'id': 'n2',
                    'type': 'comment',
                    'actor': {
                      'user_id': 'u1',
                      'username': 'alice_1',
                      'display_name': 'Alice'
                    },
                    'post': {
                      'id': 'p1',
                      'image_url': '',
                      'caption': 'Sunset'
                    },
                    'comment_preview': 'nice shot',
                    'read': readAll,
                    'created_at': '2026-12-22T09:00:00Z',
                  },
                  {
                    'id': 'n3',
                    'type': 'follow',
                    'actor': {
                      'user_id': 'u2',
                      'username': 'bob_1',
                      'display_name': 'Bob'
                    },
                    'read': readAll,
                    'created_at': '2026-12-22T08:00:00Z',
                  },
                ],
              }),
              200);
        }
        if (path == '/v1/notifications/unread-count') {
          return http.Response(jsonEncode({'count': readAll ? 0 : 3}), 200);
        }
        if (path == '/v1/notifications/read' && r.method == 'POST') {
          final body = utf8.decode(r.bodyBytes);
          readBodies.add(body);
          if (body.contains('"id"')) {
            return http.Response('', 204);
          }
          readAll = true;
          return http.Response('', 204);
        }
        if (path == '/v1/profiles/bob_1') {
          return http.Response(
              jsonEncode({
                'user_id': 'u2',
                'username': 'bob_1',
                'display_name': 'Bob',
                'bio': '',
                'follower_count': 0,
                'following_count': 0,
                'post_count': 0,
                'is_following': false,
                'is_me': false,
              }),
              200);
        }
        if (path == '/v1/profiles/bob_1/posts') {
          return http.Response(jsonEncode({'posts': []}), 200);
        }
        return http.Response('{}', 404);
      }),
    ));
    final unreadChanges = <int>[];
    await t.pumpWidget(CupertinoApp(
      home: NotificationsScreen(
        api: api,
        onSessionExpired: () {},
        onUnreadChanged: unreadChanges.add,
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('Alice · liked your post'), findsOneWidget);
    expect(find.text('Alice · commented: “nice shot”'), findsOneWidget);
    expect(find.text('Bob · started following you'), findsOneWidget);
    expect(unreadChanges.last, 3);
    expect(find.byKey(const ValueKey('notifications-mark-all')), findsOneWidget);

    // Tapping a follow notification marks it read and opens the actor's profile.
    await t.tap(find.byKey(const ValueKey('notification-n3')));
    await t.pumpAndSettle();
    expect(readBodies.any((body) => body.contains('"n3"')), isTrue);
    expect(unreadChanges.last, 2);
    expect(find.text('Bob'), findsWidgets);

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('notifications-mark-all')));
    await t.pumpAndSettle();
    expect(readBodies.any((body) => body == '{}'), isTrue);
    expect(unreadChanges.last, 0);
    expect(find.byKey(const ValueKey('notifications-mark-all')), findsNothing);
  });

  testWidgets('feed switches between Following and Explore', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final paths = <String>[];
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        paths.add(r.url.path);
        if (r.url.path == '/v1/feed') {
          return http.Response(jsonEncode({'posts': []}), 200);
        }
        if (r.url.path == '/v1/explore') {
          return http.Response(
            jsonEncode({
              'posts': [
                {
                  'id': 'p2',
                  'caption': 'hello world',
                  'image_url': 'https://media.test/p2.png',
                  'created_at': '2026-12-22T10:00:00Z',
                  'author': {
                    'user_id': 'u2',
                    'username': 'bob_1',
                    'display_name': 'Bob',
                  },
                  'like_count': 0,
                  'comment_count': 0,
                  'liked': false,
                }
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(paths, contains('/v1/feed'));
    expect(find.text('Your feed is empty'), findsOneWidget);

    await t.tap(find.text('Explore'));
    await t.pumpAndSettle();
    expect(paths, contains('/v1/explore'));
    expect(find.textContaining('hello world'), findsOneWidget);
  });

  testWidgets('feed empty state links to Discover', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    var opened = false;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        if (r.url.path == '/v1/feed') {
          return http.Response('{"posts":[]}', 200);
        }
        return http.Response('{}', 404);
      }),
    ));
    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(
        api: api,
        onSessionExpired: () {},
        onOpenDiscover: () => opened = true,
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('Your feed is empty'), findsOneWidget);
    expect(find.byKey(const ValueKey('empty-refresh')), findsNothing);
    await t.tap(find.byKey(const ValueKey('empty-find-people')));
    await t.pump();
    expect(opened, isTrue);
  });

  test('messaging endpoints are authenticated, paginated, and validate input',
      () async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    Map<String, dynamic> conversation() => {
          'id': 'c1',
          'user': {
            'user_id': 'bob',
            'username': 'bob_1',
            'display_name': 'Bob',
            'avatar_url': '',
          },
          'last_message': {
            'id': 'm1',
            'body': 'hello',
            'sender_id': 'bob',
            'is_mine': false,
            'read': false,
            'created_at': '2026-12-22T10:00:00Z',
          },
          'unread_count': 2,
          'created_at': '2026-12-22T09:00:00Z',
          'updated_at': '2026-12-22T10:00:00Z',
        };
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/conversations' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'conversations': [conversation()],
                if (r.url.queryParameters['cursor'] == null)
                  'next_cursor': 'next',
              }),
              200);
        }
        if (path == '/v1/conversations/unread-count') {
          return http.Response('{"count":3}', 200);
        }
        if (path == '/v1/conversations' && r.method == 'POST') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          if (body['username'] == 'me') {
            return http.Response('{"error":"cannot_message_self"}', 400);
          }
          return http.Response(jsonEncode(conversation()), 200);
        }
        if (path == '/v1/conversations/c1' && r.method == 'GET') {
          return http.Response(jsonEncode(conversation()), 200);
        }
        if (path == '/v1/conversations/c1/messages' && r.method == 'GET') {
          final cursor = r.url.queryParameters['cursor'];
          return http.Response(
              jsonEncode({
                'messages': [
                  {
                    'id': 'm2',
                    'conversation_id': 'c1',
                    'sender_id': 'me',
                    'body': 'my reply',
                    'read': true,
                    'is_mine': true,
                    'created_at': '2026-12-22T10:01:00Z',
                  },
                  {
                    'id': 'm1',
                    'conversation_id': 'c1',
                    'sender_id': 'bob',
                    'body': 'hello',
                    'read': cursor != null,
                    'is_mine': false,
                    'created_at': '2026-12-22T10:00:00Z',
                  },
                ],
                if (cursor == null) 'next_cursor': 'older',
              }),
              200);
        }
        if (path == '/v1/conversations/c1/messages' && r.method == 'POST') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          if (body['body'] == 'bad') {
            return http.Response('{"error":"invalid_message"}', 400);
          }
          return http.Response(
              jsonEncode({
                'id': 'm3',
                'conversation_id': 'c1',
                'sender_id': 'me',
                'body': body['body'],
                'read': false,
                'is_mine': true,
                'created_at': '2026-12-22T10:02:00Z',
              }),
              201);
        }
        if (path == '/v1/conversations/c1/read' && r.method == 'POST') {
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    final first = await api.conversations();
    final item = first.conversations.single;
    expect(item.peerUsername, 'bob_1');
    expect(item.peerDisplayName, 'Bob');
    expect(item.lastMessage!.body, 'hello');
    expect(item.lastMessage!.isMine, isFalse);
    expect(item.unreadCount, 2);
    expect(first.nextCursor, 'next');

    final second = await api.conversations(cursor: 'next');
    expect(calls.last.url.queryParameters['cursor'], 'next');
    expect(second.nextCursor, isNull);
    expect(await api.unreadMessages(), 3);

    final created = await api.createConversation(' bob_1 ');
    expect(created.id, 'c1');
    final createCall = calls.lastWhere(
        (r) => r.method == 'POST' && r.url.path == '/v1/conversations');
    expect(jsonDecode(createCall.body), {'username': 'bob_1'});

    final fetched = await api.conversation('c1');
    expect(fetched.id, 'c1');
    final page = await api.messages('c1');
    expect(page.messages.first.body, 'my reply');
    expect(page.messages.first.isMine, isTrue);
    expect(page.messages.first.read, isTrue);
    expect(page.messages.last.body, 'hello');
    expect(page.nextCursor, 'older');

    final older = await api.messages('c1', cursor: 'older');
    expect(calls.last.url.queryParameters['cursor'], 'older');
    expect(older.messages.last.read, isTrue);
    expect(older.nextCursor, isNull);

    final sent = await api.sendMessage('c1', 'see you');
    expect(sent.body, 'see you');
    expect(sent.isMine, isTrue);
    final sendCall = calls.lastWhere((r) =>
        r.method == 'POST' && r.url.path == '/v1/conversations/c1/messages');
    expect(jsonDecode(sendCall.body), {'body': 'see you'});

    await api.markConversationRead('c1');
    expect(calls.last.method, 'POST');
    expect(calls.last.url.path, '/v1/conversations/c1/read');
    expect(
        calls.every((r) => r.headers['Authorization'] == 'Bearer a'), isTrue);

    await expectLater(
      api.createConversation('me'),
      throwsA(isA<SocialException>().having(
          (e) => e.message, 'message', 'You cannot message yourself.')),
    );
    await expectLater(
      api.sendMessage('c1', 'bad'),
      throwsA(isA<SocialException>().having(
          (e) => e.message, 'message', 'Message must be 1–2,000 characters.')),
    );
  });

  testWidgets('messages inbox opens a chat, paginates, marks read and sends',
      (t) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    var unread = 1;
    var readCalls = 0;
    final messages = <Map<String, dynamic>>[
      {
        'id': 'm1',
        'conversation_id': 'c1',
        'sender_id': 'bob',
        'body': 'older hello',
        'read': true,
        'is_mine': false,
        'created_at': '2026-12-22T09:00:00Z',
      },
      {
        'id': 'm2',
        'conversation_id': 'c1',
        'sender_id': 'me',
        'body': 'hi bob',
        'read': true,
        'is_mine': true,
        'created_at': '2026-12-22T09:01:00Z',
      },
      {
        'id': 'm3',
        'conversation_id': 'c1',
        'sender_id': 'bob',
        'body': 'hey there',
        'read': false,
        'is_mine': false,
        'created_at': '2026-12-22T09:02:00Z',
      },
    ];
    Map<String, dynamic> conversation() {
      final last = messages.last;
      return {
        'id': 'c1',
        'user': {
          'user_id': 'bob',
          'username': 'bob_1',
          'display_name': 'Bob',
          'avatar_url': '',
        },
        'last_message': {
          'id': last['id'],
          'body': last['body'],
          'sender_id': last['sender_id'],
          'is_mine': last['is_mine'],
          'read': last['read'],
          'created_at': last['created_at'],
        },
        'unread_count': unread,
        'created_at': '2026-12-22T09:00:00Z',
        'updated_at': last['created_at'],
      };
    }

    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/conversations' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'conversations': [conversation()],
              }),
              200);
        }
        if (path == '/v1/conversations/c1' && r.method == 'GET') {
          return http.Response(jsonEncode(conversation()), 200);
        }
        if (path == '/v1/conversations/c1/messages' && r.method == 'GET') {
          final cursor = r.url.queryParameters['cursor'];
          if (cursor == 'older') {
            return http.Response(
                jsonEncode({
                  'messages': [messages.first],
                }),
                200);
          }
          return http.Response(
              jsonEncode({
                'messages': messages.reversed.take(2).toList(),
                if (messages.length > 2) 'next_cursor': 'older',
              }),
              200);
        }
        if (path == '/v1/conversations/c1/messages' && r.method == 'POST') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          final created = {
            'id': 'm4',
            'conversation_id': 'c1',
            'sender_id': 'me',
            'body': body['body'],
            'read': false,
            'is_mine': true,
            'created_at': '2026-12-22T09:03:00Z',
          };
          messages.add(created);
          return http.Response(jsonEncode(created), 201);
        }
        if (path == '/v1/conversations/c1/read' && r.method == 'POST') {
          unread = 0;
          readCalls++;
          for (final message in messages) {
            if (message['is_mine'] == false) message['read'] = true;
          }
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: MessagesScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('hey there'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('conversation-unread-c1')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('conversation-unread-c1')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    await t.tap(find.byKey(const ValueKey('conversation-c1')));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('hey there'), findsOneWidget);
    expect(find.text('hi bob'), findsOneWidget);
    expect(find.text('older hello'), findsNothing);
    expect(readCalls, 1);
    expect(
      calls.any((r) =>
          r.method == 'POST' &&
          r.url.path == '/v1/conversations/c1/read' &&
          r.headers['Authorization'] == 'Bearer a'),
      isTrue,
    );

    await t.tap(find.byKey(const ValueKey('load-earlier-messages')));
    await t.pumpAndSettle();
    expect(find.text('older hello'), findsOneWidget);
    expect(find.byKey(const ValueKey('load-earlier-messages')), findsNothing);

    await t.enterText(find.byKey(const ValueKey('message-input')), 'see you');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('send-message')));
    await t.pumpAndSettle();
    expect(find.text('see you'), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
    final sendCall = calls.lastWhere((r) =>
        r.method == 'POST' && r.url.path == '/v1/conversations/c1/messages');
    expect(jsonDecode(sendCall.body), {'body': 'see you'});

    Navigator.of(t.element(find.byType(ChatScreen))).pop();
    await t.pumpAndSettle();
    expect(find.byType(MessagesScreen), findsOneWidget);
    expect(find.text('You: see you'), findsOneWidget);
    expect(find.byKey(const ValueKey('conversation-unread-c1')), findsNothing);
    expect(
        calls.every((r) => r.headers['Authorization'] == 'Bearer a'), isTrue);
    await t.pumpWidget(const CupertinoApp(home: SizedBox()));
  });

  testWidgets('inbox starts a new conversation by username', (t) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    final conversation = {
      'id': 'c9',
      'user': {
        'user_id': 'bob',
        'username': 'bob_1',
        'display_name': 'Bob',
        'avatar_url': '',
      },
      'unread_count': 0,
      'created_at': '2026-12-22T11:00:00Z',
      'updated_at': '2026-12-22T11:00:00Z',
    };
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/conversations' && r.method == 'GET') {
          return http.Response('{"conversations":[]}', 200);
        }
        if (path == '/v1/conversations' && r.method == 'POST') {
          return http.Response(jsonEncode(conversation), 200);
        }
        if (path == '/v1/conversations/c9' && r.method == 'GET') {
          return http.Response(jsonEncode(conversation), 200);
        }
        if (path == '/v1/conversations/c9/messages' && r.method == 'GET') {
          return http.Response('{"messages":[]}', 200);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: MessagesScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();
    expect(find.text('No messages yet'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('new-message')));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('new-message-username')), '@bob_1');
    await t.pump();
    await t.tap(find.text('Chat'));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('Bob'), findsWidgets);
    expect(find.text('Say hello to @bob_1.'), findsOneWidget);
    final createCall = calls.lastWhere(
        (r) => r.method == 'POST' && r.url.path == '/v1/conversations');
    expect(jsonDecode(createCall.body), {'username': 'bob_1'});
    expect(createCall.headers['Authorization'], 'Bearer a');
    await t.pumpWidget(const CupertinoApp(home: SizedBox()));
  });

  testWidgets('feed messages button shows unread count and opens inbox',
      (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        if (r.url.path == '/v1/feed') {
          return http.Response('{"posts":[]}', 200);
        }
        if (r.url.path == '/v1/conversations/unread-count') {
          return http.Response('{"count":2}', 200);
        }
        if (r.url.path == '/v1/conversations') {
          return http.Response(
              jsonEncode({
                'conversations': [
                  {
                    'id': 'c1',
                    'user': {
                      'user_id': 'bob',
                      'username': 'bob_1',
                      'display_name': 'Bob',
                      'avatar_url': '',
                    },
                    'last_message': {
                      'id': 'm1',
                      'body': 'hey there',
                      'sender_id': 'bob',
                      'is_mine': false,
                      'read': false,
                      'created_at': '2026-12-22T09:02:00Z',
                    },
                    'unread_count': 2,
                    'created_at': '2026-12-22T09:00:00Z',
                    'updated_at': '2026-12-22T09:02:00Z',
                  }
                ],
              }),
              200);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: HomeShell(api: api.auth),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-create')), findsOneWidget);
    expect(find.byKey(const ValueKey('messages-badge')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('messages-badge')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await t.tap(find.byIcon(LucideIcons.message_circle));
    await t.pumpAndSettle();
    expect(find.byType(MessagesScreen), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);

    await t.tap(find.byIcon(LucideIcons.house));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('open-create')));
    await t.pumpAndSettle();
    expect(find.byType(CreatePostScreen), findsOneWidget);
  });

  test('post image cache deduplicates fetches and clears on logout', () async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    var imageHits = 0;
    final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        if (r.url.path == '/v1/posts/p1/image') {
          imageHits++;
          return http.Response.bytes(png, 200);
        }
        return http.Response('{}', 404);
      }),
    ));

    final results = await Future.wait([
      api.postImage('p1'),
      api.postImage('p1'),
    ]);
    expect(results[0], png);
    expect(results[1], png);
    expect(imageHits, 1);
    expect(api.cachedPostImage('p1'), png);

    // Subsequent read comes from memory cache with zero network hit.
    await api.postImage('p1');
    expect(imageHits, 1);

    api.clearImageCache();
    expect(api.cachedPostImage('p1'), isNull);
    await api.postImage('p1');
    expect(imageHits, 2);
  });

  testWidgets('double tap likes post and image viewer supports zoom',
      (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    var liked = false;
    final likeRequests = <String>[];
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        if (r.url.path == '/v1/posts/p1') {
          return http.Response(
            jsonEncode({
              'id': 'p1',
              'caption': 'sunset',
              'image_url': '/v1/posts/p1/image',
              'created_at': '2026-12-22T10:00:00Z',
              'author': {
                'user_id': 'alice',
                'username': 'alice_1',
                'display_name': 'Alice',
                'avatar_url': '',
              },
              'like_count': liked ? 1 : 0,
              'comment_count': 0,
              'liked': liked,
              'bookmarked': false,
            }),
            200,
          );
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
        if (r.url.path == '/v1/posts/p1/image') {
          return http.Response.bytes(pngBytes, 200);
        }
        if (r.url.path == '/v1/posts/p1/like' && r.method == 'POST') {
          liked = true;
          likeRequests.add('POST');
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: PostDetailScreen(
        api: api,
        postId: 'p1',
        onSessionExpired: () {},
      ),
    ));
    await t.pumpAndSettle();

    // Double-tap likes the post and runs the flying heart animation.
    final imageFinder = find.byKey(const ValueKey('open-post-p1'));
    await t.tap(imageFinder);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(imageFinder);
    await t.pumpAndSettle(const Duration(milliseconds: 800));
    expect(likeRequests, ['POST']);
    expect(find.text('1'), findsOneWidget);

    // Single tap in PostDetailScreen opens full-screen pinch-to-zoom viewer.
    await t.tap(imageFinder);
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewerScreen), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('close-image-viewer')));
    await t.pumpAndSettle();
    expect(find.byType(ImageViewerScreen), findsNothing);
  });

  testWidgets('share sheet selects following user and updates share count',
      (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    Map<String, dynamic>? shareBody;
    var followCalls = 0;
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        if (r.url.path == '/v1/feed') {
          return http.Response(
            jsonEncode({
              'posts': [
                {
                  'id': 'p1',
                  'caption': 'sunset',
                  'image_url': '/v1/posts/p1/image',
                  'created_at': '2026-12-22T10:00:00Z',
                  'author': {
                    'user_id': 'alice',
                    'username': 'alice_1',
                    'display_name': 'Alice',
                    'is_following': false,
                    'is_me': false,
                  },
                  'like_count': 3,
                  'comment_count': 0,
                  'share_count': 1,
                  'liked': false,
                  'bookmarked': false,
                }
              ],
            }),
            200,
          );
        }
        if (r.url.path == '/v1/me') {
          return http.Response(
            jsonEncode({
              'user_id': 'me',
              'username': 'me_user',
              'display_name': 'Me',
              'bio': '',
              'follower_count': 0,
              'following_count': 1,
              'post_count': 0,
              'is_following': false,
              'is_me': true,
            }),
            200,
          );
        }
        if (r.url.path == '/v1/profiles/me_user/following') {
          return http.Response(
            jsonEncode({
              'users': [
                {
                  'user_id': 'bob',
                  'username': 'bob_1',
                  'display_name': 'Bob',
                  'bio': '',
                  'follower_count': 1,
                  'following_count': 0,
                  'post_count': 0,
                  'is_following': true,
                  'is_me': false,
                }
              ],
            }),
            200,
          );
        }
        if (r.url.path == '/v1/profiles/alice_1/follow' && r.method == 'POST') {
          followCalls++;
          return http.Response('', 204);
        }
        if (r.url.path == '/v1/profiles/alice_1' && r.method == 'GET') {
          return http.Response(
            jsonEncode({
              'user_id': 'alice',
              'username': 'alice_1',
              'display_name': 'Alice',
              'bio': '',
              'follower_count': 1,
              'following_count': 0,
              'post_count': 1,
              'is_following': true,
              'follow_requested': false,
              'is_me': false,
            }),
            200,
          );
        }
        if (r.url.path == '/v1/posts/p1/likes') {
          return http.Response(
            jsonEncode({
              'users': [
                {
                  'user_id': 'bob',
                  'username': 'bob_1',
                  'display_name': 'Bob',
                  'bio': '',
                  'follower_count': 0,
                  'following_count': 0,
                  'post_count': 0,
                  'is_following': true,
                  'is_me': false,
                }
              ],
            }),
            200,
          );
        }
        if (r.url.path == '/v1/posts/p1/image') {
          return http.Response.bytes(pngBytes, 200);
        }
        if (r.url.path == '/v1/posts/p1/share' && r.method == 'POST') {
          shareBody = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'share_url': 'https://example.test/p/tok123',
              'share_count': 2,
              'private': false,
              'conversation_id': 'c1',
              'message_id': 'm1',
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: FeedScreen(api: api, onSessionExpired: () {}),
    ));
    await t.pumpAndSettle();

    // Inline Follow button works directly from the post header.
    expect(find.byKey(const ValueKey('follow-author-p1')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('follow-author-p1')));
    await t.pumpAndSettle();
    expect(followCalls, 1);
    expect(find.byKey(const ValueKey('follow-author-p1')), findsNothing);

    // Tapping the like count opens the Likes sheet (not PostDetailScreen).
    await t.ensureVisible(find.byKey(const ValueKey('like-count-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('like-count-p1')));
    await t.pumpAndSettle();
    expect(find.byType(PeopleScreen), findsOneWidget);
    expect(find.byType(PostDetailScreen), findsNothing);
    Navigator.of(t.element(find.byType(PeopleScreen))).pop();
    await t.pumpAndSettle();

    // Share sheet lists Following users and sends directly to selected user.
    await t.ensureVisible(find.byKey(const ValueKey('share-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('share-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('share-user-bob_1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('share-send-button')));
    await t.pumpAndSettle();

    expect(shareBody, {'channel': 'message', 'recipient_username': 'bob_1'});
    expect(find.text('2'), findsOneWidget);
  });

  test('post displayAspectRatio clamps extreme ratios like Instagram', () {
    PostItem make(int w, int h) => PostItem(
          id: 'p',
          caption: '',
          imageUrl: '',
          imageWidth: w,
          imageHeight: h,
          authorUserId: 'u',
          authorUsername: 'u',
          authorDisplayName: 'U',
        );
    expect(make(0, 0).displayAspectRatio, 1.0);
    expect(make(1000, 1000).displayAspectRatio, 1.0);
    expect(make(1080, 1350).displayAspectRatio, closeTo(0.8, 0.001));
    expect(make(500, 2000).displayAspectRatio, 0.8); // clamped portrait
    expect(make(1600, 1200).displayAspectRatio, closeTo(1.333, 0.001));
    expect(make(3000, 1000).displayAspectRatio, 1.91); // clamped landscape
  });

  testWidgets('profile message button starts a conversation', (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    final calls = <http.Request>[];
    final conversation = {
      'id': 'c2',
      'user': {
        'user_id': 'alice',
        'username': 'alice_1',
        'display_name': 'Alice',
        'avatar_url': '',
      },
      'unread_count': 0,
      'created_at': '2026-12-22T11:00:00Z',
      'updated_at': '2026-12-22T11:00:00Z',
    };
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        calls.add(r);
        final path = r.url.path;
        if (path == '/v1/profiles/alice_1' && r.method == 'GET') {
          return http.Response(
              jsonEncode({
                'user_id': 'alice',
                'username': 'alice_1',
                'display_name': 'Alice',
                'bio': '',
                'follower_count': 0,
                'following_count': 0,
                'post_count': 0,
                'is_following': false,
                'is_me': false,
                'is_private': false,
                'can_view_content': true,
              }),
              200);
        }
        if (path == '/v1/profiles/alice_1/posts') {
          return http.Response('{"posts":[]}', 200);
        }
        if (path == '/v1/conversations' && r.method == 'POST') {
          return http.Response(jsonEncode(conversation), 200);
        }
        if (path == '/v1/conversations/c2' && r.method == 'GET') {
          return http.Response(jsonEncode(conversation), 200);
        }
        if (path == '/v1/conversations/c2/messages' && r.method == 'GET') {
          return http.Response('{"messages":[]}', 200);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: ProfileScreen(
        api: api,
        username: 'alice_1',
        onSessionExpired: () {},
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-profile')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('message-profile')));
    await t.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('Say hello to @alice_1.'), findsOneWidget);
    final createCall = calls.lastWhere(
        (r) => r.method == 'POST' && r.url.path == '/v1/conversations');
    expect(jsonDecode(createCall.body), {'username': 'alice_1'});
    expect(createCall.headers['Authorization'], 'Bearer a');
    await t.pumpWidget(const CupertinoApp(home: SizedBox()));
  });

  testWidgets('open chat polls for new messages and peer read receipts',
      (t) async {
    final store = MemoryStore()
      ..access = 'a'
      ..refresh = 'r';
    var readCalls = 0;
    final messages = <Map<String, dynamic>>[
      {
        'id': 'm1',
        'conversation_id': 'c1',
        'sender_id': 'me',
        'body': 'hello',
        'read': false,
        'is_mine': true,
        'created_at': '2026-12-22T09:00:00Z',
      },
    ];
    Map<String, dynamic> conversation() {
      final last = messages.last;
      return {
        'id': 'c1',
        'user': {
          'user_id': 'bob',
          'username': 'bob_1',
          'display_name': 'Bob',
          'avatar_url': '',
        },
        'last_message': {
          'id': last['id'],
          'body': last['body'],
          'sender_id': last['sender_id'],
          'is_mine': last['is_mine'],
          'read': last['read'],
          'created_at': last['created_at'],
        },
        'unread_count': 0,
        'created_at': '2026-12-22T09:00:00Z',
        'updated_at': last['created_at'],
      };
    }

    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: store,
      client: MockClient((r) async {
        final path = r.url.path;
        if (path == '/v1/conversations/c1' && r.method == 'GET') {
          return http.Response(jsonEncode(conversation()), 200);
        }
        if (path == '/v1/conversations/c1/messages' && r.method == 'GET') {
          return http.Response(
              jsonEncode({'messages': messages.reversed.toList()}), 200);
        }
        if (path == '/v1/conversations/c1/read' && r.method == 'POST') {
          readCalls++;
          for (final message in messages) {
            if (message['is_mine'] == false) message['read'] = true;
          }
          return http.Response('', 204);
        }
        return http.Response('{}', 404);
      }),
    ));

    await t.pumpWidget(CupertinoApp(
      home: ChatScreen(
        api: api,
        conversationId: 'c1',
        onSessionExpired: () {},
        pollInterval: const Duration(seconds: 1),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
    expect(readCalls, 0);

    messages[0]['read'] = true;
    messages.add({
      'id': 'm2',
      'conversation_id': 'c1',
      'sender_id': 'bob',
      'body': 'reply!',
      'read': false,
      'is_mine': false,
      'created_at': '2026-12-22T09:01:00Z',
    });
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('reply!'), findsOneWidget);
    expect(find.text('Read'), findsOneWidget);
    expect(readCalls, 1);

    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('reply!'), findsOneWidget);
    expect(readCalls, 1);
    await t.pumpWidget(const CupertinoApp(home: SizedBox()));
  });
}
