import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../catalogue/models.dart';

Map<String, Object?> _map(Object? v) =>
    v is Map ? Map<String, Object?>.from(v) : const <String, Object?>{};

List<Map<String, Object?>> _list(Object? v) => v is List
    ? v
          .whereType<Map<Object?, Object?>>()
          .map((e) => Map<String, Object?>.from(e))
          .toList()
    : const [];

double? _double(Object? v) => switch (v) {
  final num n => n.toDouble(),
  final String s => double.tryParse(s),
  _ => null,
};

DateTime? _date(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// Statuses after which nothing more happens to an order.
const finalStatuses = {'delivered', 'cancelled', 'failed', 'completed'};

class OrderLine {
  const OrderLine({
    required this.name,
    required this.quantity,
    required this.total,
    this.productId,
    this.options = const [],
  });

  factory OrderLine.fromJson(Map<String, Object?> j) => OrderLine(
    productId: j['product_id'] as String?,
    name: j['name']! as String,
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
    total: Money.fromJson(j['line_total']),
    options: [
      for (final o in _list(j['options']))
        if (o['option'] ?? o['name'] case final String name) name,
    ],
  );

  final String? productId;
  final String name;
  final int quantity;
  final Money total;
  final List<String> options;
}

class OrderPlace {
  const OrderPlace({this.title, this.subtitle, this.lat, this.lng});

  final String? title;
  final String? subtitle;
  final double? lat;
  final double? lng;

  bool get hasPoint => lat != null && lng != null && (lat != 0 || lng != 0);
}

/// What the customer has rated and can still rate (spec 09 "Rate order").
class ReviewState {
  const ReviewState({
    this.canReview = false,
    this.vendorRated = false,
    this.riderRated = false,
    this.hasRider = false,
    this.ratedProducts = const {},
  });

  factory ReviewState.fromJson(Map<String, Object?> j) => ReviewState(
    canReview: j['can_review'] == true,
    vendorRated: j['vendor'] == true,
    riderRated: j['rider'] == true,
    hasRider: j['has_rider'] == true,
    ratedProducts: {
      ...(j['products'] as List? ?? const []).whereType<String>(),
    },
  );

  final bool canReview;
  final bool vendorRated;
  final bool riderRated;
  final bool hasRider;
  final Set<String> ratedProducts;
}

/// An order as the customer sees it: a row in the list, or the whole details screen.
class CustomerOrder {
  const CustomerOrder({
    required this.id,
    required this.code,
    required this.status,
    required this.paymentStatus,
    required this.paymentMethod,
    required this.fulfilment,
    required this.type,
    required this.vendorName,
    required this.total,
    required this.createdAt,
    this.vendorSlug,
    this.vendorPhone,
    this.store = const OrderPlace(),
    this.dropOff = const OrderPlace(),
    this.riderName,
    this.riderPhone,
    this.lines = const [],
    this.fees = const [],
    this.subtotal = const Money(0, ''),
    this.discount = const Money(0, ''),
    this.deliveryFee = const Money(0, ''),
    this.deliveryDiscount = const Money(0, ''),
    this.serviceFee = const Money(0, ''),
    this.tax = const Money(0, ''),
    this.tip = const Money(0, ''),
    this.handoverCode,
    this.canCancel = false,
    this.cancelReason,
    this.note,
    this.scheduledFor,
    this.estimatedReadyAt,
    this.estimatedDeliveryAt,
    this.deliveredAt,
    this.timeline = const [],
    this.review = const ReviewState(),
  });

  factory CustomerOrder.fromJson(Map<String, Object?> j) {
    final vendor = _map(j['vendor']);
    final address = _map(j['address']);
    final rider = _map(j['rider']);
    return CustomerOrder(
      id: j['id']! as String,
      code: j['code']! as String,
      status: j['status']! as String,
      paymentStatus: j['payment_status'] as String? ?? 'unpaid',
      paymentMethod: j['payment_method'] as String? ?? '',
      fulfilment: j['fulfilment'] as String? ?? 'delivery',
      type: j['type'] as String? ?? '',
      vendorName: vendor['name'] as String? ?? '',
      vendorSlug: vendor['slug'] as String?,
      vendorPhone: vendor['phone'] as String?,
      store: OrderPlace(
        title: vendor['name'] as String?,
        subtitle: vendor['address_line'] as String?,
        lat: _double(vendor['lat']),
        lng: _double(vendor['lng']),
      ),
      dropOff: OrderPlace(
        title: (address['label'] ?? address['line1']) as String?,
        subtitle: [
          address['line1'],
          address['landmark'],
        ].whereType<String>().join(' · '),
        lat: _double(address['lat']),
        lng: _double(address['lng']),
      ),
      riderName: rider['name'] as String?,
      riderPhone: rider['phone'] as String?,
      lines: _list(j['items']).map(OrderLine.fromJson).toList(),
      fees: [
        for (final f in _list(j['fees']))
          (name: f['name']! as String, amount: Money.fromJson(f['amount'])),
      ],
      subtotal: Money.fromJson(j['subtotal']),
      discount: Money.fromJson(j['discount']),
      deliveryFee: Money.fromJson(j['delivery_fee']),
      deliveryDiscount: Money.fromJson(j['delivery_discount']),
      serviceFee: Money.fromJson(j['service_fee']),
      tax: Money.fromJson(j['tax']),
      tip: Money.fromJson(j['tip']),
      total: Money.fromJson(j['total']),
      handoverCode: j['handover_code'] as String?,
      canCancel: j['can_cancel'] == true,
      cancelReason: j['cancel_reason'] as String?,
      note: j['note'] as String?,
      scheduledFor: _date(j['scheduled_for']),
      estimatedReadyAt: _date(j['estimated_ready_at']),
      estimatedDeliveryAt: _date(j['estimated_delivery_at']),
      deliveredAt: _date(j['delivered_at']),
      createdAt: _date(j['created_at']) ?? DateTime.now(),
      timeline: [
        for (final t in _list(j['timeline']))
          if (_date(t['at']) case final DateTime at)
            (status: t['status']! as String, at: at),
      ],
      review: ReviewState.fromJson(_map(j['review'])),
    );
  }

  final String id;
  final String code;
  final String status;
  final String paymentStatus;
  final String paymentMethod;
  final String fulfilment;
  final String type;
  final String vendorName;
  final String? vendorSlug;
  final String? vendorPhone;
  final OrderPlace store;
  final OrderPlace dropOff;
  final String? riderName;
  final String? riderPhone;
  final List<OrderLine> lines;
  final List<({String name, Money amount})> fees;
  final Money subtotal;
  final Money discount;
  final Money deliveryFee;
  final Money deliveryDiscount;
  final Money serviceFee;
  final Money tax;
  final Money tip;
  final Money total;
  final String? handoverCode;
  final bool canCancel;
  final String? cancelReason;
  final String? note;
  final DateTime? scheduledFor;
  final DateTime? estimatedReadyAt;
  final DateTime? estimatedDeliveryAt;
  final DateTime? deliveredAt;
  final DateTime createdAt;
  final List<({String status, DateTime at})> timeline;
  final ReviewState review;

  bool get isFinished => finalStatuses.contains(status);
  bool get isDelivery => fulfilment == 'delivery';
  bool get isBooking => type == 'services';
  bool get isParcel => type == 'parcels';
  int get itemCount => lines.fold(0, (n, l) => n + l.quantity);

  /// A card, transfer or USSD order whose payment has not gone through yet.
  bool get awaitingPayment =>
      status == 'awaiting_payment' &&
      (paymentMethod == 'paystack' || paymentMethod == 'flutterwave');

  /// Food and shop orders can be ordered again; parcels and bookings cannot.
  bool get canReorder => !isParcel && !isBooking && vendorSlug != null;
}

/// How to listen for one order's live updates (ADR 0004).
class LiveAccess {
  const LiveAccess({
    required this.url,
    required this.anonKey,
    required this.token,
    required this.topic,
    required this.expiresAt,
  });

  factory LiveAccess.fromJson(Map<String, Object?> j) => LiveAccess(
    url: j['url']! as String,
    anonKey: j['anon_key']! as String,
    token: j['token']! as String,
    topic: (j['topics']! as List).first as String,
    expiresAt: _date(j['expires_at']) ?? DateTime.now(),
  );

  final String url;
  final String anonKey;
  final String token;
  final String topic;
  final DateTime expiresAt;
}

/// The items of a past order that can go back into the cart, and what could not.
class ReorderCart {
  const ReorderCart({
    required this.vendorName,
    required this.items,
    this.unavailable = const [],
  });

  factory ReorderCart.fromJson(Map<String, Object?> j) => ReorderCart(
    vendorName: _map(j['vendor'])['name'] as String? ?? '',
    items: [
      for (final i in _list(j['items']))
        (
          productId: i['product_id']! as String,
          quantity: (i['quantity'] as num?)?.toInt() ?? 1,
          optionIds: (i['option_ids'] as List? ?? const [])
              .whereType<String>()
              .toList(),
        ),
    ],
    unavailable: [
      for (final u in _list(j['unavailable'])) u['name']! as String,
    ],
  );

  final String vendorName;
  final List<({String productId, int quantity, List<String> optionIds})> items;
  final List<String> unavailable;
}

/// A rating of the store, the rider or one product (1–5 stars).
typedef Rating = ({int stars, String? comment});

class OrdersRepository {
  OrdersRepository(this._client);

  final ApiClient _client;

  static List<Map<String, Object?>> _items(Map<String, Object?> body) =>
      _list(body['data']);

  /// One page of the customer's orders. [kind] is `orders` or `bookings`; [state] is
  /// `active` or `past`.
  Future<Page<CustomerOrder>> list({
    String? kind,
    String? state,
    String? cursor,
  }) async {
    final query = {
      'kind': ?kind,
      'state': ?state,
      'cursor': ?cursor,
    }.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}');
    final body = await _client.getEnvelope(
      '/me/orders${query.isEmpty ? '' : '?${query.join('&')}'}',
    );
    return Page(
      _items(body).map(CustomerOrder.fromJson).toList(),
      next: _map(body['meta'])['next_cursor'] as String?,
    );
  }

  Future<CustomerOrder> get(String code) async =>
      CustomerOrder.fromJson(await _client.getJson('/me/orders/$code'));

  Future<CustomerOrder> cancel(String code, {String? reason}) async =>
      CustomerOrder.fromJson(
        await _client.postJson('/me/orders/$code/cancel', {'reason': ?reason}),
      );

  Future<ReorderCart> reorder(String code) async => ReorderCart.fromJson(
    await _client.postJson('/me/orders/$code/reorder', {}),
  );

  Future<LiveAccess> live(String code) async =>
      LiveAccess.fromJson(await _client.postJson('/me/orders/$code/live', {}));

  Future<void> review(
    String code, {
    Rating? vendor,
    Rating? rider,
    Map<String, Rating> products = const {},
  }) async {
    Map<String, Object?> json(Rating r) => {
      'rating': r.stars,
      if (r.comment?.trim() case final String c when c.isNotEmpty) 'comment': c,
    };
    await _client.postJson('/me/orders/$code/reviews', {
      'vendor': ?(vendor == null ? null : json(vendor)),
      'rider': ?(rider == null ? null : json(rider)),
      if (products.isNotEmpty)
        'products': [
          for (final e in products.entries)
            {'product_id': e.key, ...json(e.value)},
        ],
    });
  }

  /// "Report a problem" opens a support ticket about this order.
  Future<void> reportProblem(String code, String message) async {
    await _client.postJson('/me/support-tickets', {
      'category': 'order',
      'order_code': code,
      'message': message,
    });
  }
}

final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => OrdersRepository(ref.watch(apiClientProvider)),
);
