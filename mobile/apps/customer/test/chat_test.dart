import 'package:customer_app/account/account_repository.dart';
import 'package:customer_app/chat/chat_screen.dart';
import 'package:customer_app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'checkout_flow_test.dart' show go;
import 'discover_test.dart' show signedIn, tapOn;
import 'orders_test.dart' show withOrder;
import 'parcels_bookings_test.dart' show tapText;
import 'support/fake_account.dart' show testPhoto;
import 'support/fake_checkout.dart' show apiError;
import 'support/fake_chat.dart';
import 'support/fake_orders.dart';
import 'support/harness.dart';

/// Leaves every screen above Home, so live-update timers stop before the test ends.
Future<void> leaveAll(WidgetTester tester, Harness h) async {
  final router = h.container.read(routerProvider);
  while (router.canPop()) {
    router.pop();
    await tester.pumpAndSettle();
  }
}

void main() {
  test('a chat notification opens the chat', () {
    final item = InboxItem(
      id: 'n1',
      title: 'New message from Mama Put Kitchen',
      body: '',
      read: false,
      at: DateTime(2026, 12, 27),
      data: const {'conversation': 'c-1'},
    );
    expect(item.link, '/chats/c-1');
  });

  testWidgets('chats with the store from an order: send, receive live, Seen', (
    tester,
  ) async {
    final h = await withOrder(tester, orderJson());
    await go(tester, h, '/o/WGD-ABC123');
    expect(find.text('Chat with your rider'), findsNothing);
    await tapText(tester, 'Chat with the store');

    expect(h.chats.opened, ['WGD-ABC123:vendor']);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('Mama Put Kitchen'), findsWidgets);
    expect(find.text('Order WGD-ABC123'), findsOneWidget);
    expect(h.chats.reads, ['c-vendor']);
    expect(h.live.watching, contains('conversation:c-vendor'));

    await tester.enterText(find.byType(TextField), '  Extra pepper please ');
    await tapOn(tester, find.byTooltip('Send message'));
    expect(h.chats.sent.single.body, 'Extra pepper please');
    expect(find.text('Extra pepper please'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Extra pepper please'), findsNothing);

    // The store replies and reads: it shows at once over the live channel.
    h.chats.receive('c-vendor', chatMessage('m-1', 'Sure!', minute: 59));
    h.chats.othersReadAt = DateTime.now().add(const Duration(minutes: 1));
    h.live.push('conversation:c-vendor');
    await tester.pumpAndSettle();
    expect(find.text('Sure!'), findsOneWidget);
    expect(find.textContaining('Seen'), findsOneWidget);
    expect(h.chats.reads.length, 2);

    await leaveAll(tester, h);
    expect(h.live.stopped, contains('conversation:c-vendor'));
  });

  testWidgets('chats with the rider once one is assigned', (tester) async {
    final h = await withOrder(
      tester,
      orderJson(
        status: 'picked_up',
        rider: {'name': 'Tunde', 'phone': '+2348000000002'},
      ),
    );
    await go(tester, h, '/o/WGD-ABC123');
    await tapText(tester, 'Chat with your rider');
    expect(h.chats.opened, ['WGD-ABC123:rider']);
    expect(find.text('Tunde'), findsWidgets);
    await leaveAll(tester, h);
  });

  testWidgets('a closed chat can be read but not written in', (tester) async {
    final h = await signedIn(tester);
    h.chats.put(chatSummary(canSend: false), [
      chatMessage('m-1', 'Your order is ready'),
    ]);
    await go(tester, h, '/chats/c-store');
    expect(find.text('Your order is ready'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(
      find.text('This chat is closed. You can still read it.'),
      findsOneWidget,
    );
    await leaveAll(tester, h);
  });

  testWidgets('if the chat closed meanwhile, says so and turns read-only', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.chats.put(chatSummary());
    h.chats.sendError = apiError(
      'chat_closed',
      status: 409,
      message: 'This chat is closed. You can still read it.',
    );
    await go(tester, h, '/chats/c-store');
    expect(find.text('No messages yet'), findsOneWidget);
    h.chats.chatsById['c-store'] = chatSummary(canSend: false);
    await tester.enterText(find.byType(TextField), 'Hello?');
    await tapOn(tester, find.byTooltip('Send message'));
    expect(
      find.text('This chat is closed. You can still read it.'),
      findsWidgets,
    );
    expect(find.byType(TextField), findsNothing);
    await leaveAll(tester, h);
  });

  testWidgets('sends a photo', (tester) async {
    final h = await signedIn(tester);
    h.chats.put(chatSummary());
    h.pickedPhotos.add(testPhoto);
    await go(tester, h, '/chats/c-store');
    await tapOn(tester, find.byTooltip('Send a photo'));
    expect(h.uploaded.single, startsWith('chat_photo/'));
    expect(h.chats.sent.single.attachment, h.uploaded.single);
    expect(
      find.bySemanticsLabel(RegExp('Photo|could not be loaded')),
      findsWidgets,
    );
    await leaveAll(tester, h);
  });

  testWidgets('shows earlier messages on request', (tester) async {
    final h = await signedIn(tester);
    h.chats.pageSize = 2;
    h.chats.put(chatSummary(), [
      chatMessage('m-3', 'Third', minute: 3),
      chatMessage('m-2', 'Second', minute: 2),
      chatMessage('m-1', 'First', minute: 1),
    ]);
    await go(tester, h, '/chats/c-store');
    expect(find.text('First'), findsNothing);
    await tapText(tester, 'Show earlier messages');
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Show earlier messages'), findsNothing);
    await leaveAll(tester, h);
  });

  testWidgets('Messages in Profile lists chats with unread counts', (
    tester,
  ) async {
    final h = await signedIn(tester);
    h.chats.put(chatSummary(unread: 2, lastBody: 'Your rice is ready'), [
      chatMessage('m-1', 'Your rice is ready'),
    ]);
    await go(tester, h, ChatRoutes.list);
    expect(find.text('Mama Put Kitchen'), findsOneWidget);
    expect(find.text('Order WGD-ABC123 · Your rice is ready'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tapOn(tester, find.text('Mama Put Kitchen'));
    expect(find.byType(ChatScreen), findsOneWidget);
    await leaveAll(tester, h);
  });

  testWidgets('starts a support chat from Help', (tester) async {
    final h = await signedIn(tester);
    await go(tester, h, '/support');
    await tapText(tester, 'Chat with support');
    expect(h.chats.opened, ['support']);
    expect(find.text('WeGoDeliva Support'), findsOneWidget);
    expect(
      find.text("Tell us how we can help. We'll reply here."),
      findsOneWidget,
    );
    await leaveAll(tester, h);
  });

  testWidgets('an order chat that cannot open says why', (tester) async {
    final h = await withOrder(tester, orderJson());
    h.chats.openError = apiError(
      'chat_closed',
      status: 409,
      message: 'This chat is closed. You can still read it.',
    );
    await go(tester, h, '/o/WGD-ABC123');
    await tapText(tester, 'Chat with the store');
    expect(find.byType(ChatScreen), findsNothing);
    expect(
      find.text('This chat is closed. You can still read it.'),
      findsOneWidget,
    );
    await leaveAll(tester, h);
  });
}
