import 'dart:convert';

import 'package:customer_app/cart/cart.dart';
import 'package:customer_app/catalogue/models.dart';
import 'package:customer_app/catalogue/option_selection.dart';
import 'package:customer_app/checkout/checkout_controller.dart';
import 'package:customer_app/checkout/checkout_repository.dart';
import 'package:customer_app/location/delivery_location.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'support/fake_catalogue.dart';
import 'support/fake_checkout.dart';
import 'support/harness.dart';

const suya = Product(
  id: 'p-9',
  name: 'Beef suya',
  price: Money(200000, '₦2,000'),
  vendorId: 'v-2',
  vendorSlug: 'suya-spot',
  vendorName: 'Suya Spot',
);

/// Jollof with beef and plantain, twice: (1,500 + 300 + 200) × 2 = ₦4,000.
OptionSelection jollofWithBeef({int quantity = 2}) {
  final protein = jollof.optionGroups[0];
  final extras = jollof.optionGroups[1];
  return OptionSelection(jollof)
      .toggle(protein, protein.options[1])
      .toggle(extras, extras.options[0])
      .withQuantity(quantity);
}

void main() {
  group('cart', () {
    late Harness h;
    late CartController cart;

    setUp(() {
      h = Harness(token: '1|token');
      cart = h.container.read(cartProvider.notifier);
    });

    Cart? current() => h.container.read(cartProvider).value;

    test(
      'adds a product with its options and prices it like the product page',
      () async {
        expect(await h.container.read(cartProvider.future), isNull);
        expect(await cart.add(jollofWithBeef()), AddResult.added);

        final c = current()!;
        expect(c.vendor.id, 'v-1');
        expect(c.vendor.name, 'Mama Put Kitchen');
        final line = c.lines.single;
        expect(line.unitKobo, 200000);
        expect(line.quantity, 2);
        expect(line.optionNames, ['Beef', 'Plantain']);
        expect(line.optionIds, ['o-beef', 'o-plantain']);
        expect(c.subtotalKobo, 400000);
        expect(c.itemCount, 2);
        expect(h.container.read(cartCountProvider), 2);
        expect(line.toQuoteJson(), {
          'product_id': 'p-1',
          'quantity': 2,
          'option_ids': ['o-beef', 'o-plantain'],
        });
      },
    );

    test(
      'merges the same product and options into one line, up to 50',
      () async {
        await cart.add(jollofWithBeef());
        await cart.add(jollofWithBeef(quantity: 1));
        expect(current()!.lines.single.quantity, 3);

        await cart.add(OptionSelection(zobo));
        expect(current()!.lines, hasLength(2));

        await cart.add(jollofWithBeef(quantity: 50));
        expect(current()!.lines.first.quantity, maxLineQuantity);
      },
    );

    test(
      'keeps one store per cart unless the customer starts a new one',
      () async {
        await cart.add(jollofWithBeef());
        expect(await cart.add(OptionSelection(suya)), AddResult.otherStore);
        expect(current()!.vendor.id, 'v-1');

        expect(
          await cart.add(OptionSelection(suya), replace: true),
          AddResult.added,
        );
        expect(current()!.vendor.id, 'v-2');
        expect(current()!.lines.single.name, 'Beef suya');
      },
    );

    test(
      'changes quantities and empties itself when the last line goes',
      () async {
        await cart.add(jollofWithBeef());
        final key = current()!.lines.single.key;
        await cart.setQuantity(key, 5);
        expect(current()!.lines.single.quantity, 5);
        await cart.setQuantity(key, 0);
        expect(current(), isNull);
        expect(h.store.values.containsKey(CartController.storeKey), isFalse);
      },
    );

    test('tidies the note and promo code', () async {
      await cart.add(jollofWithBeef());
      await cart.setNote('  no pepper  ');
      await cart.setCoupon(' save10 ');
      expect(current()!.note, 'no pepper');
      expect(current()!.couponCode, 'SAVE10');
      await cart.setNote('   ');
      await cart.setCoupon('');
      expect(current()!.note, isNull);
      expect(current()!.couponCode, isNull);
    });

    test(
      'is kept on the device between launches, and a broken copy is dropped',
      () async {
        await cart.add(jollofWithBeef());
        await cart.setNote('Gate 2');
        final saved = h.store.values[CartController.storeKey]!;

        final again = Harness(token: '1|token');
        await again.store.write(CartController.storeKey, saved);
        final restored = (await again.container.read(cartProvider.future))!;
        expect(restored.lines.single.optionNames, ['Beef', 'Plantain']);
        expect(restored.note, 'Gate 2');
        expect(jsonDecode(saved), isA<Map<String, Object?>>());

        final broken = Harness(token: '1|token');
        await broken.store.write(CartController.storeKey, '{not json');
        expect(await broken.container.read(cartProvider.future), isNull);
        expect(
          broken.store.values.containsKey(CartController.storeKey),
          isFalse,
        );
      },
    );
  });

  group('checkout', () {
    late Harness h;
    late ProviderSubscription<CheckoutState> sub;

    Future<CheckoutController> start({
      SavedAddress? chosen,
      List<SavedAddress> addresses = const [office, home],
    }) async {
      h = Harness(token: '1|token', addresses: addresses);
      await h.container.read(cartProvider.notifier).add(jollofWithBeef());
      await h.container.read(deliveryLocationProvider.future);
      if (chosen != null) {
        await h.container
            .read(deliveryLocationProvider.notifier)
            .choose(DeliveryLocation.fromAddress(chosen));
      }
      sub = h.container.listen(checkoutProvider, (_, _) {});
      addTearDown(sub.close);
      return h.container.read(checkoutProvider.notifier);
    }

    CheckoutState state() => h.container.read(checkoutProvider);

    test(
      'quotes the cart for the address being browsed, else the default',
      () async {
        final c = await start(chosen: office);
        expect(state().addressId, 'a-2');
        c.chooseInitialAddress(const [office, home]);
        expect(state().addressId, 'a-2');
        await c.refresh();

        final sent = h.checkout.quotes.single;
        expect(sent['vendor_id'], 'v-1');
        expect(sent['fulfilment'], 'delivery');
        expect(sent['address_id'], 'a-2');
        expect(sent.containsKey('tip_kobo'), isFalse);
        expect(state().quote!.total.formatted, '₦4,700.00');
        expect(state().quote!.etaMin, 25);

        // Browsing from the current position (no saved address): the default is used.
        final fresh = await start(addresses: const []);
        expect(state().addressId, isNull);
        fresh.chooseInitialAddress(const [office, home]);
        expect(state().addressId, 'a-1');
      },
    );

    test(
      'pickup sends no address and no tip; tips and schedules are sent for delivery',
      () async {
        final c = await start(chosen: home);
        await c.setTip(20000);
        expect(h.checkout.quotes.last['tip_kobo'], 20000);

        final at = DateTime.utc(2026, 12, 28, 13);
        await c.setSchedule(at);
        expect(
          h.checkout.quotes.last['scheduled_for'],
          '2026-12-28T13:00:00.000Z',
        );

        await c.setFulfilment(Fulfilment.pickup);
        final sent = h.checkout.quotes.last;
        expect(sent['fulfilment'], 'pickup');
        expect(sent.containsKey('address_id'), isFalse);
        expect(sent.containsKey('tip_kobo'), isFalse);
        expect(state().tipKobo, 0);
      },
    );

    test('waits for an address before quoting delivery', () async {
      final c = await start(addresses: const []);
      await c.refresh();
      expect(h.checkout.quotes, isEmpty);
      expect(state().quote, isNull);
    });

    test(
      'drops a refused promo code, says why and prices without it',
      () async {
        final c = await start(chosen: home);
        await h.container.read(cartProvider.notifier).setCoupon('BAD');
        h.checkout.quoteAnswers = [
          apiError(
            'coupon_invalid',
            fields: {
              'coupon_code': ['This code has expired.'],
            },
          ),
          quoteJson(),
        ];
        await c.refresh();

        expect(h.checkout.quotes.first['coupon_code'], 'BAD');
        expect(h.checkout.quotes.last.containsKey('coupon_code'), isFalse);
        expect(state().couponRejected, (
          code: 'BAD',
          message: 'This code has expired.',
        ));
        expect(state().quote, isNotNull);
        expect(h.container.read(cartProvider).value!.couponCode, isNull);

        h.checkout.quoteAnswers = [
          quoteJson(discount: 50000, coupon: 'SAVE10'),
        ];
        await c.applyCoupon('save10');
        expect(h.checkout.quotes.last['coupon_code'], 'SAVE10');
        expect(state().couponRejected, isNull);
        expect(state().quote!.discount.kobo, 50000);
      },
    );

    test('shows other quote problems with no price', () async {
      final c = await start(chosen: home);
      h.checkout.quoteAnswers = [
        apiError('vendor_closed', message: 'This store is closed right now.'),
      ];
      await c.refresh();
      expect(state().quote, isNull);
      expect(state().quoteError!.code, 'vendor_closed');
    });

    test('drops a payment method the new price rules out', () async {
      final c = await start(chosen: home);
      await c.refresh();
      c.setMethod(PayMethod.wallet);
      expect(state().usableMethod, PayMethod.wallet);

      h.checkout.quoteAnswers = [
        quoteJson(unavailable: {'wallet': 'insufficient_balance'}),
      ];
      await c.setTip(50000);
      expect(state().method, isNull);
      expect(
        state().quote!.option(PayMethod.wallet)!.reason,
        'insufficient_balance',
      );
    });

    test('places the order once, then empties the cart', () async {
      final c = await start(chosen: home);
      await c.refresh();
      c
        ..setMethod(PayMethod.payOnDelivery)
        ..setNote('  Call at the gate ');
      final key = state().idempotencyKey;
      expect(key, matches(RegExp(r'^[A-Za-z0-9]{32}$')));

      final order = await c.place();
      expect(order!.code, 'WGD-ABC123');
      final sent = h.checkout.placed.single;
      expect(sent.quoteId, 'q-1');
      expect(sent.method, 'pay_on_delivery');
      expect(sent.key, key);
      expect(sent.note, 'Call at the gate');
      expect(h.container.read(cartProvider).value, isNull);
      expect(state().idempotencyKey, isNot(key));
    });

    test(
      'retries with the same key after a network error, so no order is made twice',
      () async {
        final c = await start(chosen: home);
        await c.refresh();
        c.setMethod(PayMethod.paystack);
        h.checkout.placeAnswers = [
          apiError('network_error', status: 0),
          FakeCheckoutRepository.orderJson(
            status: 'awaiting_payment',
            method: 'paystack',
          ),
        ];

        expect(await c.place(), isNull);
        expect(state().placeError!.code, 'network_error');
        final order = await c.place();
        expect(order!.awaitingPayment, isTrue);
        expect(order.paymentMethod, PayMethod.paystack);
        expect(h.checkout.placed[0].key, h.checkout.placed[1].key);
      },
    );

    test('shows a changed price and needs a new go-ahead', () async {
      final c = await start(chosen: home);
      await c.refresh();
      c.setMethod(PayMethod.payOnDelivery);
      final key = state().idempotencyKey;
      h.checkout.placeAnswers = [
        QuoteChanged(Quote.fromJson(quoteJson(id: 'q-2', subtotal: 460000))),
        FakeCheckoutRepository.orderJson(),
      ];

      expect(await c.place(), isNull);
      expect(state().priceChanged, isTrue);
      expect(state().previousTotal, '₦4,700.00');
      expect(state().quote!.id, 'q-2');
      expect(state().quote!.total.formatted, '₦5,100.00');
      expect(state().idempotencyKey, isNot(key));
      expect(h.container.read(cartProvider).value, isNotNull);

      c.acceptNewPrice();
      expect(state().priceChanged, isFalse);
      await c.place();
      expect(h.checkout.placed.last.quoteId, 'q-2');
    });

    test(
      're-prices an expired quote and places at once when the total is the same',
      () async {
        final c = await start(chosen: home);
        await c.refresh();
        c.setMethod(PayMethod.payOnDelivery);
        h.checkout
          ..placeAnswers = [
            apiError('quote_expired'),
            FakeCheckoutRepository.orderJson(),
          ]
          ..quoteAnswers = [quoteJson(id: 'q-2')];

        final order = await c.place();
        expect(order, isNotNull);
        expect(h.checkout.placed.map((p) => p.quoteId), ['q-1', 'q-2']);
        expect(h.checkout.placed[0].key, isNot(h.checkout.placed[1].key));
      },
    );

    test(
      're-prices an expired quote and asks again when the total moved',
      () async {
        final c = await start(chosen: home);
        await c.refresh();
        c.setMethod(PayMethod.payOnDelivery);
        h.checkout
          ..placeAnswers = [apiError('quote_expired')]
          ..quoteAnswers = [quoteJson(id: 'q-2', delivery: 70000)];

        expect(await c.place(), isNull);
        expect(h.checkout.placed, hasLength(1));
        expect(state().previousTotal, '₦4,700.00');
        expect(state().quote!.total.formatted, '₦4,900.00');
      },
    );

    test('does not place without a usable payment method', () async {
      final c = await start(chosen: home);
      await c.refresh();
      expect(await c.place(), isNull);
      expect(h.checkout.placed, isEmpty);
    });
  });

  test('reads quotes, orders and payments from the server format', () {
    final q = Quote.fromJson(
      quoteJson(unavailable: {'pay_on_delivery': 'above_limit'})
        ..['price'] = {
          ...(quoteJson()['price']! as Map<String, Object?>),
          'fees': [
            {'name': 'Packaging', 'amount': money(10000)},
          ],
        },
    );
    expect(q.lines.single.options, ['Large']);
    expect(q.fees.single.name, 'Packaging');
    expect(q.option(PayMethod.payOnDelivery)!.available, isFalse);
    expect(q.option(PayMethod.payOnDelivery)!.reason, 'above_limit');
    expect(PayMethod.parse('pay_on_delivery'), PayMethod.payOnDelivery);
    expect(PayMethod.parse('cheque'), isNull);

    final p = GatewayPayment.fromJson(FakeCheckoutRepository.paymentJson());
    expect(p.checkoutUrl, 'https://checkout.example/ref-1');
    expect(p.succeeded || p.failed, isFalse);
    expect(
      GatewayPayment.fromJson(
        FakeCheckoutRepository.paymentJson(status: 'abandoned'),
      ).failed,
      isTrue,
    );
    expect(const Money(-5000, '').negated.kobo, 5000);
  });

  test(
    'sends place-order with an idempotency key and turns quote_changed into a new quote',
    () async {
      final client = _RecordingClient();
      final repo = CheckoutRepository(client);
      client.answer = {'data': FakeCheckoutRepository.orderJson()};
      await repo.place(
        quoteId: 'q-1',
        method: PayMethod.wallet,
        idempotencyKey: 'k-1',
        note: 'hi',
      );
      expect(client.headers, {'Idempotency-Key': 'k-1'});
      expect(client.body, {
        'quote_id': 'q-1',
        'payment_method': 'wallet',
        'note': 'hi',
      });

      client.error = apiError(
        'quote_changed',
        status: 409,
        meta: {'quote': quoteJson(id: 'q-9')},
      );
      await expectLater(
        repo.place(
          quoteId: 'q-1',
          method: PayMethod.wallet,
          idempotencyKey: 'k-2',
        ),
        throwsA(isA<QuoteChanged>().having((e) => e.quote.id, 'quote', 'q-9')),
      );
      client.error = apiError('quote_used', status: 409);
      await expectLater(
        repo.place(
          quoteId: 'q-1',
          method: PayMethod.wallet,
          idempotencyKey: 'k-3',
        ),
        throwsA(isA<ApiException>()),
      );
    },
  );
}

class _RecordingClient implements ApiClient {
  Map<String, Object?> answer = const {};
  ApiException? error;
  Map<String, String>? headers;
  Map<String, Object?>? body;

  @override
  Future<Map<String, Object?>> postJson(
    String path,
    Map<String, Object?> body, {
    Map<String, String>? headers,
  }) async {
    this.headers = headers;
    this.body = body;
    if (error != null) throw error!;
    return Map<String, Object?>.from(answer['data']! as Map);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
