import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../catalogue/models.dart';
import '../catalogue/option_selection.dart';

/// The store a cart belongs to. A cart holds items from one store only (spec 09 "Cart").
class CartVendor {
  const CartVendor({required this.id, required this.slug, required this.name});

  factory CartVendor.fromJson(Map<String, Object?> j) => CartVendor(
    id: j['id'].toString(),
    slug: j['slug'].toString(),
    name: j['name'].toString(),
  );

  final String id;
  final String slug;
  final String name;

  Map<String, Object?> toJson() => {'id': id, 'slug': slug, 'name': name};
}

/// One product with its chosen options. Prices here are the catalogue's at the time of adding;
/// the server quote is what the customer pays.
class CartLine {
  const CartLine({
    required this.productId,
    required this.name,
    required this.unitKobo,
    required this.quantity,
    this.optionIds = const [],
    this.optionNames = const [],
    this.imageUrl,
  });

  factory CartLine.fromSelection(OptionSelection s) {
    final names = [
      for (final g in s.product.optionGroups)
        for (final o in g.options)
          if (s.isChosen(g, o)) o.name,
    ];
    return CartLine(
      productId: s.product.id,
      name: s.product.name,
      unitKobo: s.product.price.kobo + s.optionsKobo,
      quantity: s.quantity,
      optionIds: [...s.optionIds]..sort(),
      optionNames: names,
      imageUrl: s.product.imageUrls.firstOrNull,
    );
  }

  factory CartLine.fromJson(Map<String, Object?> j) => CartLine(
    productId: j['product_id'].toString(),
    name: j['name'].toString(),
    unitKobo: (j['unit_kobo'] as num).toInt(),
    quantity: (j['quantity'] as num).toInt(),
    optionIds: [...(j['option_ids'] as List? ?? const []).cast<String>()],
    optionNames: [...(j['option_names'] as List? ?? const []).cast<String>()],
    imageUrl: j['image_url'] as String?,
  );

  final String productId;
  final String name;
  final int unitKobo;
  final int quantity;
  final List<String> optionIds;
  final List<String> optionNames;
  final String? imageUrl;

  /// The same product with the same options is one line.
  String get key => '$productId|${optionIds.join(',')}';

  int get totalKobo => unitKobo * quantity;

  CartLine withQuantity(int q) => CartLine(
    productId: productId,
    name: name,
    unitKobo: unitKobo,
    quantity: q,
    optionIds: optionIds,
    optionNames: optionNames,
    imageUrl: imageUrl,
  );

  Map<String, Object?> toJson() => {
    'product_id': productId,
    'name': name,
    'unit_kobo': unitKobo,
    'quantity': quantity,
    'option_ids': optionIds,
    'option_names': optionNames,
    'image_url': imageUrl,
  };

  /// What the quote endpoint takes for this line.
  Map<String, Object?> toQuoteJson() => {
    'product_id': productId,
    'quantity': quantity,
    if (optionIds.isNotEmpty) 'option_ids': optionIds,
  };
}

class Cart {
  const Cart({
    required this.vendor,
    this.lines = const [],
    this.note,
    this.couponCode,
  });

  factory Cart.fromJson(Map<String, Object?> j) => Cart(
    vendor: CartVendor.fromJson(Map<String, Object?>.from(j['vendor'] as Map)),
    lines: [
      for (final l in j['lines'] as List? ?? const [])
        CartLine.fromJson(Map<String, Object?>.from(l as Map)),
    ],
    note: j['note'] as String?,
    couponCode: j['coupon_code'] as String?,
  );

  final CartVendor vendor;
  final List<CartLine> lines;

  /// For the store ("no pepper, please").
  final String? note;
  final String? couponCode;

  int get itemCount => lines.fold(0, (n, l) => n + l.quantity);
  int get subtotalKobo => lines.fold(0, (n, l) => n + l.totalKobo);
  bool get isEmpty => lines.isEmpty;

