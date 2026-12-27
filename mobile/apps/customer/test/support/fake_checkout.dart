import 'package:customer_app/addresses/address_repository.dart';
import 'package:customer_app/checkout/checkout_repository.dart';
import 'package:customer_app/location/delivery_location.dart';
import 'package:flutter/material.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

ApiException apiError(
  String code, {
  int status = 422,
  String message = 'Server message',
  Map<String, List<String>> fields = const {},
  Map<String, Object?> meta = const {},
}) => ApiException(
  ApiError(code: code, message: message, fields: fields, meta: meta),
  statusCode: status,
);

Map<String, Object?> money(int kobo) => {
  'amount_kobo': kobo,
  'formatted':
      '₦${(kobo ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}.${(kobo % 100).toString().padLeft(2, '0')}',
};

/// A quote as the server sends it: subtotal + delivery + tip, nothing else.
Map<String, Object?> quoteJson({
  String id = 'q-1',
  int subtotal = 420000,
  int delivery = 50000,
  int tip = 0,
  int discount = 0,
  String fulfilment = 'delivery',
  String? coupon,
  Map<String, String?> unavailable = const {},
}) {
  final total =
      subtotal - discount + (fulfilment == 'delivery' ? delivery : 0) + tip;
  return {
    'id': id,
    'expires_at': '2026-12-27T12:00:00Z',
    'vendor': {'id': 'v-1', 'name': 'Mama Put Kitchen', 'slug': 'mama-put'},
    'fulfilment': fulfilment,
    'delivery': fulfilment == 'delivery'
        ? {
            'fee': money(delivery),
            'distance_m': 1200,
            'eta_minutes': {'min': 25, 'max': 40},
          }
        : null,
    'price': {
      'lines': [
        {
          'name': 'Jollof rice',
          'quantity': 2,
          'line_total': money(subtotal),
          'options': [
            {'option': 'Large'},
          ],
        },
      ],
      'subtotal': money(subtotal),
      'discount': money(discount),
      'delivery_fee': money(fulfilment == 'delivery' ? delivery : 0),
      'delivery_discount': money(0),
      'fees': const [],
      'service_fee': money(0),
      'tax': money(0),
      'tip': money(tip),
      'total': money(total),
      'coupon_code': coupon,
    },
    'payment_options': [
      for (final m in ['paystack', 'flutterwave', 'wallet', 'pay_on_delivery'])
        {
          'method': m,
          'available': !unavailable.containsKey(m),
          'reason': unavailable[m],
        },
    ],
  };
}

class FakeAddressRepository implements AddressRepository {
  FakeAddressRepository(this.saved);

  List<SavedAddress> saved;
  final created = <Map<String, Object?>>[];
  final updated = <String, Map<String, Object?>>{};
  final deleted = <String>[];
  final pins = <({double lat, double lng})>[];
  final searches = <String>[];

  PinInfo pinInfo = const PinInfo(
    covered: true,
    line1: '12 Akoka Road',
    area: 'Akoka',
    city: 'Lagos',
    zoneName: 'Yaba',
  );
  ApiException? pinError;
  ApiException? searchError;
  ApiException? saveError;
  List<PlaceSuggestion> suggestions = const [
    PlaceSuggestion(
      placeId: 'pl-1',
      title: 'Moremi Hall',
      subtitle: 'Akoka, Lagos',
    ),
  ];

  @override
  Future<List<SavedAddress>> list() async => saved;

  SavedAddress _fromInput(String id, AddressInput input) {
    final j = input.toJson();
    return SavedAddress(
      id: id,
      label: j['label'] as String?,
      line1: j['line1']! as String,
      landmark: j['landmark'] as String?,
      area: j['area'] as String?,
      campusBuilding: j['campus_building'] as String?,
      city: 'Lagos',
      lat: input.lat,
      lng: input.lng,
    );
  }

  @override
  Future<SavedAddress> create(AddressInput input) async {
    if (saveError != null) throw saveError!;
    created.add(input.toJson());
    final a = _fromInput('a-new', input);
    saved = [...saved, a];
    return a;
  }

