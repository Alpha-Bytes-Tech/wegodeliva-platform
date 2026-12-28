import 'dart:async';

import 'package:customer_app/account/account_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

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
}
