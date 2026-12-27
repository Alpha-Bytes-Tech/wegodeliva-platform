import 'package:customer_app/cart/cart.dart';
import 'package:customer_app/cart/cart_screen.dart';
import 'package:customer_app/orders/order_controller.dart';
import 'package:customer_app/orders/orders_repository.dart';
import 'package:customer_app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'checkout_flow_test.dart' show go;
import 'discover_test.dart' show signedIn, tapOn;
import 'support/fake_account.dart';
import 'support/fake_orders.dart';
import 'support/harness.dart';

Future<Harness> withOrder(
  WidgetTester tester,
  Map<String, Object?> order,
) async {
  final h = await signedIn(tester);
  h.orders.put(order);
  return h;
}

/// Leaves an open order's screen so its live-update timers stop before the test ends.
Future<void> leave(WidgetTester tester, Harness h) async {
  h.container.read(routerProvider).pop();
  await tester.pumpAndSettle();
}

void main() {
  group('CustomerOrder', () {
    test('reads the tracking fields the details screen needs', () {
      final o = CustomerOrder.fromJson(
        orderJson(rider: {'name': 'Tunde', 'phone': '+2348000000002'}),
      );
      expect(o.vendorName, 'Mama Put Kitchen');
      expect(o.store.hasPoint, isTrue);
      expect(o.dropOff.title, 'Home');
      expect(o.dropOff.subtitle, '1 Test Street · By the mosque');
      expect(o.riderName, 'Tunde');
      expect(o.lines.single.options, ['Beef']);
      expect(o.lines.single.productId, 'p-1');
      expect(o.itemCount, 2);
      expect(o.isFinished, isFalse);
      expect(o.canReorder, isTrue);
      expect(o.timeline.map((t) => t.status), ['placed', 'accepted']);
    });

    test('card orders waiting for payment can be paid; others cannot', () {
      expect(
        CustomerOrder.fromJson(
          orderJson(status: 'awaiting_payment', paymentMethod: 'paystack'),
        ).awaitingPayment,
        isTrue,
      );
      expect(
        CustomerOrder.fromJson(
          orderJson(status: 'awaiting_payment'),
        ).awaitingPayment,
        isFalse,
      );
    });

    test('parcels and bookings cannot be ordered again', () {
      expect(
        CustomerOrder.fromJson(orderJson(type: 'parcels')).canReorder,
        isFalse,
      );
      expect(
        CustomerOrder.fromJson(orderJson(type: 'services')).canReorder,
        isFalse,
      );
    });
  });

  testWidgets('the Orders tab lists active, past and bookings, and pages', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.orders.pages = {
      'orders/active': [
        pageOf([orderJson()], next: '1'),
        pageOf([orderJson(code: 'WGD-NEXT01', status: 'placed')]),
      ],
      'orders/past': [
        pageOf([orderJson(code: 'WGD-OLD001', status: 'delivered')]),
      ],
    };
    h.container.read(routerProvider).go('/orders');
    await tester.pumpAndSettle();

    expect(find.text('Mama Put Kitchen'), findsWidgets);
    expect(find.text('Being prepared'), findsOneWidget);
    await tapOn(tester, find.text('Show more'));
    expect(find.text('Sent to the store'), findsOneWidget);
    expect(h.orders.lists.map((l) => l.cursor), contains('1'));

    await tester.tap(find.text('Past'));
    await tester.pumpAndSettle();
    expect(find.text('Delivered'), findsOneWidget);

    await tester.tap(find.text('Bookings'));
    await tester.pumpAndSettle();
    expect(find.text('No bookings yet'), findsOneWidget);
    expect(h.orders.lists.last.kind, 'bookings');
  });

  testWidgets(
    'order details show status, handover code, map, rider and totals',
    (tester) async {
      final h = await withOrder(
        tester,
        orderJson(rider: {'name': 'Tunde', 'phone': '+2348000000002'}),
      );
      await go(tester, h, '/o/wgd-abc123');

      expect(find.text('Order WGD-ABC123'), findsOneWidget);
      expect(find.text('Being prepared'), findsOneWidget);
      expect(find.text('4821'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Handover code 4 8 2 1')),
        findsOneWidget,
      );
      expect(find.text('map: Mama Put Kitchen → Home'), findsOneWidget);
      expect(find.text('Tunde'), findsOneWidget);
      expect(find.text('Packaging'), findsOneWidget);
      expect(find.text('₦4,600.00'), findsWidgets);
      expect(find.text('Cancel order'), findsNothing);

      await tapOn(tester, find.byTooltip('Call Tunde'));
      expect(h.opened.last, Uri(scheme: 'tel', path: '+2348000000002'));
      await leave(tester, h);
    },
  );

  testWidgets('a live update reloads the order; finishing stops listening', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.orders.orders['WGD-ABC123'] = [
      orderJson(),
      orderJson(status: 'picked_up'),
      orderJson(status: 'delivered', handoverCode: null),
    ];
    await go(tester, h, '/o/WGD-ABC123');
    expect(h.live.watching, ['order:o-WGD-ABC123']);
    expect(find.text('Being prepared'), findsOneWidget);

    h.live.push('order:o-WGD-ABC123');
    await tester.pumpAndSettle();
    expect(find.text('On the way'), findsOneWidget);

    h.live.push('order:o-WGD-ABC123');
    await tester.pumpAndSettle();
    expect(find.text('Delivered'), findsOneWidget);
    expect(find.text('4821'), findsNothing);
    expect(h.live.stopped, ['order:o-WGD-ABC123']);
    // A finished order has no map.
    expect(find.textContaining('map:'), findsNothing);
  });

  testWidgets('without live updates the order is read again every 30 seconds', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.orders.liveError = ApiException(
      const ApiError(code: 'realtime_unavailable', message: 'Off'),
      statusCode: 503,
    );
    h.orders.orders['WGD-ABC123'] = [orderJson(), orderJson(status: 'ready')];
    await go(tester, h, '/o/WGD-ABC123');
    expect(h.live.watching, isEmpty);
    expect(find.text('Being prepared'), findsOneWidget);

    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Ready, waiting for a rider'), findsOneWidget);

    // Leaving the screen stops the polling.
    h.container.read(routerProvider).pop();
    await tester.pumpAndSettle();
    final reads = h.orders.reads.length;
    await tester.pump(const Duration(seconds: 61));
    expect(h.orders.reads.length, reads);
  });

  testWidgets('a dropped channel falls back to polling', (tester) async {
    final h = await signedIn(tester);
    h.orders.orders['WGD-ABC123'] = [orderJson(), orderJson(status: 'ready')];
    await go(tester, h, '/o/WGD-ABC123');
    h.live.drop('order:o-WGD-ABC123');
    expect(h.live.stopped, ['order:o-WGD-ABC123']);

    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Ready, waiting for a rider'), findsOneWidget);
    await leave(tester, h);
  });

  testWidgets('cancels with a reason while the store has not accepted', (
    tester,
  ) async {
    final h = await withOrder(
      tester,
      orderJson(status: 'placed', canCancel: true),
    );
    await go(tester, h, '/o/WGD-ABC123');

    await tapOn(tester, find.widgetWithText(TextButton, 'Cancel order'));
    expect(find.text('Cancel this order?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Ordered by mistake');
    await tester.tap(find.widgetWithText(TextButton, 'Cancel order').last);
    await tester.pumpAndSettle();

    expect(h.orders.cancelled.single.reason, 'Ordered by mistake');
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Ordered by mistake'), findsOneWidget);
    expect(h.live.stopped, ['order:o-WGD-ABC123']);
  });

  testWidgets('a refused cancel shows why and the latest state', (
    tester,
  ) async {
    final h = await withOrder(
      tester,
      orderJson(status: 'placed', canCancel: true),
    );
    h.orders.cancelError = ApiException(
      const ApiError(
        code: 'not_cancellable',
        message: 'The store already accepted it.',
      ),
      statusCode: 409,
    );
    await go(tester, h, '/o/WGD-ABC123');
    h.orders.put(orderJson());

    await tapOn(tester, find.widgetWithText(TextButton, 'Cancel order'));
    await tester.tap(find.widgetWithText(TextButton, 'Cancel order').last);
    await tester.pumpAndSettle();

    expect(find.text('The store already accepted it.'), findsOneWidget);
    expect(find.text('Being prepared'), findsOneWidget);
    await leave(tester, h);
  });

  testWidgets('pay now opens payment for a card order waiting for payment', (
    tester,
  ) async {
    final h = await withOrder(
      tester,
      orderJson(status: 'awaiting_payment', paymentMethod: 'paystack'),
    );
    await go(tester, h, '/o/WGD-ABC123');
    expect(find.text('Waiting for payment'), findsOneWidget);
    expect(find.text('Pay now · ₦4,600.00'), findsOneWidget);
    await leave(tester, h);
  });

  testWidgets('reports a problem about the order with a photo', (tester) async {
    final h = await withOrder(tester, orderJson(status: 'delivered'));
    await go(tester, h, '/o/WGD-ABC123');

    await tapOn(tester, find.text('Report a problem'));
    expect(find.text('About order WGD-ABC123'), findsOneWidget);
    expect(find.text('An order'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'short');
    await tapOn(tester, find.text('Send'));
    expect(find.textContaining('at least 10 characters'), findsOneWidget);
    expect(h.account.openTickets, isEmpty);

    h.pickedPhotos.add(testPhoto);
    await tapOn(tester, find.text('Add photo'));
    expect(find.text('Photo 1'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'One pack of rice was missing.',
    );
    await tapOn(tester, find.text('Send'));

    final ticket = h.account.openTickets.single;
    expect(ticket.message, 'One pack of rice was missing.');
    expect(ticket.orderCode, 'WGD-ABC123');
    expect(ticket.category, 'order');
    expect(ticket.photos, ['support_photo/1.jpg']);
    expect(h.account.slots.single.kind, 'support_photo');
    // The new report opens.
    expect(find.text('Your report'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('order again fills the cart and says what is no longer sold', (
    tester,
  ) async {
    final h = await withOrder(tester, orderJson(status: 'delivered'));
    await go(tester, h, '/o/WGD-ABC123');

    await tapOn(tester, find.text('Order again'));
    final cart = h.container.read(cartProvider).value!;
    expect(cart.vendor.slug, 'mama-put');
    expect(cart.lines.single.quantity, 2);
    expect(find.text('Not added, no longer available: Zobo'), findsOneWidget);
    expect(find.byType(CartScreen), findsOneWidget);
  });

  testWidgets('rates the store, rider and items once each', (tester) async {
    final h = await withOrder(
      tester,
      orderJson(
        status: 'delivered',
        review: {'can_review': true, 'has_rider': true},
      ),
    );
    await go(tester, h, '/o/WGD-ABC123');
    await tapOn(tester, find.text('Rate your order'));

    expect(find.text('Send rating'), findsOneWidget);
    await tester.tap(find.byTooltip('4 stars for Mama Put Kitchen'));
    await tester.tap(find.byTooltip('5 stars for Your rider'));
    await tester.tap(find.byTooltip('5 stars for Jollof rice'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Hot and tasty');
    await tapOn(tester, find.text('Send rating'));

    final sent = h.orders.reviews.single;
    expect(sent['vendor'], (stars: 4, comment: 'Hot and tasty'));
    expect(sent['rider'], (stars: 5, comment: null));
    expect((sent['products']! as Map).keys, ['p-1']);
    // Back on the order, everything is rated: no button.
    expect(find.text('Order WGD-ABC123'), findsOneWidget);
    expect(find.text('Rate your order'), findsNothing);
  });

  test('OrderController stops everything when the screen is gone', () async {
    final h = Harness(token: '1|token');
    h.orders.put(orderJson());
    final sub = h.container.listen(orderProvider('WGD-ABC123'), (_, _) {});
    await h.container.read(orderProvider('WGD-ABC123').future);
    await Future<void>.delayed(Duration.zero);
    expect(h.live.watching, ['order:o-WGD-ABC123']);
    sub.close();
    await Future<void>.delayed(Duration.zero);
    expect(h.live.stopped, ['order:o-WGD-ABC123']);
  });
}
