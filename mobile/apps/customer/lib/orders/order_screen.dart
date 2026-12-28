import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../account/support_screens.dart';
import '../cart/cart.dart';
import '../catalogue/catalogue_repository.dart';
import '../catalogue/models.dart';
import '../catalogue/option_selection.dart';
import '../checkout/checkout_repository.dart';
import '../checkout/payment_screen.dart';
import '../l10n/generated/app_localizations.dart';
import '../update/update_gate.dart';
import 'order_controller.dart';
import '../chat/chat_screen.dart';
import '../shell/format.dart';
import 'order_status.dart';
import 'orders_repository.dart';
import 'tracking_map.dart';

/// Order details and tracking (spec 09 "Order details", "Track order").
class OrderScreen extends ConsumerStatefulWidget {
  const OrderScreen({super.key, required this.code});

  final String code;

  @override
  ConsumerState<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends ConsumerState<OrderScreen> {
  late final AppLifecycleListener _lifecycle;

  String get _code => widget.code.toUpperCase();

  @override
  void initState() {
    super.initState();
    // Coming back to the app may have missed updates while it was in the background.
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(orderProvider(_code).notifier).refresh()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final order = ref.watch(orderProvider(_code));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.orderTitle(_code))),
      body: order.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (e, _) => WgdStateView.error(
          title: e is ApiException && e.statusCode == 404
              ? l10n.orderNotFound
              : l10n.orderFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(orderProvider(_code)),
        ),
        data: (o) => RefreshIndicator(
          onRefresh: ref.read(orderProvider(_code).notifier).refresh,
          child: _OrderDetails(order: o),
        ),
      ),
    );
  }
}

