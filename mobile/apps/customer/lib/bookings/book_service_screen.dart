import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../addresses/addresses_screen.dart';
import '../catalogue/catalogue_providers.dart';
import '../catalogue/models.dart';
import '../checkout/checkout_repository.dart';
import '../checkout/checkout_screen.dart';
import '../checkout/quote_pay.dart';
import '../l10n/generated/app_localizations.dart';
import '../location/delivery_location.dart';
import '../shell/format.dart';
import 'booking_repository.dart';

abstract final class BookingRoutes {
  static String book(String serviceId) => '/book/$serviceId';
}

/// Free start times for a service on one day, for a number of units.
final slotsProvider = FutureProvider.autoDispose
    .family<List<DateTime>, ({String serviceId, DateTime day, int units})>(
      (ref, key) => ref
          .watch(bookingRepositoryProvider)
          .slots(key.serviceId, key.day, units: key.units),
    );

/// How many days ahead the date strip offers.
const bookingDaysAhead = 14;

/// Book a service (spec 09 §9.9): units, day and free time, where, then price and pay.
/// The options were chosen on the service page and arrive as [optionIds].
class BookServiceScreen extends ConsumerStatefulWidget {
  const BookServiceScreen({
    super.key,
    required this.serviceId,
    this.optionIds = const [],
  });

  final String serviceId;
  final List<String> optionIds;

  @override
  ConsumerState<BookServiceScreen> createState() => _BookServiceScreenState();
}

