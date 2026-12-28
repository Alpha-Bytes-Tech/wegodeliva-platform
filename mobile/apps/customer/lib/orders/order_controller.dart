import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:realtime_client/realtime_client.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'orders_repository.dart';

/// Listening for one order's changes. Calling it stops listening.
typedef StopListening = Future<void> Function();

/// Where live order updates come from. The real one is Supabase Realtime (ADR 0004); tests use
/// a stand-in.
abstract interface class OrderLiveSource {
  /// Calls [onUpdate] whenever the server sends one of [events] on the channel (by default,
  /// that the order changed), and [onLost] if the channel cannot be joined or drops.
  StopListening watch(
    LiveAccess access, {
    required void Function() onUpdate,
    required void Function() onLost,
    List<String> events = const ['order_updated'],
  });
}

class SupabaseLiveSource implements OrderLiveSource {
  @override
  StopListening watch(
    LiveAccess access, {
    required void Function() onUpdate,
    required void Function() onLost,
    List<String> events = const ['order_updated'],
  }) {
    final client = RealtimeClient(
      access.url.replaceFirst(RegExp('^http'), 'ws'),
      params: {'apikey': access.anonKey},
    );
    final channel = client.channel(
      access.topic,
      const RealtimeChannelConfig(private: true),
    );
    var stopped = false;
    unawaited(
      client.setAuth(access.token).then((_) {
        if (stopped) return;
        for (final event in events) {
          channel.onBroadcast(event: event, callback: (_) => onUpdate());
        }
        channel.subscribe((status, _) {
          if (!stopped && status != RealtimeSubscribeStatus.subscribed) {
            onLost();
          }
        });
      }),
    );
    return () async {
      stopped = true;
      await client.removeChannel(channel);
      await client.disconnect();
    };
  }
}

final orderLiveSourceProvider = Provider<OrderLiveSource>(
  (ref) => SupabaseLiveSource(),
);

/// How often an open order is read again when live updates are not available.
final orderPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// One order, kept up to date while its screen is open: live over Realtime when it can be,
/// otherwise read again every [orderPollIntervalProvider]. Finished orders stop updating.
class OrderController extends AsyncNotifier<CustomerOrder> {
  OrderController(this.code);

  final String code;

  StopListening? _stopLive;
  Timer? _renew;
  Timer? _poll;
  bool _disposed = false;

  OrdersRepository get _repo => ref.read(ordersRepositoryProvider);

  /// Whether updates arrive live (true) or by reading again (false).
  bool get isLive => _stopLive != null;

  @override
  Future<CustomerOrder> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _stopAll();
    });
    final order = await _repo.get(code);
    if (!order.isFinished) unawaited(_goLive());
    return order;
  }

  /// Reads the order again. Errors keep what is on screen.
  Future<void> refresh() async {
    try {
      final order = await _repo.get(code);
      if (_disposed) return;
      state = AsyncData(order);
      if (order.isFinished) _stopAll();
    } on ApiException {
      // Keep showing the last known state; the next update or poll tries again.
    }
  }

  /// Cancels the order (only offered while the server says it can be).
  Future<void> confirmCompletion() => _apply(_repo.confirmCompletion(code));

  Future<void> disputeBooking(String reason) =>
      _apply(_repo.disputeBooking(code, reason));

  Future<void> _apply(Future<CustomerOrder> change) async {
    final order = await change;
    if (_disposed) return;
    state = AsyncData(order);
    if (order.isFinished) _stopAll();
  }

  /// Approves a prescription's price with the chosen payment method.
  Future<CustomerOrder> approvePrice(String paymentMethod) async {
    final order = await _repo.approvePrice(code, paymentMethod);
    if (!_disposed) state = AsyncData(order);
    return order;
  }

  Future<void> cancel({String? reason}) async {
    final order = await _repo.cancel(code, reason: reason);
    if (_disposed) return;
    state = AsyncData(order);
    if (order.isFinished) _stopAll();
  }

  Future<void> _goLive() async {
    _stopLiveOnly();
    try {
      final access = await _repo.live(code);
      if (_disposed) return;
      _poll?.cancel();
      _poll = null;
      _stopLive = ref
          .read(orderLiveSourceProvider)
          .watch(access, onUpdate: refresh, onLost: _fallBack);
      // Tokens are short-lived: get a new one a little before this one runs out.
      final renewIn =
          access.expiresAt.difference(DateTime.now()) -
          const Duration(minutes: 2);
      _renew = Timer(
        renewIn.isNegative ? const Duration(minutes: 1) : renewIn,
        () => unawaited(_goLive()),
      );
    } on ApiException {
      _fallBack();
    }
  }

  void _fallBack() {
    if (_disposed) return;
    _stopLiveOnly();
    _poll ??= Timer.periodic(
      ref.read(orderPollIntervalProvider),
      (_) => unawaited(refresh()),
    );
  }

  void _stopLiveOnly() {
    _renew?.cancel();
    _renew = null;
    final stop = _stopLive;
    _stopLive = null;
    if (stop != null) unawaited(stop());
  }

  void _stopAll() {
    _stopLiveOnly();
    _poll?.cancel();
    _poll = null;
  }
}

final orderProvider = AsyncNotifierProvider.autoDispose
    .family<OrderController, CustomerOrder, String>(OrderController.new);
