import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../orders/order_controller.dart';
import 'chat_repository.dart';

/// How often an open chat is read again when live updates are not available.
final chatPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 10),
);

class ChatState {
  const ChatState({
    required this.chat,
    required this.messages,
    this.hasMore = false,
    this.othersReadAt,
  });

  final ChatSummary chat;

  /// Newest first.
  final List<ChatMessage> messages;
  final bool hasMore;
  final DateTime? othersReadAt;

  ChatState copyWith({
    ChatSummary? chat,
    List<ChatMessage>? messages,
    bool? hasMore,
    DateTime? othersReadAt,
  }) => ChatState(
    chat: chat ?? this.chat,
    messages: messages ?? this.messages,
    hasMore: hasMore ?? this.hasMore,
    othersReadAt: othersReadAt ?? this.othersReadAt,
  );

  /// Whether the other side has read this message of mine.
  bool seen(ChatMessage m) =>
      m.mine && othersReadAt != null && !othersReadAt!.isBefore(m.createdAt);
}

/// One chat, kept up to date while its screen is open: live over Realtime when it can be,
/// otherwise read again every [chatPollIntervalProvider]. Opening it marks it read.
class ChatController extends AsyncNotifier<ChatState> {
  ChatController(this.id);

  final String id;

  StopListening? _stopLive;
  Timer? _poll;
  Timer? _renew;
  bool _disposed = false;

  ChatRepository get _repo => ref.read(chatRepositoryProvider);

  @override
  Future<ChatState> build() async {
    ref.onDispose(() {
      _disposed = true;
      _stopAll();
    });
    final results = await Future.wait([_repo.chat(id), _repo.messages(id)]);
    final chat = results[0] as ChatSummary;
    final page = results[1] as MessagePage;
    unawaited(_markRead());
    unawaited(_goLive());
    return ChatState(
      chat: chat,
      messages: page.messages,
      hasMore: page.hasMore,
      othersReadAt: page.othersReadAt,
    );
  }

  /// Reads the newest messages again and adds any not shown yet.
  Future<void> refresh() async {
    final current = state.value;
    if (current == null) return;
    final MessagePage page;
    try {
      page = await _repo.messages(id);
    } on ApiException {
      return;
    }
    if (_disposed) return;
    final known = {for (final m in current.messages) m.id};
    final fresh = page.messages.where((m) => !known.contains(m.id)).toList();
    final updated = {for (final m in page.messages) m.id: m};
    state = AsyncData(
      current.copyWith(
        messages: [
          ...fresh,
          for (final m in current.messages) updated[m.id] ?? m,
        ],
        othersReadAt: page.othersReadAt,
      ),
    );
    if (fresh.any((m) => !m.mine)) unawaited(_markRead());
  }

  Future<void> loadOlder() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.messages.isEmpty) {
      return;
    }
    final page = await _repo.messages(id, before: current.messages.last.id);
    if (_disposed) return;
    state = AsyncData(
      current.copyWith(
        messages: [...current.messages, ...page.messages],
        hasMore: page.hasMore,
      ),
    );
  }

  /// Sends a message; it shows at once. Throws [ApiException] if the server refuses it.
  Future<void> send({String? body, String? attachmentPath}) async {
    final message = await _repo.send(
      id,
      body: body,
      attachmentPath: attachmentPath,
    );
    final current = state.value;
    if (_disposed || current == null) return;
    if (current.messages.any((m) => m.id == message.id)) return;
    state = AsyncData(
      current.copyWith(messages: [message, ...current.messages]),
    );
  }

  /// The chat closed while it was open (the server said so): show it read-only.
  Future<void> reloadChat() async {
    try {
      final chat = await _repo.chat(id);
      final current = state.value;
      if (!_disposed && current != null) {
        state = AsyncData(current.copyWith(chat: chat));
      }
    } on ApiException {
      // Keep what is shown.
    }
  }

  Future<void> _markRead() async {
    try {
      await _repo.markRead(id);
      ref.invalidate(chatsProvider);
    } on ApiException {
      // Unread counts catch up next time.
    }
  }

  Future<void> _goLive() async {
    _stopLiveOnly();
    try {
      final access = await _repo.live(id);
      if (_disposed) return;
      _poll?.cancel();
      _poll = null;
      _stopLive = ref
          .read(orderLiveSourceProvider)
          .watch(
            access,
            events: const ['message', 'read'],
            onUpdate: () => unawaited(refresh()),
            onLost: _fallBack,
          );
      final renewIn =
          access.expiresAt.difference(DateTime.now()) -
          const Duration(minutes: 2);
      _renew = Timer(
        renewIn.isNegative ? const Duration(minutes: 1) : renewIn,
        () => unawaited(_goLive()),
      );
    } on ApiException {
      _fallBack();
    }
  }

  void _fallBack() {
    if (_disposed) return;
    _stopLiveOnly();
    _poll ??= Timer.periodic(
      ref.read(chatPollIntervalProvider),
      (_) => unawaited(refresh()),
    );
  }

  void _stopLiveOnly() {
    _renew?.cancel();
    _renew = null;
    final stop = _stopLive;
    _stopLive = null;
    if (stop != null) unawaited(stop());
  }

  void _stopAll() {
    _stopLiveOnly();
    _poll?.cancel();
    _poll = null;
  }
}

final chatProvider = AsyncNotifierProvider.autoDispose
    .family<ChatController, ChatState, String>(ChatController.new);
