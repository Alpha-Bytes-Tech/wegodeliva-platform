import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../account/account_repository.dart';
import '../router.dart';

/// Opens the page a tapped push is about: the order, chat or support ticket. A tap that
/// launched the app waits until the session is restored, then opens on top of Home.
class PushTapHandler extends ConsumerStatefulWidget {
  const PushTapHandler({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<PushTapHandler> createState() => _PushTapHandlerState();
}

class _PushTapHandlerState extends ConsumerState<PushTapHandler> {
  StreamSubscription<Map<String, String>>? _taps;
  String? _pending;

  @override
  void initState() {
    super.initState();
    _taps = ref.read(pushServiceProvider).taps.listen((data) {
      final link = notificationLink(data);
      if (link == null) return;
      _pending = link;
      _openPending();
    });
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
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
