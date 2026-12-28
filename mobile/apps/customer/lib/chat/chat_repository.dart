import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../orders/orders_repository.dart';

DateTime? _date(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// A chat as the list and the chat screen show it (spec 09 "Chat").
class ChatSummary {
  const ChatSummary({
    required this.id,
    required this.kind,
    required this.title,
    required this.canSend,
    this.closesAt,
    this.orderCode,
    this.lastBody,
    this.lastHasImage = false,
    this.lastSenderRole,
    this.lastAt,
    this.unread = 0,
    this.othersReadAt,
  });

  factory ChatSummary.fromJson(Map<String, Object?> j) {
    final last = j['last_message'];
    final order = j['order'];
    return ChatSummary(
      id: j['id']! as String,
      kind: j['kind'] as String? ?? 'support',
      title: j['title'] as String? ?? '',
      canSend: j['can_send'] as bool? ?? false,
      closesAt: _date(j['closes_at']),
      orderCode: order is Map ? order['code'] as String? : null,
      lastBody: last is Map ? last['body'] as String? : null,
      lastHasImage: last is Map && last['has_image'] == true,
      lastSenderRole: last is Map ? last['sender_role'] as String? : null,
      lastAt: last is Map ? _date(last['created_at']) : null,
      unread: (j['unread_count'] as num?)?.toInt() ?? 0,
      othersReadAt: _date(j['others_read_at']),
    );
  }

  final String id;

  /// order_customer_vendor, order_customer_rider or support.
  final String kind;
  final String title;
  final bool canSend;

  /// When an order chat turns read-only, once the order has ended.
  final DateTime? closesAt;
  final String? orderCode;
  final String? lastBody;
  final bool lastHasImage;
  final String? lastSenderRole;
  final DateTime? lastAt;
  final int unread;
  final DateTime? othersReadAt;

  bool get isSupport => kind == 'support';
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderRole,
    required this.senderName,
    required this.createdAt,
    this.body,
    this.imageUrl,
    this.removed = false,
  });

  factory ChatMessage.fromJson(Map<String, Object?> j) => ChatMessage(
    id: j['id']! as String,
    senderRole: j['sender_role'] as String? ?? '',
    senderName: j['sender_name'] as String? ?? '',
    body: j['body'] as String?,
    imageUrl: j['image_url'] as String?,
    removed: j['removed'] == true,
    createdAt: _date(j['created_at']) ?? DateTime.now(),
  );

  final String id;
  final String senderRole;
  final String senderName;
  final String? body;
  final String? imageUrl;
  final bool removed;
  final DateTime createdAt;

  /// Sent from this app.
  bool get mine => senderRole == 'customer';
}

/// One page of messages, newest first.
class MessagePage {
  const MessagePage(this.messages, {this.hasMore = false, this.othersReadAt});

  final List<ChatMessage> messages;
  final bool hasMore;
  final DateTime? othersReadAt;
}

class ChatRepository {
  ChatRepository(this._client);

  final ApiClient _client;

  Future<({List<ChatSummary> chats, String? next})> chats({
    String? cursor,
  }) async {
    final body = await _client.getEnvelope(
      cursor == null ? '/me/chats' : '/me/chats?cursor=$cursor',
    );
    final data = body['data'];
    final meta = body['meta'];
    return (
      chats: [
        for (final c in data is List ? data : const [])
          ChatSummary.fromJson(Map<String, Object?>.from(c as Map)),
      ],
      next: meta is Map ? meta['next_cursor'] as String? : null,
    );
  }

  /// The chat about an order with the store (`vendor`) or the rider (`rider`).
  Future<ChatSummary> openOrderChat(String orderCode, String with_) async =>
      ChatSummary.fromJson(
        await _client.postJson('/me/chats/order', {
          'order_code': orderCode,
          'with': with_,
        }),
      );

  Future<ChatSummary> openSupport() async => ChatSummary.fromJson(
    await _client.postJson('/me/chats/support', const {}),
  );

  Future<ChatSummary> chat(String id) async =>
      ChatSummary.fromJson(await _client.getJson('/me/chats/$id'));

  Future<MessagePage> messages(String id, {String? before}) async {
    final body = await _client.getEnvelope(
      before == null
          ? '/me/chats/$id/messages'
          : '/me/chats/$id/messages?before=$before',
    );
    final data = body['data'];
    final meta = body['meta'];
    return MessagePage(
      [
        for (final m in data is List ? data : const [])
          ChatMessage.fromJson(Map<String, Object?>.from(m as Map)),
      ],
      hasMore: meta is Map && meta['has_more'] == true,
      othersReadAt: meta is Map ? _date(meta['others_read_at']) : null,
    );
  }

  Future<ChatMessage> send(
    String id, {
    String? body,
    String? attachmentPath,
  }) async => ChatMessage.fromJson(
    await _client.postJson('/me/chats/$id/messages', {
      'body': ?body,
      'attachment_path': ?attachmentPath,
    }),
  );

  Future<void> markRead(String id) async {
    await _client.postJson('/me/chats/$id/read', const {});
  }

  Future<LiveAccess> live(String id) async => LiveAccess.fromJson(
    await _client.postJson('/me/chats/$id/live', const {}),
  );
}

final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => ChatRepository(ref.watch(apiClientProvider)),
);

/// The customer's chats, for the Messages list and the unread badge.
final chatsProvider = FutureProvider.autoDispose<List<ChatSummary>>(
  (ref) async => (await ref.watch(chatRepositoryProvider).chats()).chats,
);
