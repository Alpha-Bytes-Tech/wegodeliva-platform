import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../account/account_repository.dart';
import '../catalogue/models.dart';
import '../checkout/checkout_repository.dart' show newIdempotencyKey;
import '../checkout/payment_screen.dart'
    show paymentBrowserProvider, pendingPaymentProvider;
import '../l10n/generated/app_localizations.dart';
import 'wallet_screen.dart';

/// The top-up the gateway's return link should come back to.
class PendingTopUp extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? reference) => state = reference;
}

final pendingTopUpProvider = NotifierProvider<PendingTopUp, String?>(
  PendingTopUp.new,
);

const _quickAmountsKobo = [100000, 200000, 500000, 1000000];

/// Choosing how much to add and how to pay (spec 09 §9.7, spec 06 §6.4).
class TopUpScreen extends ConsumerStatefulWidget {
  const TopUpScreen({super.key});

  @override
  ConsumerState<TopUpScreen> createState() => _TopUpScreenState();
}

class _TopUpScreenState extends ConsumerState<TopUpScreen> {
  final _amount = TextEditingController();
  String? _gateway;
  bool _busy = false;
  String? _error;

  // One key per attempt: a retry after a network error returns the same payment.
  String _key = newIdempotencyKey();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int? get _kobo {
    final naira = int.tryParse(_amount.text.replaceAll(RegExp('[^0-9]'), ''));
    return naira == null ? null : naira * 100;
  }

