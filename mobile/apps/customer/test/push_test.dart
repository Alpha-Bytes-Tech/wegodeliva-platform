import 'dart:async';

import 'package:customer_app/account/account_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'checkout_flow_test.dart' show go;
import 'orders_test.dart' show leave;
import 'support/fake_orders.dart';
import 'support/harness.dart';

/// A push service whose taps the test controls; a tap that launched the app comes first.
class TapPush implements PushService {
  TapPush({this.launch});

  Map<String, String>? launch;
  final tapped = StreamController<Map<String, String>>.broadcast();

  @override
  bool get enabled => true;

  @override
  Future<String?> deviceToken() async => null;

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Stream<Map<String, String>> get taps async* {
    // Like the real service: the launch tap is delivered once.
    final first = launch;
    launch = null;
    if (first != null) yield first;
    yield* tapped.stream;
  }

  final arrived = StreamController<PushMessage>.broadcast();

  @override
  Stream<PushMessage> get foreground => arrived.stream;

  @override
  Future<void> deleteToken() async {}
}

Future<Harness> start(
  WidgetTester tester,
  TapPush push, {
  String? token,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = Harness(token: token, push: push);
  h.orders.put(orderJson());
  await tester.pumpWidget(h.app);
  await tester.pumpAndSettle();
  return h;
}

void main() {
  test('a notification opens the page it is about', () {
    expect(
      notificationLink({'key': 'order_accepted', 'order': 'WGD-ABC123'}),
      '/o/WGD-ABC123',
    );
    expect(
      notificationLink({'key': 'chat_message', 'conversation': 'c-1'}),
      '/chats/c-1',
    );
    expect(
      notificationLink({'key': 'ticket_reply', 'ticket': 't-1'}),
      '/support/tickets/t-1',
    );
    expect(notificationLink({'key': 'wallet_credited'}), isNull);
    expect(notificationLink({'order': ''}), isNull);
  });

  testWidgets('tapping an order push while signed in opens the order', (
    tester,
  ) async {
    final push = TapPush();
    final h = await start(tester, push, token: '1|token');

    push.tapped.add({'key': 'order_accepted', 'order': 'WGD-ABC123'});
    await tester.pumpAndSettle();

    expect(find.text('Being prepared'), findsOneWidget);
    await leave(tester, h);
  });

  testWidgets(
    'a push that launched the app opens once the session is restored',
    (tester) async {
      final h = await start(
        tester,
        TapPush(launch: {'key': 'order_accepted', 'order': 'WGD-ABC123'}),
        token: '1|token',
      );

      expect(find.text('Being prepared'), findsOneWidget);
      await leave(tester, h);
    },
  );

  testWidgets('a push tapped while signed out is dropped', (tester) async {
    await start(
      tester,
      TapPush(launch: {'key': 'order_accepted', 'order': 'WGD-ABC123'}),
    );

    expect(find.text('Being prepared'), findsNothing);
  });

  testWidgets('a push about nothing in the app leaves the screen alone', (
    tester,
  ) async {
    final push = TapPush();
    await start(tester, push, token: '1|token');

    push.tapped.add({'key': 'wallet_credited'});
    await tester.pumpAndSettle();

    expect(find.text('Being prepared'), findsNothing);
  });

  group('a push that arrives while the app is open', () {
    const accepted = PushMessage(
      title: 'Order accepted',
      body: 'Mama Put Kitchen is preparing your order.',
      data: {'key': 'customer.order_accepted', 'order': 'WGD-ABC123'},
    );

    testWidgets('shows a banner whose View opens the order', (tester) async {
      final push = TapPush();
      final h = await start(tester, push, token: '1|token');

      push.arrived.add(accepted);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Order accepted'), findsOneWidget);
      expect(
        find.text('Mama Put Kitchen is preparing your order.'),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SnackBarAction, 'View'));
      await tester.pumpAndSettle();

      expect(find.text('Being prepared'), findsOneWidget);
      await leave(tester, h);
    });

    testWidgets('stays quiet on the page it is about, which updates live', (
      tester,
    ) async {
      final push = TapPush();
      final h = await start(tester, push, token: '1|token');
      await go(tester, h, '/o/WGD-ABC123');

      push.arrived.add(accepted);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(SnackBar), findsNothing);
      await leave(tester, h);
    });

    testWidgets('a push about nothing in particular has no View', (
      tester,
    ) async {
      final push = TapPush();
      await start(tester, push, token: '1|token');

      push.arrived.add(
        const PushMessage(
          title: 'Wallet credited',
          body: '₦1,000 was added to your wallet.',
          data: {'key': 'customer.wallet_credited'},
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Wallet credited'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    });

    testWidgets('is ignored while signed out', (tester) async {
      final push = TapPush();
      await start(tester, push);

      push.arrived.add(accepted);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