class _BookServiceScreenState extends ConsumerState<BookServiceScreen> {
  int _step = 0;
  int? _units;
  late DateTime _day = _today();
  DateTime? _start;
  String? _location;
  SavedAddress? _address;
  final _coupon = TextEditingController();
  bool _showMissing = false;
  bool _busy = false;
  String? _error;
  Quote? _quote;

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    _coupon.dispose();
    super.dispose();
  }

  BookingDraft _draft(Product p) {
    final s = p.service!;
    final location = _locationFor(s);
    final coupon = _coupon.text.trim();
    return BookingDraft(
      serviceId: p.id,
      startsAt: _start!,
      location: location,
      units: s.hasUnits ? _unitsFor(s) : null,
      optionIds: widget.optionIds,
      addressId: location == 'at_customer' ? _address?.id : null,
      couponCode: coupon.isEmpty ? null : coupon.toUpperCase(),
    );
  }

  int _unitsFor(ServiceInfo s) => _units ?? s.minUnits;

  String _locationFor(ServiceInfo s) => s.locationMode == 'either'
      ? (_location ?? 'at_customer')
      : s.locationMode;

  Future<void> _continue(Product p) async {
    final l10n = AppLocalizations.of(context);
    final s = p.service!;
    if (_start == null ||
        (_locationFor(s) == 'at_customer' && _address == null)) {
      setState(() => _showMissing = true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final quote = await ref.read(bookingRepositoryProvider).quote(_draft(p));
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _busy = false;
        _step = 1;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.code == 'network_error'
            ? l10n.networkError
            : e.error.fields.values.expand((m) => m).firstOrNull ??
                  e.error.message;
        // The time was taken meanwhile: show the day's times again.
        if (e.code == 'slot_unavailable') {
          _start = null;
          ref.invalidate(slotsProvider);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final product = ref.watch(productProvider(widget.serviceId));
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step = 0);
      },
      child: product.when(
        loading: () => Scaffold(
          appBar: AppBar(),
          body: WgdStateView.loading(label: l10n.loading),
        ),
        error: (_, _) => Scaffold(
          appBar: AppBar(),
          body: WgdStateView.error(
            title: l10n.productFailed,
            retryLabel: l10n.retry,
            onRetry: () => ref.invalidate(productProvider(widget.serviceId)),
          ),
        ),
        data: (p) => Scaffold(
          appBar: AppBar(
            title: Text(l10n.bookTitle(p.name)),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(40),
              child: StepHeader(
                steps: [l10n.bookingStepWhen, l10n.stepPayment],
                current: _step,
              ),
            ),
          ),
          body: Column(
            children: [
              if (_busy) const LinearProgressIndicator(),
              Expanded(
                child: _step == 0
                    ? _whenStep(l10n, p)
                    : QuotePayStep(
                        quote: _quote!,
                        requote: () => ref
                            .read(bookingRepositoryProvider)
                            .quote(_draft(p)),
                        deliveryLabel: l10n.calloutFee,
                        summary: _summary(l10n, p),
                        notice: _policy(l10n),
                        noteLabel: l10n.noteForProvider,
                        payOnDeliveryLabel: l10n.payAfterService,
                      ),
              ),
            ],
          ),
          bottomNavigationBar: _step == 1
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(WgdSpacing.md),
                    child: WgdPrimaryButton(
                      label: l10n.continueLabel,
                      busy: _busy,
                      busyLabel: l10n.loading,
                      onPressed: () => _continue(p),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  String? _policy(AppLocalizations l10n) {
    final settings = ref.read(appSettingsProvider).value;
    final hours = settings?.freeCancelHours;
    final percent = settings?.lateCancelFeePercent;
    if (hours == null || percent == null) return null;
    if (percent <= 0) return l10n.bookingFreeCancel;
    return l10n.bookingCancelPolicy(
      hours,
      percent == percent.roundToDouble()
          ? percent.toInt().toString()
          : percent.toStringAsFixed(1),
    );
  }

  List<Widget> _summary(AppLocalizations l10n, Product p) {
    final location = _locationFor(p.service!);
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.event_outlined),
        title: Text(formatDateTime(context, _start!)),
        subtitle: p.vendorName == null ? null : Text(p.vendorName!),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.place_outlined),
        title: Text(
          location == 'at_provider' ? l10n.atProviderPlace : l10n.atYourPlace,
        ),
        subtitle: location == 'at_customer' && _address != null
            ? Text(_address!.summary)
            : null,
      ),
      const Divider(),
    ];
  }

  Widget _whenStep(AppLocalizations l10n, Product p) {
    final s = p.service;
    if (s == null) {
      return WgdStateView.empty(
        icon: Icons.event_busy_outlined,
        title: l10n.notBookable,
      );
    }
    final theme = Theme.of(context);
    final units = _unitsFor(s);
    final unitName = switch (s.pricingUnit) {
      'hour' => l10n.unitHours(units),
      'day' => l10n.unitDays(units),
      'month' => l10n.unitMonths(units),
      _ => '',
    };
    final slots = ref.watch(
      slotsProvider((serviceId: p.id, day: _day, units: units)),
    );
    final location = _locationFor(s);
    return ListView(
      padding: const EdgeInsets.all(WgdSpacing.md),
      children: [
        if (s.hasUnits) ...[
          _Title(l10n.howLong),
          Row(
            children: [
              IconButton.outlined(
                tooltip: l10n.decreaseQuantity,
                onPressed: units > s.minUnits
                    ? () => setState(() {
                        _units = units - 1;
                        _start = null;
                      })
                    : null,
                icon: const Icon(Icons.remove),
              ),
              Expanded(
                child: Text(
                  unitName,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton.outlined(
                tooltip: l10n.increaseQuantity,
                onPressed: s.maxUnits == null || units < s.maxUnits!
                    ? () => setState(() {
                        _units = units + 1;
                        _start = null;
                      })
                    : null,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          const SizedBox(height: WgdSpacing.md),
        ],
        _Title(l10n.chooseDay),
        SizedBox(
          height: 72,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < bookingDaysAhead; i++)
                Padding(
                  padding: const EdgeInsets.only(right: WgdSpacing.sm),
                  child: _DayChip(
                    day: _today().add(Duration(days: i)),
                    selected: _today().add(Duration(days: i)) == _day,
                    onTap: () => setState(() {
                      _day = _today().add(Duration(days: i));
                      _start = null;
                    }),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: WgdSpacing.md),
        _Title(l10n.chooseTime),
        slots.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(WgdSpacing.md),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => WgdStatusMessage.error(l10n.slotsFailed),
          data: (list) => list.isEmpty
              ? Text(l10n.noSlots)
              : Wrap(
                  spacing: WgdSpacing.sm,
                  runSpacing: WgdSpacing.sm,
                  children: [
                    for (final t in list)
                      ChoiceChip(
                        label: Text(
                          MaterialLocalizations.of(context).formatTimeOfDay(
                            TimeOfDay.fromDateTime(t.toLocal()),
                          ),
                        ),
                        selected: _start == t,
                        onSelected: (_) => setState(() => _start = t),
                      ),
                  ],
                ),
        ),
        if (_showMissing && _start == null)
          Padding(
            padding: const EdgeInsets.only(top: WgdSpacing.sm),
            child: WgdStatusMessage.error(l10n.chooseATime),
          ),
        const SizedBox(height: WgdSpacing.md),
        _Title(l10n.where),
        if (s.locationMode == 'either')
          SegmentedButton<String>(
            segments: [
              ButtonSegment(
                value: 'at_customer',
                label: Text(l10n.atYourPlace),
              ),
              ButtonSegment(
                value: 'at_provider',
                label: Text(l10n.atProviderPlace),
              ),
            ],
            selected: {location},
            onSelectionChanged: (v) => setState(() => _location = v.single),
          )
        else
          Text(
            location == 'at_provider' ? l10n.atProviderPlace : l10n.atYourPlace,
          ),
        if (location == 'at_customer') ...[
          _AddressPicker(
            value: _address,
            missing: _showMissing && _address == null,
            onChanged: (a) => setState(() => _address = a),
          ),
          if (s.calloutFeeMode != 'none' && s.calloutFee.kobo > 0)
            Text(
              s.calloutFeeMode == 'per_km'
                  ? l10n.calloutFeePerKm(s.calloutFee.formatted)
                  : l10n.calloutFeeFlat(s.calloutFee.formatted),
              style: theme.textTheme.bodySmall,
            ),
        ],
        const SizedBox(height: WgdSpacing.md),
        TextField(
          controller: _coupon,
          maxLength: 32,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: l10n.promoCode),
        ),
        if (_error != null) WgdStatusMessage.error(_error!),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: WgdSpacing.xs),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _DayChip extends StatelessWidget {
  const _DayChip({
    required this.day,
    required this.selected,
    required this.onTap,
  });

  final DateTime day;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    // e.g. "Sat" and "27".
    final weekday = loc.narrowWeekdays[day.weekday % 7];
    return Semantics(
      selected: selected,
      button: true,
      label: loc.formatFullDate(day),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 56,
          decoration: BoxDecoration(
            color: selected ? scheme.primary : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              color: selected ? scheme.onPrimary : scheme.onSurface,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(weekday),
                Text(
                  '${day.day}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The customer's address for a job at their place: a saved one, or a new one.
class _AddressPicker extends ConsumerWidget {
  const _AddressPicker({
    required this.value,
    required this.missing,
    required this.onChanged,
  });

  final SavedAddress? value;
  final bool missing;
  final ValueChanged<SavedAddress> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final saved = ref.watch(savedAddressesProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RadioGroup<String>(
          groupValue: value?.id,
          onChanged: (id) {
            final a = saved.where((a) => a.id == id).firstOrNull;
            if (a != null) onChanged(a);
          },
          child: Column(
            children: [
              for (final a in saved)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: a.id,
                  title: Text(a.label ?? a.line1),
                  subtitle: Text(a.summary),
                ),
            ],
          ),
        ),
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: Text(l10n.addNewAddress),
          onPressed: () async {
            final a = await context.push<SavedAddress>(AddressRoutes.create);
            ref.invalidate(savedAddressesProvider);
            if (a != null) onChanged(a);
          },
        ),
        if (missing) WgdStatusMessage.error(l10n.chooseAnAddress),
      ],
    );
  }
}