class _OrderDetails extends ConsumerWidget {
  const _OrderDetails({required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final mapBuilder = ref.watch(trackingMapBuilderProvider);
    final showMap =
        !order.isFinished && !order.isBooking && order.store.hasPoint;
    final review = order.review;
    final canRate =
        review.canReview &&
        (!review.vendorRated ||
            (review.hasRider && !review.riderRated) ||
            order.lines.any(
              (l) =>
                  l.productId != null &&
                  !review.ratedProducts.contains(l.productId),
            ));
    return ListView(
      padding: const EdgeInsets.only(bottom: WgdSpacing.xl),
      children: [
        _StatusHeader(order: order),
        if (order.prescription != null)
          _PrescriptionCard(order: order, prescription: order.prescription!),
        if (order.awaitingPayment)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
            child: WgdPrimaryButton(
              label: l10n.payNow(order.total.formatted),
              onPressed: () => context.push(CheckoutRoutes.pay(order.code)),
            ),
          ),
        if (order.booking != null) _BookingCard(order: order),
        // A parcel shows each stop's code with the stop instead.
        if (order.handoverCode != null && !order.isParcel)
          _HandoverCode(order: order),
        if (showMap)
          Padding(
            padding: const EdgeInsets.all(WgdSpacing.md),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 220,
                child: mapBuilder(
                  store: order.store,
                  dropOff: order.isDelivery ? order.dropOff : null,
                  semanticLabel: l10n.trackingMapLabel,
                ),
              ),
            ),
          ),
        if (order.parcel != null) _ParcelStops(parcel: order.parcel!),
        if (order.riderName != null)
          _Contact(
            icon: Icons.delivery_dining_outlined,
            title: order.riderName!,
            subtitle: l10n.yourRider,
            phone: order.riderPhone,
          ),
        _Contact(
          icon: Icons.storefront_outlined,
          title: order.vendorName,
          subtitle: order.isBooking
              ? l10n.yourProvider
              : order.isDelivery
              ? null
              : order.store.subtitle,
          phone: order.isFinished ? null : order.vendorPhone,
        ),
        if (_chatOpen(order))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
            child: OrderChatButtons(
              orderCode: order.code,
              showRider: order.riderName != null,
              storeLabel: order.isBooking
                  ? l10n.chatWithProvider
                  : order.isParcel
                  ? l10n.chatWithOperator
                  : null,
            ),
          ),
        if (order.isDelivery && !order.isParcel && order.dropOff.title != null)
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: Text(order.dropOff.title!),
            subtitle:
                order.dropOff.subtitle == null ||
                    order.dropOff.subtitle!.isEmpty
                ? null
                : Text(order.dropOff.subtitle!),
          ),
        if (order.note != null && order.note!.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.sticky_note_2_outlined),
            title: Text(order.note!),
          ),
        const Divider(),
        _Lines(order: order),
        const Divider(),
        if (order.timeline.isNotEmpty) _Timeline(order: order),
        const SizedBox(height: WgdSpacing.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (order.booking?.canConfirm ?? false) ...[
                WgdPrimaryButton(
                  label: l10n.confirmJobDone,
                  onPressed: () => _confirmDone(context, ref),
                ),
                if (order.booking!.autoConfirmsAt != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: WgdSpacing.xs,
                    ),
                    child: Text(
                      l10n.autoConfirmsAt(
                        formatDateTime(context, order.booking!.autoConfirmsAt!),
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
              if (order.booking?.canReportProblem ?? false)
                OutlinedButton(
                  onPressed: () => _dispute(context, ref),
                  child: Text(l10n.jobNotRight),
                ),
              if (canRate)
                WgdPrimaryButton(
                  label: l10n.rateOrder,
                  onPressed: () => context.push('/o/${order.code}/rate'),
                ),
              if (order.canReorder && order.isFinished)
                OutlinedButton.icon(
                  icon: const Icon(Icons.replay),
                  label: Text(l10n.orderAgain),
                  onPressed: () => orderAgain(context, ref, order),
                ),
              if (order.canCancel)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: () => _cancel(context, ref),
                  child: Text(l10n.cancelOrder),
                ),
              TextButton(
                onPressed: () =>
                    context.push(SupportRoutes.report(orderCode: order.code)),
                child: Text(l10n.reportProblem),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDone(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(orderProvider(order.code).notifier).confirmCompletion();
      messenger.showSnackBar(SnackBar(content: Text(l10n.jobConfirmed)));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.error.message)));
      await ref.read(orderProvider(order.code).notifier).refresh();
    }
  }

  Future<void> _dispute(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => const _DisputeDialog(),
    );
    if (reason == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(orderProvider(order.code).notifier).disputeBooking(reason);
      messenger.showSnackBar(SnackBar(content: Text(l10n.problemReported)));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.error.message)));
      await ref.read(orderProvider(order.code).notifier).refresh();
    }
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final fee = order.booking?.cancellationFee;
    final answer = await showDialog<({String? reason})>(
      context: context,
      builder: (context) => _CancelDialog(
        fee: fee != null && fee.kobo > 0 ? fee.formatted : null,
      ),
    );
    if (answer == null || !context.mounted) return;
    final text = answer.reason;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(orderProvider(order.code).notifier).cancel(reason: text);
      messenger.showSnackBar(SnackBar(content: Text(l10n.orderCancelled)));
    } on ApiException catch (e) {
      // The store may have accepted it meanwhile: show the server's reason and the latest state.
      messenger.showSnackBar(SnackBar(content: Text(e.error.message)));
      await ref.read(orderProvider(order.code).notifier).refresh();
    }
  }
}

class _CancelDialog extends StatefulWidget {
  const _CancelDialog({this.fee});

