import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../account/account_repository.dart';
import '../addresses/addresses_screen.dart';
import '../catalogue/catalogue_providers.dart';
import '../catalogue/models.dart';
import '../checkout/checkout_repository.dart';
import '../l10n/generated/app_localizations.dart';
import '../location/delivery_location.dart';
import '../orders/orders_repository.dart';

/// Prescription orders are on unless the server's settings say otherwise.
bool prescriptionsEnabled(WidgetRef ref) =>
    ref.watch(appSettingsProvider).value?.feature('prescriptions') ?? true;

abstract final class PrescriptionRoutes {
  static const path = '/rx/:slug';

  /// The prescription form for a pharmacy, optionally starting with one of its products.
  static String send(String vendorSlug, {String? productId, String? name}) =>
      Uri(
        path: '/rx/$vendorSlug',
        queryParameters: {'product': ?productId, 'name': ?name},
      ).toString();
}

/// Sends prescription photos to a pharmacy (spec 09 "Pharmacy prescription upload"). The
/// pharmacy prices the order and the customer approves it before anything is charged.
class PrescriptionScreen extends ConsumerStatefulWidget {
  const PrescriptionScreen({
    super.key,
    required this.vendorSlug,
    this.productId,
    this.productName,
  });

  final String vendorSlug;
  final String? productId;
  final String? productName;

  @override
  ConsumerState<PrescriptionScreen> createState() => _PrescriptionScreenState();
}

class _PrescriptionScreenState extends ConsumerState<PrescriptionScreen> {
  final _note = TextEditingController();
  final _photos = <PickedPhoto>[];

