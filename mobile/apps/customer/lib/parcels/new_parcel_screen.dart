import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../addresses/addresses_screen.dart';
import '../checkout/checkout_repository.dart';
import '../checkout/checkout_screen.dart';
import '../checkout/quote_pay.dart';
import '../l10n/generated/app_localizations.dart';
import '../location/delivery_location.dart';
import '../shell/format.dart';
import 'parcel_repository.dart';

abstract final class ParcelRoutes {
  static const create = '/parcel/new';
}

/// Send a parcel (spec 09 §9.6): what, where, when and who pays, operator, then pay.
class NewParcelScreen extends ConsumerStatefulWidget {
  const NewParcelScreen({super.key});

  @override
  ConsumerState<NewParcelScreen> createState() => _NewParcelScreenState();
}

class _NewParcelScreenState extends ConsumerState<NewParcelScreen> {
  int _step = 0;
  bool _showMissing = false;
  bool _busy = false;
  String? _error;

  String? _typeId;
  final _weight = TextEditingController();
  final _length = TextEditingController();
  final _width = TextEditingController();
  final _height = TextEditingController();

  // Each stop keeps a stable key so its fields survive adding and removing stops.
  late List<(int, StopDraft)> _stops;
  int _nextKey = 0;

  DateTime? _scheduledFor;
  String _payer = 'sender';

  List<ParcelOption>? _options;
  String? _operatorId;
  Quote? _quote;

  @override
  void initState() {
    super.initState();
    final user = switch (ref.read(authControllerProvider)) {
      SignedIn(:final user) => user,
      _ => null,
    };
    _stops = [
      (_nextKey++, StopDraft(name: user?.name ?? '', phone: user?.phone ?? '')),
      (_nextKey++, const StopDraft()),
    ];
  }

