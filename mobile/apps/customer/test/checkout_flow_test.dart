import 'dart:async';

import 'package:customer_app/addresses/address_repository.dart';
import 'package:customer_app/cart/cart.dart';
import 'package:customer_app/checkout/checkout_repository.dart';
import 'package:customer_app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cart_checkout_test.dart' show jollofWithBeef, suya;
import 'discover_test.dart' show signedIn, tapOn;
import 'support/fake_checkout.dart';
import 'support/harness.dart';

Future<void> go(WidgetTester tester, Harness h, String path) async {
  unawaited(h.container.read(routerProvider).push(path));
  await tester.pumpAndSettle();
}

Future<void> fillCart(Harness h) =>
    h.container.read(cartProvider.notifier).add(jollofWithBeef());

void main() {
  testWidgets(
    'adds to the cart from a product, asks before switching stores, edits the cart',
    (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/p/p-1');
      await tapOn(tester, find.text('Beef'));
      await tester.tap(find.text('Add to cart · ₦1,800'));
      await tester.pumpAndSettle();
      expect(find.text('Jollof rice added to your cart'), findsOneWidget);
      expect(find.byTooltip('Cart, 1 item'), findsOneWidget);

      // Beef + plantain twice, then once more: one line of 3.
      final cart = h.container.read(cartProvider.notifier);
      await cart.add(jollofWithBeef());
      expect(await cart.add(jollofWithBeef(quantity: 1)), AddResult.added);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Cart, 4 items'));
      await tester.pumpAndSettle();
      expect(find.text('Mama Put Kitchen'), findsOneWidget);
      expect(find.text('Beef, Plantain'), findsOneWidget);
      expect(find.text('₦1,800'), findsOneWidget);
      expect(find.text('₦6,000'), findsOneWidget);
      expect(find.text('₦7,800'), findsOneWidget); // subtotal

      await tester.tap(find.byTooltip('Increase quantity').last);
      await tester.pumpAndSettle();
      expect(find.text('₦8,000'), findsOneWidget);
      expect(find.text('₦9,800'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Promo code'),
        'save10',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Note for the store'),
        'No pepper',
      );
      await tester.pumpAndSettle();
      final saved = h.container.read(cartProvider).value!;
      expect(saved.couponCode, 'SAVE10');
      expect(saved.note, 'No pepper');

      await tester.tap(find.text('Clear').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear').last);
      await tester.pumpAndSettle();
      expect(find.text('Your cart is empty'), findsOneWidget);
    },
  );

  testWidgets('a product from another store offers a new cart', (tester) async {
    final h = await signedIn(tester);
    await fillCart(h);
    h.catalogue.extraProducts['p-9'] = suya;
    await go(tester, h, '/p/p-9');
    await tester.tap(find.text('Add to cart · ₦2,000'));
    await tester.pumpAndSettle();
    expect(find.text('Start a new cart?'), findsOneWidget);
    expect(find.textContaining('items from Mama Put Kitchen'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      h.container.read(cartProvider).value!.vendor.name,
      'Mama Put Kitchen',
    );

    await tester.tap(find.text('Add to cart · ₦2,000'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start new cart'));
    await tester.pumpAndSettle();
    expect(h.container.read(cartProvider).value!.vendor.name, 'Suya Spot');
  });

  testWidgets('checks out in three steps and pays on delivery', (tester) async {
    final h = await signedIn(tester);
    await fillCart(h);
    await go(tester, h, '/cart');
    await tester.tap(find.text('Go to checkout'));
    await tester.pumpAndSettle();

    // 1. Delivery: the default address is chosen and the server's fee shown.
    expect(find.text('1. Delivery'), findsOneWidget);
    expect(find.text('Delivery ₦500.00'), findsOneWidget);
    expect(find.text('25–40 min'), findsOneWidget);
    expect(h.checkout.quotes.last['address_id'], 'a-1');
    await tester.tap(find.text('Office'));
    await tester.pumpAndSettle();
    expect(h.checkout.quotes.last['address_id'], 'a-2');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // 2. Payment and tip: continue needs a method.
    expect(find.text('Pay with'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
    h.checkout.quoteAnswers = [quoteJson(tip: 20000)];
    await tester.tap(find.text('₦200'));
    await tester.pumpAndSettle();
    expect(h.checkout.quotes.last['tip_kobo'], 20000);
    await tapOn(tester, find.text('Pay on delivery'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // 3. Review: the server's breakdown, then place.
    expect(find.text('Jollof rice'), findsOneWidget);
    expect(find.text('Large'), findsOneWidget);
    expect(find.text('Tip'), findsOneWidget);
    expect(find.text('₦4,900.00'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Note for the store'),
      'Call at the gate',
    );
    await tester.tap(find.text('Place order · ₦4,900.00'));
    await tester.pumpAndSettle();

    expect(h.checkout.placed.single.method, 'pay_on_delivery');
    expect(h.checkout.placed.single.note, 'Call at the gate');
    expect(find.text('Order placed'), findsWidgets);
    expect(find.textContaining('WGD-ABC123'), findsOneWidget);
    expect(h.container.read(cartProvider).value, isNull);
  });

  testWidgets(
    'back goes to the previous step, and a wallet that is too low says so',
    (tester) async {
      final h = await signedIn(tester);
      await fillCart(h);
      h.checkout.quoteAnswers = [
        quoteJson(
          unavailable: {
            'wallet': 'insufficient_balance',
            'flutterwave': 'disabled',
          },
        ),
      ];
      await go(tester, h, '/checkout');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(
        find.text('Your wallet balance is too low for this order.'),
        findsOneWidget,
      );
      expect(find.textContaining('Flutterwave'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Deliver to'), findsOneWidget);
    },
  );

  testWidgets('pickup hides the address and the tip', (tester) async {
    final h = await signedIn(tester);
    await fillCart(h);
    await go(tester, h, '/checkout');
    h.checkout.quoteAnswers = [quoteJson(fulfilment: 'pickup')];
    await tester.tap(find.text('Pickup'));
    await tester.pumpAndSettle();
    expect(find.text('Deliver to'), findsNothing);
    expect(find.text('Pick up from'), findsOneWidget);
    expect(h.checkout.quotes.last['fulfilment'], 'pickup');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Tip your rider'), findsNothing);
  });

  testWidgets('shows a changed price before placing again', (tester) async {
    final h = await signedIn(tester);
    await fillCart(h);
    h.checkout.placeAnswers = [
      QuoteChanged(Quote.fromJson(quoteJson(id: 'q-2', subtotal: 460000))),
      FakeCheckoutRepository.orderJson(),
    ];
    await go(tester, h, '/checkout');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Pay on delivery'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place order · ₦4,700.00'));
    await tester.pumpAndSettle();

    expect(find.text('The price has changed'), findsOneWidget);
    expect(
      find.textContaining('was ₦4,700.00 and is now ₦5,100.00'),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.tap(find.text('Place order · ₦5,100.00'));
    await tester.pumpAndSettle();
    expect(h.checkout.placed.last.quoteId, 'q-2');
    expect(find.text('Order placed'), findsWidgets);
  });

  testWidgets('a store problem is shown with the way back to the cart', (
    tester,
  ) async {
    final h = await signedIn(tester);
    await fillCart(h);
    h.checkout.quoteAnswers = [
      apiError('out_of_stock', message: 'An item in your cart has run out.'),
    ];
    await go(tester, h, '/cart');
    await tester.tap(find.text('Go to checkout'));
    await tester.pumpAndSettle();
    expect(find.text('An item in your cart has run out.'), findsOneWidget);
    await tester.tap(find.text('Edit cart'));
    await tester.pumpAndSettle();
    expect(find.text('Go to checkout'), findsOneWidget);
  });

  testWidgets('pays by card on the secure page and confirms with the server', (
    tester,
  ) async {
    final h = await signedIn(tester);
    await fillCart(h);
    h.checkout
      ..placeAnswers = [
        FakeCheckoutRepository.orderJson(
          status: 'awaiting_payment',
          method: 'paystack',
        ),
      ]
      ..verifyAnswers = [
        FakeCheckoutRepository.paymentJson(),
        FakeCheckoutRepository.paymentJson(status: 'succeeded'),
      ];
    await go(tester, h, '/checkout');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Card, transfer or USSD (Paystack)'));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place order · ₦4,700.00'));
    await tester.pumpAndSettle();

    expect(h.browsed.single.toString(), 'https://checkout.example/ref-1');
    expect(find.text('Finish paying on the secure page'), findsOneWidget);

    // Not through yet: say so, and offer to look again.
    await tester.tap(find.text("I've paid — check now"));
    await tester.pumpAndSettle();
    expect(find.text("We haven't received your payment yet"), findsOneWidget);
    await tester.tap(find.text("I've paid — check now"));
    await tester.pumpAndSettle();

    expect(h.checkout.verified, ['ref-1', 'ref-1']);
    expect(find.text('Order placed'), findsWidgets);
  });

  testWidgets('a failed card payment can be tried again', (tester) async {
    final h = await signedIn(tester);
    h.checkout
      ..verifyAnswers = [FakeCheckoutRepository.paymentJson(status: 'failed')]
      ..payAnswers = [FakeCheckoutRepository.paymentJson()];
    await go(tester, h, '/pay/WGD-ABC123');
    await tester.tap(find.text("I've paid — check now"));
    await tester.pumpAndSettle();
    expect(find.text("Payment didn't go through"), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(h.checkout.pays, 2);
    expect(h.browsed, hasLength(2));
  });

  testWidgets(
    'an order already paid elsewhere goes straight to "order placed"',
    (tester) async {
      final h = await signedIn(tester);
      h.checkout.payAnswers = [
        apiError('order_not_payable', status: 409, meta: {'status': 'placed'}),
      ];
      await go(tester, h, '/pay/WGD-ABC123');
      expect(find.text('Order placed'), findsWidgets);
      expect(h.browsed, isEmpty);
    },
  );

  group('addresses', () {
    testWidgets(
      'adds an address from checkout with the pin, landmark and campus building',
      (tester) async {
        final h = await signedIn(tester);
        await fillCart(h);
        h.addresses.pinInfo = const PinInfo(
          covered: true,
          line1: '12 Akoka Road',
          area: 'Akoka',
          city: 'Lagos',
          zoneName: 'Unilag',
          isCampus: true,
          buildings: ['Moremi Hall', 'Jaja Hall'],
        );
        await go(tester, h, '/checkout');
        await tapOn(tester, find.text('Add an address'));

        expect(find.text('New address'), findsOneWidget);
        expect(
          find.text('12 Akoka Road'),
          findsOneWidget,
        ); // filled from the pin
        expect(find.text('Akoka'), findsOneWidget);
        expect(find.text('Unilag, Lagos'), findsOneWidget);

        await tapOn(tester, find.text('Save address'));
        expect(
          find.text('Add a landmark so the rider can find you.'),
          findsOneWidget,
        );
        expect(h.addresses.created, isEmpty);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Landmark'),
          'Opposite the blue gate',
        );
        await tapOn(tester, find.text('Hall or building'));
        await tester.tap(find.text('Jaja Hall').last);
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('Hostel'));
        await tapOn(tester, find.text('Save address'));
        // The pin is still where the form started: place it first.
        expect(
          find.text(
            'Put the pin on this address first: search for it, move the map, '
            'or use your location.',
          ),
          findsOneWidget,
        );
        expect(h.addresses.created, isEmpty);
        await tester.ensureVisible(find.text('move pin'));
        await tester.tap(find.text('move pin'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.textContaining('Put the pin'), findsNothing);
        await tapOn(tester, find.text('Save address'));

        final sent = h.addresses.created.single;
        expect(sent['line1'], '12 Akoka Road');
        expect(sent['landmark'], 'Opposite the blue gate');
        expect(sent['campus_building'], 'Jaja Hall');
        expect(sent['label'], 'Hostel');
        expect(sent['area'], 'Akoka');
        expect(sent.containsKey('is_default'), isFalse);
        // Back in checkout, priced for the new address.
        expect(find.text('Deliver to'), findsOneWidget);
        expect(h.checkout.quotes.last['address_id'], 'a-new');
      },
    );

    testWidgets('will not save where we do not deliver', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/addresses/new');
      h.addresses.pinInfo = const PinInfo(covered: false);
      await tester.tap(find.text('move pin'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(h.addresses.pins.last, (lat: 9.0765, lng: 7.3986));
      expect(find.text("We don't deliver here yet."), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save address'),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets(
      'a failed pin check can be retried, and a typed line 1 is kept',
      (tester) async {
        final h = await signedIn(tester);
        h.addresses.pinError = apiError('network_error', status: 0);
        await go(tester, h, '/addresses/new');
        expect(find.text("We couldn't check this spot."), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Street address or building'),
          'Block C, Flat 4',
        );
        h.addresses.pinError = null;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('Block C, Flat 4'), findsOneWidget);
        expect(find.text('Yaba, Lagos'), findsOneWidget);
      },
    );

    testWidgets('using my location places the pin', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/addresses/new');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Landmark'),
        'Opposite the blue gate',
      );
      await tester.tap(find.byTooltip('Use my location'));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Save address'));
      expect(find.textContaining('Put the pin'), findsNothing);
      expect(h.addresses.created, hasLength(1));
    });

    testWidgets('searches for a place and moves the pin there', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/addresses/new');
      await tester.tap(find.text('Search for a street, estate or building'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'moremi');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(h.addresses.searches, ['moremi']);
      await tester.tap(find.text('Moremi Hall'));
      await tester.pumpAndSettle();

      expect(find.text('pin 6.5171,3.3893'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Moremi Hall'), findsOneWidget);
    });

    testWidgets('falls back to the pin when search is off', (tester) async {
      final h = await signedIn(tester);
      h.addresses.searchError = apiError('places_unavailable', status: 503);
      await go(tester, h, '/addresses/new');
      await tester.tap(find.text('Search for a street, estate or building'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'yaba');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Search is not available right now'), findsOneWidget);
      await tester.tap(find.text('Use the map pin instead'));
      await tester.pumpAndSettle();
      expect(find.text('New address'), findsOneWidget);
    });

    testWidgets('lists, edits, makes default and deletes saved addresses', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await go(tester, h, '/addresses');
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Office'), findsOneWidget);
      expect(find.byIcon(Icons.star), findsOneWidget);

      await tester.tap(find.byTooltip('More actions').first); // Office
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make default'));
      await tester.pumpAndSettle();
      expect(
        h.addresses.saved.firstWhere((a) => a.id == 'a-2').isDefault,
        isTrue,
      );

      await tester.tap(find.byTooltip('More actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(h.addresses.deleted, ['a-2']);
      expect(find.text('Office'), findsNothing);

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(find.text('Edit address'), findsOneWidget);
      expect(
        find.text('1 Test Street'),
        findsOneWidget,
      ); // not replaced by the pin's address
      await tapOn(tester, find.text('Save address'));
      expect(h.addresses.updated['a-1']!['landmark'], 'By the mosque');
    });
  });
}
