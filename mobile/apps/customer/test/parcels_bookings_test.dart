import 'package:customer_app/bookings/book_service_screen.dart';
import 'package:customer_app/catalogue/models.dart';
import 'package:customer_app/checkout/checkout_screen.dart';
import 'package:customer_app/parcels/new_parcel_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'checkout_flow_test.dart' show go;
import 'discover_test.dart' show signedIn, tapOn;
import 'orders_test.dart' show leave, withOrder;
import 'support/fake_catalogue.dart';
import 'support/fake_checkout.dart';
import 'support/fake_orders.dart';
import 'support/fake_parcels.dart';

Future<void> tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tapOn(tester, find.text(text).first);
}

Future<void> chooseAddress(WidgetTester tester, int index, String label) async {
  final choose = find.text('Choose an address');
  await tester.ensureVisible(choose.at(index));
  await tester.pumpAndSettle();
  await tapOn(tester, choose.at(index));
  await tapOn(tester, find.text(label).last);
}

void main() {
  group('send a parcel', () {
    testWidgets('what, where, when and who pays, operator, then place it', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await go(tester, h, '/parcel/new');

      // Step 1: what.
      await tapOn(tester, find.text('Continue'));
      expect(find.text("Choose what you're sending."), findsOneWidget);
      await tapOn(tester, find.text('Documents'));
      await tester.enterText(find.widgetWithText(TextField, 'Weight'), '1.5');
      await tapOn(tester, find.text('Continue'));

      // Step 2: where. The pickup contact is the customer.
      expect(find.text('Pick up from'), findsOneWidget);
      expect(find.text('Ada Obi'), findsOneWidget);
      await tapOn(tester, find.text('Continue'));
      expect(find.text('Required'), findsWidgets);
      await chooseAddress(tester, 0, 'Office');
      await chooseAddress(tester, 0, 'Home');
      await tester.enterText(
        find.widgetWithText(TextFormField, "Recipient's name"),
        'Bola',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Phone number').last,
        '08031112222',
      );
      await tapText(tester, 'Continue');

      // Step 3: when and who pays.
      await tapOn(tester, find.text('Recipient pays'));
      await tapOn(tester, find.text('See prices'));
      final sent = h.parcels.optionCalls.single;
      expect(sent['package_type_id'], 'pt-docs');
      expect(sent['weight_g'], 1500);
      expect(sent['payer'], 'recipient');
      final stops = sent['stops']! as List;
      expect((stops.first as Map)['line1'], '2 Work Road');
      expect((stops.last as Map)['contact_name'], 'Bola');

      // Step 4: operator. The only one that can take it is chosen.
      expect(find.text('Swift Riders'), findsOneWidget);
      expect(find.text('₦1,500.00'), findsOneWidget);
      expect(
        find.text('Needs the weight: add it in the first step.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Continue'));
      expect(h.parcels.quoteCalls.single['operator_id'], 'op-swift');

      // Step 5: pay. Cash is paid by the recipient.
      expect(find.text('Delivery'), findsOneWidget);
      await tapText(tester, 'Recipient pays cash at drop-off');
      await tapText(tester, 'Place order · ₦1,500.00');
      expect(h.checkout.placed.single.quoteId, 'q-parcel');
      expect(h.checkout.placed.single.method, 'pay_on_delivery');
      expect(find.byType(OrderPlacedScreen), findsOneWidget);
    });

    testWidgets(
      'will not go on with a drop-off in the same place as the pickup',
      (tester) async {
        final h = await signedIn(tester);
        await go(tester, h, '/parcel/new');
        await tapOn(tester, find.text('Documents'));
        await tester.enterText(find.widgetWithText(TextField, 'Weight'), '1');
        await tapOn(tester, find.text('Continue'));

        await chooseAddress(tester, 0, 'Home');
        await chooseAddress(tester, 0, 'Home');
        await tester.enterText(
          find.widgetWithText(TextFormField, "Recipient's name"),
          'Bola',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Phone number').last,
          '08031112222',
        );
        await tapText(tester, 'Continue');
        expect(
          find.text(
            'This drop-off is in the same place as the stop before it. '
            'Check the map pin of each address.',
          ),
          findsOneWidget,
        );
        expect(find.text('See prices'), findsNothing);

        // Choosing another place clears it and moves on.
        await tester.ensureVisible(find.textContaining('1 Test Street').last);
        await tapOn(tester, find.textContaining('1 Test Street').last);
        await tapOn(tester, find.text('Office').last);
        expect(find.textContaining('same place'), findsNothing);
        await tapText(tester, 'Continue');
        expect(find.text('See prices'), findsOneWidget);
        expect(h.parcels.optionCalls, isEmpty);
      },
    );

    testWidgets('adds and removes drop-offs up to the limit', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/parcel/new');
      await tapOn(tester, find.text('Small box'));
      await tapOn(tester, find.text('Continue'));

      await tapText(tester, 'Add another drop-off');
      expect(find.text('Drop-off 2'), findsOneWidget);
      // Pickup + 2 drop-offs is the limit of 3 stops.
      expect(find.text('Add another drop-off'), findsNothing);
      await tapOn(tester, find.byTooltip('Remove this drop-off'));
      expect(find.text('Drop-off 2'), findsNothing);
      expect(find.text('Add another drop-off'), findsOneWidget);
    });

    testWidgets('says when no operator covers the addresses', (tester) async {
      final h = await signedIn(tester);
      h.parcels.answer = const [];
      await go(tester, h, '/parcel/new');
      await tapOn(tester, find.text('Documents'));
      await tapOn(tester, find.text('Continue'));
      await chooseAddress(tester, 0, 'Office');
      await chooseAddress(tester, 0, 'Home');
      await tester.enterText(
        find.widgetWithText(TextFormField, "Recipient's name"),
        'Bola',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Phone number').last,
        '08031112222',
      );
      await tapText(tester, 'Continue');
      await tapOn(tester, find.text('See prices'));
      expect(find.text('No operator can take this parcel'), findsOneWidget);
    });

    testWidgets('the Parcels tile on Home starts a parcel', (tester) async {
      final catalogue = FakeCatalogue()
        ..types = const [
          VendorType(slug: 'food', name: 'Food'),
          VendorType(slug: 'parcels', name: 'Parcels'),
        ];
      await signedIn(tester, catalogue: catalogue);
      await tapOn(tester, find.text('Parcels'));
      expect(find.byType(NewParcelScreen), findsOneWidget);
    });
  });

  group('book a service', () {
    testWidgets('a service page offers Book instead of Add to cart', (
      tester,
    ) async {
      final h = await signedIn(tester);
      h.catalogue.extraProducts[cleaning.id] = cleaning;
      await go(tester, h, '/p/${cleaning.id}');
      expect(find.textContaining('Add to cart'), findsNothing);
      await tapOn(tester, find.text('Book'));
      expect(find.byType(BookServiceScreen), findsOneWidget);
    });

    testWidgets('units, day, time and place, then the policy and pay', (
      tester,
    ) async {
      final h = await signedIn(tester);
      h.catalogue.extraProducts[cleaning.id] = cleaning;
      await go(tester, h, '/book/${cleaning.id}');

      expect(find.text('2 hours'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Increase quantity'));
      expect(find.text('3 hours'), findsOneWidget);
      expect(h.bookings.slotCalls.last.units, 3);

      await tapText(tester, 'Continue');
      expect(find.text('Choose a time to continue.'), findsOneWidget);
      await tapOn(tester, find.text('10:00 AM'));
      await tapText(tester, 'Continue');
      expect(find.text('Choose where the job happens.'), findsOneWidget);
      await tapText(tester, 'Office');
      expect(
        find.text('A call-out fee of ₦500.00 applies at your place.'),
        findsOneWidget,
      );
      await tapText(tester, 'Continue');

      final sent = h.bookings.quoteCalls.single;
      expect(sent['service_id'], 'svc-clean');
      expect(sent['units'], 3);
      expect(sent['location'], 'at_customer');
      expect(sent['address_id'], 'a-2');
      expect(sent['starts_at'], '2030-01-01T10:00:00.000Z');

      expect(find.text('Call-out fee'), findsOneWidget);
      expect(
        find.textContaining('Free to cancel until 12 hours before the start'),
        findsOneWidget,
      );
      await tapText(tester, 'Pay after the service');
      await tester.enterText(
        find.widgetWithText(TextField, 'Note for the provider (optional)'),
        'Bring a ladder',
      );
      await tapText(tester, 'Place order · ₦10,500.00');
      expect(h.checkout.placed.single.method, 'pay_on_delivery');
      expect(h.checkout.placed.single.note, 'Bring a ladder');
      expect(find.byType(OrderPlacedScreen), findsOneWidget);
    });

    testWidgets('at the provider needs no address', (tester) async {
      final h = await signedIn(tester);
      h.catalogue.extraProducts[cleaning.id] = cleaning;
      await go(tester, h, '/book/${cleaning.id}');
      await tapOn(tester, find.text('9:00 AM'));
      await tapText(tester, "At the provider's place");
      await tapText(tester, 'Continue');
      final sent = h.bookings.quoteCalls.single;
      expect(sent['location'], 'at_provider');
      expect(sent.containsKey('address_id'), isFalse);
    });

    testWidgets('a time taken meanwhile asks for another', (tester) async {
      final h = await signedIn(tester);
      h.catalogue.extraProducts[cleaning.id] = cleaning;
      h.bookings.quoteAnswers = [
        apiError(
          'slot_unavailable',
          status: 409,
          message: 'That time was just taken.',
        ),
      ];
      await go(tester, h, '/book/${cleaning.id}');
      await tapOn(tester, find.text('9:00 AM'));
      await tapText(tester, "At the provider's place");
      final before = h.bookings.slotCalls.length;
      await tapText(tester, 'Continue');
      expect(find.text('That time was just taken.'), findsOneWidget);
      expect(h.bookings.slotCalls.length, greaterThan(before));
    });

    testWidgets('a quote that ran out is priced again before placing', (
      tester,
    ) async {
      final h = await signedIn(tester);
      h.catalogue.extraProducts[cleaning.id] = cleaning;
      h.bookings.quoteAnswers = [
        quoteJson(id: 'q-old', subtotal: 1000000),
        quoteJson(id: 'q-new', subtotal: 1200000),
      ];
      h.checkout.placeAnswers = [
        apiError('quote_expired', status: 410),
        FakeCheckoutRepository.orderJson(),
      ];
      await go(tester, h, '/book/${cleaning.id}');
      await tapOn(tester, find.text('9:00 AM'));
      await tapText(tester, "At the provider's place");
      await tapText(tester, 'Continue');
      await tapText(tester, 'Pay after the service');
      await tapText(tester, 'Place order · ₦10,500.00');

      expect(find.textContaining('is now ₦12,500.00'), findsOneWidget);
      await tapText(tester, 'Place order · ₦12,500.00');
      expect(h.checkout.placed.map((p) => p.quoteId), ['q-old', 'q-new']);
      expect(h.checkout.placed[0].key, isNot(h.checkout.placed[1].key));
    });
  });

  group('order details', () {
    Map<String, Object?> booking({
      String status = 'completed',
      bool canConfirm = true,
      int fee = 0,
    }) => {
      ...orderJson(status: status, type: 'services', handoverCode: '7310'),
      'can_cancel': status == 'confirmed',
      'booking': {
        'units': 2,
        'starts_at': '2030-01-01T10:00:00Z',
        'ends_at': '2030-01-01T12:00:00Z',
        'location': 'at_customer',
        'can_confirm': canConfirm,
        'can_report_problem': canConfirm,
        'cancellation_fee': money(fee),
        'auto_confirms_at': canConfirm ? '2030-01-03T12:00:00Z' : null,
      },
    };

    testWidgets('a booking shows its start code, time and place', (
      tester,
    ) async {
      final h = await withOrder(
        tester,
        booking(status: 'confirmed', canConfirm: false),
      );
      await go(tester, h, '/o/WGD-ABC123');
      expect(find.textContaining('Give this start code'), findsOneWidget);
      expect(find.text('7310'), findsOneWidget);
      expect(find.text('At your place'), findsOneWidget);
      expect(find.text('Your provider'), findsOneWidget);
      await leave(tester, h);
    });

    testWidgets('confirms a finished job', (tester) async {
      final h = await withOrder(tester, booking());
      await go(tester, h, '/o/WGD-ABC123');
      expect(find.textContaining('confirmed automatically'), findsOneWidget);
      await tapText(tester, 'The job is done');
      expect(h.orders.confirmed, ['WGD-ABC123']);
      expect(find.text('Thanks! The job is confirmed.'), findsOneWidget);
      expect(find.text('The job is done'), findsNothing);
    });

    testWidgets('reports a job that was not done right', (tester) async {
      final h = await withOrder(tester, booking());
      await go(tester, h, '/o/WGD-ABC123');
      await tapText(tester, "Something wasn't right");
      await tester.enterText(find.byType(TextField), 'bad');
      await tapOn(tester, find.text('Send'));
      expect(find.text('Please write at least 5 characters.'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'The floor is still dirty.',
      );
      await tapOn(tester, find.text('Send'));
      expect(h.orders.disputes.single.reason, 'The floor is still dirty.');
    });

    testWidgets('cancelling late shows the fee first', (tester) async {
      final h = await withOrder(
        tester,
        booking(status: 'confirmed', canConfirm: false, fee: 500000),
      );
      await go(tester, h, '/o/WGD-ABC123');
      await tapText(tester, 'Cancel order');
      expect(
        find.textContaining('cancelling now costs ₦5,000.00'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Keep order'));
      await leave(tester, h);
    });

    testWidgets('a parcel lists its stops with their codes', (tester) async {
      final h = await withOrder(tester, {
        ...orderJson(
          type: 'parcels',
          status: 'picked_up',
          handoverCode: '5555',
        ),
        'parcel': {
          'package_type': {'id': 'pt-docs', 'name': 'Documents'},
          'payer': 'recipient',
          'stops': [
            {
              'sequence': 1,
              'kind': 'pickup',
              'address': {'line1': '2 Work Road'},
              'contact_name': 'Ada Obi',
              'contact_phone': '+2348031234567',
              'needs_code': false,
              'code': null,
              'done_at': '2026-12-27T09:10:00Z',
            },
            {
              'sequence': 2,
              'kind': 'dropoff',
              'address': {
                'line1': '1 Test Street',
                'landmark': 'By the mosque',
              },
              'contact_name': 'Bola',
              'contact_phone': '+2348031112222',
              'needs_code': true,
              'code': '5555',
              'done_at': null,
            },
          ],
        },
      });
      await go(tester, h, '/o/WGD-ABC123');
      expect(find.text('Documents · Recipient pays'), findsOneWidget);
      expect(find.text('Pickup'), findsOneWidget);
      expect(find.text('Drop-off 1'), findsOneWidget);
      expect(find.text('5555'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Code for this stop: 5 5 5 5')),
        findsOneWidget,
      );
      expect(find.textContaining("Share each drop-off's code"), findsOneWidget);
      // No separate handover card: the code is with its stop.
      expect(find.textContaining('Give this code'), findsNothing);
      await leave(tester, h);
    });
  });
}
