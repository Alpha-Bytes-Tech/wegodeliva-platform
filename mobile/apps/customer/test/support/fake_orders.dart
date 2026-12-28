import 'package:customer_app/catalogue/models.dart';
import 'package:customer_app/orders/order_controller.dart';
import 'package:customer_app/orders/orders_repository.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'fake_checkout.dart' show money;

/// An order as the server sends it, with the fields the screens use.
Map<String, Object?> orderJson({
  String code = 'WGD-ABC123',
  String status = 'accepted',
  String fulfilment = 'delivery',
  String type = 'food',
  String paymentMethod = 'pay_on_delivery',
  String? handoverCode = '4821',
  bool canCancel = false,
  Map<String, Object?>? rider,
  Map<String, Object?> review = const {},
  String createdAt = '2026-12-27T09:00:00Z',
}) => {
  'id': 'o-$code',
  'code': code,
  'status': status,
  'payment_status': 'unpaid',
  'payment_method': paymentMethod,
  'fulfilment': fulfilment,
  'type': type,
  'vendor': {
    'id': 'v-1',
    'name': 'Mama Put Kitchen',
    'slug': 'mama-put',
    'phone': '+2348000000001',
    'address_line': '12 Herbert Macaulay Way, Yaba',
    'lat': 6.5,
    'lng': 3.38,
  },
  'rider': rider,
  'address': {
    'label': 'Home',
    'line1': '1 Test Street',
    'landmark': 'By the mosque',
    'lat': 6.52,
    'lng': 3.39,
  },
  'note': 'Call at the gate',
  'items': [
    {
      'product_id': 'p-1',
      'name': 'Jollof rice',
      'quantity': 2,
      'unit_price': money(200000),
      'options': [
        {'group': 'Protein', 'option': 'Beef', 'option_id': 'o-beef'},
      ],
      'line_total': money(400000),
    },
  ],
  'fees': [
    {'name': 'Packaging', 'amount': money(10000)},
  ],
  'subtotal': money(400000),
  'discount': money(0),
  'delivery_fee': money(50000),
  'delivery_discount': money(0),
  'service_fee': money(0),
  'tax': money(0),
  'tip': money(0),
  'total': money(460000),
  'handover_code': handoverCode,
  'can_cancel': canCancel,
  'cancel_reason': status == 'cancelled' ? 'Ordered by mistake' : null,
  'estimated_delivery_at': '2026-12-27T10:15:00Z',
  'delivered_at': status == 'delivered' ? '2026-12-27T10:10:00Z' : null,
  'created_at': createdAt,
  'review': {
    'can_review': false,
    'vendor': false,
    'rider': false,
    'has_rider': false,
    'products': <String>[],
    ...review,
  },
  'timeline': [
    {'status': 'placed', 'at': '2026-12-27T09:00:00Z'},
    if (status != 'placed') {'status': status, 'at': '2026-12-27T09:05:00Z'},
  ],
};

class FakeOrdersRepository implements OrdersRepository {
  /// The order each code returns, in turn; the last one repeats.
  final orders = <String, List<Map<String, Object?>>>{};
  final reads = <String>[];
  final lists = <({String? kind, String? state, String? cursor})>[];
  final cancelled = <({String code, String? reason})>[];
  final reviews = <Map<String, Object?>>[];
  int liveCalls = 0;

  /// Pages for each tab, keyed by `kind/state`.
  Map<String, List<Page<CustomerOrder>>> pages = {};
  ApiException? liveError;
  ApiException? cancelError;
  ReorderCart reorderCart = const ReorderCart(
    vendorName: 'Mama Put Kitchen',
    items: [
      (productId: 'p-1', quantity: 2, optionIds: ['o-beef']),
    ],
    unavailable: ['Zobo'],
  );

  void put(Map<String, Object?> json) =>
      orders[json['code']! as String] = [json];