  Cart copyWith({
    List<CartLine>? lines,
    String? Function()? note,
    String? Function()? couponCode,
  }) => Cart(
    vendor: vendor,
    lines: lines ?? this.lines,
    note: note == null ? this.note : note(),
    couponCode: couponCode == null ? this.couponCode : couponCode(),
  );

  Map<String, Object?> toJson() => {
    'vendor': vendor.toJson(),
    'lines': [for (final l in lines) l.toJson()],
    'note': note,
    'coupon_code': couponCode,
  };
}

enum AddResult { added, otherStore }

/// Most of one product per line, as the server allows.
const maxLineQuantity = 50;

/// The cart, kept on the device between launches. Null when empty.
class CartController extends AsyncNotifier<Cart?> {
  static const storeKey = 'cart';

  @override
  Future<Cart?> build() async {
    final raw = await ref.read(keyValueStoreProvider).read(storeKey);
    if (raw == null) return null;
    try {
      final cart = Cart.fromJson(
        Map<String, Object?>.from(jsonDecode(raw) as Map),
      );
      return cart.isEmpty ? null : cart;
    } on Object {
      await ref.read(keyValueStoreProvider).remove(storeKey);
      return null;
    }
  }

  Cart? get _cart => state.value;

  /// Adds a product. A product from another store is refused with [AddResult.otherStore]
  /// unless [replace] is set, which starts a new cart.
  Future<AddResult> add(
    OptionSelection selection, {
    bool replace = false,
  }) async {
    await future;
    final p = selection.product;
    final vendor = CartVendor(
      id: p.vendorId ?? '',
      slug: p.vendorSlug ?? '',
      name: p.vendorName ?? '',
    );
    var cart = _cart;
    if (cart != null && cart.vendor.id != vendor.id) {
      if (!replace) return AddResult.otherStore;
      cart = null;
    }
    cart ??= Cart(vendor: vendor);
    final line = CartLine.fromSelection(selection);
    final lines = [...cart.lines];
    final at = lines.indexWhere((l) => l.key == line.key);
    if (at >= 0) {
      lines[at] = lines[at].withQuantity(
        (lines[at].quantity + line.quantity).clamp(1, maxLineQuantity),
      );
    } else {
      lines.add(line);
    }
    await _save(cart.copyWith(lines: lines));
    return AddResult.added;
  }

  /// Changes a line's quantity; zero removes it, and the last line removed empties the cart.
  Future<void> setQuantity(String key, int quantity) async {
    final cart = _cart;
    if (cart == null) return;
    final lines = [
      for (final l in cart.lines)
        if (l.key != key)
          l
        else if (quantity > 0)
          l.withQuantity(quantity.clamp(1, maxLineQuantity)),
    ];
    await _save(cart.copyWith(lines: lines));
  }

  Future<void> setNote(String? note) async {
    final cart = _cart;
    if (cart == null) return;
    final trimmed = note?.trim();
    await _save(
      cart.copyWith(
        note: () => trimmed == null || trimmed.isEmpty ? null : trimmed,
      ),
    );
  }

  Future<void> setCoupon(String? code) async {
    final cart = _cart;
    if (cart == null) return;
    final trimmed = code?.trim().toUpperCase();
    await _save(
      cart.copyWith(
        couponCode: () => trimmed == null || trimmed.isEmpty ? null : trimmed,
      ),
    );
  }

  Future<void> clear() => _save(null);

  Future<void> _save(Cart? cart) async {
    final store = ref.read(keyValueStoreProvider);
    if (cart == null || cart.isEmpty) {
      state = const AsyncData(null);
      await store.remove(storeKey);
      return;
    }
    state = AsyncData(cart);
    await store.write(storeKey, jsonEncode(cart.toJson()));
  }
}

final cartProvider = AsyncNotifierProvider<CartController, Cart?>(
  CartController.new,
);

/// The number shown on cart buttons.
final cartCountProvider = Provider<int>(
  (ref) => ref.watch(cartProvider).value?.itemCount ?? 0,
);

/// Formats kobo the same way the server does.
String naira(int kobo) => Money.ofKobo(kobo).formatted;
