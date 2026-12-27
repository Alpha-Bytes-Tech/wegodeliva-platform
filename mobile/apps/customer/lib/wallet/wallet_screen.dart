import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../account/account_repository.dart';
import '../l10n/generated/app_localizations.dart';

final walletProvider = FutureProvider.autoDispose<Wallet>(
  (ref) => ref.watch(accountRepositoryProvider).wallet(),
);

/// Which entries the history shows.
enum WalletFilter {
  all(null),
  moneyIn('credit'),
  moneyOut('debit');

  const WalletFilter(this.direction);

  final String? direction;
}

typedef WalletHistory = ({
  List<WalletEntry> items,
  String? next,
  bool loadingMore,
});

class WalletHistoryController extends AsyncNotifier<WalletHistory> {
  WalletHistoryController(this.filter);

  final WalletFilter filter;

  @override
  Future<WalletHistory> build() async {
    final page = await ref
        .read(accountRepositoryProvider)
        .walletHistory(direction: filter.direction);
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
          .read(accountRepositoryProvider)
          .walletHistory(direction: filter.direction, cursor: current.next);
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

final walletHistoryProvider = AsyncNotifierProvider.autoDispose
    .family<WalletHistoryController, WalletHistory, WalletFilter>(
      WalletHistoryController.new,
    );

/// The gateways a top-up can use right now (spec 06; switched by the admin).
List<String> topUpGateways(AppSettings? settings) {
  if (settings == null || settings.features['wallet_topups'] != true) {
    return const [];
  }
  return [
    for (final g in const ['paystack', 'flutterwave'])
      if (settings.paymentMethods[g] == true) g,
  ];
}

/// Wallet (spec 09 §9.7): balance, limits for the current tier, top-up and history. A
/// closed loop: there is no withdraw button.
class WalletScreen extends ConsumerStatefulWidget {
  const WalletScreen({super.key});

  @override
  ConsumerState<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends ConsumerState<WalletScreen> {
  WalletFilter _filter = WalletFilter.all;

  Future<void> _reload() async {
    ref
      ..invalidate(walletProvider)
      ..invalidate(walletHistoryProvider(_filter));
    await ref.read(walletProvider.future);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final wallet = ref.watch(walletProvider);
    final history = ref.watch(walletHistoryProvider(_filter));
    final gateways = topUpGateways(ref.watch(appSettingsProvider).value);
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabWallet)),
      body: wallet.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.walletFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(walletProvider),
        ),
        data: (w) => RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            children: [
              Card(
                margin: const EdgeInsets.all(WgdSpacing.md),
                child: Padding(
                  padding: const EdgeInsets.all(WgdSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.walletBalance,
                        style: theme.textTheme.bodyMedium,
                      ),
                      Text(
                        w.balance.formatted,
                        style: theme.textTheme.displaySmall,
                      ),
                      const SizedBox(height: WgdSpacing.sm),
                      Text(
                        l10n.walletTier(w.kycTier),
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(l10n.walletDailyLimit(w.dailyTopUp.formatted)),
                      if (w.maxBalance != null)
                        Text(l10n.walletMaxBalance(w.maxBalance!.formatted)),
                      Text(l10n.walletCanAddToday(w.topUpAvailable.formatted)),
                      if (w.kycTier < 2) ...[
                        const SizedBox(height: WgdSpacing.xs),
                        Text(
                          l10n.walletRaiseLimitsSoon,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (gateways.isNotEmpty) ...[
                        const SizedBox(height: WgdSpacing.md),
                        WgdPrimaryButton(
                          label: l10n.topUp,
                          onPressed: w.topUpAvailable.kobo < w.minTopUp.kobo
                              ? null
                              : () async {
                                  await context.push(WalletRoutes.topUp);
                                  if (mounted) await _reload();
                                },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
                child: Wrap(
                  spacing: WgdSpacing.sm,
                  children: [
                    for (final f in WalletFilter.values)
                      ChoiceChip(
                        label: Text(switch (f) {
                          WalletFilter.all => l10n.filterAll,
                          WalletFilter.moneyIn => l10n.filterMoneyIn,
                          WalletFilter.moneyOut => l10n.filterMoneyOut,
                        }),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                  ],
                ),
              ),
              ...history.when(
                loading: () => [
                  const Padding(
                    padding: EdgeInsets.all(WgdSpacing.lg),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ],
                error: (_, _) => [
                  ListTile(
                    title: Text(l10n.walletFailed),
                    trailing: TextButton(
                      onPressed: () =>
                          ref.invalidate(walletHistoryProvider(_filter)),
                      child: Text(l10n.retry),
                    ),
                  ),
                ],
                data: (h) => [
                  if (h.items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(WgdSpacing.lg),
                      child: Text(
                        l10n.walletNoHistory,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final e in h.items)
                    ListTile(
                      leading: Icon(
                        e.credit ? Icons.south_west : Icons.north_east,
                        semanticLabel: e.credit
                            ? l10n.filterMoneyIn
                            : l10n.filterMoneyOut,
                      ),
                      title: Text(e.label),
                      subtitle: Text(
                        [
                          if (e.note != null && e.note!.isNotEmpty) e.note!,
                          '${loc.formatMediumDate(e.at)}, ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(e.at))}',
                        ].join(' · '),
                      ),
                      trailing: Text(
                        '${e.credit ? '+' : '−'}${e.amount.formatted}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  if (h.next != null)
                    Center(
                      child: h.loadingMore
                          ? const Padding(
                              padding: EdgeInsets.all(WgdSpacing.md),
                              child: CircularProgressIndicator(),
                            )
                          : TextButton(
                              onPressed: () => ref
                                  .read(walletHistoryProvider(_filter).notifier)
                                  .loadMore(),
                              child: Text(l10n.showMore),
                            ),
                    ),
                ],
              ),
              const SizedBox(height: WgdSpacing.lg),
            ],
          ),
        ),
      ),
    );
  }
}

abstract final class WalletRoutes {
  static const topUp = '/topup';
  static String topUpStatus(String reference) => '/topup/$reference';
}