  @override
  Future<Page<CustomerOrder>> list({
    String? kind,
    String? state,
    String? cursor,
    int? perPage,
  }) async {
    lists.add((kind: kind, state: state, cursor: cursor));
    final key = '$kind/$state';
    final all = pages[key] ?? const [];
    final index = cursor == null ? 0 : int.parse(cursor);
    return index < all.length ? all[index] : const Page([]);
  }

  @override
  Future<CustomerOrder> get(String code) async {
    final answers = orders[code];
    if (answers == null) {
      throw ApiException(
        const ApiError(code: 'not_found', message: 'Not found'),
        statusCode: 404,
      );
    }
    reads.add(code);
    final json = answers.length > 1 ? answers.removeAt(0) : answers.first;
    return CustomerOrder.fromJson(json);
  }

  final confirmed = <String>[];
  final disputes = <({String code, String reason})>[];

  Map<String, Object?> _booking(String code, Map<String, Object?> changes) {
    final last = orders[code]!.last;
    return {
      ...last,
      ...changes,
      'booking': {
        ...Map<String, Object?>.from(last['booking']! as Map),
        'can_confirm': false,
        'can_report_problem': false,
      },
    };
  }

  @override
  Future<CustomerOrder> confirmCompletion(String code) async {
    confirmed.add(code);
    final json = _booking(code, {'status': 'completed'});
    orders[code]!.add(json);
    return CustomerOrder.fromJson(json);
  }

  @override
  Future<CustomerOrder> disputeBooking(String code, String reason) async {
    disputes.add((code: code, reason: reason));
    final json = _booking(code, {'status': 'disputed'});
    orders[code]!.add(json);
    return CustomerOrder.fromJson(json);
  }

  @override
  Future<CustomerOrder> cancel(String code, {String? reason}) async {
    if (cancelError != null) throw cancelError!;
    cancelled.add((code: code, reason: reason));
    final json = {
      ...orders[code]!.last,
      'status': 'cancelled',
      'can_cancel': false,
      'handover_code': null,
      'cancel_reason': reason,
    };
    orders[code] = [json];
    return CustomerOrder.fromJson(json);
  }

  final prescriptions = <Map<String, Object?>>[];
  final approvals = <({String code, String method})>[];
  ApiException? prescriptionError;
  ApiException? approveError;

  /// The order a sent prescription becomes.
  Map<String, Object?> prescriptionOrder = rxOrderJson();

  /// What approving a price turns the order into, by payment method.
  Map<String, Object?> Function(String method) approved = (method) => {
    ...rxOrderJson(
      status: method == 'paystack' || method == 'flutterwave'
          ? 'awaiting_payment'
          : 'placed',
      priced: true,
    ),
    'prescription': {
      ...(rxOrderJson(priced: true)['prescription']! as Map),
      'needs_approval': false,
      'payment_options': null,
    },
    'payment_method': method,
  };

  @override
  Future<CustomerOrder> sendPrescription({
    required String vendorId,
    required List<String> attachmentPaths,
    required String fulfilment,
    String? addressId,
    List<({String productId, int quantity})> items = const [],
    String? note,
    required String idempotencyKey,
  }) async {
    prescriptions.add({
      'vendor_id': vendorId,
      'attachment_paths': attachmentPaths,
      'fulfilment': fulfilment,
      'address_id': addressId,
      'items': [for (final i in items) '${i.productId}x${i.quantity}'],
      'note': note,
      'key': idempotencyKey,
    });
    if (prescriptionError != null) throw prescriptionError!;
    put(prescriptionOrder);
    return CustomerOrder.fromJson(prescriptionOrder);
  }

  @override
  Future<CustomerOrder> approvePrice(String code, String paymentMethod) async {
    approvals.add((code: code, method: paymentMethod));
    if (approveError != null) throw approveError!;
    final json = approved(paymentMethod);
    orders[code] = [json];
    return CustomerOrder.fromJson(json);
  }

  @override
  Future<ReorderCart> reorder(String code) async => reorderCart;