  /// What cancelling a booking now costs, when it is no longer free.
  final String? fee;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.cancelOrderTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.cancelOrderMessage),
          if (widget.fee != null) ...[
            const SizedBox(height: WgdSpacing.sm),
            WgdStatusMessage.error(l10n.cancelFeeWarning(widget.fee!)),
          ],
          TextField(
            controller: _reason,
            maxLength: 255,
            decoration: InputDecoration(labelText: l10n.cancelReasonLabel),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.keepOrder),
        ),
        TextButton(
          onPressed: () {
            final text = _reason.text.trim();
            Navigator.of(context).pop((reason: text.isEmpty ? null : text));
          },
          child: Text(l10n.cancelOrder),
        ),
      ],
    );
  }
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);
    String time(DateTime t) => loc.formatTimeOfDay(TimeOfDay.fromDateTime(t));
    final detail = switch (order.status) {
      'cancelled' when order.cancelReason != null => order.cancelReason,
      'scheduled' when order.scheduledFor != null => l10n.scheduledFor(
        '${loc.formatMediumDate(order.scheduledFor!)}, ${time(order.scheduledFor!)}',
      ),
      'delivered' when order.deliveredAt != null => l10n.finishedAt(
        time(order.deliveredAt!),
      ),
      _
          when !order.isFinished &&
              order.estimatedDeliveryAt != null &&
              order.isDelivery =>
        l10n.arrivesAround(time(order.estimatedDeliveryAt!)),
      _ when !order.isFinished && order.estimatedReadyAt != null =>
        l10n.readyAround(time(order.estimatedReadyAt!)),
      _ => null,
    };
    final steps = progressSteps(order);
    final at = progressIndex(order);
    return Padding(
      padding: const EdgeInsets.all(WgdSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              statusLabel(AppLocalizations.of(context), order),
              style: theme.textTheme.headlineSmall,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: WgdSpacing.xs),
            Text(detail, style: theme.textTheme.bodyMedium),
          ],
          if (at != null) ...[
            const SizedBox(height: WgdSpacing.md),
            Semantics(
              label: l10n.stepOf(
                at + 1,
                steps.length,
                statusLabel(l10n, order),
              ),
              excludeSemantics: true,
              child: Row(
                children: [
                  for (var i = 0; i < steps.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: i <= at
                              ? theme.colorScheme.primary
                              : theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Why a booked job was not done right (sent to support, at least 5 characters).
class _DisputeDialog extends StatefulWidget {
  const _DisputeDialog();

  @override
  State<_DisputeDialog> createState() => _DisputeDialogState();
}

class _DisputeDialogState extends State<_DisputeDialog> {
  final _reason = TextEditingController();
  bool _tooShort = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.jobNotRight),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.disputeMessage),
          TextField(
            controller: _reason,
            maxLength: 500,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: l10n.whatWentWrong,
              errorText: _tooShort ? l10n.disputeTooShort : null,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () {
            final text = _reason.text.trim();
            if (text.length < 5) {
              setState(() => _tooShort = true);
              return;
            }
            Navigator.of(context).pop(text);
          },
          child: Text(l10n.send),
        ),
      ],
    );
  }
}

/// When and where a booking happens.
class _BookingCard extends StatelessWidget {
  const _BookingCard({required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final b = order.booking!;
    return Card(
      margin: const EdgeInsets.fromLTRB(
        WgdSpacing.md,
        WgdSpacing.sm,
        WgdSpacing.md,
        0,
      ),
      child: Column(
        children: [
          if (b.startsAt != null)
            ListTile(
              leading: const Icon(Icons.event_outlined),
              title: Text(formatDateTime(context, b.startsAt!)),
              subtitle: b.endsAt == null
                  ? null
                  : Text(l10n.bookingUntil(formatDateTime(context, b.endsAt!))),
            ),
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: Text(
              b.location == 'at_provider'
                  ? l10n.atProviderPlace
                  : l10n.atYourPlace,
            ),
            subtitle: b.location == 'at_provider'
                ? (order.store.subtitle == null
                      ? null
                      : Text(order.store.subtitle!))
                : (order.dropOff.title == null
                      ? null
                      : Text(order.dropOff.title!)),
          ),
          if (b.disputeReason != null)
            ListTile(
              leading: const Icon(Icons.report_outlined),
              title: Text(l10n.youReported),
              subtitle: Text(b.disputeReason!),
            ),
        ],
      ),
    );
  }
}

