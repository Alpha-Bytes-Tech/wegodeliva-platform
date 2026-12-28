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
    this.parcel,
    this.booking,
    this.prescription,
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
      parcel: j['parcel'] is Map
          ? ParcelInfo.fromJson(_map(j['parcel']))
          : null,
      booking: j['booking'] is Map
          ? BookingInfo.fromJson(_map(j['booking']))
          : null,
      prescription: j['prescription'] is Map
          ? PrescriptionInfo.fromJson(_map(j['prescription']))
          : null,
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
  final ParcelInfo? parcel;
  final BookingInfo? booking;
  final PrescriptionInfo? prescription;

  /// The pharmacy has not priced it yet, so there is no price to show.
  bool get awaitingPharmacy => status == 'awaiting_review';

  bool get isFinished => finalStatuses.contains(status);
  bool get isDelivery => fulfilment == 'delivery';
  bool get isBooking => type == 'services';
  bool get isParcel => type == 'parcels';
  int get itemCount => lines.fold(0, (n, l) => n + l.quantity);

  /// A card, transfer or USSD order whose payment has not gone through yet.
  bool get awaitingPayment =>
      status == 'awaiting_payment' &&
      (paymentMethod == 'paystack' || paymentMethod == 'flutterwave');

  /// Food and shop orders can be ordered again; parcels, bookings and prescriptions cannot.
  bool get canReorder =>
      !isParcel && !isBooking && prescription == null && vendorSlug != null;
}

/// The prescription part of a pharmacy order (spec 09 "Review and pay").
class PrescriptionInfo {
  const PrescriptionInfo({
    this.files = const [],
    this.priced = false,
    this.pharmacyNote,
    this.reviewBy,
    this.needsApproval = false,
    this.approveBy,
    this.paymentOptions = const {},
  });

  factory PrescriptionInfo.fromJson(Map<String, Object?> j) => PrescriptionInfo(
    files: [
      for (final f in _list(j['files']))
        (url: f['url'] as String?, isPdf: f['type'] == 'pdf'),
    ],
    priced: j['priced'] == true,
    pharmacyNote: j['pharmacy_note'] as String?,
    reviewBy: _date(j['review_by']),
    needsApproval: j['needs_approval'] == true,
    approveBy: _date(j['approve_by']),
    paymentOptions: _map(
      j['payment_options'],
    ).map((k, v) => MapEntry(k, v?.toString())),
  );

  final List<({String? url, bool isPdf})> files;
  final bool priced;
  final String? pharmacyNote;

  /// When the pharmacy must have priced it by.
  final DateTime? reviewBy;

  /// Priced and waiting for the customer to approve and choose how to pay.
  final bool needsApproval;
  final DateTime? approveBy;

  /// Payment method (wire name) → null if it can be used, else why not.
  final Map<String, String?> paymentOptions;
}

/// A parcel's package and stops (spec 09 §9.6 "Parcel order details").
class ParcelInfo {
  const ParcelInfo({
    this.packageName,
    this.payer = 'sender',
    this.weightG,
    this.stops = const [],
  });

  factory ParcelInfo.fromJson(Map<String, Object?> j) => ParcelInfo(
    packageName: _map(j['package_type'])['name'] as String?,
    payer: j['payer']?.toString() ?? 'sender',
    weightG: (j['weight_g'] as num?)?.toInt(),
    stops: [for (final s in _list(j['stops'])) ParcelStop.fromJson(_map(s))],
  );

  final String? packageName;

  /// sender or recipient.
  final String payer;
  final int? weightG;
  final List<ParcelStop> stops;
}

class ParcelStop {
  const ParcelStop({
    required this.sequence,
    required this.kind,
    this.address,
    this.contactName,
    this.contactPhone,
    this.note,
    this.needsCode = false,
    this.code,
    this.doneAt,
  });

