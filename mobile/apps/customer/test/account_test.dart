import 'dart:async';

import 'package:customer_app/account/account_repository.dart';
import 'package:customer_app/profile/page_screen.dart';
import 'package:customer_app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'checkout_flow_test.dart' show go;
import 'discover_test.dart' show signedIn, tapOn;
import 'support/fake_account.dart';
import 'support/fake_checkout.dart' show money;

Future<void> openTab(WidgetTester tester, String tab) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('models', () {
    test('notifications link to the order or report they are about', () {
      InboxItem item(Map<String, Object?> data) => InboxItem.fromJson({
        'id': 'n',
        'title': 't',
        'body': 'b',
        'data': data,
        'read': false,
        'created_at': '2026-12-27T09:00:00Z',
      });
      expect(item({'order': 'WGD-ABC123'}).link, '/o/WGD-ABC123');
      expect(item({'ticket': 't-1'}).link, '/support/tickets/t-1');
      expect(item({}).link, isNull);
    });

    test('the wallet reads its tier limits', () {
      final w = Wallet.fromJson({
        'balance': money(750000),
        'kyc_tier': 3,
        'limits': {
          'min_topup': money(10000),
          'daily_topup': money(50000000),
          'max_balance': null,
          'topup_available': money(50000000),
        },
      });
      expect(w.maxBalance, isNull);
      expect(w.topUpAvailable.kobo, 50000000);
    });
  });

  group('wallet', () {
    testWidgets('shows balance, limits and history with filters', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await openTab(tester, 'Wallet');

      expect(find.text('₦7,500.00'), findsOneWidget);
      expect(find.text('Tier 1'), findsOneWidget);
      expect(find.text('You can add up to ₦40,000.00 today.'), findsOneWidget);
      expect(find.text('Order payment'), findsOneWidget);
      expect(find.text('Top-up'), findsOneWidget);

      await tapOn(tester, find.text('Money in'));
      expect(h.account.historyCalls.last, 'credit');
      expect(find.text('Order payment'), findsNothing);
      expect(find.text('Top-up'), findsOneWidget);

      await tapOn(tester, find.text('Money out'));
      expect(h.account.historyCalls.last, 'debit');
      expect(find.text('Top-up'), findsNothing);
    });

    testWidgets('tops up through the gateway, then confirms with the server', (
      tester,
    ) async {
      final h = await signedIn(tester);
      h.account.topUpStatuses = ['pending', 'succeeded'];
      await openTab(tester, 'Wallet');
      await tapOn(tester, find.widgetWithText(FilledButton, 'Top up'));

      // Too large for today's allowance.
      await tester.enterText(find.byType(TextField), '50000');
      await tester.pump();
      await tapOn(tester, find.text('Top up ₦50,000'));
      expect(
        find.text('You can add up to ₦40,000.00 right now.'),
        findsOneWidget,
      );
      expect(h.account.topUps, isEmpty);

      await tapOn(tester, find.text('₦2,000'));
      await tapOn(tester, find.text('Card, transfer or USSD (Flutterwave)'));
      await tapOn(tester, find.text('Top up ₦2,000'));

      expect(h.account.topUps.single.kobo, 200000);
      expect(h.account.topUps.single.gateway, 'flutterwave');
      expect(h.browsed.single, Uri.parse('https://checkout.example/pay/1'));
      expect(find.text('Finish paying on the secure page'), findsOneWidget);

      await tapOn(tester, find.text("I've paid — check now"));
      expect(find.text("We haven't received your payment yet"), findsOneWidget);
      await tapOn(tester, find.text("I've paid — check now"));
      expect(find.text('Money added to your wallet'), findsOneWidget);
      expect(h.account.verifications, ['TOP-REF-1', 'TOP-REF-1']);
    });

    testWidgets('the gateway return link opens the top-up being paid', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await openTab(tester, 'Wallet');
      await tapOn(tester, find.widgetWithText(FilledButton, 'Top up'));
      await tapOn(tester, find.text('₦1,000'));
      await tapOn(tester, find.text('Top up ₦1,000'));

      h.container.read(routerProvider).go('/payment/return');
      await tester.pumpAndSettle();
      expect(find.text('Money added to your wallet'), findsOneWidget);
      expect(h.account.verifications, ['TOP-REF-1']);
    });

    testWidgets(
      "the API's return page link (wegodeliva://app/payment/return) does the same",
      (tester) async {
        final h = await signedIn(tester);
        await openTab(tester, 'Wallet');
        await tapOn(tester, find.widgetWithText(FilledButton, 'Top up'));
        await tapOn(tester, find.text('₦1,000'));
        await tapOn(tester, find.text('Top up ₦1,000'));

        // As Android delivers it when the return page's button opens the running app.
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/navigation',
          const JSONMethodCodec().encodeMethodCall(
            const MethodCall('pushRouteInformation', {
              'location': 'wegodeliva://app/payment/return',
              'state': null,
            }),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(find.text('Money added to your wallet'), findsOneWidget);
        expect(h.account.verifications, ['TOP-REF-1']);
      },
    );
  });

  testWidgets(
    'refer and earn shows the code, shares the link and lists friends',
    (tester) async {
      final h = await signedIn(tester);
      await openTab(tester, 'Profile');
      await tapOn(tester, find.text('Refer and earn'));

      expect(find.text('ADA123'), findsOneWidget);
      expect(find.text('Earned so far: ₦500.00'), findsOneWidget);
      expect(find.text('Bola'), findsOneWidget);
      expect(find.textContaining('Waiting for first order'), findsOneWidget);

      await tapOn(tester, find.text('Share your link'));
      expect(h.shared.single, contains('https://wegodeliva.com/r/ADA123'));
    },
  );

  testWidgets(
    'the inbox shows unread items, opens their order and marks read',
    (tester) async {
      final h = await signedIn(tester);
      h.orders.orders['WGD-ABC123'] = [];
      await openTab(tester, 'Profile');
      expect(find.text('1 unread'), findsOneWidget);

      await tapOn(tester, find.text('Notifications'));
      expect(find.text('Your order is on the way'), findsOneWidget);
      await tapOn(tester, find.text('Mark all read'));
      expect(h.account.markedRead.single, isNull);
      expect(find.text('Mark all read'), findsNothing);
    },
  );

  testWidgets('tapping a notification marks it read and opens its link', (
    tester,
  ) async {
    final h = await signedIn(tester);
    await go(tester, h, '/inbox');
    await tapOn(tester, find.text('Your order is on the way'));
    expect(h.account.markedRead.single, [
      '11111111-1111-1111-1111-111111111111',
    ]);
    // The order screen opened (the fake has no such order, so it says so).
    expect(find.text('Order WGD-ABC123'), findsOneWidget);
  });

  group('profile', () {
    testWidgets('edits name, and a new phone needs the password', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await go(tester, h, '/account/edit');

      await tester.enterText(
        find.widgetWithText(TextField, 'Name'),
        'Ada N. Obi',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Phone number'),
        '08039998888',
      );
      await tester.pump();
      expect(find.text('Needed to change your phone number.'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Current password'),
        'secret123',
      );
      await tapOn(tester, find.text('Save'));

      final sent = h.account.profileUpdates.single;
      expect(sent['name'], 'Ada N. Obi');
      expect(sent['phone'], '08039998888');
      expect(sent['current_password'], 'secret123');
      expect(find.text('Profile saved'), findsOneWidget);
      // The new name shows on Profile straight away.
      await openTab(tester, 'Profile');
      expect(find.text('Ada N. Obi'), findsOneWidget);
    });

    testWidgets('shows server field errors', (tester) async {
      final h = await signedIn(tester);
      h.account.updateError = apiError(
        'validation_failed',
        'Check the form.',
        fields: {
          'phone': ['That phone number is already used.'],
        },
      );
      await go(tester, h, '/account/edit');
      await tester.enterText(
        find.widgetWithText(TextField, 'Phone number'),
        '08039998888',
      );
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, 'Current password'),
        'secret123',
      );
      await tapOn(tester, find.text('Save'));
      expect(find.text('That phone number is already used.'), findsOneWidget);
    });

    testWidgets('uploads a new photo', (tester) async {
      final h = await signedIn(tester);
      h.pickedPhotos.add(testPhoto);
      await go(tester, h, '/account/edit');
      await tapOn(tester, find.text('Change photo'));
      expect(h.account.profileUpdates.single['avatar_path'], 'avatar/1.jpg');
      expect(find.text('Remove photo'), findsOneWidget);
    });

    testWidgets('changes email with a code sent to the new address', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await go(tester, h, '/account/edit');
      await tapOn(tester, find.text('Change'));
      await tester.enterText(
        find.widgetWithText(TextField, 'New email'),
        'ada@new.example',
      );
      await tapOn(tester, find.text('Send code'));
      expect(h.account.emailRequests, ['ada@new.example']);
      expect(find.text('We sent a code to ada@new.example.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Code'), '123456');
      await tapOn(tester, find.text('Confirm'));
      expect(find.text('Email changed'), findsOneWidget);
    });

    testWidgets('sets a password on an account without one', (tester) async {
      final h = await signedIn(tester);
      h.account.user = userJson(hasPassword: false);
      await openTab(tester, 'Profile');
      await tapOn(tester, find.text('Set a password'));

      expect(find.text('Current password'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'New password'),
        'abc12345',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Confirm new password'),
        'abc12399',
      );
      await tapOn(tester, find.text('Save'));
      expect(find.text("The passwords don't match."), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Confirm new password'),
        'abc12345',
      );
      await tapOn(tester, find.text('Save'));
      expect(h.account.passwords.single, (current: null, password: 'abc12345'));
      expect(find.text('Password saved'), findsOneWidget);
    });

    testWidgets('a wrong current password shows on its field', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/account/password');
      await tester.enterText(
        find.widgetWithText(TextField, 'Current password'),
        'wrong',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'New password'),
        'abc12345',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Confirm new password'),
        'abc12345',
      );
      await tapOn(tester, find.text('Save'));
      expect(find.text('That password is not correct.'), findsOneWidget);
      expect(h.account.passwords, isEmpty);
    });

    testWidgets('asks to confirm the phone number when the server says so', (
      tester,
    ) async {
      final h = await signedIn(tester);
      h.account.user = userJson(phoneConfirmationRequired: true);
      await openTab(tester, 'Profile');
      await tapOn(tester, find.text('Confirm your phone number'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Phone number'),
        '08031112222',
      );
      await tapOn(tester, find.text('Confirm'));
      expect(h.account.phoneConfirmations, ['08031112222']);
      expect(find.text('Confirm your phone number'), findsNothing);
    });
  });

  group('delete account', () {
    testWidgets('says what blocks it', (tester) async {
      final h = await signedIn(tester);
      h.account.deleteBlocked = apiError(
        'account_delete_blocked',
        'Not yet.',
        status: 409,
        meta: {
          'reasons': ['open_orders', 'wallet_balance'],
        },
      );
      await go(tester, h, '/account/delete');
      await tapOn(tester, find.text('Send code'));
      expect(find.text("You can't delete your account yet:"), findsOneWidget);
      expect(
        find.text("You have an order in progress. Wait until it's finished."),
        findsOneWidget,
      );
      expect(
        find.textContaining('money in your wallet. Spend'),
        findsOneWidget,
      );
    });

    testWidgets('deletes with the emailed code and signs out', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/account/delete');
      await tester.enterText(
        find.widgetWithText(TextField, 'Why are you leaving? (optional)'),
        'Moving abroad',
      );
      await tapOn(tester, find.text('Send code'));
      expect(h.account.deleteCodeRequests, 1);
      await tester.enterText(find.widgetWithText(TextField, 'Code'), '123456');
      await tapOn(tester, find.text('Delete my account'));

      expect(h.account.deletions.single, (
        code: '123456',
        reason: 'Moving abroad',
      ));
      expect(h.container.read(authControllerProvider), isA<SignedOut>());
      expect(await h.storage.read(), isNull);
    });
  });

  group('support', () {
    testWidgets('lists WhatsApp, email, FAQ, report and my reports', (
      tester,
    ) async {
      final h = await signedIn(tester);
      await openTab(tester, 'Profile');
      await tapOn(tester, find.text('Help and support'));

      expect(find.text('Frequently asked questions'), findsOneWidget);
      await tapOn(tester, find.text('Chat with support on WhatsApp'));
      expect(h.opened.last, Uri.parse('https://wa.me/2348012345678'));
      await tapOn(tester, find.text('Email us'));
      expect(h.opened.last, Uri(scheme: 'mailto', path: 'help@wegodeliva.com'));

      await tapOn(tester, find.text('My reports'));
      expect(find.text("You haven't reported any problems."), findsOneWidget);
    });

    testWidgets('a report with a category shows in my reports', (tester) async {
      final h = await signedIn(tester);
      await go(tester, h, '/support/report');
      await tapOn(tester, find.text('Something else'));
      await tapOn(tester, find.text('My wallet').last);
      await tester.enterText(
        find.byType(TextField),
        'My top-up has not arrived.',
      );
      await tapOn(tester, find.text('Send'));
      expect(h.account.openTickets.single.category, 'wallet');
      expect(h.account.openTickets.single.orderCode, isNull);

      unawaited(h.container.read(routerProvider).push('/support/tickets'));
      await tester.pumpAndSettle();
      expect(find.text('My wallet'), findsOneWidget);
      expect(find.text('Open'), findsWidgets);
    });
  });

  testWidgets('help pages show simple Markdown', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SimpleMarkdown(
            '# Payments\n\nWe take **cards** and\ntransfers.\n\n- Paystack\n- Flutterwave\n1. First',
          ),
        ),
      ),
    );
    expect(find.text('Payments'), findsOneWidget);
    expect(find.text('Paystack'), findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));
    expect(find.text('1.'), findsOneWidget);
    expect(
      find.textContaining('We take cards and transfers.', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('#'), findsNothing);
  });
}
