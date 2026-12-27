import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'order_status.dart';
import 'orders_repository.dart';

/// The three lists on the Orders tab.
enum OrdersTab {
  active(kind: 'orders', state: 'active'),
  past(kind: 'orders', state: 'past'),
  bookings(kind: 'bookings');

  const OrdersTab({required this.kind, this.state});

  final String kind;
  final String? state;
}

typedef OrdersList = ({
  List<CustomerOrder> items,
  String? next,
  bool loadingMore,
});

/// One tab's orders, a page at a time.
class OrdersListController extends AsyncNotifier<OrdersList> {
  OrdersListController(this.tab);

  final OrdersTab tab;

  @override
  Future<OrdersList> build() async {
    final page = await ref
        .read(ordersRepositoryProvider)
        .list(kind: tab.kind, state: tab.state);
    return (items: page.items, next: page.next, loadingMore: false);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.next == null || current.loadingMore) return;
    state = AsyncData((
      items: current.items,
      next: current.next,
      loadingMore: true,
    ));
    try {
      final page = await ref
          .read(ordersRepositoryProvider)
          .list(kind: tab.kind, state: tab.state, cursor: current.next);
      state = AsyncData((
        items: [...current.items, ...page.items],
        next: page.next,
        loadingMore: false,
      ));
    } on ApiException {
      state = AsyncData(current);
    }
  }
}

final ordersListProvider = AsyncNotifierProvider.autoDispose
    .family<OrdersListController, OrdersList, OrdersTab>(
      OrdersListController.new,
    );

class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DefaultTabController(
      length: OrdersTab.values.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.tabOrders),
          bottom: TabBar(
            tabs: [
              Tab(text: l10n.ordersActive),
              Tab(text: l10n.ordersPast),
              Tab(text: l10n.ordersBookings),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _OrdersList(OrdersTab.active),
            _OrdersList(OrdersTab.past),
            _OrdersList(OrdersTab.bookings),
          ],
        ),
      ),
    );
  }
}

class _OrdersList extends ConsumerWidget {
  const _OrdersList(this.tab);

  final OrdersTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final list = ref.watch(ordersListProvider(tab));
    Future<void> reload() async {
      ref.invalidate(ordersListProvider(tab));
      await ref.read(ordersListProvider(tab).future);
    }

    return list.when(
      loading: () => WgdStateView.loading(label: l10n.loading),
      error: (_, _) => WgdStateView.error(
        title: l10n.ordersFailed,
        retryLabel: l10n.retry,
        onRetry: () => ref.invalidate(ordersListProvider(tab)),
      ),
      data: (data) {
        if (data.items.isEmpty) {
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              children: [
                SizedBox(
                  height: 360,
                  child: WgdStateView.empty(
                    icon: tab == OrdersTab.bookings
                        ? Icons.event_available_outlined
                        : Icons.receipt_long_outlined,
                    title: switch (tab) {
                      OrdersTab.active => l10n.noActiveOrders,
                      OrdersTab.past => l10n.noPastOrders,
                      OrdersTab.bookings => l10n.noBookings,
                    },
                    actionLabel: tab == OrdersTab.bookings
                        ? null
                        : l10n.browseStores,
                    onAction: tab == OrdersTab.bookings
                        ? null
                        : () => context.go('/'),
                  ),
                ),
              ],
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: reload,
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.extentAfter < 400) {
                ref.read(ordersListProvider(tab).notifier).loadMore();
              }
              return false;
            },
            child: ListView.separated(
              itemCount: data.items.length + (data.next == null ? 0 : 1),
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                if (i == data.items.length) {
                  return Padding(
                    padding: const EdgeInsets.all(WgdSpacing.md),
                    child: Center(
                      child: data.loadingMore
                          ? const CircularProgressIndicator()
                          : TextButton(
                              onPressed: () => ref
                                  .read(ordersListProvider(tab).notifier)
                                  .loadMore(),
                              child: Text(l10n.showMore),
                            ),
                    ),
                  );
                }
                return OrderTile(order: data.items[i]);
              },
            ),
          ),
        );
      },
    );
  }
}

class OrderTile extends StatelessWidget {
  const OrderTile({super.key, required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final date = MaterialLocalizations.of(
      context,
    ).formatMediumDate(order.createdAt);
    return ListTile(
      onTap: () => context.push('/o/${order.code}'),
      title: Text(order.vendorName),
      subtitle: Text(
        [
          order.code,
          if (order.itemCount > 0) l10n.itemCount(order.itemCount),
          date,
        ].join(' · '),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(order.total.formatted, style: theme.textTheme.titleSmall),
          const SizedBox(height: WgdSpacing.xs),
          StatusChip(order: order),
        ],
      ),
    );
  }
}
