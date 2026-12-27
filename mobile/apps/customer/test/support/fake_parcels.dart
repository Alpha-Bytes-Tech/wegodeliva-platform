import 'package:customer_app/bookings/booking_repository.dart';
import 'package:customer_app/catalogue/models.dart';
import 'package:customer_app/checkout/checkout_repository.dart';
import 'package:customer_app/parcels/parcel_repository.dart';

import 'fake_checkout.dart';

class FakeParcelRepository implements ParcelRepository {
  List<PackageType> types = const [
    PackageType(id: 'pt-docs', name: 'Documents', description: 'Up to A4'),
    PackageType(id: 'pt-box', name: 'Small box'),
  ];
  List<ParcelOption> answer = [
    ParcelOption(
      operatorId: 'op-swift',
      name: 'Swift Riders',
      available: true,
      rating: 4.6,
      price: Money.fromJson(money(150000)),
      routeM: 5400,
    ),
    const ParcelOption(
      operatorId: 'op-heavy',
      name: 'Heavy Haulers',
      available: false,
      reason: 'weight_required',
    ),
  ];
  final optionCalls = <Map<String, Object?>>[];
  final quoteCalls = <Map<String, Object?>>[];

  @override
  Future<List<PackageType>> packageTypes() async => types;

  @override
  Future<List<ParcelOption>> options(ParcelDraft draft) async {
    optionCalls.add(draft.toJson());
    return answer;
  }

  @override
  Future<Quote> quote(ParcelDraft draft, String operatorId) async {
    quoteCalls.add(draft.toJson(operatorId: operatorId));
    return Quote.fromJson({
      ...quoteJson(id: 'q-parcel', subtotal: 0, delivery: 150000),
      'price': {
        ...Map<String, Object?>.from(quoteJson()['price']! as Map),
        'lines': const [],
        'subtotal': money(0),
        'delivery_fee': money(150000),
        'total': money(150000),
      },
    });
  }
}

class FakeBookingRepository implements BookingRepository {
  List<DateTime> freeSlots = [
    DateTime.utc(2030, 1, 1, 9),
    DateTime.utc(2030, 1, 1, 10),
  ];
  final slotCalls = <({String id, DateTime day, int units})>[];
  final quoteCalls = <Map<String, Object?>>[];

  /// Answers to quotes, in turn; the last one repeats. An Exception is thrown.
  List<Object> quoteAnswers = [
    quoteJson(id: 'q-booking', subtotal: 1000000, delivery: 50000),
  ];

  @override
  Future<List<DateTime>> slots(
    String serviceId,
    DateTime day, {
    int units = 1,
  }) async {
    slotCalls.add((id: serviceId, day: day, units: units));
    return freeSlots;
  }

  @override
  Future<Quote> quote(BookingDraft draft) async {
    quoteCalls.add(draft.toJson());
    final a =
        quoteAnswers[quoteCalls.length - 1 < quoteAnswers.length
            ? quoteCalls.length - 1
            : quoteAnswers.length - 1];
    if (a is Exception) throw a;
    return Quote.fromJson(Map<String, Object?>.from(a as Map));
  }
}

/// A two-hour cleaning job at the customer's place, from ₦5,000 an hour.
const cleaning = Product(
  id: 'svc-clean',
  name: 'Home cleaning',
  price: Money(500000, '₦5,000.00'),
  vendorName: 'Sparkle Services',
  vendorSlug: 'sparkle',
  pricingUnit: 'hour',
  service: ServiceInfo(
    pricingUnit: 'hour',
    minUnits: 2,
    maxUnits: 8,
    locationMode: 'either',
    calloutFeeMode: 'flat',
    calloutFee: Money(50000, '₦500.00'),
  ),
);
