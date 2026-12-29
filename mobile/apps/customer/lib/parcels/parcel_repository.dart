import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../catalogue/models.dart';
import '../checkout/checkout_repository.dart';
import '../location/delivery_location.dart';

Map<String, Object?> _map(Object? v) =>
    v is Map ? Map<String, Object?>.from(v) : const {};

/// What is being sent (spec 09 §9.6), e.g. documents, small box, food.
class PackageType {
  const PackageType({required this.id, required this.name, this.description});

  factory PackageType.fromJson(Map<String, Object?> j) => PackageType(
    id: j['id'].toString(),
    name: j['name'].toString(),
    description: j['description'] as String?,
  );

  final String id;
  final String name;
  final String? description;
}

/// One stop of a parcel being prepared: where, and who to meet there.
/// Consecutive stops closer than this are the same place; the server refuses them too
/// (`wegodeliva.parcels.min_stop_distance_m`).
const sameSpotMetres = 100.0;

/// Straight-line distance in metres between two points (haversine).
double metresBetween(double lat1, double lng1, double lat2, double lng2) {
  const earth = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.pow(math.sin(dLng / 2), 2);
  return 2 * earth * math.asin(math.sqrt(a));
}

/// Index of the first stop in the same place as the stop before it, or null.
int? sameSpotStop(List<StopDraft> stops) {
  for (var i = 1; i < stops.length; i++) {
    final a = stops[i - 1].address, b = stops[i].address;
    if (a == null || b == null) continue;
    if (metresBetween(a.lat, a.lng, b.lat, b.lng) < sameSpotMetres) return i;
  }
  return null;
}

class StopDraft {
  const StopDraft({
    this.address,
    this.name = '',
    this.phone = '',
    this.note = '',
  });

  final SavedAddress? address;
  final String name;
  final String phone;
  final String note;

  StopDraft copyWith({
    SavedAddress? address,
    String? name,
    String? phone,
    String? note,
  }) => StopDraft(
    address: address ?? this.address,
    name: name ?? this.name,
    phone: phone ?? this.phone,
    note: note ?? this.note,
  );

  bool get isComplete =>
      address != null && name.trim().isNotEmpty && phone.trim().isNotEmpty;

  Map<String, Object?> toJson() => {
    'line1': address!.line1,
    'landmark': address!.landmark,
    'area': address!.area,
    'lat': address!.lat,
    'lng': address!.lng,
    'contact_name': name.trim(),
    'contact_phone': phone.trim(),
    if (note.trim().isNotEmpty) 'note': note.trim(),
  };
}

/// Everything the customer chose, as the API takes it.
class ParcelDraft {
  const ParcelDraft({
    required this.packageTypeId,
    required this.stops,
    this.payer = 'sender',
    this.weightG,
    this.lengthCm,
    this.widthCm,
    this.heightCm,
    this.scheduledFor,
  });

  final String packageTypeId;
  final List<StopDraft> stops;
  final String payer;
  final int? weightG;
  final int? lengthCm;
  final int? widthCm;
  final int? heightCm;
  final DateTime? scheduledFor;

  Map<String, Object?> toJson({String? operatorId}) => {
    'package_type_id': packageTypeId,
    'operator_id': ?operatorId,
    'stops': [for (final s in stops) s.toJson()],
    'payer': payer,
    'weight_g': ?weightG,
    'length_cm': ?lengthCm,
    'width_cm': ?widthCm,
    'height_cm': ?heightCm,
    'scheduled_for': ?scheduledFor?.toUtc().toIso8601String(),
  };
}

/// A delivery operator who serves every stop, with its price or why it cannot take this one.
class ParcelOption {
  const ParcelOption({
    required this.operatorId,
    required this.name,
    required this.available,
    this.rating = 0,
    this.reason,
    this.price,
    this.routeM,
  });

  factory ParcelOption.fromJson(Map<String, Object?> j) {
    final op = _map(j['operator']);
    return ParcelOption(
      operatorId: op['id'].toString(),
      name: op['name'].toString(),
      rating: (op['rating'] as num?)?.toDouble() ?? 0,
      available: j['available'] == true,
      reason: j['reason'] as String?,
      price: j['price'] == null ? null : Money.fromJson(j['price']),
      routeM: (j['route_m'] as num?)?.toInt(),
    );
  }

  final String operatorId;
  final String name;
  final double rating;
  final bool available;

  /// weight_required, dimensions_required, closed or schedule_unavailable.
  final String? reason;
  final Money? price;
  final int? routeM;
}

class ParcelRepository {
  ParcelRepository(this._client);

  final ApiClient _client;

  Future<List<PackageType>> packageTypes() async {
    final data = await _client.send('GET', '/catalogue/package-types');
    return [
      for (final t in data is List ? data : const [])
        PackageType.fromJson(_map(t)),
    ];
  }

  Future<List<ParcelOption>> options(ParcelDraft draft) async {
    final data = await _client.send(
      'POST',
      '/me/parcels/options',
      body: draft.toJson(),
    );
    return [
      for (final o in data is List ? data : const [])
        ParcelOption.fromJson(_map(o)),
    ];
  }

  Future<Quote> quote(ParcelDraft draft, String operatorId) async =>
      Quote.fromJson(
        await _client.postJson(
          '/me/parcels/quote',
          draft.toJson(operatorId: operatorId),
        ),
      );
}

final parcelRepositoryProvider = Provider<ParcelRepository>(
  (ref) => ParcelRepository(ref.watch(apiClientProvider)),
);

final packageTypesProvider = FutureProvider.autoDispose<List<PackageType>>(
  (ref) => ref.watch(parcelRepositoryProvider).packageTypes(),
);
