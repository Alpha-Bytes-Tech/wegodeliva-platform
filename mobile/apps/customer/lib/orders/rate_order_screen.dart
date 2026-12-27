import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'order_controller.dart';
import 'orders_repository.dart';

/// Rate a delivered order (spec 09 "Rate order"): the store, the rider and each product, each
/// once. Anything left at zero stars is not sent.
class RateOrderScreen extends ConsumerStatefulWidget {
  const RateOrderScreen({super.key, required this.code});

  final String code;

  @override
  ConsumerState<RateOrderScreen> createState() => _RateOrderScreenState();
}

class _RateOrderScreenState extends ConsumerState<RateOrderScreen> {
  int _vendor = 0;
  int _rider = 0;
  final _products = <String, int>{};
  final _comment = TextEditingController();
  bool _sending = false;
  String? _error;

  String get _code => widget.code.toUpperCase();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send(CustomerOrder order) async {
    final l10n = AppLocalizations.of(context);
    final comment = _comment.text.trim();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(ordersRepositoryProvider)
          .review(
            _code,
            vendor: _vendor > 0 ? (stars: _vendor, comment: comment) : null,
            rider: _rider > 0 ? (stars: _rider, comment: null) : null,
            products: {
              for (final e in _products.entries)
                if (e.value > 0) e.key: (stars: e.value, comment: null),
            },
          );
      ref.invalidate(orderProvider(_code));
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.thanksForRating)));
      context.pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.code == 'network_error'
            ? l10n.networkError
            : e.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final order = ref.watch(orderProvider(_code));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.rateOrder)),
      body: order.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.orderFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(orderProvider(_code)),
        ),
        data: (o) {
          final review = o.review;
          final products = <String, String>{
            for (final l in o.lines)
              if (l.productId != null &&
                  !review.ratedProducts.contains(l.productId))
                l.productId!: l.name,
          };
          final anything =
              _vendor > 0 || _rider > 0 || _products.values.any((v) => v > 0);
          return ListView(
            padding: const EdgeInsets.all(WgdSpacing.md),
            children: [
              if (!review.vendorRated) ...[
                _StarsRow(
                  title: o.vendorName,
                  subtitle: l10n.rateStore,
                  value: _vendor,
                  onChanged: (v) => setState(() => _vendor = v),
                ),
                TextField(
                  controller: _comment,
                  maxLength: 1000,
                  minLines: 2,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(labelText: l10n.rateComment),
                ),
              ],
              if (review.hasRider && !review.riderRated)
                _StarsRow(
                  title: l10n.yourRider,
                  subtitle: l10n.rateRider,
                  value: _rider,
                  onChanged: (v) => setState(() => _rider = v),
                ),
              for (final e in products.entries)
                _StarsRow(
                  title: e.value,
                  value: _products[e.key] ?? 0,
                  onChanged: (v) => setState(() => _products[e.key] = v),
                ),
              if (_error != null) ...[
                const SizedBox(height: WgdSpacing.sm),
                WgdStatusMessage.error(_error!),
              ],
              const SizedBox(height: WgdSpacing.lg),
              WgdPrimaryButton(
                label: l10n.sendRating,
                busy: _sending,
                busyLabel: l10n.sending,
                onPressed: anything ? () => _send(o) : null,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StarsRow extends StatelessWidget {
  const _StarsRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WgdSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          if (subtitle != null)
            Text(subtitle!, style: theme.textTheme.bodySmall),
          Row(
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  icon: Icon(
                    i <= value ? Icons.star : Icons.star_border,
                    color: i <= value ? theme.colorScheme.primary : null,
                  ),
                  tooltip: l10n.starsFor(i, title),
                  onPressed: () => onChanged(i == value ? 0 : i),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
