import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../account/account_repository.dart';
import '../l10n/generated/app_localizations.dart';
import 'chat_controller.dart';
import 'chat_repository.dart';

abstract final class ChatRoutes {
  static const list = '/chats';
  static String chat(String id) => '/chats/$id';
}

String _error(AppLocalizations l10n, ApiException e) =>
    e.code == 'network_error' ? l10n.networkError : e.error.message;

/// Opens the chat about an order with the store (`vendor`) or the rider (`rider`).
Future<void> openOrderChat(
  BuildContext context,
  WidgetRef ref,
  String orderCode,
  String with_,
) => _open(
  context,
  () => ref.read(chatRepositoryProvider).openOrderChat(orderCode, with_),
);

/// Opens the customer's support chat with WeGoDeliva.
Future<void> openSupportChat(BuildContext context, WidgetRef ref) =>
    _open(context, () => ref.read(chatRepositoryProvider).openSupport());

Future<void> _open(
  BuildContext context,
  Future<ChatSummary> Function() open,
) async {
  final l10n = AppLocalizations.of(context);
  final router = GoRouter.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final chat = await open();
    unawaited(router.push(ChatRoutes.chat(chat.id)));
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(_error(l10n, e))));
  }
}

/// The customer's chats, newest activity first (spec 09 "Chat").
class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final chats = ref.watch(chatsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.messages)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.support_agent),
        label: Text(l10n.chatWithSupport),
        onPressed: () => openSupportChat(context, ref),
      ),
      body: chats.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(chatsProvider),
        ),
        data: (list) => list.isEmpty
            ? WgdStateView.empty(
                icon: Icons.chat_bubble_outline,
                title: l10n.noChats,
                message: l10n.noChatsMessage,
              )
            : RefreshIndicator(
                onRefresh: () async => ref.invalidate(chatsProvider),
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => _ChatTile(chat: list[i]),
                ),
              ),
      ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.chat});

  final ChatSummary chat;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final preview =
        chat.lastBody ??
        (chat.lastHasImage ? l10n.photoMessage : l10n.noMessagesYet);
    final subtitle = [
      if (chat.orderCode != null) l10n.orderCodeLabel(chat.orderCode!),
      preview,
    ].join(' · ');
    return ListTile(
      leading: CircleAvatar(
        child: Icon(
          switch (chat.kind) {
            'support' => Icons.support_agent,
            'order_customer_rider' => Icons.delivery_dining,
            _ => Icons.storefront,
          },
          semanticLabel: switch (chat.kind) {
            'support' => l10n.supportChat,
            'order_customer_rider' => l10n.riderChat,
            _ => l10n.storeChat,
          },
        ),
      ),
      title: Text(
        chat.title,
        style: chat.unread > 0
            ? const TextStyle(fontWeight: FontWeight.bold)
            : null,
      ),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: chat.unread > 0
          ? Badge.count(
              count: chat.unread,
              backgroundColor: theme.colorScheme.primary,
              textColor: theme.colorScheme.onPrimary,
            )
          : null,
      onTap: () => context.push(ChatRoutes.chat(chat.id)),
    );
  }
}

