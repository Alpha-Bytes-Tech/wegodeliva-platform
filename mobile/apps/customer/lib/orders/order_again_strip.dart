import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'order_screen.dart';
import 'orders_repository.dart';

/// The customer's last delivered food and shop orders, for one-tap "order again" on Home.
final recentOrdersProvider = FutureProvider.autoDispose<List<CustomerOrder>>((
  ref,
) async {
  final page = await ref
      .watch(ordersRepositoryProvider)
      .list(kind: 'orders', state: 'past', perPage: 20);
  final seen = <String>{};
  return [
    for (final o in page.items)
      // One card per store: the most recent order there.
      if (o.status == 'delivered' && o.canReorder && seen.add(o.vendorSlug!)) o,
  ].take(5).toList();
});

/// Hidden until there is something to order again (and on any error).
class OrderAgainStrip extends ConsumerWidget {
  const OrderAgainStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(recentOrdersProvider).value ?? const [];
    if (orders.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WgdSpacing.md,
            WgdSpacing.sm,
            WgdSpacing.md,
            WgdSpacing.xs,
          ),
          child: Semantics(
            header: true,
            child: Text(l10n.orderAgain, style: theme.textTheme.titleLarge),
          ),
        ),
        SizedBox(
          height: 112,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.sm),
            children: [
              for (final o in orders)
                SizedBox(
                  width: 220,
                  child: Card(
                    child: InkWell(
                      onTap: () => orderAgain(context, ref, o),
                      child: Padding(
                        padding: const EdgeInsets.all(WgdSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              o.vendorName,
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              o.lines.map((l) => l.name).join(', '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                const Icon(Icons.replay, size: 18),
                                const SizedBox(width: 4),
                                Text(o.total.formatted),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
