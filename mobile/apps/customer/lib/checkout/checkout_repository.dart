import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../cart/cart.dart';
import '../catalogue/models.dart';

Map<String, Object?> _map(Object? v) =>
    v is Map ? Map<String, Object?>.from(v) : const {};
List<Object?> _list(Object? v) => v is List ? v : const [];

enum Fulfilment { delivery, pickup }

enum PayMethod {
  paystack,
  flutterwave,
  wallet,
  payOnDelivery;

  String get wire => this == payOnDelivery ? 'pay_on_delivery' : name;

  bool get isGateway => this == paystack || this == flutterwave;

  static PayMethod? parse(String? v) =>
      PayMethod.values.where((m) => m.wire == v).firstOrNull;
}

/// A payment method on the quote, with why it cannot be used when it cannot.
class PayOption {
  const PayOption(this.method, {required this.available, this.reason});

  final PayMethod method;
  final bool available;

  /// e.g. `insufficient_balance`, `over_limit`, `disabled`.
  final String? reason;
}

class QuoteLine {
  const QuoteLine({
    required this.name,
    required this.quantity,
    required this.total,
    this.options = const [],
  });

  final String name;
  final int quantity;
  final Money total;
  final List<String> options;
}

/// The server's price for the cart (`POST /me/cart/quote`). It is what the customer pays,
/// whatever the app estimated.
class Quote {
  const Quote({
    required this.id,
    required this.fulfilment,
    required this.lines,
    required this.subtotal,
    required this.discount,
    required this.deliveryFee,
    required this.deliveryDiscount,
    required this.serviceFee,
    required this.tax,
    required this.tip,
    required this.total,
    required this.payOptions,
    this.fees = const [],
    this.couponCode,
    this.etaMin,
    this.etaMax,
    this.scheduledFor,
  });

  factory Quote.fromJson(Map<String, Object?> j) {
    final price = _map(j['price']);
    final delivery = _map(j['delivery']);
    final eta = _map(delivery['eta_minutes']);
    return Quote(
      id: j['id'].toString(),
      fulfilment: j['fulfilment'] == 'pickup'
          ? Fulfilment.pickup
          : Fulfilment.delivery,
      lines: [
        for (final l in _list(price['lines']).map(_map))
          QuoteLine(
            name: l['name'].toString(),
            quantity: (l['quantity'] as num?)?.toInt() ?? 1,
            total: Money.fromJson(l['line_total']),
            options: [
              for (final o in _list(l['options']).map(_map))
                if (o['option'] != null) o['option'].toString(),
            ],
          ),
      ],
      subtotal: Money.fromJson(price['subtotal']),
      discount: Money.fromJson(price['discount']),
      deliveryFee: Money.fromJson(price['delivery_fee']),
      deliveryDiscount: Money.fromJson(price['delivery_discount']),
      fees: [
        for (final f in _list(price['fees']).map(_map))
          (name: f['name'].toString(), amount: Money.fromJson(f['amount'])),
      ],
      serviceFee: Money.fromJson(price['service_fee']),
      tax: Money.fromJson(price['tax']),
      tip: Money.fromJson(price['tip']),
      total: Money.fromJson(price['total']),
      couponCode: price['coupon_code'] as String?,
      etaMin: (eta['min'] as num?)?.toInt(),
      etaMax: (eta['max'] as num?)?.toInt(),
      scheduledFor: DateTime.tryParse(j['scheduled_for']?.toString() ?? ''),
      payOptions: [
        for (final o in _list(j['payment_options']).map(_map))
          if (PayMethod.parse(o['method'] as String?) case final m?)
            PayOption(
              m,
              available: o['available'] == true,
              reason: o['reason'] as String?,
            ),
      ],
    );
  }

  final String id;
  final Fulfilment fulfilment;
  final List<QuoteLine> lines;
  final Money subtotal;
  final Money discount;
  final Money deliveryFee;
  final Money deliveryDiscount;
  final List<({String name, Money amount})> fees;
  final Money serviceFee;
  final Money tax;
  final Money tip;
  final Money total;
  final String? couponCode;
  final int? etaMin;
  final int? etaMax;
  final DateTime? scheduledFor;
  final List<PayOption> payOptions;

  PayOption? option(PayMethod m) =>
      payOptions.where((o) => o.method == m).firstOrNull;
}

