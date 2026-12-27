import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../addresses/addresses_screen.dart';
import '../cart/cart.dart';
import '../catalogue/catalogue_providers.dart';
import '../catalogue/models.dart';
import '../l10n/generated/app_localizations.dart';
import '../location/delivery_location.dart';
import 'checkout_controller.dart';
import 'checkout_repository.dart';
import 'payment_screen.dart';

/// Tip choices in kobo (spec 09: ₦0 / 100 / 200 / 500 / custom).
const tipChoices = [0, 10000, 20000, 50000];

/// Checkout in three steps (spec 09): 1. delivery, 2. payment and tip, 3. review and place.
/// Every price shown comes from the server quote.
class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  int _step = 0;

  @override
  void initState() {
    super.initState();
    Future.microtask(_init);
  }

  Future<void> _init() async {
    final controller = ref.read(checkoutProvider.notifier);
    try {
      final saved = await ref.read(savedAddressesProvider.future);
      controller.chooseInitialAddress(saved);
    } on ApiException {
      // The address list shows its own error and retry.
    }
    await _pickFulfilmentFor(controller);
    await controller.refresh();
  }

  /// Pickup-only stores start on pickup.
  Future<void> _pickFulfilmentFor(CheckoutController controller) async {
    final cart = await ref.read(cartProvider.future);
    if (cart == null) return;
    try {
      final vendor = await ref.read(vendorProvider(cart.vendor.slug).future);
      if (!vendor.acceptsDelivery && vendor.acceptsPickup) {
        await controller.setFulfilment(Fulfilment.pickup);
      }
    } on ApiException {
      // Without store details, delivery stays the default and the quote says if it is wrong.
    }
  }

  Future<void> _place() async {
    final order = await ref.read(checkoutProvider.notifier).place();
    if (order == null || !mounted) return;
    if (order.awaitingPayment && order.paymentMethod?.isGateway == true) {
      context.go(CheckoutRoutes.pay(order.code));
    } else {
      context.go(CheckoutRoutes.placed(order.code));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(checkoutProvider);
    final cart = ref.watch(cartProvider).value;
    final steps = [l10n.stepDelivery, l10n.stepPayment, l10n.stepReview];
    if (cart == null && !state.placing) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.checkoutTitle)),
        body: WgdStateView.empty(
          icon: Icons.shopping_bag_outlined,
          title: l10n.cartEmpty,
          actionLabel: l10n.browseStores,
          onAction: () => context.go('/'),
        ),
      );
    }
    final canContinue = switch (_step) {
      0 => state.quote != null && !state.quoting,
      1 => state.quote != null && !state.quoting && state.usableMethod != null,
      _ =>
        state.quote != null &&
            !state.quoting &&
            !state.placing &&
            state.usableMethod != null,
    };
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step--);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.checkoutTitle),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(40),
            child: StepHeader(steps: steps, current: _step),
          ),
        ),
        body: Column(
          children: [
            if (state.quoting) const LinearProgressIndicator(),
            Expanded(
              child: switch (_step) {
                0 => const _DeliveryStep(),
                1 => const _PaymentStep(),
                _ => const _ReviewStep(),
              },
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(WgdSpacing.md),
            child: WgdPrimaryButton(
              label: _step < 2
                  ? l10n.continueLabel
                  : l10n.placeOrder(state.quote?.total.formatted ?? ''),
              busy: state.placing,
              busyLabel: l10n.placingOrder,
              onPressed: !canContinue
                  ? null
                  : _step < 2
                  ? () => setState(() => _step++)
                  : _place,
            ),
          ),
        ),
      ),
    );
  }
}

/// A thin progress bar with the name of each step; also used by parcels and bookings.
class StepHeader extends StatelessWidget {
  const StepHeader({super.key, required this.steps, required this.current});

