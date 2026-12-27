import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'checkout_repository.dart';

/// Opens the gateway's hosted checkout in a secure in-app browser (Custom Tabs on Android,
/// SFSafariViewController on iOS). The app never sees card details (Phase 3 plan, decision 2).
typedef PaymentBrowser = Future<bool> Function(Uri url);

final paymentBrowserProvider = Provider<PaymentBrowser>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.inAppBrowserView),
);

/// Closes the in-app browser when the gateway's return link opens the app.
final closePaymentBrowserProvider = Provider<Future<void> Function()>(
  (ref) => closeInAppWebView,
);

/// The order being paid for, so the gateway's return link (`/payment/return`) can find it.
class PendingPayment extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? orderCode) => state = orderCode;
}

final pendingPaymentProvider = NotifierProvider<PendingPayment, String?>(
  PendingPayment.new,
);

abstract final class CheckoutRoutes {
  static const cart = '/cart';
  static const checkout = '/checkout';
  static String pay(String code) => '/pay/$code';
  static String placed(String code) => '/order-placed/$code';
}

enum _Phase { starting, waiting, verifying, pending, failed, error }

/// Paying for a placed order by card, transfer or USSD (spec 06 §6.2). Only the server decides
/// whether it is paid: the app asks it to check with the gateway when the customer comes back.
class PaymentScreen extends ConsumerStatefulWidget {
  const PaymentScreen({super.key, required this.code, this.returned = false});

  final String code;

  /// Opened by the gateway's return link: check straight away.
  final bool returned;

  @override
  ConsumerState<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends ConsumerState<PaymentScreen> {
  _Phase _phase = _Phase.starting;
  GatewayPayment? _payment;
  ApiException? _error;
  late final AppLifecycleListener _lifecycle;

  CheckoutRepository get _repo => ref.read(checkoutRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_phase == _Phase.waiting) _verify();
      },
    );
    Future.microtask(() {
      ref.read(pendingPaymentProvider.notifier).set(widget.code);
      return widget.returned ? _verify() : _start();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Starts (or restarts) a payment and opens its checkout page.
  Future<void> _start() async {
    setState(() => _phase = _Phase.starting);
    try {
      final payment = await _repo.pay(widget.code);
      if (!mounted) return;
      _payment = payment;
      if (payment.succeeded) return _done();
      await _open();
    } on ApiException catch (e) {
      if (!mounted) return;
      // No longer awaiting payment and not cancelled: it was paid (e.g. a webhook got there
      // first), so there is nothing more to do.
      final status = e.error.meta['status'];
      if (e.code == 'order_not_payable' &&
          status != 'cancelled' &&
          status != 'failed') {
        return _done();
      }
      setState(() {
        _phase = _Phase.error;
        _error = e;
      });
    }
  }

  Future<void> _open() async {
    final url = Uri.tryParse(_payment?.checkoutUrl ?? '');
    if (url == null || !url.hasScheme) {
      setState(() => _phase = _Phase.error);
      return;
    }
    setState(() => _phase = _Phase.waiting);
    final opened = await ref.read(paymentBrowserProvider)(url);
    if (!opened && mounted) setState(() => _phase = _Phase.error);
  }

  Future<void> _verify() async {
    final reference = _payment?.reference;
    if (reference == null) return _start();
    setState(() => _phase = _Phase.verifying);
    try {
      final payment = await _repo.verify(reference);
      if (!mounted) return;
      _payment = GatewayPayment(
        reference: payment.reference,
        status: payment.status,
        checkoutUrl: payment.checkoutUrl ?? _payment?.checkoutUrl,
        orderStatus: payment.orderStatus,
      );
      if (payment.succeeded) return _done();
      setState(() => _phase = payment.failed ? _Phase.failed : _Phase.pending);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.pending;
        _error = e;
      });
    }
  }

  void _done() {
    ref.read(pendingPaymentProvider.notifier).set(null);
    context.go(CheckoutRoutes.placed(widget.code));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final busy = _phase == _Phase.starting || _phase == _Phase.verifying;
    final (IconData icon, String title, String message) = switch (_phase) {
      _Phase.starting => (
        Icons.lock_outline,
        l10n.paymentStarting,
        l10n.paymentStartingMessage,
      ),
      _Phase.waiting => (
        Icons.open_in_browser,
        l10n.paymentWaiting,
        l10n.paymentWaitingMessage,
      ),
      _Phase.verifying => (
        Icons.hourglass_top,
        l10n.paymentVerifying,
        l10n.paymentVerifyingMessage,
      ),
      _Phase.pending => (
        Icons.hourglass_bottom,
        l10n.paymentPending,
        l10n.paymentPendingMessage,
      ),
      _Phase.failed => (
        Icons.error_outline,
        l10n.paymentFailed,
        l10n.paymentFailedMessage,
      ),
      _Phase.error => (
        Icons.cloud_off_outlined,
        l10n.paymentError,
        _error?.code == 'network_error' || _error == null
            ? l10n.networkError
            : _error!.error.message,
      ),
    };
    return Scaffold(
      appBar: AppBar(title: Text(l10n.paymentTitle(widget.code))),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(WgdSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              busy
                  ? Center(
                      child: CircularProgressIndicator(semanticsLabel: title),
                    )
                  : Icon(icon, size: 64, semanticLabel: title),
              const SizedBox(height: WgdSpacing.lg),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: WgdSpacing.sm),
              Text(message, textAlign: TextAlign.center),
              const Spacer(),
              if (_phase == _Phase.waiting || _phase == _Phase.pending) ...[
                WgdPrimaryButton(label: l10n.paymentCheck, onPressed: _verify),
                const SizedBox(height: WgdSpacing.sm),
                OutlinedButton(
                  onPressed: _open,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: Text(l10n.paymentReopen),
                ),
              ],
              if (_phase == _Phase.failed || _phase == _Phase.error)
                WgdPrimaryButton(
                  label: l10n.paymentTryAgain,
                  onPressed: _start,
                ),
              if (!busy) ...[
                const SizedBox(height: WgdSpacing.sm),
                TextButton(
                  onPressed: () => context.go('/o/${widget.code}'),
                  child: Text(l10n.viewOrder),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
