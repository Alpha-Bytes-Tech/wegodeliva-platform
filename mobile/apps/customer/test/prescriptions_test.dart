import 'package:customer_app/catalogue/models.dart' hide Page;
import 'package:customer_app/orders/order_screen.dart';
import 'package:customer_app/prescriptions/prescription_screen.dart';
import 'package:customer_app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_test.dart' show leaveAll;
import 'checkout_flow_test.dart' show go;
import 'discover_test.dart' show signedIn, tapOn;
import 'parcels_bookings_test.dart' show tapText;
import 'support/fake_account.dart' show testPhoto;
import 'support/fake_checkout.dart' show apiError;
import 'support/fake_orders.dart';

const amoxicillin = Product(
  id: 'p-rx',
  name: 'Amoxicillin 500mg',
  price: Money(250000, '₦2,500.00'),
  vendorId: 'v-3',
  vendorSlug: 'pharma-plus',
  vendorName: 'Pharma Plus',
  requiresPrescription: true,
);

void main() {
  testWidgets('sends a prescription from the pharmacy and waits for its price', (
    tester,
  ) async {
    final h = await signedIn(tester);
    await go(tester, h, '/v/pharma-plus');
    await tapText(tester, 'Have a prescription?');
    expect(find.byType(PrescriptionScreen), findsOneWidget);

    // Nothing to send without a photo.
    final send = find.widgetWithText(FilledButton, 'Send to Pharma Plus');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);

    h.pickedPhotos.add(testPhoto);
    await tapText(tester, 'Take a photo');
    expect(find.text('Photos (1 of 3)'), findsOneWidget);
    expect(find.byTooltip('Remove photo 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Prescription photo 1'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Twice a day');
    await tapOn(tester, send);

    expect(h.uploaded, ['prescription/1.jpg']);
    final sent = h.orders.prescriptions.single;
    expect(sent['vendor_id'], 'v-3');
    expect(sent['attachment_paths'], ['prescription/1.jpg']);
    expect(sent['fulfilment'], 'delivery');
    expect(sent['address_id'], 'a-1');
    expect(sent['items'], isEmpty);
    expect(sent['note'], 'Twice a day');

    // The order waits for the pharmacy, with no price yet.
    expect(find.byType(OrderScreen), findsOneWidget);
    expect(find.text('Your prescription'), findsOneWidget);
    expect(find.text('1 file sent'), findsOneWidget);
    expect(
      find.text(
        'Pharma Plus is checking your prescription and will send you a price.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('The pharmacy will confirm the items and the price.'),
      findsOneWidget,
    );
    expect(find.text('₦5,000.00'), findsNothing);
    await leaveAll(tester, h);
  });

  testWidgets('a prescription-only product goes to the prescription form', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.catalogue.extraProducts[amoxicillin.id] = amoxicillin;
    await go(tester, h, '/p/p-rx');
    expect(find.text('Add to cart · ₦2,500.00'), findsNothing);
    await tapText(tester, 'Order with a prescription');

    expect(find.byType(PrescriptionScreen), findsOneWidget);
    expect(find.text('Amoxicillin 500mg'), findsOneWidget);
    h.pickedPhotos.add(testPhoto);
    await tapText(tester, 'Choose a photo');
    await tapText(tester, 'Send to Pharma Plus');
    expect(h.orders.prescriptions.single['items'], ['p-rxx1']);
    await leaveAll(tester, h);
  });

  testWidgets('shows why a prescription could not be sent, and can retry', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.orders.prescriptionError = apiError(
      'vendor_closed',
      status: 422,
      message: 'This store is closed.',
    );
    await go(tester, h, PrescriptionRoutes.send('pharma-plus'));
    h.pickedPhotos.add(testPhoto);
    await tapText(tester, 'Take a photo');
    await tapText(tester, 'Send to Pharma Plus');
    expect(find.text('This store is closed.'), findsOneWidget);
    expect(find.byType(PrescriptionScreen), findsOneWidget);

    h.orders.prescriptionError = null;
    await tapText(tester, 'Send to Pharma Plus');
    // The photo was uploaded once; the retry sends the same key.
    expect(h.uploaded, hasLength(1));
    expect(h.orders.prescriptions, hasLength(2));
    expect(h.orders.prescriptions[0]['key'], h.orders.prescriptions[1]['key']);
    expect(find.byType(OrderScreen), findsOneWidget);
    await leaveAll(tester, h);
  });

  testWidgets('reviews the price and approves with pay on delivery', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.orders.put(rxOrderJson(status: 'awaiting_payment', priced: true));
    await go(tester, h, '/o/WGD-RX0001');

    expect(find.text('Review and pay'), findsOneWidget);
    expect(find.text('Swapped for a cheaper brand.'), findsOneWidget);
    expect(find.text('₦5,000.00'), findsWidgets);
    final approve = find.widgetWithText(
      FilledButton,
      'Approve and pay ₦5,500.00',
    );
    expect(tester.widget<FilledButton>(approve).onPressed, isNull);
    // The wallet cannot cover it.
    expect(
      find.text('Your wallet balance is too low for this order.'),
      findsOneWidget,
    );

    await tapText(tester, 'Pay on delivery');
    await tapOn(tester, approve);
    expect(h.orders.approvals.single, (
      code: 'WGD-RX0001',
      method: 'pay_on_delivery',
    ));
    expect(find.text('Review and pay'), findsNothing);
    expect(find.text('Your prescription'), findsOneWidget);
    await leaveAll(tester, h);
  });

  testWidgets('approving with a card goes on to payment', (tester) async {
    final h = await signedIn(tester);
    h.orders.put(rxOrderJson(status: 'awaiting_payment', priced: true));
    await go(tester, h, '/o/WGD-RX0001');
    await tapText(tester, 'Card, transfer or USSD (Paystack)');
    await tapText(tester, 'Approve and pay ₦5,500.00');
    expect(h.orders.approvals.single.method, 'paystack');
    expect(h.container.read(routerProvider).state.uri.path, '/pay/WGD-RX0001');
    await leaveAll(tester, h);
  });

  testWidgets('a price that can no longer be approved says why', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.orders.put(rxOrderJson(status: 'awaiting_payment', priced: true));
    h.orders.approveError = apiError(
      'price_expired',
      status: 409,
      message: 'This price is no longer valid.',
    );
    await go(tester, h, '/o/WGD-RX0001');
    await tapText(tester, 'Pay on delivery');
    await tapText(tester, 'Approve and pay ₦5,500.00');
    expect(find.text('This price is no longer valid.'), findsOneWidget);
    await leaveAll(tester, h);
  });
}
