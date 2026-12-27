import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../cart/cart.dart';
import '../location/delivery_location.dart';
import 'checkout_repository.dart';

/// Checkout's choices and the server quote for them (spec 09 "Checkout — 3 steps").
class CheckoutState {
  const CheckoutState({
    this.fulfilment = Fulfilment.delivery,
    this.addressId,
    this.scheduledFor,
    this.tipKobo = 0,
    this.method,
    this.note,
    this.quote,
    this.quoting = false,
    this.quoteError,
    this.couponRejected,
    this.previousTotal,
    this.placing = false,
    this.placeError,
    this.idempotencyKey = '',
  });

  final Fulfilment fulfilment;
  final String? addressId;

  /// Null means as soon as possible.
  final DateTime? scheduledFor;
  final int tipKobo;
  final PayMethod? method;

  /// For the store or rider.
  final String? note;
  final Quote? quote;
  final bool quoting;
  final ApiException? quoteError;

  /// The coupon the server refused; it was taken off the cart.
  final ({String code, String message})? couponRejected;

  /// Set when the server re-priced the order at placing time, until the customer confirms.
  final String? previousTotal;
  final bool placing;
  final ApiException? placeError;
  final String idempotencyKey;

  bool get priceChanged => previousTotal != null;

  /// The chosen method, if the current quote still allows it.
  PayMethod? get usableMethod {
    final m = method;
    if (m == null || quote?.option(m)?.available != true) return null;
    return m;
  }

  bool get readyToQuote => fulfilment == Fulfilment.pickup || addressId != null;

  CheckoutState copyWith({
    Fulfilment? fulfilment,
    String? Function()? addressId,
    DateTime? Function()? scheduledFor,
    int? tipKobo,
    PayMethod? Function()? method,
    String? Function()? note,
    Quote? Function()? quote,
    bool? quoting,
    ApiException? Function()? quoteError,
    ({String code, String message})? Function()? couponRejected,
    String? Function()? previousTotal,
    bool? placing,
    ApiException? Function()? placeError,
    String? idempotencyKey,
  }) => CheckoutState(
    fulfilment: fulfilment ?? this.fulfilment,
    addressId: addressId == null ? this.addressId : addressId(),
    scheduledFor: scheduledFor == null ? this.scheduledFor : scheduledFor(),
    tipKobo: tipKobo ?? this.tipKobo,
    method: method == null ? this.method : method(),
    note: note == null ? this.note : note(),
    quote: quote == null ? this.quote : quote(),
    quoting: quoting ?? this.quoting,
    quoteError: quoteError == null ? this.quoteError : quoteError(),
    couponRejected: couponRejected == null
        ? this.couponRejected
        : couponRejected(),
    previousTotal: previousTotal == null ? this.previousTotal : previousTotal(),
    placing: placing ?? this.placing,
    placeError: placeError == null ? this.placeError : placeError(),
    idempotencyKey: idempotencyKey ?? this.idempotencyKey,
  );
}

/// Keeps the quote in step with the customer's choices and places the order. Every change
/// that affects the price asks the server again; only the latest answer counts.
class CheckoutController extends Notifier<CheckoutState> {
  int _ticket = 0;

  @override
  CheckoutState build() {
    final location = ref.read(deliveryLocationProvider).value;
    return CheckoutState(
      addressId: location?.addressId,
      idempotencyKey: newIdempotencyKey(),
    );
  }

  CheckoutRepository get _repo => ref.read(checkoutRepositoryProvider);

  /// Picks the saved address to deliver to when none is chosen yet: the one being browsed
  /// for, else the default.
  void chooseInitialAddress(List<SavedAddress> saved) {
    if (state.addressId != null && saved.any((a) => a.id == state.addressId)) {
      return;
    }
    final preferred = saved.where((a) => a.isDefault).followedBy(saved);
    final id = preferred.firstOrNull?.id;
    if (id != state.addressId) {
      state = state.copyWith(addressId: () => id);
    }
  }

  Future<void> setFulfilment(Fulfilment f) {
    // Tips go to the rider, so pickup has none.
    state = state.copyWith(
      fulfilment: f,
      tipKobo: f == Fulfilment.pickup ? 0 : null,
    );
    return refresh();
  }

  Future<void> setAddress(String id) {
    state = state.copyWith(addressId: () => id);
    return refresh();
  }

