import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../catalogue/models.dart';
import '../l10n/generated/app_localizations.dart';
import 'checkout_repository.dart';
import 'payment_screen.dart';

/// The last step of a parcel or a booking: what it costs, how to pay, and place it.
///
/// The quote comes from the server (`POST /me/parcels/quote`, `POST /me/bookings/quote`) and is
/// placed like a cart order (`POST /me/orders`). [requote] prices again when the quote ran out.
class QuotePayStep extends ConsumerStatefulWidget {
  const QuotePayStep({
    super.key,
    required this.quote,
    required this.requote,
    required this.deliveryLabel,
    this.summary = const [],
    this.notice,
    this.noteLabel,
    this.payOnDeliveryLabel,
  });

  final Quote quote;
  final Future<Quote> Function() requote;

  /// What the delivery fee is called here: the parcel fee or a call-out fee.
  final String deliveryLabel;

  /// Shown above the price (what, where, when).
  final List<Widget> summary;

  /// Shown above the button (e.g. the cancellation policy).
  final String? notice;
  final String? noteLabel;
  final String? payOnDeliveryLabel;

  @override
  ConsumerState<QuotePayStep> createState() => _QuotePayStepState();
}

class _QuotePayStepState extends ConsumerState<QuotePayStep> {
  late Quote _quote = widget.quote;
  PayMethod? _method;
  String _key = newIdempotencyKey();
  bool _placing = false;
  String? _previousTotal;
  String? _error;
  final _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    _method = _firstUsable(_quote);
  }

  @override
  void didUpdateWidget(QuotePayStep old) {
    super.didUpdateWidget(old);
    if (old.quote.id != widget.quote.id) {
      _quote = widget.quote;
      _method = _firstUsable(_quote);
      _key = newIdempotencyKey();
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  static PayMethod? _firstUsable(Quote q) =>
      q.payOptions.where((o) => o.available).firstOrNull?.method;

  void _takeQuote(Quote fresh) {
    final previous = _quote.total.formatted;
    setState(() {
      _quote = fresh;
      _key = newIdempotencyKey();
      if (fresh.total.formatted != previous) _previousTotal = previous;
      if (fresh.option(_method ?? PayMethod.wallet)?.available != true) {
        _method = _firstUsable(fresh);
      }
    });
  }

  Future<void> _place() async {
    final l10n = AppLocalizations.of(context);
    final method = _method;
    if (method == null || _placing) return;
    setState(() {
      _placing = true;
      _error = null;
    });
    final repo = ref.read(checkoutRepositoryProvider);
    final note = _note.text.trim();
    try {
      final order = await repo.place(
        quoteId: _quote.id,
        method: method,
        idempotencyKey: _key,
        note: note.isEmpty ? null : note,
      );
      if (!mounted) return;
      if (order.awaitingPayment && order.paymentMethod?.isGateway == true) {
        context.go(CheckoutRoutes.pay(order.code));
      } else {
        context.go(CheckoutRoutes.placed(order.code));
      }
      return;
    } on QuoteChanged catch (changed) {
      if (mounted) _takeQuote(changed.quote);
    } on ApiException catch (e) {
      if (e.code == 'quote_expired' || e.code == 'quote_not_found') {
        try {
          final fresh = await widget.requote();
          if (mounted) _takeQuote(fresh);
        } on ApiException catch (again) {
          if (mounted) setState(() => _error = _message(l10n, again));
        }
      } else if (mounted) {
        setState(() => _error = _message(l10n, e));
      }
    }
    if (mounted) setState(() => _placing = false);
  }

  static String _message(AppLocalizations l10n, ApiException e) =>
      e.code == 'network_error' ? l10n.networkError : e.error.message;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final q = _quote;
    final names = {
      PayMethod.paystack: (l10n.payCard, l10n.payCardHint, Icons.credit_card),
      PayMethod.flutterwave: (
        l10n.payFlutterwave,
        l10n.payCardHint,
        Icons.account_balance_outlined,
      ),
      PayMethod.wallet: (
        l10n.payWallet,
        l10n.payWalletHint,
        Icons.account_balance_wallet_outlined,
      ),
      PayMethod.payOnDelivery: (
        widget.payOnDeliveryLabel ?? l10n.payOnDelivery,
        l10n.payOnDeliveryHint,
        Icons.payments_outlined,
      ),
    };
    String reason(String? r) => switch (r) {
      'insufficient_balance' => l10n.walletTooLow,
      'above_limit' => l10n.podAboveLimit,
      _ => l10n.methodUnavailable,
    };
    final rows = <(String, Money)>[
      (l10n.subtotal, q.subtotal),
      if (q.discount.kobo != 0) (l10n.discount, q.discount.negated),
      if (q.deliveryFee.kobo != 0) (widget.deliveryLabel, q.deliveryFee),
      if (q.deliveryDiscount.kobo != 0)
        (l10n.deliveryDiscount, q.deliveryDiscount.negated),
      for (final f in q.fees) (f.name, f.amount),
      if (q.serviceFee.kobo != 0) (l10n.serviceFee, q.serviceFee),
      if (q.tax.kobo != 0) (l10n.vat, q.tax),
    ];
    return ListView(
      padding: const EdgeInsets.all(WgdSpacing.md),
      children: [
        ...widget.summary,
        if (_previousTotal != null) ...[
          WgdStatusMessage.info(
            l10n.priceChangedMessage(_previousTotal!, q.total.formatted),
          ),
          const SizedBox(height: WgdSpacing.sm),
        ],
        for (final line in q.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      if (line.quantity > 1) '${line.quantity}×',
                      line.name,
                      if (line.options.isNotEmpty)
                        '(${line.options.join(', ')})',
                    ].join(' '),
                  ),
                ),
                Text(line.total.formatted),
              ],
            ),
          ),
        const Divider(),
        for (final (label, amount) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(child: Text(label)),
                Text(amount.formatted),
              ],
            ),
          ),
        const Divider(),
        Row(
          children: [
            Expanded(
              child: Text(l10n.total, style: theme.textTheme.titleLarge),
            ),
            Text(q.total.formatted, style: theme.textTheme.titleLarge),
          ],
        ),
        const SizedBox(height: WgdSpacing.md),
        Semantics(
          header: true,
          child: Text(l10n.payWith, style: theme.textTheme.titleSmall),
        ),
        RadioGroup<PayMethod>(
          groupValue: _method,
          onChanged: (m) => setState(() => _method = m),
          child: Column(
            children: [
              for (final o in q.payOptions)
                if (o.available || o.reason != 'disabled')
                  RadioListTile<PayMethod>(
                    contentPadding: EdgeInsets.zero,
                    value: o.method,
                    enabled: o.available,
                    secondary: Icon(names[o.method]!.$3),
                    title: Text(names[o.method]!.$1),
                    subtitle: Text(
                      o.available ? names[o.method]!.$2 : reason(o.reason),
                    ),
                  ),
            ],
          ),
        ),
        if (widget.noteLabel != null)
          TextField(
            controller: _note,
            maxLength: 500,
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: widget.noteLabel),
          ),
        if (widget.notice != null) ...[
          WgdStatusMessage.info(widget.notice!),
          const SizedBox(height: WgdSpacing.md),
        ],
        if (_error != null) ...[
          WgdStatusMessage.error(_error!),
          const SizedBox(height: WgdSpacing.md),
        ],
        WgdPrimaryButton(
          label: _method == null
              ? l10n.choosePayment
              : l10n.placeOrder(q.total.formatted),
          busy: _placing,
          busyLabel: l10n.placingOrder,
          onPressed: _method == null ? null : _place,
        ),
      ],
    );
  }
}