  final List<String> steps;
  final int current;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: l10n.stepOf(current + 1, steps.length, steps[current]),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          WgdSpacing.md,
          0,
          WgdSpacing.md,
          WgdSpacing.sm,
        ),
        child: Row(
          children: [
            for (var i = 0; i < steps.length; i++) ...[
              if (i > 0) const SizedBox(width: WgdSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: i <= current
                            ? scheme.primary
                            : scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${i + 1}. ${steps[i]}',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: i == current ? FontWeight.bold : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shows why the server could not price the cart, with a way forward.
class _QuoteProblem extends ConsumerWidget {
  const _QuoteProblem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(checkoutProvider);
    final error = state.quoteError;
    if (error == null) return const SizedBox.shrink();
    final itemProblem = const {
      'out_of_stock',
      'product_unavailable',
      'product_not_deliverable',
      'below_minimum_order',
    }.contains(error.code);
    return Padding(
      padding: const EdgeInsets.all(WgdSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WgdStatusMessage.error(
            error.code == 'network_error'
                ? l10n.networkError
                : error.error.message,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: itemProblem
                ? TextButton(
                    onPressed: () => context.pop(),
                    child: Text(l10n.editCart),
                  )
                : TextButton(
                    onPressed: ref.read(checkoutProvider.notifier).refresh,
                    child: Text(l10n.retry),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DeliveryStep extends ConsumerWidget {
  const _DeliveryStep();

  Future<void> _addAddress(BuildContext context, WidgetRef ref) async {
    final saved = await context.push<SavedAddress>(AddressRoutes.create);
    if (saved != null) {
      await ref.read(checkoutProvider.notifier).setAddress(saved.id);
    }
  }

  Future<void> _schedule(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 7)),
      initialDate: now,
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
    );
    if (time == null) return;
    final at = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    await ref
        .read(checkoutProvider.notifier)
        .setSchedule(at.isAfter(now) ? at : null);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(checkoutProvider);
    final controller = ref.read(checkoutProvider.notifier);
    final cart = ref.watch(cartProvider).value;
    final vendor = cart == null
        ? null
        : ref.watch(vendorProvider(cart.vendor.slug)).value;
    final addresses = ref.watch(savedAddressesProvider);
    final quote = state.quote;
    final localizations = MaterialLocalizations.of(context);
    return ListView(
      padding: const EdgeInsets.only(bottom: WgdSpacing.lg),
      children: [
        Padding(
          padding: const EdgeInsets.all(WgdSpacing.md),
          child: SegmentedButton<Fulfilment>(
            segments: [
              ButtonSegment(
                value: Fulfilment.delivery,
                label: Text(l10n.delivery),
                icon: const Icon(Icons.delivery_dining_outlined),
                enabled: vendor?.acceptsDelivery ?? true,
              ),
              ButtonSegment(
                value: Fulfilment.pickup,
                label: Text(l10n.pickup),
                icon: const Icon(Icons.storefront_outlined),
                enabled: vendor?.acceptsPickup ?? true,
              ),
            ],
            selected: {state.fulfilment},
            onSelectionChanged: (s) => controller.setFulfilment(s.first),
          ),
        ),
        if (state.fulfilment == Fulfilment.delivery) ...[
          _SectionTitle(l10n.deliverTo),
          addresses.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => ListTile(
              leading: const Icon(Icons.cloud_off_outlined),
              title: Text(l10n.addressesFailed),
              trailing: TextButton(
                onPressed: () => ref.invalidate(savedAddressesProvider),
                child: Text(l10n.retry),
              ),
            ),
            data: (list) => RadioGroup<String>(
              groupValue: state.addressId,
              onChanged: (id) {
                if (id != null) controller.setAddress(id);
              },
              child: Column(
                children: [
                  for (final a in list)
                    RadioListTile<String>(
                      value: a.id,
                      enabled: a.city != null,
                      title: Text(a.label ?? a.line1),
                      subtitle: Text(
                        a.city == null
                            ? '${a.summary}\n${l10n.notDeliveringHere}'
                            : a.summary,
                      ),
                      isThreeLine: a.city == null,
                    ),
                ],
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.add_location_alt_outlined),
            title: Text(l10n.addAddress),
            onTap: () => _addAddress(context, ref),
          ),
        ] else if (vendor?.address != null) ...[
          _SectionTitle(l10n.pickUpFrom),
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: Text(vendor!.name),
            subtitle: Text(vendor.address!),
          ),
        ],
        _SectionTitle(l10n.when),
        ListTile(
          leading: const Icon(Icons.schedule),
          title: Text(
            state.scheduledFor == null
                ? l10n.asSoonAsPossible
                : '${localizations.formatMediumDate(state.scheduledFor!)}, '
                      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(state.scheduledFor!))}',
          ),
          subtitle: state.scheduledFor == null && quote?.etaMin != null
              ? Text(
                  l10n.minutesRange(
                    quote!.etaMin!,
                    quote.etaMax ?? quote.etaMin!,
                  ),
                )
              : null,
          trailing: (vendor?.allowsScheduled ?? false)
              ? TextButton(
                  onPressed: () => state.scheduledFor == null
                      ? _schedule(context, ref)
                      : controller.setSchedule(null),
                  child: Text(
                    state.scheduledFor == null
                        ? l10n.scheduleLater
                        : l10n.asSoonAsPossible,
                  ),
                )
              : null,
        ),
        const _QuoteProblem(),
        if (quote != null && state.fulfilment == Fulfilment.delivery)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
            child: Text(
              l10n.deliveryFeeLabel(quote.deliveryFee.formatted),
              style: theme.textTheme.bodyMedium,
            ),
          ),
      ],
    );
  }
}

class _PaymentStep extends ConsumerWidget {
  const _PaymentStep();

  Future<void> _customTip(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final field = TextEditingController();
    final naira = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.customTip),
        content: TextField(
          controller: field,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            prefixText: '₦',
            labelText: l10n.tipAmount,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(int.tryParse(field.text.trim())),
            child: Text(l10n.ok),
          ),
        ],
      ),
    );
    field.dispose();
    if (naira != null && naira >= 0) {
      await ref.read(checkoutProvider.notifier).setTip(naira * 100);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(checkoutProvider);
    final controller = ref.read(checkoutProvider.notifier);
    final quote = state.quote;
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
        l10n.payOnDelivery,
        l10n.payOnDeliveryHint,
        Icons.payments_outlined,
      ),
    };
    String reason(String? r) => switch (r) {
      'insufficient_balance' => l10n.walletTooLow,
      'above_limit' => l10n.podAboveLimit,
      _ => l10n.methodUnavailable,
    };
    final isCustomTip = !tipChoices.contains(state.tipKobo);
    return ListView(
      padding: const EdgeInsets.only(bottom: WgdSpacing.lg),
      children: [
        _SectionTitle(l10n.payWith),
        if (quote == null)
          const _QuoteProblem()
        else
          RadioGroup<PayMethod>(
            groupValue: state.usableMethod,
            onChanged: (m) {
              if (m != null) controller.setMethod(m);
            },
            child: Column(
              children: [
                for (final o in quote.payOptions)
                  // Methods switched off on the server are not offered at all.
                  if (o.available || o.reason != 'disabled')
                    RadioListTile<PayMethod>(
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
        if (state.fulfilment == Fulfilment.delivery) ...[
          _SectionTitle(l10n.tipRider),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WgdSpacing.md),
            child: Wrap(
              spacing: WgdSpacing.sm,
              children: [
                for (final t in tipChoices)
                  ChoiceChip(
                    label: Text(t == 0 ? l10n.noTip : naira(t)),
                    selected: state.tipKobo == t,
                    onSelected: (_) => controller.setTip(t),
                  ),
                ChoiceChip(
                  label: Text(
                    isCustomTip ? naira(state.tipKobo) : l10n.customTip,
                  ),
                  selected: isCustomTip,
                  onSelected: (_) => _customTip(context, ref),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(WgdSpacing.md),
            child: Text(
              l10n.tipHelp,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}

class _ReviewStep extends ConsumerStatefulWidget {
  const _ReviewStep();

  @override
  ConsumerState<_ReviewStep> createState() => _ReviewStepState();
}

class _ReviewStepState extends ConsumerState<_ReviewStep> {
  late final _note = TextEditingController(
    text: ref.read(checkoutProvider).note ?? ref.read(cartProvider).value?.note,
  );
  late final _coupon = TextEditingController(
    text: ref.read(cartProvider).value?.couponCode,
  );

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(checkoutProvider.notifier).setNote(_note.text),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    _coupon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(checkoutProvider);
    final controller = ref.read(checkoutProvider.notifier);
    final quote = state.quote;
    if (quote == null) return const _QuoteProblem();
    final rows = <(String, Money)>[
      (l10n.subtotal, quote.subtotal),
      if (quote.discount.kobo > 0) (l10n.discount, quote.discount.negated),
      if (quote.fulfilment == Fulfilment.delivery)
        (l10n.deliveryFee, quote.deliveryFee),
      if (quote.deliveryDiscount.kobo > 0)
        (l10n.deliveryDiscount, quote.deliveryDiscount.negated),
      for (final f in quote.fees) (f.name, f.amount),
      if (quote.serviceFee.kobo > 0) (l10n.serviceFee, quote.serviceFee),
      if (quote.tax.kobo > 0) (l10n.vat, quote.tax),
      if (quote.tip.kobo > 0) (l10n.tip, quote.tip),
    ];
    return ListView(
      padding: const EdgeInsets.all(WgdSpacing.md),
      children: [
        if (state.priceChanged) ...[
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(WgdSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.priceChangedTitle,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: WgdSpacing.xs),
                  Text(
                    l10n.priceChangedMessage(
                      state.previousTotal!,
                      quote.total.formatted,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: controller.acceptNewPrice,
                      child: Text(l10n.ok),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: WgdSpacing.sm),
        ],
        if (state.placeError != null) ...[
          WgdStatusMessage.error(
            state.placeError!.code == 'network_error'
                ? l10n.networkError
                : state.placeError!.error.message,
          ),
          const SizedBox(height: WgdSpacing.sm),
        ],
        for (final line in quote.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: WgdSpacing.sm),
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
        const Divider(),
        Row(
          children: [
            Expanded(
              child: Text(l10n.total, style: theme.textTheme.titleLarge),
            ),
            Text(quote.total.formatted, style: theme.textTheme.titleLarge),
          ],
        ),
        const SizedBox(height: WgdSpacing.md),
        if (state.couponRejected != null)
          WgdStatusMessage.error(
            l10n.couponRemoved(
              state.couponRejected!.code,
              state.couponRejected!.message,
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _coupon,
                decoration: InputDecoration(labelText: l10n.promoCode),
                textCapitalization: TextCapitalization.characters,
                maxLength: 32,
              ),
            ),
            const SizedBox(width: WgdSpacing.sm),
            Padding(
              padding: const EdgeInsets.only(top: WgdSpacing.sm),
              child: TextButton(
                onPressed: state.quoting
                    ? null
                    : () => controller.applyCoupon(_coupon.text),
                child: Text(
                  quote.couponCode != null && _coupon.text.trim().isEmpty
                      ? l10n.remove
                      : l10n.apply,
                ),
              ),
            ),
          ],
        ),
        TextField(
          controller: _note,
          decoration: InputDecoration(
            labelText: l10n.noteForStore,
            hintText: l10n.noteForStoreHint,
          ),
          maxLength: 500,
          maxLines: 2,
          textCapitalization: TextCapitalization.sentences,
          onChanged: controller.setNote,
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      WgdSpacing.md,
      WgdSpacing.md,
      WgdSpacing.md,
      WgdSpacing.xs,
    ),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// After placing (spec 09 "Order placed"): the code, and where to go next.
class OrderPlacedScreen extends StatelessWidget {
  const OrderPlacedScreen({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(WgdSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Icon(
                Icons.check_circle,
                size: 80,
                color: theme.colorScheme.primary,
                semanticLabel: l10n.orderPlacedTitle,
              ),
              const SizedBox(height: WgdSpacing.lg),
              Text(
                l10n.orderPlacedTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: WgdSpacing.sm),
              Text(l10n.orderPlacedMessage(code), textAlign: TextAlign.center),
              const Spacer(),
              WgdPrimaryButton(
                label: l10n.trackOrder,
                onPressed: () => context.go('/o/$code'),
              ),
              const SizedBox(height: WgdSpacing.sm),
              TextButton(
                onPressed: () => context.go('/'),
                child: Text(l10n.backToHome),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
