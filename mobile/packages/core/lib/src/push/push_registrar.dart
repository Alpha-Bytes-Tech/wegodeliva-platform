import 'dart:async';

import 'package:flutter/foundation.dart';

import '../errors/api_error.dart';
import '../logging/app_logger.dart';
import '../network/api_client.dart';
import '../storage/key_value_store.dart';
import 'push_service.dart';

/// Keeps the server's list of this user's devices (`POST /devices`, spec 14 §14.2) in step
/// with sign-in: register on sign-in and app start, re-register when FCM rotates the token,
/// and remove the device on sign-out so the next account on this phone gets its own pushes.
class PushRegistrar {
  /// The client and store are read lazily: with push off they are never touched.
  PushRegistrar(this._push, this._client, this._store, this._logger);

  /// The server's id for this install's device row, kept for sign-out.
  static const deviceKey = 'push.device_uuid';

  final PushService _push;
  final ApiClient Function() _client;
  final KeyValueStore Function() _store;
  final AppLogger _logger;
  StreamSubscription<String>? _refreshes;

  /// Called once signed in. Never throws: push is a nice-to-have, not a reason to fail sign-in.
  Future<void> register() async {
    if (!_push.enabled) return;
    final token = await _push.deviceToken();
    if (token == null) return;
    await _send(token);
    _refreshes ??= _push.tokenRefreshes.listen((t) => unawaited(_send(t)));
  }

  /// Called on sign-out. With a valid session the server forgets the device first; either way
  /// the token is deleted, so the server drops any stale row the next time it pushes to it.
  Future<void> unregister({required bool sessionValid}) async {
    if (!_push.enabled) return;
    await _refreshes?.cancel();
    _refreshes = null;
    final uuid = await _store().read(deviceKey);
    if (sessionValid && uuid != null) {
      try {
        await _client().send('DELETE', '/devices/$uuid');
      } on ApiException catch (e) {
        _logger.warning('Removing the push device failed: ${e.code}');
      }
    }
    await _store().remove(deviceKey);
    await _push.deleteToken();
  }

  Future<void> _send(String token) async {
    try {
      final device = await _client().postJson('/devices', {
        'fcm_token': token,
        'platform': defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios'
            : 'android',
      });
      final uuid = device['uuid'];
      if (uuid is String) await _store().write(deviceKey, uuid);
    } on ApiException catch (e) {
      _logger.warning('Push registration failed: ${e.code}');
    }
  }
}
