import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'account_repository.dart';

typedef Inbox = ({
  List<InboxItem> items,
  String? next,
  int unread,
  bool loadingMore,
});

/// The notifications inbox, a page at a time, with the unread count for badges.
class InboxController extends AsyncNotifier<Inbox> {
  AccountRepository get _repo => ref.read(accountRepositoryProvider);

  @override
  Future<Inbox> build() async {
    final page = await ref.watch(accountRepositoryProvider).inbox();
    return (
      items: page.items,
      next: page.next,
      unread: page.unread,
      loadingMore: false,
    );
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.next == null || current.loadingMore) return;
    state = AsyncData((
      items: current.items,
      next: current.next,
      unread: current.unread,
      loadingMore: true,
    ));
    try {
      final page = await _repo.inbox(cursor: current.next);
      state = AsyncData((
        items: [...current.items, ...page.items],
        next: page.next,
        unread: page.unread,
        loadingMore: false,
      ));
    } on ApiException {
      state = AsyncData(current);
    }
  }

  /// Marks one item read (or all when [item] is null). Shown at once; the server catches up.
  Future<void> markRead([InboxItem? item]) async {
    final current = state.value;
    if (current == null) return;
    if (item != null && item.read) return;
    state = AsyncData((
      items: [
        for (final i in current.items)
          item == null || i.id == item.id ? i.markedRead() : i,
      ],
      next: current.next,
      unread: item == null ? 0 : (current.unread - 1).clamp(0, 1 << 30),
      loadingMore: current.loadingMore,
    ));
    try {
      await _repo.markRead(item == null ? null : [item.id]);
    } on ApiException {
      // Stays unread on the server; the next load shows the truth.
    }
  }
}

final inboxProvider = AsyncNotifierProvider.autoDispose<InboxController, Inbox>(
  InboxController.new,
);

class InboxScreen extends ConsumerWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final inbox = ref.watch(inboxProvider);
    final loc = MaterialLocalizations.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.inboxTitle),
        actions: [
          if ((inbox.value?.unread ?? 0) > 0)
            TextButton(
              onPressed: () => ref.read(inboxProvider.notifier).markRead(),
              child: Text(l10n.markAllRead),
            ),
        ],
      ),
      body: inbox.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(inboxProvider),
        ),
        data: (data) {
          if (data.items.isEmpty) {
            return WgdStateView.empty(
              icon: Icons.notifications_none,
              title: l10n.inboxEmpty,
            );
          }
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(inboxProvider);
              await ref.read(inboxProvider.future);
            },
            child: ListView.separated(
              itemCount: data.items.length + (data.next == null ? 0 : 1),
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                if (i == data.items.length) {
                  return Center(
                    child: data.loadingMore
                        ? const Padding(
                            padding: EdgeInsets.all(WgdSpacing.md),
                            child: CircularProgressIndicator(),
                          )
                        : TextButton(
                            onPressed: () =>
                                ref.read(inboxProvider.notifier).loadMore(),
                            child: Text(l10n.showMore),
                          ),
                  );
                }
                final item = data.items[i];
                return ListTile(
                  leading: Icon(
                    item.read
                        ? Icons.notifications_none
                        : Icons.notifications_active,
                    color: item.read ? null : theme.colorScheme.primary,
                    semanticLabel: item.read ? null : l10n.unread,
                  ),
                  title: Text(
                    item.title,
                    style: item.read
                        ? null
                        : const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '${item.body}\n${loc.formatMediumDate(item.at)}, ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(item.at))}',
                  ),
                  isThreeLine: true,
                  onTap: () {
                    ref.read(inboxProvider.notifier).markRead(item);
                    final link = item.link;
                    if (link != null) context.push(link);
                  },
                );
              },
            ),
          );
        },
      ),
    );
  }
}
