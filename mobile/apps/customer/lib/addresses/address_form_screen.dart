import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import '../location/delivery_location.dart';
import 'address_repository.dart';
import 'pin_map.dart';
import 'place_search_screen.dart';

/// Where the map starts when nothing better is known: central Lagos.
const lagosCentre = (lat: 6.5244, lng: 3.3792);

/// New or edit address (spec 09): search or drag the map pin, then line 1, a required
/// landmark, area, a hall or building on campus, and who receives. Saving is blocked outside
/// every delivery area. Pops with the saved [SavedAddress].
class AddressFormScreen extends ConsumerStatefulWidget {
  const AddressFormScreen({super.key, this.existing});

  final SavedAddress? existing;

  @override
  ConsumerState<AddressFormScreen> createState() => _AddressFormScreenState();
}

class _AddressFormScreenState extends ConsumerState<AddressFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _label = TextEditingController(text: widget.existing?.label);
  late final _line1 = TextEditingController(text: widget.existing?.line1);
  late final _landmark = TextEditingController(text: widget.existing?.landmark);
  late final _area = TextEditingController(text: widget.existing?.area);
  late final _building = TextEditingController(
    text: widget.existing?.campusBuilding,
  );
  late final _contactName = TextEditingController(
    text: widget.existing?.contactName,
  );
  late final _contactPhone = TextEditingController(
    text: widget.existing?.contactPhone,
  );

  double? _lat;
  double? _lng;
  PinInfo? _pin;
  bool _pinFailed = false;
  bool _pinLoading = false;
  bool _saving = false;
  bool _locating = false;
  String? _error;

  /// Once the customer types line 1 or the area, pin moves stop overwriting them.
  late bool _line1Edited = widget.existing != null;
  late bool _areaEdited = widget.existing != null;

  /// A new address's pin starts where the customer last delivered (or where they are), not at
  /// the place they are typing; it counts as placed once they search, move the map or use
  /// their location. Without this a typed street kept another address's pin (found testing a
  /// parcel: priced as 0 km, and a rider would go to the wrong place).
  late bool _pinPlaced = widget.existing != null;
  Timer? _debounce;
  int _lookup = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final existing = widget.existing;
    if (existing != null) {
      _moveTo(existing.lat, existing.lng);
      return;
    }
    final chosen = ref.read(deliveryLocationProvider).value;
    final start = chosen != null
        ? (lat: chosen.lat, lng: chosen.lng)
        : await ref.read(locationServiceProvider).current() ?? lagosCentre;
    if (mounted) _moveTo(start.lat, start.lng);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [
      _label,
      _line1,
      _landmark,
      _area,
      _building,
      _contactName,
      _contactPhone,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _moveTo(double lat, double lng) {
    setState(() {
      _lat = lat;
      _lng = lng;
    });
    _lookUp();
  }

  void _onMapMoved(double lat, double lng) {
    if (_lat != null &&
        (lat - _lat!).abs() < 0.000005 &&
        (lng - _lng!).abs() < 0.000005) {
      return;
    }
    _lat = lat;
    _lng = lng;
    _placed();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _lookUp);
  }

  Future<void> _lookUp() async {
    final lat = _lat, lng = _lng;
    if (lat == null || lng == null) return;
    final ticket = ++_lookup;
    setState(() {
      _pinLoading = true;
      _pinFailed = false;
    });
    try {
      final pin = await ref.read(addressRepositoryProvider).pin(lat, lng);
      if (!mounted || ticket != _lookup) return;
      setState(() {
        _pin = pin;
        _pinLoading = false;
        if (!_line1Edited && pin.line1 != null) _line1.text = pin.line1!;
        if (!_areaEdited && pin.area != null) _area.text = pin.area!;
        if (!pin.isCampus) _building.clear();
      });
    } on ApiException {
      if (!mounted || ticket != _lookup) return;
      setState(() {
        _pinLoading = false;
        _pinFailed = true;
      });
    }
  }

  Future<void> _search() async {
    final point = await Navigator.of(context).push<PlacePoint>(
      MaterialPageRoute(
        builder: (_) => PlaceSearchScreen(near: (lat: _lat, lng: _lng)),
      ),
    );
    if (point == null || !mounted) return;
    // A chosen place names the spot better than the reverse lookup.
    if (point.name != null) {
      _line1.text = point.name!;
      _line1Edited = true;
    }
    _placed();
    _moveTo(point.lat, point.lng);
  }

  void _placed() {
    if (_pinPlaced) return;
    setState(() {
      _pinPlaced = true;
      if (_error == AppLocalizations.of(context).placePinFirst) _error = null;
    });
  }

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    final here = await ref.read(locationServiceProvider).current();
    if (!mounted) return;
    setState(() => _locating = false);
    if (here == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).locationUnavailable),
        ),
      );
      return;
    }
    _placed();
    _moveTo(here.lat, here.lng);
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    if (!_form.currentState!.validate()) return;
    if (!_pinPlaced) {
      setState(() => _error = l10n.placePinFirst);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final input = AddressInput(
      label: _label.text,
      line1: _line1.text,
      landmark: _landmark.text,
      area: _area.text,
      campusBuilding: _pin?.isCampus == true ? _building.text : null,
      contactName: _contactName.text,
      contactPhone: _contactPhone.text,
      lat: _lat!,
      lng: _lng!,
    );
    final repo = ref.read(addressRepositoryProvider);
    try {
      final saved = widget.existing == null
          ? await repo.create(input)
          : await repo.update(widget.existing!.id, input);
      ref.invalidate(savedAddressesProvider);
      if (mounted) context.pop(saved);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.code == 'network_error'
            ? l10n.networkError
            : e.error.fields.containsKey('contact_phone')
            ? l10n.invalidPhone
            : e.error.message;
      });
    }
  }

  String? _required(String? v, String message) =>
      v == null || v.trim().length < 3 ? message : null;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final pin = _pin;
    final lat = _lat, lng = _lng;
    final outside = pin != null && !pin.covered;
    final canSave =
        !_saving && !_pinLoading && pin != null && pin.covered && lat != null;
    final buildMap = ref.watch(pinMapBuilderProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.existing == null
              ? l10n.newAddressTitle
              : l10n.editAddressTitle,
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WgdSpacing.md,
                WgdSpacing.sm,
                WgdSpacing.md,
                WgdSpacing.sm,
              ),
              child: OutlinedButton.icon(
                onPressed: _search,
                icon: const Icon(Icons.search),
                label: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(l10n.searchAddressHint),
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
            SizedBox(
              height: 260,
              child: lat == null || lng == null
                  ? Center(
                      child: CircularProgressIndicator(
                        semanticsLabel: l10n.loading,
                      ),
                    )
                  : Stack(
                      children: [
                        Positioned.fill(
                          child: buildMap(
                            lat: lat,
                            lng: lng,
                            onMoved: _onMapMoved,
                            semanticLabel: l10n.mapPinHint,
                          ),
                        ),
                        Positioned(
                          right: WgdSpacing.sm,
                          bottom: WgdSpacing.sm,
                          child: FloatingActionButton.small(
                            heroTag: null,
                            tooltip: l10n.useMyLocation,
                            onPressed: _locating ? null : _useMyLocation,
                            child: const Icon(Icons.my_location),
                          ),
                        ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(WgdSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.mapPinHint, style: theme.textTheme.bodySmall),
                  const SizedBox(height: WgdSpacing.sm),
                  if (_pinLoading)
                    const LinearProgressIndicator()
                  else if (_pinFailed)
                    Row(
                      children: [
                        Expanded(
                          child: WgdStatusMessage.error(l10n.pinCheckFailed),
                        ),
                        TextButton(onPressed: _lookUp, child: Text(l10n.retry)),
                      ],
                    )
                  else if (outside)
                    WgdStatusMessage.error(l10n.notDeliveringHere)
                  else if (pin != null)
                    WgdStatusMessage.info(
                      [pin.zoneName, pin.city].whereType<String>().join(', '),
                    ),
                  const SizedBox(height: WgdSpacing.md),
                  TextFormField(
                    controller: _line1,
                    decoration: InputDecoration(labelText: l10n.line1Label),
                    textCapitalization: TextCapitalization.words,
                    onChanged: (_) => _line1Edited = true,
                    validator: (v) => _required(v, l10n.line1Required),
                  ),
                  const SizedBox(height: WgdSpacing.md),
                  TextFormField(
                    controller: _landmark,
                    decoration: InputDecoration(
                      labelText: l10n.landmarkLabel,
                      helperText: l10n.landmarkHelp,
                    ),
                    textCapitalization: TextCapitalization.sentences,
                    validator: (v) => _required(v, l10n.landmarkRequired),
                  ),
                  if (pin?.isCampus == true) ...[
                    const SizedBox(height: WgdSpacing.md),
                    if (pin!.buildings.isEmpty)
                      TextFormField(
                        controller: _building,
                        decoration: InputDecoration(
                          labelText: l10n.campusBuildingLabel,
                        ),
                        textCapitalization: TextCapitalization.words,
                      )
                    else
                      DropdownButtonFormField<String>(
                        initialValue: pin.buildings.contains(_building.text)
                            ? _building.text
                            : null,
                        decoration: InputDecoration(
                          labelText: l10n.campusBuildingLabel,
                        ),
                        items: [
                          for (final b in pin.buildings)
                            DropdownMenuItem(value: b, child: Text(b)),
                        ],
                        onChanged: (v) => _building.text = v ?? '',
                      ),
                  ],
                  const SizedBox(height: WgdSpacing.md),
                  TextFormField(
                    controller: _area,
                    decoration: InputDecoration(labelText: l10n.areaLabel),
                    textCapitalization: TextCapitalization.words,
                    onChanged: (_) => _areaEdited = true,
                  ),
                  const SizedBox(height: WgdSpacing.md),
                  TextFormField(
                    controller: _label,
                    decoration: InputDecoration(labelText: l10n.labelLabel),
                    textCapitalization: TextCapitalization.words,
                    maxLength: 40,
                  ),
                  Wrap(
                    spacing: WgdSpacing.sm,
                    children: [
                      for (final name in [
                        l10n.labelHome,
                        l10n.labelWork,
                        l10n.labelHostel,
                      ])
                        ActionChip(
                          label: Text(name),
                          onPressed: () => setState(() => _label.text = name),
                        ),
                    ],
                  ),
                  const SizedBox(height: WgdSpacing.md),
                  Text(l10n.receiverTitle, style: theme.textTheme.titleSmall),
                  Text(l10n.receiverHelp, style: theme.textTheme.bodySmall),
                  const SizedBox(height: WgdSpacing.sm),
                  TextFormField(
                    controller: _contactName,
                    decoration: InputDecoration(labelText: l10n.receiverName),
                    textCapitalization: TextCapitalization.words,
                  ),
                  const SizedBox(height: WgdSpacing.md),
                  TextFormField(
                    controller: _contactPhone,
                    decoration: InputDecoration(labelText: l10n.receiverPhone),
                    keyboardType: TextInputType.phone,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: WgdSpacing.md),
                    WgdStatusMessage.error(_error!),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(WgdSpacing.md),
          child: WgdPrimaryButton(
            label: l10n.saveAddress,
            busy: _saving,
            busyLabel: l10n.saving,
            onPressed: canSave ? _save : null,
          ),
        ),
      ),
    );
  }
}
