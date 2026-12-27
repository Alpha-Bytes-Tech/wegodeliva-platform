import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import '../location/delivery_location.dart';
import 'address_repository.dart';

abstract final class AddressRoutes {
  static const list = '/addresses';
  static const create = '/addresses/new';
  static const edit = '/addresses/edit';
}

/// Saved addresses (spec 09 "Addresses"): add, edit, make default, delete.
class AddressesScreen extends ConsumerWidget {
  const AddressesScreen({super.key});

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
  ) async {
    final l10n = AppLocalizations.of(context);
    try {
      await action();
      ref.invalidate(savedAddressesProvider);
    } on ApiException {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.addressActionFailed)));
      }
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    SavedAddress a,
  ) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteAddressTitle),
        content: Text(a.summary),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _run(
      context,
      ref,
      () => ref.read(addressRepositoryProvider).delete(a.id),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final addresses = ref.watch(savedAddressesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.addressesTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push(AddressRoutes.create),
        icon: const Icon(Icons.add_location_alt_outlined),
        label: Text(l10n.addAddress),
      ),
      body: addresses.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.addressesFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(savedAddressesProvider),
        ),
        data: (list) => list.isEmpty
            ? WgdStateView.empty(
                icon: Icons.bookmark_border,
                title: l10n.noSavedAddresses,
                message: l10n.noSavedAddressesMessage,
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  for (final a in list)
                    ListTile(
                      leading: Icon(
                        a.isDefault ? Icons.star : Icons.place_outlined,
                        semanticLabel: a.isDefault ? l10n.defaultAddress : null,
                      ),
                      title: Text(a.label ?? a.line1),
                      subtitle: Text(
                        [
                          a.summary,
                          if (a.city == null) l10n.notDeliveringHere,
                        ].join('\n'),
                      ),
                      isThreeLine: a.city == null,
                      onTap: () => context.push(AddressRoutes.edit, extra: a),
                      trailing: PopupMenuButton<String>(
                        tooltip: l10n.moreActions,
                        onSelected: (choice) => switch (choice) {
                          'default' => _run(
                            context,
                            ref,
                            () => ref
                                .read(addressRepositoryProvider)
                                .makeDefault(a.id),
                          ),
                          _ => _delete(context, ref, a),
                        },
                        itemBuilder: (_) => [
                          if (!a.isDefault)
                            PopupMenuItem(
                              value: 'default',
                              child: Text(l10n.makeDefault),
                            ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(l10n.delete),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