  factory ParcelStop.fromJson(Map<String, Object?> j) {
    final address = _map(j['address']);
    return ParcelStop(
      sequence: (j['sequence'] as num?)?.toInt() ?? 0,
      kind: j['kind']?.toString() ?? 'dropoff',
      address: [
        address['line1'],
        address['landmark'],
      ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
      contactName: j['contact_name'] as String?,
      contactPhone: j['contact_phone'] as String?,
      note: j['note'] as String?,
      needsCode: j['needs_code'] == true,
      code: j['code'] as String?,
      doneAt: _date(j['done_at']),
    );
  }

  final int sequence;

  /// pickup or dropoff.
  final String kind;
  final String? address;
  final String? contactName;
  final String? contactPhone;
  final String? note;

  /// The rider asks the recipient for this stop's code.
  final bool needsCode;

  /// Shown only while the parcel is on its way.
  final String? code;
  final DateTime? doneAt;

  bool get isPickup => kind == 'pickup';
}

/// A booking's time, place and what the customer can do now (spec 09 §9.9).
class BookingInfo {
  const BookingInfo({
    this.units,
    this.startsAt,
    this.endsAt,
    this.location,
    this.canConfirm = false,
    this.canReportProblem = false,
    this.cancellationFee = const Money(0, ''),
    this.autoConfirmsAt,
    this.disputeReason,
  });

  factory BookingInfo.fromJson(Map<String, Object?> j) => BookingInfo(
    units: (j['units'] as num?)?.toInt(),
    startsAt: _date(j['starts_at']),
    endsAt: _date(j['ends_at']),
    location: j['location'] as String?,
    canConfirm: j['can_confirm'] == true,
    canReportProblem: j['can_report_problem'] == true,
    cancellationFee: j['cancellation_fee'] == null
        ? const Money(0, '')
        : Money.fromJson(j['cancellation_fee']),
    autoConfirmsAt: _date(j['auto_confirms_at']),
    disputeReason: j['dispute_reason'] as String?,
  );

  final int? units;
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// at_customer or at_provider.
  final String? location;
  final bool canConfirm;
  final bool canReportProblem;

  /// What cancelling now would cost (zero while cancelling is free).
  final Money cancellationFee;
  final DateTime? autoConfirmsAt;
  final String? disputeReason;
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
    int? perPage,
  }) async {
    final query = {
      'kind': ?kind,
      'state': ?state,
      'cursor': ?cursor,
      'per_page': ?perPage?.toString(),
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

  /// The customer says the booked job was done well.
  Future<CustomerOrder> confirmCompletion(String code) async =>
      CustomerOrder.fromJson(
        await _client.postJson('/me/orders/$code/confirm-completion', const {}),
      );

  /// The customer says the booked job was not done right; support looks at it.
  Future<CustomerOrder> disputeBooking(String code, String reason) async =>
      CustomerOrder.fromJson(
        await _client.postJson('/me/orders/$code/report-problem', {
          'reason': reason,
        }),
      );

  /// Sends prescription files to a pharmacy; the order waits for its price.
  Future<CustomerOrder> sendPrescription({
    required String vendorId,
    required List<String> attachmentPaths,
    required String fulfilment,
    String? addressId,
    List<({String productId, int quantity})> items = const [],
    String? note,
    required String idempotencyKey,
  }) async => CustomerOrder.fromJson(
    await _client.postJson(
      '/me/prescriptions',
      {
        'vendor_id': vendorId,
        'attachment_paths': attachmentPaths,
        'fulfilment': fulfilment,
        'address_id': ?addressId,
        'items': [
          for (final i in items)
            {'product_id': i.productId, 'quantity': i.quantity},
        ],
        'note': ?note,
      },
      headers: {'Idempotency-Key': idempotencyKey},
    ),
  );

  /// Accepts the pharmacy's price and chooses how to pay.
  Future<CustomerOrder> approvePrice(String code, String paymentMethod) async =>
      CustomerOrder.fromJson(
        await _client.postJson('/me/orders/$code/approve-price', {
          'payment_method': paymentMethod,
        }),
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
}

final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => OrdersRepository(ref.watch(apiClientProvider)),
);
