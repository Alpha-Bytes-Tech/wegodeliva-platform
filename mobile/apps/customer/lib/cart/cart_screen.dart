import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../catalogue/option_selection.dart';
import '../catalogue/widgets.dart';
import '../l10n/generated/app_localizations.dart';
import 'cart.dart';

const _cartRoute = '/cart';

/// A cart icon with the item count, for app bars.
class CartButton extends ConsumerWidget {
  const CartButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final count = ref.watch(cartCountProvider);
    return IconButton(
      tooltip: count == 0 ? l10n.cartTitle : l10n.cartWithItems(count),
      onPressed: () => context.push(_cartRoute),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        child: const Icon(Icons.shopping_bag_outlined),
      ),
    );
  }
}

/// Adds a product to the cart. A product from another store asks first, then starts a new
/// cart (spec 09 "Cart": one store per cart).
Future<void> addToCart(
  BuildContext context,
  WidgetRef ref,
  OptionSelection selection,
) async {
  final l10n = AppLocalizations.of(context);
  final cart = ref.read(cartProvider.notifier);
  var result = await cart.add(selection);
  if (result == AddResult.otherStore) {
    if (!context.mounted) return;
    final current = ref.read(cartProvider).value?.vendor.name ?? '';
    final replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.newCartTitle),
        content: Text(
          l10n.newCartMessage(current, selection.product.vendorName ?? ''),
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
    if (replace != true) return;
    result = await cart.add(selection, replace: true);
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(l10n.addedToCart(selection.product.name)),
        action: SnackBarAction(
          label: l10n.viewCart,
          onPressed: () => context.push(_cartRoute),
        ),
      ),
    );
}

/// The cart (spec 09 "Cart"): lines with quantities, a note for the store, a promo code and an
/// estimated subtotal. The price to pay comes from the server at checkout.
class CartScreen extends ConsumerStatefulWidget {
  const CartScreen({super.key});

  @override
  ConsumerState<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends ConsumerState<CartScreen> {
  TextEditingController? _note;
  TextEditingController? _coupon;

  @override
  void dispose() {
    _note?.dispose();
    _coupon?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cart = ref.watch(cartProvider);
    final notifier = ref.read(cartProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.cartTitle),
        actions: [
          if (cart.value != null)
            TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text(l10n.clearCartTitle),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text(l10n.cancel),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: Text(l10n.clear),
                      ),
                    ],
                  ),
                );
                if (ok == true) await notifier.clear();
              },
              child: Text(l10n.clear),
            ),
        ],
      ),
      body: cart.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(cartProvider),
        ),
        data: (c) {
          if (c == null) {
            return WgdStateView.empty(
              icon: Icons.shopping_bag_outlined,
              title: l10n.cartEmpty,
              message: l10n.cartEmptyMessage,
              actionLabel: l10n.browseStores,
              onAction: () => context.go('/'),
            );
          }
          _note ??= TextEditingController(text: c.note);
          _coupon ??= TextEditingController(text: c.couponCode);
          return ListView(
            padding: const EdgeInsets.only(bottom: 120),
            children: [
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text(c.vendor.name),
                subtitle: Text(l10n.addMoreItems),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/v/${c.vendor.slug}'),
              ),
              const Divider(height: 1),
              for (final line in c.lines)
                _LineTile(
                  line: line,
                  onQuantity: (q) => notifier.setQuantity(line.key, q),
                ),
              Padding(
                padding: const EdgeInsets.all(WgdSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _note,
                      decoration: InputDecoration(
                        labelText: l10n.noteForStore,
                        hintText: l10n.noteForStoreHint,
                      ),
                      maxLength: 500,
                      maxLines: 2,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: notifier.setNote,
                    ),
                    TextField(
                      controller: _coupon,
                      decoration: InputDecoration(
                        labelText: l10n.promoCode,
                        helperText: l10n.promoCodeHelp,
                      ),
                      textCapitalization: TextCapitalization.characters,
                      maxLength: 32,
                      onChanged: notifier.setCoupon,
                    ),
                    const SizedBox(height: WgdSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.subtotal,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        Text(
                          naira(c.subtotalKobo),
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                    Text(l10n.feesAtCheckout, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: cart.value == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(WgdSpacing.md),
                child: WgdPrimaryButton(
                  label: l10n.goToCheckout,
                  onPressed: () => context.push('/checkout'),
                ),
              ),
            ),
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.line, required this.onQuantity});

  final CartLine line;
  final ValueChanged<int> onQuantity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WgdSpacing.md,
        vertical: WgdSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: 56,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: NetImage(line.imageUrl, label: line.name),
            ),
          ),
          const SizedBox(width: WgdSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.name, style: theme.textTheme.titleSmall),
                if (line.optionNames.isNotEmpty)
                  Text(
                    line.optionNames.join(', '),
                    style: theme.textTheme.bodySmall,
                  ),
                Text(naira(line.totalKobo)),
              ],
            ),
          ),
          IconButton(
            tooltip: line.quantity == 1
                ? l10n.removeItem(line.name)
                : l10n.decreaseQuantity,
            onPressed: () => onQuantity(line.quantity - 1),
            icon: Icon(
              line.quantity == 1 ? Icons.delete_outline : Icons.remove,
            ),
          ),
          Semantics(
            label: l10n.quantityLabel(line.quantity),
            excludeSemantics: true,
            child: Text('${line.quantity}', style: theme.textTheme.titleMedium),
          ),
          IconButton(
            tooltip: l10n.increaseQuantity,
            onPressed: line.quantity >= maxLineQuantity
                ? null
                : () => onQuantity(line.quantity + 1),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}
