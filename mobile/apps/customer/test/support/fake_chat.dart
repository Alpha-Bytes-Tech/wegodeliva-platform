import 'package:customer_app/chat/chat_repository.dart';
import 'package:customer_app/orders/orders_repository.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

ChatSummary chatSummary({
  String id = 'c-store',
  String kind = 'order_customer_vendor',
  String title = 'Mama Put Kitchen',
  bool canSend = true,
  String? orderCode = 'WGD-ABC123',
  int unread = 0,
  String? lastBody,
}) => ChatSummary(
  id: id,
  kind: kind,
  title: title,
  canSend: canSend,
  orderCode: orderCode,
  unread: unread,
  lastBody: lastBody,
  lastAt: lastBody == null ? null : DateTime(2026, 12, 27, 9),
);

ChatMessage chatMessage(
  String id,
  String body, {
  String role = 'vendor',
  String name = 'Mama Put Kitchen',
  int minute = 0,
  String? imageUrl,
}) => ChatMessage(
  id: id,
  senderRole: role,
  senderName: role == 'customer' ? 'Ada' : name,
  body: body,
  imageUrl: imageUrl,
  createdAt: DateTime(2026, 12, 27, 9, minute),
);

/// A chat server in memory: chats by id, messages newest first.
class FakeChatRepository implements ChatRepository {
  final chatsById = <String, ChatSummary>{};
  final messagesById = <String, List<ChatMessage>>{};
  final opened = <String>[];
  final sent = <({String id, String? body, String? attachment})>[];
  final reads = <String>[];
  int pageSize = 30;
  DateTime? othersReadAt;
  ApiException? sendError;
  ApiException? openError;

  void put(ChatSummary chat, [List<ChatMessage> messages = const []]) {
    chatsById[chat.id] = chat;
    messagesById[chat.id] = [...messages];
  }

  /// Another person writes in the chat.
  void receive(String chatId, ChatMessage message) =>
      messagesById[chatId]!.insert(0, message);

  @override
  Future<({List<ChatSummary> chats, String? next})> chats({
    String? cursor,
  }) async => (chats: chatsById.values.toList(), next: null);

  @override
  Future<ChatSummary> openOrderChat(String orderCode, String with_) async {
    opened.add('$orderCode:$with_');
    if (openError != null) throw openError!;
    final id = 'c-$with_';
    chatsById[id] ??= chatSummary(
      id: id,
      kind: with_ == 'rider' ? 'order_customer_rider' : 'order_customer_vendor',
      title: with_ == 'rider' ? 'Tunde' : 'Mama Put Kitchen',
      orderCode: orderCode,
    );
    messagesById[id] ??= [];
    return chatsById[id]!;
  }

  @override
  Future<ChatSummary> openSupport() async {
    opened.add('support');
    chatsById['c-support'] ??= chatSummary(
      id: 'c-support',
      kind: 'support',
      title: 'WeGoDeliva Support',
      orderCode: null,
    );
    messagesById['c-support'] ??= [];
    return chatsById['c-support']!;
  }

  @override
  Future<ChatSummary> chat(String id) async => chatsById[id]!;

  @override
  Future<MessagePage> messages(String id, {String? before}) async {
    final all = messagesById[id]!;
    final start = before == null
        ? 0
        : all.indexWhere((m) => m.id == before) + 1;
    final page = all.skip(start).take(pageSize).toList();
    return MessagePage(
      page,
      hasMore: start + pageSize < all.length,
      othersReadAt: othersReadAt,
    );
  }

  @override
  Future<ChatMessage> send(
    String id, {
    String? body,
    String? attachmentPath,
  }) async {
    sent.add((id: id, body: body, attachment: attachmentPath));
    if (sendError != null) throw sendError!;
    final message = ChatMessage(
      id: 'm-sent-${sent.length}',
      senderRole: 'customer',
      senderName: 'Ada',
      body: body,
      imageUrl: attachmentPath == null
          ? null
          : 'https://img.example/$attachmentPath',
      createdAt: DateTime.now(),
    );
    messagesById[id]!.insert(0, message);
    return message;
  }

  @override
  Future<void> markRead(String id) async => reads.add(id);

  @override
  Future<LiveAccess> live(String id) async => LiveAccess(
    url: 'https://example.supabase.co/realtime/v1',
    anonKey: 'anon',
    token: 'token',
    topic: 'conversation:$id',
    expiresAt: DateTime.now().add(const Duration(minutes: 30)),
  );
}
