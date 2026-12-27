import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'account_repository.dart';

final referralsProvider = FutureProvider.autoDispose<Referrals>(
  (ref) => ref.watch(accountRepositoryProvider).referrals(),
);

/// Opens the phone's share sheet. Tests swap it.
final shareTextProvider = Provider<Future<void> Function(String text)>(
  (ref) => (text) async {
    await SharePlus.instance.share(ShareParams(text: text));
  },
);

/// Refer and earn (spec 09 §9.7): the customer's code and link, how it works, who joined.
class ReferralsScreen extends ConsumerWidget {
  const ReferralsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final referrals = ref.watch(referralsProvider);
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.referTitle)),
      body: referrals.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(referralsProvider),
        ),
        data: (r) => ListView(
          padding: const EdgeInsets.all(WgdSpacing.md),
          children: [
            Text(
              l10n.referHeadline(
                _percent(r.rewardPercent),
                r.maxReward.formatted,
              ),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: WgdSpacing.md),
            Card(
              child: ListTile(
                title: Text(l10n.yourCode),
                subtitle: SelectableText(
                  r.code,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    letterSpacing: 2,
                  ),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: l10n.copyCode,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: r.code));
                    if (context.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(l10n.copied)));
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: WgdSpacing.md),
            WgdPrimaryButton(
              label: l10n.shareLink,
              onPressed: () => ref.read(shareTextProvider)(
                l10n.referShareText(r.code, r.shareUrl),
              ),
            ),
            const SizedBox(height: WgdSpacing.lg),
            Text(l10n.howItWorks, style: theme.textTheme.titleSmall),
            const SizedBox(height: WgdSpacing.xs),
            Text(l10n.referStep1),
            Text(l10n.referStep2),
            Text(
              l10n.referStep3(_percent(r.rewardPercent), r.maxReward.formatted),
            ),
            const Divider(height: WgdSpacing.xl),
            Text(
              l10n.referEarned(r.earned.formatted),
              style: theme.textTheme.titleSmall,
            ),
            if (r.people.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: WgdSpacing.md),
                child: Text(l10n.noReferralsYet),
              ),
            for (final p in r.people)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline),
                title: Text(p.name ?? l10n.someone),
                subtitle: Text(
                  '${_status(l10n, p.status)} · ${loc.formatMediumDate(p.joinedAt)}',
                ),
                trailing: p.status == 'rewarded'
                    ? Text('+${p.reward.formatted}')
                    : null,
              ),
          ],
        ),
      ),
    );
  }

  static String _percent(num p) =>
      p == p.roundToDouble() ? '${p.round()}' : p.toStringAsFixed(1);

  static String _status(AppLocalizations l10n, String status) =>
      switch (status) {
        'rewarded' => l10n.referralRewarded,
        'void' => l10n.referralExpired,
        _ => l10n.referralPending,
      };
}
