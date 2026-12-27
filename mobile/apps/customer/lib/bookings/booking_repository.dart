import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../checkout/checkout_repository.dart';

/// What the customer chose for a booking, as `POST /me/bookings/quote` takes it.
class BookingDraft {
  const BookingDraft({
    required this.serviceId,
    required this.startsAt,
    required this.location,
    this.units,
    this.optionIds = const [],
    this.addressId,
    this.couponCode,
  });

  final String serviceId;
  final DateTime startsAt;

  /// at_customer or at_provider.
  final String location;
  final int? units;
  final List<String> optionIds;
  final String? addressId;
  final String? couponCode;

  Map<String, Object?> toJson() => {
    'service_id': serviceId,
    'starts_at': startsAt.toUtc().toIso8601String(),
    'location': location,
    'units': ?units,
    if (optionIds.isNotEmpty) 'option_ids': optionIds,
    'address_id': ?addressId,
    'coupon_code': ?couponCode,
  };
}

class BookingRepository {
  BookingRepository(this._client);

  final ApiClient _client;

  /// Free start times for [day] (the provider's local date), earliest first.
  Future<List<DateTime>> slots(
    String serviceId,
    DateTime day, {
    int units = 1,
  }) async {
    final date =
        '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    final data = await _client.getJson(
      Uri(
        path: '/catalogue/services/$serviceId/slots',
        queryParameters: {'date': date, 'units': '$units'},
      ).toString(),
    );
    final starts = data['starts'];
    return [
      for (final s in starts is List ? starts : const [])
        if (DateTime.tryParse(s.toString()) case final DateTime at) at,
    ];
  }

  Future<Quote> quote(BookingDraft draft) async => Quote.fromJson(
    await _client.postJson('/me/bookings/quote', draft.toJson()),
  );
}

final bookingRepositoryProvider = Provider<BookingRepository>(
  (ref) => BookingRepository(ref.watch(apiClientProvider)),
);