  Future<void> setSchedule(DateTime? at) {
    state = state.copyWith(scheduledFor: () => at);
    return refresh();
  }

  Future<void> setTip(int kobo) {
    state = state.copyWith(tipKobo: kobo < 0 ? 0 : kobo);
    return refresh();
  }

  void setMethod(PayMethod m) => state = state.copyWith(method: () => m);

  void setNote(String? note) => state = state.copyWith(
    note: () => note == null || note.trim().isEmpty ? null : note.trim(),
  );

  /// Asks the server for the price of the cart with the current choices.
  Future<void> refresh() async {
    final cart = await ref.read(cartProvider.future);
    if (cart == null || !state.readyToQuote) {
      state = state.copyWith(quote: () => null, quoting: false);
      return;
    }
    final ticket = ++_ticket;
    state = state.copyWith(quoting: true, quoteError: () => null);
    try {
      final quote = await _repo.quote(
        QuoteRequest(
          cart: cart,
          fulfilment: state.fulfilment,
          addressId: state.addressId,
          scheduledFor: state.scheduledFor,
          tipKobo: state.tipKobo,
        ),
      );
      if (ticket != _ticket) return;
      state = state.copyWith(
        quote: () => quote,
        quoting: false,
        // A method the new price rules out is dropped (e.g. wallet balance now too low).
        method: () =>
            quote.option(state.method ?? PayMethod.paystack)?.available == true
            ? state.method
            : null,
      );
    } on ApiException catch (e) {
      if (ticket != _ticket) return;
      if (e.code == 'coupon_invalid' && cart.couponCode != null) {
        // Drop the code and price without it, telling the customer why.
        final message =
            e.error.fields['coupon_code']?.firstOrNull ?? e.error.message;
        await ref.read(cartProvider.notifier).setCoupon(null);
        state = state.copyWith(
          couponRejected: () => (code: cart.couponCode!, message: message),
        );
        return refresh();
      }
      state = state.copyWith(
        quoting: false,
        quote: () => null,
        quoteError: () => e,
      );
    }
  }

  /// Applies a promo code and re-prices.
  Future<void> applyCoupon(String? code) async {
    state = state.copyWith(couponRejected: () => null);
    await ref.read(cartProvider.notifier).setCoupon(code);
    return refresh();
  }

  /// The customer has seen the new price.
  void acceptNewPrice() => state = state.copyWith(previousTotal: () => null);

  /// Places the order. Returns it, or null when the customer has to look again (new price,
  /// error). The cart is emptied once the order exists.
  Future<PlacedOrder?> place() async {
    final quote = state.quote;
    final method = state.usableMethod;
    if (quote == null || method == null || state.placing) return null;
    state = state.copyWith(placing: true, placeError: () => null);
    try {
      final order = await _repo.place(
        quoteId: quote.id,
        method: method,
        idempotencyKey: state.idempotencyKey,
        note: state.note,
      );
      await ref.read(cartProvider.notifier).clear();
      state = state.copyWith(
        placing: false,
        idempotencyKey: newIdempotencyKey(),
      );
      return order;
    } on QuoteChanged catch (changed) {
      _newQuote(changed.quote, previous: quote.total.formatted);
      return null;
    } on ApiException catch (e) {
      if (e.code == 'quote_expired' || e.code == 'quote_not_found') {
        // The quote ran out while the customer looked; price again and show it.
        state = state.copyWith(placing: false);
        final before = quote.total.formatted;
        await refresh();
        final after = state.quote;
        if (after != null && after.total.formatted != before) {
          state = state.copyWith(
            previousTotal: () => before,
            idempotencyKey: newIdempotencyKey(),
          );
          return null;
        }
        if (after != null) {
          state = state.copyWith(idempotencyKey: newIdempotencyKey());
          return place();
        }
        return null;
      }
      state = state.copyWith(placing: false, placeError: () => e);
      return null;
    }
  }

  void _newQuote(Quote quote, {required String previous}) {
    state = state.copyWith(
      quote: () => quote,
      placing: false,
      previousTotal: () => previous,
      idempotencyKey: newIdempotencyKey(),
      method: () =>
          quote.option(state.method!)?.available == true ? state.method : null,
    );
  }
}

final checkoutProvider =
    NotifierProvider.autoDispose<CheckoutController, CheckoutState>(
      CheckoutController.new,
    );