  Future<void> _submit(Wallet wallet, String gateway) async {
    final l10n = AppLocalizations.of(context);
    final kobo = _kobo;
    if (kobo == null || kobo < wallet.minTopUp.kobo) {
      setState(() => _error = l10n.topUpTooSmall(wallet.minTopUp.formatted));
      return;
    }
    if (kobo > wallet.topUpAvailable.kobo) {
      setState(
        () => _error = l10n.topUpTooLarge(wallet.topUpAvailable.formatted),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final payment = await ref
          .read(accountRepositoryProvider)
          .topUp(amountKobo: kobo, gateway: gateway, idempotencyKey: _key);
      if (!mounted) return;
      _key = newIdempotencyKey();
      context.pushReplacement(
        WalletRoutes.topUpStatus(payment.reference),
        extra: payment,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.code == 'network_error'
            ? l10n.networkError
            : e.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final wallet = ref.watch(walletProvider);
    final gateways = topUpGateways(ref.watch(appSettingsProvider).value);
    final gateway = _gateway ?? (gateways.isEmpty ? null : gateways.first);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.topUp)),
      body: wallet.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.walletFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(walletProvider),
        ),
        data: (w) => ListView(
          padding: const EdgeInsets.all(WgdSpacing.md),
          children: [
            Text(l10n.walletCanAddToday(w.topUpAvailable.formatted)),
            const SizedBox(height: WgdSpacing.md),
            Wrap(
              spacing: WgdSpacing.sm,
              runSpacing: WgdSpacing.sm,
              children: [
                for (final k in _quickAmountsKobo)
                  if (k >= w.minTopUp.kobo && k <= w.topUpAvailable.kobo)
                    ChoiceChip(
                      label: Text(Money.ofKobo(k).formatted),
                      selected: _kobo == k,
                      onSelected: (_) => setState(() {
                        _amount.text = '${k ~/ 100}';
                        _error = null;
                      }),
                    ),
              ],
            ),
            const SizedBox(height: WgdSpacing.md),
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: l10n.topUpAmountLabel,
                prefixText: '₦ ',
                errorText: _error,
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: WgdSpacing.md),
            if (gateways.length > 1)
              RadioGroup<String>(
                groupValue: gateway,
                onChanged: (g) => setState(() => _gateway = g),
                child: Column(
                  children: [
                    for (final g in gateways)
                      RadioListTile<String>(
                        value: g,
                        title: Text(
                          g == 'paystack' ? l10n.payCard : l10n.payFlutterwave,
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: WgdSpacing.md),
            WgdPrimaryButton(
              label: _kobo == null
                  ? l10n.topUp
                  : l10n.topUpAmount(Money.ofKobo(_kobo!).formatted),
              busy: _busy,
              busyLabel: l10n.loading,
              onPressed: gateway == null ? null : () => _submit(w, gateway),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Phase { waiting, verifying, pending, done, failed, error }

/// Paying for a top-up at the gateway, then asking the server whether it went through. Only
/// the server credits the wallet, after checking with the gateway.
class TopUpStatusScreen extends ConsumerStatefulWidget {
  const TopUpStatusScreen({
    super.key,
    required this.reference,
    this.payment,
    this.returned = false,
  });

  final String reference;
  final TopUpPayment? payment;

  /// Opened by the gateway's return link: check straight away.
  final bool returned;

  @override
  ConsumerState<TopUpStatusScreen> createState() => _TopUpStatusScreenState();
}

class _TopUpStatusScreenState extends ConsumerState<TopUpStatusScreen> {
  _Phase _phase = _Phase.waiting;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_phase == _Phase.waiting) unawaited(_verify());
      },
    );
    Future.microtask(() {
      // Only one payment waits for the return link at a time.
      ref.read(pendingPaymentProvider.notifier).set(null);
      ref.read(pendingTopUpProvider.notifier).set(widget.reference);
      return widget.returned ? _verify() : _open();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final url = Uri.tryParse(widget.payment?.checkoutUrl ?? '');
    if (url == null || !url.hasScheme) return _verify();
    final opened = await ref.read(paymentBrowserProvider)(url);
    if (!opened && mounted) setState(() => _phase = _Phase.error);
  }

  Future<void> _verify() async {
    setState(() => _phase = _Phase.verifying);
    try {
      final payment = await ref
          .read(accountRepositoryProvider)
          .verifyTopUp(widget.reference);
      if (!mounted) return;
      setState(
        () => _phase = payment.succeeded
            ? _Phase.done
            : payment.failed
            ? _Phase.failed
            : _Phase.pending,
      );
      if (payment.succeeded || payment.failed) {
        ref.read(pendingTopUpProvider.notifier).set(null);
        ref.invalidate(walletProvider);
      }
    } on ApiException {
      if (mounted) setState(() => _phase = _Phase.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (icon, title, message) = switch (_phase) {
      _Phase.waiting => (
        Icons.open_in_browser,
        l10n.paymentWaiting,
        l10n.paymentWaitingMessage,
      ),
      _Phase.verifying => (Icons.hourglass_top, l10n.paymentVerifying, null),
      _Phase.pending => (
        Icons.hourglass_bottom,
        l10n.paymentPending,
        l10n.paymentPendingMessage,
      ),
      _Phase.done => (Icons.check_circle_outline, l10n.topUpDoneTitle, null),
      _Phase.failed => (Icons.error_outline, l10n.paymentFailed, null),
      _Phase.error => (Icons.cloud_off, l10n.networkError, null),
    };
    final finished = _phase == _Phase.done || _phase == _Phase.failed;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.topUp)),
      body: Padding(
        padding: const EdgeInsets.all(WgdSpacing.lg),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(icon, size: 64),
            const SizedBox(height: WgdSpacing.md),
            Semantics(
              liveRegion: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: WgdSpacing.sm),
              Text(message, textAlign: TextAlign.center),
            ],
            const SizedBox(height: WgdSpacing.lg),
            if (_phase == _Phase.verifying)
              const Center(child: CircularProgressIndicator())
            else if (finished)
              WgdPrimaryButton(
                label: _phase == _Phase.done ? l10n.done : l10n.paymentTryAgain,
                onPressed: () => _phase == _Phase.done
                    ? context.go('/wallet')
                    : context.pushReplacement(WalletRoutes.topUp),
              )
            else
              WgdPrimaryButton(label: l10n.paymentCheck, onPressed: _verify),
          ],
        ),
      ),
    );
  }
}