  /// Uploaded paths by photo, so a retry does not upload them again.
  final _uploaded = <PickedPhoto, String>{};
  late final String _key = newIdempotencyKey();
  late bool _withProduct = widget.productId != null;
  bool _pickup = false;
  String? _addressId;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_chooseAddress());
  }

  Future<void> _chooseAddress() async {
    try {
      final saved = await ref.read(savedAddressesProvider.future);
      if (!mounted || _addressId != null) return;
      final usable = saved.where((a) => a.city != null);
      final preferred = usable.where((a) => a.isDefault).firstOrNull;
      setState(() => _addressId = (preferred ?? usable.firstOrNull)?.id);
    } on Object {
      // The address list shows its own error and retry.
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _addPhoto({required bool camera}) async {
    final photo = await ref.read(photoPickerProvider)(camera: camera);
    if (photo == null || !mounted) return;
    setState(() {
      _photos.add(photo);
      _error = null;
    });
  }

  Future<void> _addAddress() async {
    final saved = await context.push<SavedAddress>(AddressRoutes.create);
    if (saved != null && mounted) {
      ref.invalidate(savedAddressesProvider);
      setState(() => _addressId = saved.id);
    }
  }

  Future<void> _send(Vendor vendor) async {
    final l10n = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final upload = ref.read(photoUploaderProvider);
      final paths = <String>[];
      for (final photo in _photos) {
        paths.add(_uploaded[photo] ??= await upload('prescription', photo));
      }
      final note = _note.text.trim();
      final order = await ref
          .read(ordersRepositoryProvider)
          .sendPrescription(
            vendorId: vendor.id,
            attachmentPaths: paths,
            fulfilment: _pickup ? 'pickup' : 'delivery',
            addressId: _pickup ? null : _addressId,
            items: [
              if (_withProduct) (productId: widget.productId!, quantity: 1),
            ],
            note: note.isEmpty ? null : note,
            idempotencyKey: _key,
          );
      if (!mounted) return;
      unawaited(router.pushReplacement('/o/${order.code}'));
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
    final vendor = ref.watch(vendorProvider(widget.vendorSlug));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.sendPrescription)),
      body: vendor.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.storeFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(vendorProvider(widget.vendorSlug)),
        ),
        data: _form,
      ),
    );
  }

  Widget _form(Vendor vendor) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final maxFiles =
        ref.watch(appSettingsProvider).value?.prescriptionMaxFiles ?? 3;
    final addresses = ref.watch(savedAddressesProvider);
    final ready =
        _photos.isNotEmpty && (_pickup || _addressId != null) && vendor.isOpen;
    return ListView(
      padding: const EdgeInsets.all(WgdSpacing.md),
      children: [
        Text(
          l10n.prescriptionIntro(vendor.name),
          style: theme.textTheme.bodyLarge,
        ),
        if (!vendor.isOpen) ...[
          const SizedBox(height: WgdSpacing.sm),
          WgdStatusMessage.info(l10n.pharmacyClosed),
        ],
        const SizedBox(height: WgdSpacing.md),
        Text(
          l10n.prescriptionPhotos(_photos.length, maxFiles),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: WgdSpacing.sm),
        Wrap(
          spacing: WgdSpacing.sm,
          runSpacing: WgdSpacing.sm,
          children: [
            for (final (i, photo) in _photos.indexed)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      photo.bytes,
                      width: 96,
                      height: 96,
                      fit: BoxFit.cover,
                      semanticLabel: l10n.prescriptionPhotoLabel(i + 1),
                      errorBuilder: (_, _, _) => Container(
                        width: 96,
                        height: 96,
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.description_outlined,
                          semanticLabel: l10n.prescriptionPhotoLabel(i + 1),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: IconButton.filledTonal(
                      tooltip: l10n.removePhoto(i + 1),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: _sending
                          ? null
                          : () => setState(() => _photos.removeAt(i)),
                    ),
                  ),
                ],
              ),
          ],
        ),
        if (_photos.length < maxFiles)
          Wrap(
            spacing: WgdSpacing.sm,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(l10n.takePhoto),
                onPressed: _sending ? null : () => _addPhoto(camera: true),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(l10n.choosePhoto),
                onPressed: _sending ? null : () => _addPhoto(camera: false),
              ),
            ],
          ),
        if (widget.productId != null) ...[
          const SizedBox(height: WgdSpacing.md),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _withProduct,
            onChanged: _sending
                ? null
                : (v) => setState(() => _withProduct = v ?? false),
            title: Text(widget.productName ?? l10n.thisItem),
            subtitle: Text(l10n.prescriptionItemHint),
          ),
        ],
        const SizedBox(height: WgdSpacing.md),
        if (vendor.acceptsPickup)
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(l10n.delivery)),
              ButtonSegment(value: true, label: Text(l10n.pickup)),
            ],
            selected: {_pickup},
            onSelectionChanged: _sending
                ? null
                : (v) => setState(() => _pickup = v.first),
          ),
        if (!_pickup) ...[
          const SizedBox(height: WgdSpacing.sm),
          Text(l10n.deliverTo, style: theme.textTheme.titleSmall),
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
              groupValue: _addressId,
              onChanged: (id) => setState(() => _addressId = id),
              child: Column(
                children: [
                  for (final a in list)
                    RadioListTile<String>(
                      value: a.id,
                      enabled: a.city != null && !_sending,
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
            onTap: _sending ? null : _addAddress,
          ),
        ],
        const SizedBox(height: WgdSpacing.sm),
        TextField(
          controller: _note,
          maxLength: 500,
          maxLines: 3,
          enabled: !_sending,
          decoration: InputDecoration(
            labelText: l10n.noteForPharmacy,
            border: const OutlineInputBorder(),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: WgdSpacing.sm),
          WgdStatusMessage.error(_error!),
        ],
        const SizedBox(height: WgdSpacing.md),
        WgdPrimaryButton(
          label: l10n.sendToPharmacy(vendor.name),
          busy: _sending,
          onPressed: ready && !_sending ? () => _send(vendor) : null,
        ),
        const SizedBox(height: WgdSpacing.xs),
        Text(
          l10n.prescriptionNoCharge,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