  @override
  Future<LiveAccess> live(String code) async {
    liveCalls++;
    if (liveError != null) throw liveError!;
    return LiveAccess(
      url: 'https://example.supabase.co/realtime/v1',
      anonKey: 'anon',
      token: 'token-$liveCalls',
      topic: 'order:o-$code',
      expiresAt: DateTime.now().add(const Duration(minutes: 30)),
    );
  }

  @override
  Future<void> review(
    String code, {
    Rating? vendor,
    Rating? rider,
    Map<String, Rating> products = const {},
  }) async {
    reviews.add({
      'code': code,
      'vendor': vendor,
      'rider': rider,
      'products': products,
    });
    final last = orders[code]!.last;
    orders[code] = [
      {
        ...last,
        'review': {
          ...(last['review']! as Map<String, Object?>),
          'vendor': vendor != null,
          'rider': rider != null,
          'products': products.keys.toList(),
        },
      },
    ];
  }
}

/// Live updates on demand: a test calls [push] to say an order changed.
class FakeLiveSource implements OrderLiveSource {
  final watching = <String>[];
  final stopped = <String>[];
  final _listeners =
      <String, ({void Function() onUpdate, void Function() onLost})>{};

  @override
  StopListening watch(
    LiveAccess access, {
    required void Function() onUpdate,
    required void Function() onLost,
    List<String> events = const ['order_updated'],
  }) {
    watching.add(access.topic);
    _listeners[access.topic] = (onUpdate: onUpdate, onLost: onLost);
    return () async {
      stopped.add(access.topic);
      _listeners.remove(access.topic);
    };
  }

  void push(String topic) => _listeners[topic]?.onUpdate();

  void drop(String topic) => _listeners[topic]?.onLost();
}

/// Stands in for the Google map in widget tests.
Widget fakeTrackingMap({
  required OrderPlace store,
  required OrderPlace? dropOff,
  required String semanticLabel,
}) => Text('map: ${store.title} → ${dropOff?.title ?? '-'}');

/// A one-page list of orders.
Page<CustomerOrder> pageOf(List<Map<String, Object?>> orders, {String? next}) =>
    Page(orders.map(CustomerOrder.fromJson).toList(), next: next);

/// A pharmacy prescription order: waiting for the pharmacy, or priced and waiting for approval.
Map<String, Object?> rxOrderJson({
  String code = 'WGD-RX0001',
  String status = 'awaiting_review',
  bool priced = false,
  Map<String, Object?> paymentOptions = const {
    'paystack': null,
    'flutterwave': null,
    'wallet': 'insufficient_balance',
    'pay_on_delivery': null,
  },
}) {
  final base = orderJson(
    code: code,
    status: status,
    type: 'pharmacy',
    paymentMethod: '',
    handoverCode: null,
    canCancel: true,
  );
  final needsApproval = priced && status == 'awaiting_payment';
  return {
    ...base,
    'payment_method': null,
    'vendor': {
      ...(base['vendor']! as Map),
      'name': 'Pharma Plus',
      'slug': 'pharma-plus',
    },
    'items': [
      {
        'product_id': null,
        'name': 'Amoxicillin 500mg',
        'quantity': 2,
        'unit_price': money(250000),
        'options': <Object?>[],
        'line_total': money(500000),
      },
    ],
    'fees': <Object?>[],
    'service_fee': money(0),
    'tip': money(0),
    'subtotal': money(priced ? 500000 : 0),
    'total': money(priced ? 550000 : 50000),
    'prescription': {
      'files': [
        {'url': 'https://files.example/rx-1.jpg', 'type': 'image'},
      ],
      'priced': priced,
      'pharmacy_note': priced ? 'Swapped for a cheaper brand.' : null,
      'review_by': status == 'awaiting_review' ? '2026-12-27T10:00:00Z' : null,
      'needs_approval': needsApproval,
      'approve_by': needsApproval ? '2026-12-27T11:00:00Z' : null,
      'payment_options': needsApproval ? paymentOptions : null,
    },
  };
}