/// Each stop of a parcel: who and where, its code while on the way, and when it was done.
class _ParcelStops extends StatelessWidget {
  const _ParcelStops({required this.parcel});

  final ParcelInfo parcel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WgdSpacing.md,
            WgdSpacing.md,
            WgdSpacing.md,
            0,
          ),
          child: Text(
            [
              if (parcel.packageName != null) parcel.packageName!,
              parcel.payer == 'recipient'
                  ? l10n.recipientPays
                  : l10n.senderPays,
            ].join(' · '),
            style: theme.textTheme.titleSmall,
          ),
        ),
        for (final s in parcel.stops)
          ListTile(
            leading: Icon(
              s.doneAt != null
                  ? Icons.check_circle
                  : s.isPickup
                  ? Icons.inventory_2_outlined
                  : Icons.flag_outlined,
              color: s.doneAt != null ? theme.colorScheme.primary : null,
              semanticLabel: s.doneAt != null ? l10n.stopDone : null,
            ),
            title: Text(
              s.isPickup ? l10n.pickupStop : l10n.dropOffStop(s.sequence - 1),
            ),
            subtitle: Text(
              [
                if (s.address != null && s.address!.isNotEmpty) s.address!,
                [s.contactName, s.contactPhone].whereType<String>().join(', '),
                if (s.note != null && s.note!.isNotEmpty) s.note!,
              ].join('\n'),
            ),
            isThreeLine: true,
            trailing: s.code == null
                ? null
                : Semantics(
                    label: l10n.stopCodeLabel(s.code!.split('').join(' ')),
                    excludeSemantics: true,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(l10n.codeLabel, style: theme.textTheme.labelSmall),
                        Text(
                          s.code!,
                          style: theme.textTheme.titleLarge?.copyWith(
                            letterSpacing: 2,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        if (parcel.stops.any((s) => s.code != null))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
            child: Text(l10n.shareStopCodes, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

class _HandoverCode extends StatelessWidget {
  const _HandoverCode({required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.all(WgdSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(WgdSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Text(
                order.isBooking
                    ? l10n.startCodeHelp
                    : order.isDelivery
                    ? l10n.handoverHelpDelivery
                    : l10n.handoverHelpPickup,
              ),
            ),
            const SizedBox(width: WgdSpacing.md),
            Semantics(
              label: l10n.handoverCodeLabel(
                order.handoverCode!.split('').join(' '),
              ),
              excludeSemantics: true,
              child: Text(
                order.handoverCode!,
                style: theme.textTheme.headlineMedium?.copyWith(
                  letterSpacing: 4,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Contact extends ConsumerWidget {
  const _Contact({
    required this.icon,
    required this.title,
    this.subtitle,
    this.phone,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: phone == null
          ? null
          : IconButton(
              icon: const Icon(Icons.call_outlined),
              tooltip: l10n.callName(title),
              onPressed: () =>
                  ref.read(linkOpenerProvider)(Uri(scheme: 'tel', path: phone)),
            ),
    );
  }
}

class _Lines extends StatelessWidget {
  const _Lines({required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final rows = <(String, Money)>[
      (l10n.subtotal, order.subtotal),
      if (order.discount.kobo > 0) (l10n.discount, order.discount.negated),
      if (order.isDelivery) (l10n.deliveryFee, order.deliveryFee),
      if (order.deliveryDiscount.kobo > 0)
        (l10n.deliveryDiscount, order.deliveryDiscount.negated),
      for (final f in order.fees) (f.name, f.amount),
      if (order.serviceFee.kobo > 0) (l10n.serviceFee, order.serviceFee),
      if (order.tax.kobo > 0) (l10n.vat, order.tax),
      if (order.tip.kobo > 0) (l10n.tip, order.tip),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in order.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: WgdSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${line.quantity}×  '),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(line.name),
                        if (line.options.isNotEmpty)
                          Text(
                            line.options.join(', '),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (!order.awaitingPharmacy) Text(line.total.formatted),
                ],
              ),
            ),
          if (order.awaitingPharmacy) ...[
            const SizedBox(height: WgdSpacing.xs),
            Text(l10n.priceToBeConfirmed, style: theme.textTheme.bodyMedium),
          ] else ...[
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
            const SizedBox(height: WgdSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: Text(l10n.total, style: theme.textTheme.titleMedium),
                ),
                Text(order.total.formatted, style: theme.textTheme.titleMedium),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A pharmacy order's prescription: waiting for the price, or "Review and pay" once priced
/// (spec 09 "Review and pay"). Approving with a card, transfer or USSD goes on to payment.
class _PrescriptionCard extends ConsumerStatefulWidget {
  const _PrescriptionCard({required this.order, required this.prescription});

  final CustomerOrder order;
  final PrescriptionInfo prescription;

  @override
  ConsumerState<_PrescriptionCard> createState() => _PrescriptionCardState();
}

class _PrescriptionCardState extends ConsumerState<_PrescriptionCard> {
  PayMethod? _method;
  bool _busy = false;

  Future<void> _approve() async {
    final method = _method;
    if (method == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    setState(() => _busy = true);
    try {
      final order = await ref
          .read(orderProvider(widget.order.code).notifier)
          .approvePrice(method.wire);
      if (order.awaitingPayment) {
        unawaited(router.push(CheckoutRoutes.pay(order.code)));
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.error.message)));
      await ref.read(orderProvider(widget.order.code).notifier).refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final rx = widget.prescription;
    final order = widget.order;
    final files = l10n.prescriptionFiles(rx.files.length);
    final names = {
      PayMethod.paystack: l10n.payCard,
      PayMethod.flutterwave: l10n.payFlutterwave,
      PayMethod.wallet: l10n.payWallet,
      PayMethod.payOnDelivery: l10n.payOnDelivery,
    };
    String reason(String? r) => switch (r) {
      'insufficient_balance' => l10n.walletTooLow,
      'above_limit' => l10n.podAboveLimit,
      _ => l10n.methodUnavailable,
    };
    final methods = [
      for (final m in PayMethod.values)
        if (rx.paymentOptions.containsKey(m.wire)) m,
    ];

    return Card(
      margin: const EdgeInsets.all(WgdSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(WgdSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.medication_outlined),
                const SizedBox(width: WgdSpacing.sm),
                Expanded(
                  child: Text(
                    rx.needsApproval
                        ? l10n.reviewAndPay
                        : l10n.yourPrescription,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: WgdSpacing.xs),
            Text(files, style: theme.textTheme.bodySmall),
            if (order.awaitingPharmacy) ...[
              const SizedBox(height: WgdSpacing.sm),
              Text(l10n.pharmacyChecking(order.vendorName)),
              if (rx.reviewBy != null)
                Text(
                  l10n.pharmacyReplyBy(formatDateTime(context, rx.reviewBy!)),
                  style: theme.textTheme.bodySmall,
                ),
            ],
            if (rx.pharmacyNote != null && rx.pharmacyNote!.isNotEmpty) ...[
              const SizedBox(height: WgdSpacing.sm),
              Text(l10n.pharmacyNoteLabel, style: theme.textTheme.labelLarge),
              Text(rx.pharmacyNote!),
            ],
            if (rx.needsApproval) ...[
              const SizedBox(height: WgdSpacing.sm),
              Text(l10n.reviewPriceHelp(order.total.formatted)),
              if (rx.approveBy != null)
                Text(
                  l10n.approveBy(formatDateTime(context, rx.approveBy!)),
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: WgdSpacing.sm),
              Text(l10n.payWith, style: theme.textTheme.titleSmall),
              RadioGroup<PayMethod>(
                groupValue: _method,
                onChanged: (m) => setState(() => _method = m),
                child: Column(
                  children: [
                    for (final m in methods)
                      RadioListTile<PayMethod>(
                        contentPadding: EdgeInsets.zero,
                        value: m,
                        enabled: rx.paymentOptions[m.wire] == null && !_busy,
                        title: Text(names[m]!),
                        subtitle: rx.paymentOptions[m.wire] == null
                            ? null
                            : Text(reason(rx.paymentOptions[m.wire])),
                      ),
                  ],
                ),
              ),
              WgdPrimaryButton(
                label: l10n.approveAndPay(order.total.formatted),
                busy: _busy,
                onPressed: _method == null || _busy ? null : _approve,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final loc = MaterialLocalizations.of(context);
    return ExpansionTile(
      title: Text(l10n.orderHistory),
      children: [
        for (final t in order.timeline.reversed)
          ListTile(
            dense: true,
            title: Text(
              statusLabel(
                l10n,
                CustomerOrder(
                  id: order.id,
                  code: order.code,
                  status: t.status,
                  paymentStatus: order.paymentStatus,
                  paymentMethod: order.paymentMethod,
                  fulfilment: order.fulfilment,
                  type: order.type,
                  vendorName: order.vendorName,
                  total: order.total,
                  createdAt: order.createdAt,
                ),
              ),
            ),
            trailing: Text(
              '${loc.formatShortMonthDay(t.at)}, ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(t.at))}',
            ),
          ),
      ],
    );
  }
}

/// "Order again": puts the past order's items that are still on sale back in the cart, at
/// today's prices, and says what could not be added.
Future<void> orderAgain(
  BuildContext context,
  WidgetRef ref,
  CustomerOrder order,
) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final ReorderCart again;
  try {
    again = await ref.read(ordersRepositoryProvider).reorder(order.code);
  } on ApiException catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e.code == 'network_error' ? l10n.networkError : e.error.message,
        ),
      ),
    );
    return;
  }

  final catalogue = ref.read(catalogueRepositoryProvider);
  final selections = <OptionSelection>[];
  final missing = [...again.unavailable];
  for (final item in again.items) {
    try {
      final product = await catalogue.product(item.productId);
      var selection = OptionSelection(product);
      for (final group in product.optionGroups) {
        for (final option in group.options) {
          if (item.optionIds.contains(option.id)) {
            selection = selection.toggle(group, option);
          }
        }
      }
      selections.add(selection.withQuantity(item.quantity));
    } on ApiException {
      missing.add(
        order.lines
            .firstWhere(
              (l) => l.productId == item.productId,
              orElse: () =>
                  OrderLine(name: '', quantity: 0, total: Money.ofKobo(0)),
            )
            .name,
      );
    }
  }
  if (!context.mounted) return;
  if (selections.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.nothingToReorder)));
    return;
  }

  final cart = ref.read(cartProvider.notifier);
  var replace = false;
  final current = await ref.read(cartProvider.future);
  if (current != null && current.vendor.slug != order.vendorSlug) {
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.newCartTitle),
        content: Text(
          l10n.newCartMessage(current.vendor.name, order.vendorName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.startNewCart),
          ),
        ],
      ),
    );
    if (ok != true) return;
    replace = true;
  }
  for (final (i, s) in selections.indexed) {
    await cart.add(s, replace: replace && i == 0);
  }
  final names = missing.where((n) => n.isNotEmpty).toList();
  if (names.isNotEmpty) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.someItemsUnavailable(names.join(', ')))),
    );
  }
  unawaited(router.push(CheckoutRoutes.cart));
}

/// Order chats stay open until 24 hours after the order ends (spec 09 "Chat"); the server has
/// the final say.
bool _chatOpen(CustomerOrder order) {
  if (!order.isFinished) return true;
  final ended = order.deliveredAt;
  return ended != null &&
      DateTime.now().difference(ended) < const Duration(hours: 24);
}