  @override
  void dispose() {
    for (final c in [_weight, _length, _width, _height]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  int? get _weightG {
    final kg = double.tryParse(_weight.text.trim().replaceAll(',', '.'));
    return kg == null || kg <= 0 ? null : (kg * 1000).round();
  }

  ParcelDraft get _draft => ParcelDraft(
    packageTypeId: _typeId!,
    stops: [for (final (_, s) in _stops) s],
    payer: _payer,
    weightG: _weightG,
    lengthCm: _int(_length),
    widthCm: _int(_width),
    heightCm: _int(_height),
    scheduledFor: _scheduledFor,
  );

  String _apiMessage(AppLocalizations l10n, ApiException e) {
    if (e.code == 'network_error') return l10n.networkError;
    final field = e.error.fields.values.expand((m) => m).firstOrNull;
    return field ?? e.error.message;
  }

  Future<void> _next() async {
    final l10n = AppLocalizations.of(context);
    switch (_step) {
      case 0:
        if (_typeId == null) return setState(() => _showMissing = true);
      case 1:
        if (_stops.any((s) => !s.$2.isComplete)) {
          return setState(() => _showMissing = true);
        }
        if (sameSpotStop([for (final (_, s) in _stops) s]) != null) {
          return setState(() => _error = l10n.parcelSameSpot);
        }
      case 2:
        await _loadOptions();
        return;
      case 3:
        if (_operatorId == null) return setState(() => _showMissing = true);
        setState(() {
          _busy = true;
          _error = null;
        });
        try {
          final quote = await ref
              .read(parcelRepositoryProvider)
              .quote(_draft, _operatorId!);
          if (!mounted) return;
          setState(() {
            _quote = quote;
            _busy = false;
            _step = 4;
          });
        } on ApiException catch (e) {
          if (mounted) {
            setState(() {
              _busy = false;
              _error = _apiMessage(l10n, e);
            });
          }
        }
        return;
    }
    setState(() {
      _showMissing = false;
      _error = null;
      _step++;
    });
  }

  Future<void> _loadOptions() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final options = await ref.read(parcelRepositoryProvider).options(_draft);
      if (!mounted) return;
      setState(() {
        _options = options;
        final usable = options.where((o) => o.available).toList();
        if (!usable.any((o) => o.operatorId == _operatorId)) {
          _operatorId = usable.length == 1 ? usable.single.operatorId : null;
        }
        _busy = false;
        _showMissing = false;
        _step = 3;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _apiMessage(l10n, e);
        });
      }
    }
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
      initialDate: _scheduledFor ?? now,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        _scheduledFor ?? now.add(const Duration(hours: 1)),
      ),
    );
    if (time == null || !mounted) return;
    setState(
      () => _scheduledFor = DateTime(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final steps = [
      l10n.parcelStepWhat,
      l10n.parcelStepWhere,
      l10n.parcelStepWhen,
      l10n.parcelStepOperator,
      l10n.stepPayment,
    ];
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() {
            _step--;
            _error = null;
            _showMissing = false;
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.sendParcel),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(40),
            child: StepHeader(steps: steps, current: _step),
          ),
        ),
        body: Column(
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(WgdSpacing.md),
                child: WgdStatusMessage.error(_error!),
              ),
            Expanded(
              child: switch (_step) {
                0 => _whatStep(l10n),
                1 => _whereStep(l10n),
                2 => _whenStep(l10n),
                3 => _operatorStep(l10n),
                _ => QuotePayStep(
                  quote: _quote!,
                  requote: () => ref
                      .read(parcelRepositoryProvider)
                      .quote(_draft, _operatorId!),
                  deliveryLabel: l10n.parcelFee,
                  summary: _summary(l10n),
                  payOnDeliveryLabel: _payer == 'recipient'
                      ? l10n.recipientPaysCash
                      : l10n.payCashAtPickup,
                ),
              },
            ),
          ],
        ),
        bottomNavigationBar: _step == 4
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(WgdSpacing.md),
                  child: WgdPrimaryButton(
                    label: _step == 2 ? l10n.findOperators : l10n.continueLabel,
                    busy: _busy,
                    busyLabel: l10n.loading,
                    onPressed: _next,
                  ),
                ),
              ),
      ),
    );
  }

  Widget _whatStep(AppLocalizations l10n) {
    final types = ref.watch(packageTypesProvider);
    return types.when(
      loading: () => WgdStateView.loading(label: l10n.loading),
      error: (_, _) => WgdStateView.error(
        title: l10n.loadFailed,
        retryLabel: l10n.retry,
        onRetry: () => ref.invalidate(packageTypesProvider),
      ),
      data: (list) => ListView(
        padding: const EdgeInsets.all(WgdSpacing.md),
        children: [
          _Title(l10n.whatAreYouSending),
          if (list.isEmpty) Text(l10n.noPackageTypes),
          RadioGroup<String>(
            groupValue: _typeId,
            onChanged: (v) => setState(() => _typeId = v),
            child: Column(
              children: [
                for (final t in list)
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: t.id,
                    title: Text(t.name),
                    subtitle: t.description == null
                        ? null
                        : Text(t.description!),
                  ),
              ],
            ),
          ),
          if (_showMissing && _typeId == null)
            WgdStatusMessage.error(l10n.choosePackageType),
          const SizedBox(height: WgdSpacing.md),
          _Title(l10n.parcelSize),
          Text(
            l10n.parcelSizeHelp,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: WgdSpacing.sm),
          TextField(
            controller: _weight,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            decoration: InputDecoration(
              labelText: l10n.weightKg,
              suffixText: 'kg',
            ),
          ),
          const SizedBox(height: WgdSpacing.sm),
          Row(
            children: [
              for (final (c, label) in [
                (_length, l10n.lengthCm),
                (_width, l10n.widthCm),
                (_height, l10n.heightCm),
              ]) ...[
                Expanded(
                  child: TextField(
                    controller: c,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: label,
                      suffixText: 'cm',
                    ),
                  ),
                ),
                if (c != _height) const SizedBox(width: WgdSpacing.sm),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _whereStep(AppLocalizations l10n) {
    final settings = ref.watch(appSettingsProvider).value;
    final multi = settings?.features['multi_stop_parcels'] ?? false;
    final maxStops = settings?.parcelMaxStops ?? 2;
    return ListView(
      padding: const EdgeInsets.all(WgdSpacing.md),
      children: [
        for (final (i, (key, stop)) in _stops.indexed)
          _StopCard(
            key: ValueKey(key),
            title: i == 0 ? l10n.pickupFrom : l10n.dropOffStop(i),
            nameLabel: i == 0 ? l10n.senderName : l10n.recipientName,
            stop: stop,
            showMissing: _showMissing,
            onChanged: (s) => setState(() {
              _stops[i] = (key, s);
              _error = null;
            }),
            onRemove: i >= 2 ? () => setState(() => _stops.removeAt(i)) : null,
          ),
        if (multi && _stops.length < maxStops)
          OutlinedButton.icon(
            icon: const Icon(Icons.add_location_alt_outlined),
            label: Text(l10n.addDropOff),
            onPressed: () =>
                setState(() => _stops.add((_nextKey++, const StopDraft()))),
          ),
      ],
    );
  }

  Widget _whenStep(AppLocalizations l10n) => ListView(
    padding: const EdgeInsets.all(WgdSpacing.md),
    children: [
      _Title(l10n.whenToCollect),
      SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: false, label: Text(l10n.now)),
          ButtonSegment(value: true, label: Text(l10n.later)),
        ],
        selected: {_scheduledFor != null},
        onSelectionChanged: (s) {
          if (s.single) {
            _pickTime();
          } else {
            setState(() => _scheduledFor = null);
          }
        },
      ),
      if (_scheduledFor != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.schedule),
          title: Text(formatDateTime(context, _scheduledFor!)),
          trailing: TextButton(onPressed: _pickTime, child: Text(l10n.change)),
        ),
      const SizedBox(height: WgdSpacing.lg),
      _Title(l10n.whoPays),
      RadioGroup<String>(
        groupValue: _payer,
        onChanged: (v) => setState(() => _payer = v ?? 'sender'),
        child: Column(
          children: [
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              value: 'sender',
              title: Text(l10n.iPay),
            ),
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              value: 'recipient',
              title: Text(l10n.recipientPays),
              subtitle: Text(l10n.recipientPaysHelp),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _operatorStep(AppLocalizations l10n) {
    final options = _options ?? const [];
    if (options.isEmpty) {
      return WgdStateView.empty(
        icon: Icons.local_shipping_outlined,
        title: l10n.noOperators,
        message: l10n.noOperatorsMessage,
      );
    }
    String reason(String? r) => switch (r) {
      'weight_required' => l10n.operatorNeedsWeight,
      'dimensions_required' => l10n.operatorNeedsSize,
      'closed' => l10n.operatorClosed,
      'schedule_unavailable' => l10n.operatorNotThen,
      _ => l10n.methodUnavailable,
    };
    return ListView(
      padding: const EdgeInsets.all(WgdSpacing.md),
      children: [
        _Title(l10n.chooseOperator),
        RadioGroup<String>(
          groupValue: _operatorId,
          onChanged: (v) => setState(() => _operatorId = v),
          child: Column(
            children: [
              for (final o in options)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: o.operatorId,
                  enabled: o.available,
                  title: Text(o.name),
                  subtitle: Text(
                    o.available
                        ? [
                            if (o.rating > 0)
                              '★ ${o.rating.toStringAsFixed(1)}',
                            if (o.routeM != null)
                              l10n.distanceKm(
                                (o.routeM! / 1000).toStringAsFixed(1),
                              ),
                          ].join(' · ')
                        : reason(o.reason),
                  ),
                  secondary: o.price == null
                      ? null
                      : Text(
                          o.price!.formatted,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                ),
            ],
          ),
        ),
        if (_showMissing && _operatorId == null)
          WgdStatusMessage.error(l10n.chooseAnOperator),
      ],
    );
  }

  List<Widget> _summary(AppLocalizations l10n) {
    final type = ref
        .read(packageTypesProvider)
        .value
        ?.where((t) => t.id == _typeId);
    final operator = _options?.where((o) => o.operatorId == _operatorId);
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.inventory_2_outlined),
        title: Text(type?.firstOrNull?.name ?? ''),
        subtitle: Text(
          [
            operator?.firstOrNull?.name ?? '',
            _scheduledFor == null
                ? l10n.now
                : formatDateTime(context, _scheduledFor!),
          ].join(' · '),
        ),
      ),
      for (final (i, (_, s)) in _stops.indexed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(i == 0 ? Icons.trip_origin : Icons.flag_outlined),
          title: Text(s.address?.summary ?? ''),
          subtitle: Text('${s.name}, ${s.phone}'),
        ),
      const Divider(),
    ];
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

/// One stop: the address (from saved addresses, or a new one) and who to meet there.
class _StopCard extends ConsumerWidget {
  const _StopCard({
    super.key,
    required this.title,
    required this.nameLabel,
    required this.stop,
    required this.showMissing,
    required this.onChanged,
    this.onRemove,
  });

  final String title;
  final String nameLabel;
  final StopDraft stop;
  final bool showMissing;
  final ValueChanged<StopDraft> onChanged;
  final VoidCallback? onRemove;

  Future<void> _chooseAddress(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    final picked = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => Consumer(
        builder: (context, ref, _) {
          final saved = ref.watch(savedAddressesProvider);
          return ListView(
            shrinkWrap: true,
            children: [
              for (final a in saved.value ?? const <SavedAddress>[])
                ListTile(
                  leading: const Icon(Icons.place_outlined),
                  title: Text(a.label ?? a.line1),
                  subtitle: Text(a.summary),
                  onTap: () => Navigator.of(sheet).pop(a),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(l10n.addNewAddress),
                onTap: () => Navigator.of(sheet).pop('new'),
              ),
            ],
          );
        },
      ),
    );
    if (picked is SavedAddress) {
      onChanged(stop.copyWith(address: picked));
    } else if (picked == 'new') {
      final saved = await router.push<SavedAddress>(AddressRoutes.create);
      ref.invalidate(savedAddressesProvider);
      if (saved != null) onChanged(stop.copyWith(address: saved));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    String? missing(bool empty) => showMissing && empty ? l10n.required : null;
    return Card(
      margin: const EdgeInsets.only(bottom: WgdSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(WgdSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.titleSmall),
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: l10n.removeStop,
                    icon: const Icon(Icons.close),
                    onPressed: onRemove,
                  ),
              ],
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place_outlined),
              title: Text(stop.address?.summary ?? l10n.chooseAddress),
              subtitle: missing(stop.address == null) == null
                  ? null
                  : Text(
                      l10n.required,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _chooseAddress(context, ref),
            ),
            TextFormField(
              initialValue: stop.name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: nameLabel,
                errorText: missing(stop.name.trim().isEmpty),
              ),
              onChanged: (v) => onChanged(stop.copyWith(name: v)),
            ),
            TextFormField(
              initialValue: stop.phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: l10n.phoneLabel,
                errorText: missing(stop.phone.trim().isEmpty),
              ),
              onChanged: (v) => onChanged(stop.copyWith(phone: v)),
            ),
            TextFormField(
              initialValue: stop.note,
              maxLength: 255,
              decoration: InputDecoration(labelText: l10n.noteForRider),
              onChanged: (v) => onChanged(stop.copyWith(note: v)),
            ),
          ],
        ),
      ),
    );
  }
}
