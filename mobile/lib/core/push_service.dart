import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Best-effort init in background isolate.
  }
}

class PushNotificationPayload {
  const PushNotificationPayload({
    required this.title,
    required this.body,
    required this.type,
    this.action = 'new',
    this.messageId = '',
    this.data = const {},
  });

  final String title;
  final String body;
  final String type;
  final String action;
  final String messageId;
  final Map<String, dynamic> data;

  bool get isMessage => type == 'message';
  bool get isEdit => action == 'edit';
  bool get isDelete => action == 'delete';

  factory PushNotificationPayload.fromRemoteMessage(RemoteMessage message) {
    final type = (message.data['type'] ?? '').toString();
    final action = (message.data['action'] ?? 'new').toString();
    final messageId = (message.data['message_id'] ?? '').toString();
    final dataTitle = (message.data['title'] ?? '').toString();
    final dataBody = (message.data['body'] ?? '').toString();
    final title = message.notification?.title ??
        (dataTitle.isNotEmpty
            ? dataTitle
            : (type == 'message' ? 'New message' : 'Zino'));
    final body = message.notification?.body ??
        (dataBody.isNotEmpty
            ? dataBody
            : (type == 'message'
                ? 'Tap to open Messages'
                : 'Someone interacted with your account'));
    return PushNotificationPayload(
      title: title,
      body: body,
      type: type,
      action: action,
      messageId: messageId,
      data: message.data,
    );
  }
}

class PushService {
  PushService._();
  static final PushService instance = PushService._();
  static const MethodChannel _nativeChannel =
      MethodChannel('com.ankitchoudhary.socialapp/notifications');

  bool _initialized = false;
  String? _currentToken;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<RemoteMessage>? _openedSub;

  bool get isReady => _initialized;
  String? get currentToken => _currentToken;

  Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      _initialized = true;
    } catch (_) {
      // Widget tests or unconfigured builds run safely without Firebase.
      _initialized = false;
    }
  }

  Future<void> start({
    required Future<void> Function(String token, String platform)
        onTokenAvailable,
    required void Function(PushNotificationPayload payload)
        onForegroundMessage,
    required void Function(PushNotificationPayload payload)
        onNotificationOpened,
  }) async {
    if (!_initialized || kIsWeb) return;
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return;
      }
      final platform = Platform.isIOS ? 'ios' : 'android';
      // Standard FCM registration token used by our FCM HTTP v1 backend.
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        _currentToken = token;
        unawaited(onTokenAvailable(token, platform));
      }

      await _tokenSub?.cancel();
      // ignore: deprecated_member_use
      _tokenSub = messaging.onTokenRefresh.listen((newToken) {
        if (newToken.isEmpty) return;
        _currentToken = newToken;
        unawaited(onTokenAvailable(newToken, platform));
      });

      await _foregroundSub?.cancel();
      _foregroundSub = FirebaseMessaging.onMessage.listen((message) {
        onForegroundMessage(PushNotificationPayload.fromRemoteMessage(message));
      });

      await _openedSub?.cancel();
      _openedSub = FirebaseMessaging.onMessageOpenedApp.listen((message) {
        onNotificationOpened(
            PushNotificationPayload.fromRemoteMessage(message));
      });

      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        onNotificationOpened(
            PushNotificationPayload.fromRemoteMessage(initial));
      }

      if (Platform.isAndroid) {
        _nativeChannel.setMethodCallHandler((call) async {
          if (call.method == 'onNotificationTap' && call.arguments is Map) {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            final type = (args['type'] ?? 'message').toString();
            onNotificationOpened(PushNotificationPayload(
              title: '',
              body: '',
              type: type,
              data: args,
            ));
          }
        });
        try {
          final pending = await _nativeChannel
              .invokeMethod<Map<Object?, Object?>>('takePendingTap');
          if (pending != null) {
            final args = pending.map((k, v) => MapEntry('$k', v));
            onNotificationOpened(PushNotificationPayload(
              title: '',
              body: '',
              type: (args['type'] ?? 'message').toString(),
              data: args,
            ));
          }
        } catch (_) {
          // Ignore if native channel is unavailable in tests.
        }
      }
    } catch (_) {
      // Best-effort push setup.
    }
  }

  Future<void> stopListeners() async {
    if (!kIsWeb && Platform.isAndroid) {
      _nativeChannel.setMethodCallHandler(null);
    }
    await _tokenSub?.cancel();
    await _foregroundSub?.cancel();
    await _openedSub?.cancel();
    _tokenSub = null;
    _foregroundSub = null;
    _openedSub = null;
  }

  Future<String?> takeCurrentToken() async {
    final token = _currentToken;
    _currentToken = null;
    return token;
  }
}