  @override
  Future<SavedAddress> update(String id, AddressInput input) async {
    if (saveError != null) throw saveError!;
    updated[id] = input.toJson();
    return _fromInput(id, input);
  }

  @override
  Future<void> makeDefault(String id) async {
    saved = [
      for (final a in saved)
        SavedAddress(
          id: a.id,
          label: a.label,
          line1: a.line1,
          landmark: a.landmark,
          city: a.city,
          lat: a.lat,
          lng: a.lng,
          isDefault: a.id == id,
        ),
    ];
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    saved = saved.where((a) => a.id != id).toList();
  }

  @override
  Future<PinInfo> pin(double lat, double lng) async {
    pins.add((lat: lat, lng: lng));
    if (pinError != null) throw pinError!;
    return pinInfo;
  }

  @override
  Future<List<PlaceSuggestion>> search(
    String query, {
    double? lat,
    double? lng,
    String? session,
  }) async {
    searches.add(query);
    if (searchError != null) throw searchError!;
    return suggestions;
  }

  @override
  Future<PlacePoint> place(String placeId, {String? session}) async =>
      const PlacePoint(lat: 6.5171, lng: 3.3893, name: 'Moremi Hall');
}

class FakeCheckoutRepository implements CheckoutRepository {
  final quotes = <Map<String, Object?>>[];
  final placed =
      <({String quoteId, String method, String key, String? note})>[];
  final verified = <String>[];
  int pays = 0;

  /// Answers to quote requests, in turn; the last one repeats.
  List<Object> quoteAnswers = [quoteJson()];

  /// Answers to placing, in turn; the last one repeats. A Map is an order.
  List<Object> placeAnswers = [orderJson()];
  List<Object> payAnswers = [paymentJson()];
  List<Object> verifyAnswers = [paymentJson(status: 'succeeded')];

  static Map<String, Object?> orderJson({
    String code = 'WGD-ABC123',
    String status = 'placed',
    String method = 'pay_on_delivery',
  }) => {
    'code': code,
    'status': status,
    'payment_status': 'unpaid',
    'payment_method': method,
    'total': money(470000),
  };

  static Map<String, Object?> paymentJson({String status = 'pending'}) => {
    'reference': 'ref-1',
    'gateway': 'paystack',
    'status': status,
    'checkout_url': status == 'pending'
        ? 'https://checkout.example/ref-1'
        : null,
    'order': {
      'code': 'WGD-ABC123',
      'status': status == 'succeeded' ? 'placed' : 'awaiting_payment',
    },
  };

  T _next<T>(
    List<Object> answers,
    int index,
    T Function(Map<String, Object?>) parse,
  ) {
    final a = answers[index < answers.length ? index : answers.length - 1];
    if (a is Exception) throw a;
    return parse(Map<String, Object?>.from(a as Map));
  }

  @override
  Future<Quote> quote(QuoteRequest request) async {
    quotes.add(request.toJson());
    return _next(quoteAnswers, quotes.length - 1, Quote.fromJson);
  }

  @override
  Future<PlacedOrder> place({
    required String quoteId,
    required PayMethod method,
    required String idempotencyKey,
    String? note,
  }) async {
    placed.add((
      quoteId: quoteId,
      method: method.wire,
      key: idempotencyKey,
      note: note,
    ));
    return _next(placeAnswers, placed.length - 1, PlacedOrder.fromJson);
  }

  @override
  Future<GatewayPayment> pay(String orderCode) async =>
      _next(payAnswers, pays++, GatewayPayment.fromJson);

  @override
  Future<GatewayPayment> verify(String reference) async {
    verified.add(reference);
    return _next(verifyAnswers, verified.length - 1, GatewayPayment.fromJson);
  }
}

/// Stands in for the Google map in widget tests: a button "moves" the pin.
Widget fakePinMap({
  required double lat,
  required double lng,
  required void Function(double lat, double lng) onMoved,
  required String semanticLabel,
}) => Column(
  children: [
    Text('pin $lat,$lng'),
    TextButton(
      onPressed: () => onMoved(9.0765, 7.3986),
      child: const Text('move pin'),
    ),
  ],
);
