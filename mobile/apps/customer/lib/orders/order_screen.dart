import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../cart/cart.dart';
import '../catalogue/catalogue_repository.dart';
import '../catalogue/models.dart';
import '../catalogue/option_selection.dart';
import '../checkout/payment_screen.dart';
import '../l10n/generated/app_localizations.dart';
import '../update/update_gate.dart';
import 'order_controller.dart';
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
        if (order.awaitingPayment)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
            child: WgdPrimaryButton(
              label: l10n.payNow(order.total.formatted),
              onPressed: () => context.push(CheckoutRoutes.pay(order.code)),
            ),
          ),
        if (order.handoverCode != null) _HandoverCode(order: order),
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
          subtitle: order.isDelivery ? null : order.store.subtitle,
          phone: order.isFinished ? null : order.vendorPhone,
        ),
        if (order.isDelivery && order.dropOff.title != null)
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
                onPressed: () => _report(context, ref),
                child: Text(l10n.reportProblem),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final answer = await showDialog<({String? reason})>(
      context: context,
      builder: (context) => const _CancelDialog(),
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

  Future<void> _report(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final sent = await showDialog<bool>(
      context: context,
      builder: (context) => _ReportDialog(code: order.code),
    );
    if (sent == true && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.problemReported)));
    }
  }
}

class _CancelDialog extends StatefulWidget {
  const _CancelDialog();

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
                order.isDelivery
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

class _ReportDialog extends ConsumerStatefulWidget {
  const _ReportDialog({required this.code});

  final String code;

  @override
  ConsumerState<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends ConsumerState<_ReportDialog> {
  final _text = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context);
    final message = _text.text.trim();
    if (message.length < 10) {
      setState(() => _error = l10n.problemTooShort);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(ordersRepositoryProvider)
          .reportProblem(widget.code, message);
      if (mounted) Navigator.of(context).pop(true);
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
    return AlertDialog(
      title: Text(l10n.reportProblem),
      content: TextField(
        controller: _text,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        maxLength: 2000,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: l10n.problemLabel,
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _sending ? null : _send, child: Text(l10n.send)),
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
