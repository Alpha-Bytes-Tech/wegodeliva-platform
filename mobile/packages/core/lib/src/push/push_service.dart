import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../logging/app_logger.dart';

/// Push notifications via Firebase Cloud Messaging (FCM only; CLAUDE.md §2).
///
/// The Firebase config file is never committed: CI writes `google-services.json` from a
/// secret (mobile/README.md). A build without it has no push, and [FirebasePushService.start]
/// then returns [NoopPushService] so the rest of the app is unaffected.
/// A push that arrived while the app was open (Android and iOS do not show those).
class PushMessage {
  const PushMessage({
    required this.title,
    required this.body,
    this.data = const {},
  });

  final String title;
  final String body;
  final Map<String, String> data;
}

abstract interface class PushService {
  /// False when this build has no push (no Firebase config, or an unsupported platform).
  bool get enabled;

  /// Asks for permission where the platform requires it (Android 13+, iOS) and returns the
  /// device's FCM token, or null when push is unavailable or the user said no.
  Future<String?> deviceToken();

  /// A new token for this install (FCM rotates them now and then).
  Stream<String> get tokenRefreshes;

  /// The `data` of each notification the user tapped, including the one that opened the app.
  Stream<Map<String, String>> get taps;

  /// Pushes that arrive while the app is in the foreground, for the app to show itself.
  Stream<PushMessage> get foreground;

  /// Invalidates this install's token, so pushes for the previous account stop (sign-out).
  Future<void> deleteToken();
}

class NoopPushService implements PushService {
  const NoopPushService();

  @override
  bool get enabled => false;

  @override
  Future<String?> deviceToken() async => null;

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Stream<Map<String, String>> get taps => const Stream.empty();

  @override
  Stream<PushMessage> get foreground => const Stream.empty();

  @override
  Future<void> deleteToken() async {}
}

class FirebasePushService implements PushService {
  FirebasePushService._(this._messaging, this._logger);

  final FirebaseMessaging _messaging;
  final AppLogger _logger;
  final _taps = StreamController<Map<String, String>>.broadcast();
  Map<String, String>? _launchTap;

  @override
  bool get enabled => true;

  /// Starts Firebase, or returns [NoopPushService] when the build has no Firebase config
  /// (local and CI builds without the secret) or the platform has no FCM support.
  static Future<PushService> start(AppLogger logger) async {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      return const NoopPushService();
    }
    try {
      await Firebase.initializeApp();
    } on Object catch (e) {
      logger.info('Push is off in this build (${e.runtimeType})');
      return const NoopPushService();
    }
    final service = FirebasePushService._(FirebaseMessaging.instance, logger);
    FirebaseMessaging.onMessageOpenedApp.listen(
      (message) => service._taps.add(message.data.map(_asStringEntry)),
    );
    final launch = await service._messaging.getInitialMessage();
    if (launch != null) service._launchTap = launch.data.map(_asStringEntry);
    return service;
  }

  static MapEntry<String, String> _asStringEntry(String key, Object? value) =>
      MapEntry(key, value?.toString() ?? '');

  @override
  Future<String?> deviceToken() async {
    try {
      final settings = await _messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return null;
      }
      // The token API, which the server's FCM HTTP v1 sends target. Its replacement
      // (registration by installation ID) is opt-in and needs server changes; move both together.
      // ignore: deprecated_member_use
      return await _messaging.getToken();
    } on Object catch (e) {
      // No Play services, no network, or FCM refused: carry on without push.
      _logger.warning('Could not get a push token (${e.runtimeType})');
      return null;
    }
  }

  @override
  // ignore: deprecated_member_use, see deviceToken
  Stream<String> get tokenRefreshes => _messaging.onTokenRefresh;

  @override
  Stream<Map<String, String>> get taps async* {
    final launch = _launchTap;
    if (launch != null) {
      _launchTap = null;
      yield launch;
    }
    yield* _taps.stream;
  }

  @override
  Stream<PushMessage> get foreground => FirebaseMessaging.onMessage
      .where((m) => m.notification != null)
      .map(
        (m) => PushMessage(
          title: m.notification?.title ?? '',
          body: m.notification?.body ?? '',
          data: m.data.map(_asStringEntry),
        ),
      );

  @override
  Future<void> deleteToken() async {
    try {
      // ignore: deprecated_member_use, see deviceToken
      await _messaging.deleteToken();
    } on Object catch (e) {
      _logger.warning('Could not delete the push token (${e.runtimeType})');
    }
  }
}
