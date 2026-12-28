import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../account/account_repository.dart';
import '../account/inbox_screen.dart';
import '../chat/chat_repository.dart';
import '../l10n/generated/app_localizations.dart';
import '../router.dart';

/// Shows snack bars above every screen, including the banner for pushes that arrive while
/// the app is open (the phone does not show those itself).
final scaffoldMessengerKeyProvider =
    Provider<GlobalKey<ScaffoldMessengerState>>(
      (ref) => GlobalKey<ScaffoldMessengerState>(),
    );

/// Handles push notifications inside the app:
/// - a tapped push opens the order, chat or support ticket it is about; one that launched the
///   app waits until the session is restored, then opens on top of Home;
/// - a push that arrives while the app is open shows as a banner with "View", unless that page
///   is already on screen (it updates live), and refreshes the unread counts.
class PushTapHandler extends ConsumerStatefulWidget {
  const PushTapHandler({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<PushTapHandler> createState() => _PushTapHandlerState();
}

class _PushTapHandlerState extends ConsumerState<PushTapHandler> {
  StreamSubscription<Map<String, String>>? _taps;
  StreamSubscription<PushMessage>? _foreground;
  String? _pending;

  @override
  void initState() {
    super.initState();
    final push = ref.read(pushServiceProvider);
    _taps = push.taps.listen((data) {
      final link = notificationLink(data);
      if (link == null) return;
      _pending = link;
      _openPending();
    });
    _foreground = push.foreground.listen(_showBanner);
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
    unawaited(_foreground?.cancel());
    super.dispose();
  }

  void _openPending() {
    final link = _pending;
    if (link == null || ref.read(authControllerProvider) is! SignedIn) return;
    _pending = null;
    // After this frame, so the sign-in redirect to Home has settled first.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) unawaited(ref.read(routerProvider).push(link));
      })
      ..ensureVisualUpdate();
  }

  void _showBanner(PushMessage message) {
    if (ref.read(authControllerProvider) is! SignedIn) return;
    ref.invalidate(inboxProvider);
    if (message.data.containsKey('conversation')) ref.invalidate(chatsProvider);

    final link = notificationLink(message.data);
    final router = ref.read(routerProvider);
    final onScreen = router.state.uri.path;
    if (link != null && onScreen.toLowerCase() == link.toLowerCase()) return;

    final messenger = ref.read(scaffoldMessengerKeyProvider).currentState;
    if (messenger == null || message.title.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message.title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (message.body.isNotEmpty) Text(message.body),
            ],
          ),
          action: link == null
              ? null
              : SnackBarAction(
                  label: l10n.pushView,
                  onPressed: () => unawaited(router.push(link)),
                ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (_, next) {
      if (next is SignedIn) {
        _openPending();
      } else if (next is SignedOut) {
        _pending = null;
      }
    });
    return widget.child;
  }
}