/// One chat: messages newest at the bottom, photos, "Seen" on my last read message, and a
/// composer while the chat is open.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();
  bool _sending = false;
  bool _loadingOlder = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send({String? attachmentPath}) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final body = _text.text.trim();
    if (body.isEmpty && attachmentPath == null) return;
    setState(() => _sending = true);
    try {
      await ref
          .read(chatProvider(widget.id).notifier)
          .send(
            body: attachmentPath == null ? body : null,
            attachmentPath: attachmentPath,
          );
      if (attachmentPath == null) _text.clear();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_error(l10n, e))));
      if (e.code == 'chat_closed') {
        await ref.read(chatProvider(widget.id).notifier).reloadChat();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendPhoto() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final picked = await ref.read(photoPickerProvider)();
    if (picked == null || !mounted) return;
    setState(() => _sending = true);
    String path;
    try {
      path = await ref.read(photoUploaderProvider)('chat_photo', picked);
    } on ApiException catch (e) {
      if (mounted) setState(() => _sending = false);
      messenger.showSnackBar(SnackBar(content: Text(_error(l10n, e))));
      return;
    }
    await _send(attachmentPath: path);
  }

  Future<void> _loadOlder() async {
    setState(() => _loadingOlder = true);
    try {
      await ref.read(chatProvider(widget.id).notifier).loadOlder();
    } on ApiException {
      // The button stays for another try.
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final chat = ref.watch(chatProvider(widget.id));
    final maxLength =
        ref.watch(appSettingsProvider).value?.chatMessageLength ?? 1000;
    return Scaffold(
      appBar: AppBar(
        title: Text(chat.value?.chat.title ?? l10n.chat),
        bottom: chat.value?.chat.orderCode == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(20),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: WgdSpacing.xs),
                  child: Text(l10n.orderCodeLabel(chat.value!.chat.orderCode!)),
                ),
              ),
      ),
      body: chat.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(chatProvider(widget.id)),
        ),
        data: (state) {
          // The newest of my messages the other side has read gets "Seen".
          final seenId = state.messages
              .where(state.seen)
              .map((m) => m.id)
              .firstOrNull;
          return Column(
            children: [
              Expanded(
                child: state.messages.isEmpty
                    ? WgdStateView.empty(
                        icon: Icons.chat_bubble_outline,
                        title: l10n.noMessagesYet,
                        message: state.chat.isSupport
                            ? l10n.supportChatHelp
                            : l10n.orderChatHelp,
                      )
                    : ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(WgdSpacing.md),
                        itemCount:
                            state.messages.length + (state.hasMore ? 1 : 0),
                        itemBuilder: (context, i) {
                          if (i == state.messages.length) {
                            return Center(
                              child: TextButton(
                                onPressed: _loadingOlder ? null : _loadOlder,
                                child: Text(l10n.earlierMessages),
                              ),
                            );
                          }
                          final m = state.messages[i];
                          return _Bubble(message: m, seen: m.id == seenId);
                        },
                      ),
              ),
              if (state.chat.canSend)
                _Composer(
                  controller: _text,
                  maxLength: maxLength,
                  busy: _sending,
                  onSend: _send,
                  onPhoto: _sendPhoto,
                )
              else
                Material(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.all(WgdSpacing.md),
                      child: Text(l10n.chatClosed, textAlign: TextAlign.center),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.seen});

  final ChatMessage message;
  final bool seen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mine = message.mine;
    final time = MaterialLocalizations.of(
      context,
    ).formatTimeOfDay(TimeOfDay.fromDateTime(message.createdAt));
    final label = mine
        ? l10n.youSaidAt(time)
        : l10n.someoneSaidAt(message.senderName, time);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: WgdSpacing.xs),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.78,
          ),
          child: Column(
            crossAxisAlignment: mine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Semantics(
                label: label,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: mine
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WgdSpacing.md,
                      vertical: WgdSpacing.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!mine)
                          Text(
                            message.senderName,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        if (message.removed)
                          Text(
                            l10n.messageRemoved,
                            style: const TextStyle(fontStyle: FontStyle.italic),
                          ),
                        if (message.imageUrl != null)
                          Padding(
                            padding: const EdgeInsets.only(top: WgdSpacing.xs),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.network(
                                message.imageUrl!,
                                semanticLabel: l10n.photoMessage,
                                height: 180,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => SizedBox(
                                  height: 80,
                                  width: 120,
                                  child: Icon(
                                    Icons.broken_image_outlined,
                                    semanticLabel: l10n.photoNotLoaded,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (message.body != null) SelectableText(message.body!),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  seen ? '$time · ${l10n.seen}' : time,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.maxLength,
    required this.busy,
    required this.onSend,
    required this.onPhoto,
  });

  final TextEditingController controller;
  final int maxLength;
  final bool busy;
  final Future<void> Function() onSend;
  final Future<void> Function() onPhoto;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Material(
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WgdSpacing.xs,
            WgdSpacing.xs,
            WgdSpacing.xs,
            WgdSpacing.xs,
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: l10n.sendPhoto,
                onPressed: busy ? null : onPhoto,
                icon: const Icon(Icons.add_photo_alternate_outlined),
              ),
              Expanded(
                child: TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: maxLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: l10n.writeMessage,
                    counterText: '',
                    border: InputBorder.none,
                  ),
                  onSubmitted: (_) => onSend(),
                ),
              ),
              IconButton.filled(
                tooltip: l10n.sendMessage,
                onPressed: busy ? null : onSend,
                icon: busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Chat with the store" / "Chat with your rider" buttons for an order screen.
class OrderChatButtons extends ConsumerWidget {
  const OrderChatButtons({
    super.key,
    required this.orderCode,
    required this.showRider,
    this.storeLabel,
  });

  final String orderCode;
  final bool showRider;

  /// Defaults to "Chat with the store"; bookings say "Chat with the provider".
  final String? storeLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      spacing: WgdSpacing.sm,
      runSpacing: WgdSpacing.sm,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.chat_bubble_outline),
          label: Text(storeLabel ?? l10n.chatWithStore),
          onPressed: () => openOrderChat(context, ref, orderCode, 'vendor'),
        ),
        if (showRider)
          OutlinedButton.icon(
            icon: const Icon(Icons.delivery_dining),
            label: Text(l10n.chatWithRider),
            onPressed: () => openOrderChat(context, ref, orderCode, 'rider'),
          ),
      ],
    );
  }
}