/// What the quote is asked for.
class QuoteRequest {
  const QuoteRequest({
    required this.cart,
    required this.fulfilment,
    this.addressId,
    this.scheduledFor,
    this.tipKobo = 0,
  });

  final Cart cart;
  final Fulfilment fulfilment;
  final String? addressId;
  final DateTime? scheduledFor;
  final int tipKobo;

  Map<String, Object?> toJson() => {
    'vendor_id': cart.vendor.id,
    'items': [for (final l in cart.lines) l.toQuoteJson()],
    'fulfilment': fulfilment.name,
    if (fulfilment == Fulfilment.delivery) 'address_id': addressId,
    if (scheduledFor != null)
      'scheduled_for': scheduledFor!.toUtc().toIso8601String(),
    if (cart.couponCode != null) 'coupon_code': cart.couponCode,
    if (tipKobo > 0) 'tip_kobo': tipKobo,
  };
}

/// A placed order, as much as checkout needs.
class PlacedOrder {
  const PlacedOrder({
    required this.code,
    required this.status,
    required this.paymentStatus,
    required this.paymentMethod,
    required this.total,
  });

  factory PlacedOrder.fromJson(Map<String, Object?> j) => PlacedOrder(
    code: j['code'].toString(),
    status: j['status'].toString(),
    paymentStatus: j['payment_status'].toString(),
    paymentMethod: PayMethod.parse(j['payment_method'] as String?),
    total: Money.fromJson(j['total']),
  );

  final String code;
  final String status;
  final String paymentStatus;
  final PayMethod? paymentMethod;
  final Money total;

  bool get awaitingPayment => status == 'awaiting_payment';
}

/// A gateway payment (`POST /me/orders/{code}/pay`, `POST /me/payments/{ref}/verify`).
class GatewayPayment {
  const GatewayPayment({
    required this.reference,
    required this.status,
    this.checkoutUrl,
    this.orderStatus,
  });

  factory GatewayPayment.fromJson(Map<String, Object?> j) => GatewayPayment(
    reference: j['reference'].toString(),
    status: j['status'].toString(),
    checkoutUrl: j['checkout_url'] as String?,
    orderStatus: _map(j['order'])['status'] as String?,
  );

  final String reference;

  /// `initiated`, `pending`, `succeeded`, `failed` or `abandoned`.
  final String status;
  final String? checkoutUrl;
  final String? orderStatus;

  bool get succeeded => status == 'succeeded';
  bool get failed => status == 'failed' || status == 'abandoned';
}

/// Thrown by [CheckoutRepository.place] when the server re-priced the cart: the customer has
/// to look at the new quote before ordering.
class QuoteChanged implements Exception {
  const QuoteChanged(this.quote);

  final Quote quote;
}

class CheckoutRepository {
  CheckoutRepository(this._client);

  final ApiClient _client;

  Future<Quote> quote(QuoteRequest request) async => Quote.fromJson(
    await _client.postJson('/me/cart/quote', request.toJson()),
  );

  /// Places the order. The same [idempotencyKey] on a retry returns the first order.
  Future<PlacedOrder> place({
    required String quoteId,
    required PayMethod method,
    required String idempotencyKey,
    String? note,
  }) async {
    try {
      return PlacedOrder.fromJson(
        await _client.postJson(
          '/me/orders',
          {'quote_id': quoteId, 'payment_method': method.wire, 'note': note},
          headers: {'Idempotency-Key': idempotencyKey},
        ),
      );
    } on ApiException catch (e) {
      final fresh = e.error.meta['quote'];
      if (e.code == 'quote_changed' && fresh is Map) {
        throw QuoteChanged(Quote.fromJson(Map<String, Object?>.from(fresh)));
      }
      rethrow;
    }
  }

  Future<GatewayPayment> pay(String orderCode) async => GatewayPayment.fromJson(
    await _client.postJson('/me/orders/$orderCode/pay', const {}),
  );

  Future<GatewayPayment> verify(String reference) async =>
      GatewayPayment.fromJson(
        await _client.postJson('/me/payments/$reference/verify', const {}),
      );
}

final checkoutRepositoryProvider = Provider<CheckoutRepository>(
  (ref) => CheckoutRepository(ref.watch(apiClientProvider)),
);

/// A key for one attempt at placing an order.
String newIdempotencyKey([Random? random]) {
  final r = random ?? Random.secure();
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(32, (_) => chars[r.nextInt(chars.length)]).join();
}
