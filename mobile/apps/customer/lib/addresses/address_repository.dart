import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../location/delivery_location.dart';

/// What is under the map pin (`GET /me/places/reverse`): a street address to prefill when
/// Google knows one, and whether we deliver there.
class PinInfo {
  const PinInfo({
    required this.covered,
    this.line1,
    this.area,
    this.city,
    this.zoneName,
    this.isCampus = false,
    this.buildings = const [],
  });

  factory PinInfo.fromJson(Map<String, Object?> j) {
    Map<String, Object?> map(Object? v) =>
        v is Map ? Map<String, Object?>.from(v) : const {};
    final address = map(j['address']);
    final zone = map(j['zone']);
    return PinInfo(
      covered: j['covered'] == true,
      line1: address['line1'] as String?,
      area: address['area'] as String?,
      city: map(j['city'])['name'] as String?,
      zoneName: zone['name'] as String?,
      isCampus: zone['is_campus'] == true,
      buildings: [
        ...(zone['buildings'] as List? ?? const []).whereType<String>(),
      ],
    );
  }

  final bool covered;
  final String? line1;
  final String? area;
  final String? city;
  final String? zoneName;
  final bool isCampus;

  /// Halls and buildings to pick from on a campus; empty means type it in.
  final List<String> buildings;
}

/// A search suggestion (`GET /me/places/autocomplete`).
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.placeId,
    required this.title,
    this.subtitle,
  });

  factory PlaceSuggestion.fromJson(Map<String, Object?> j) => PlaceSuggestion(
    placeId: j['place_id'].toString(),
    title: j['title'].toString(),
    subtitle: j['subtitle'] as String?,
  );

  final String placeId;
  final String title;
  final String? subtitle;
}

/// Where a chosen suggestion is (`GET /me/places/{id}`).
class PlacePoint {
  const PlacePoint({
    required this.lat,
    required this.lng,
    this.name,
    this.address,
  });

  factory PlacePoint.fromJson(Map<String, Object?> j) => PlacePoint(
    lat: (j['lat'] as num).toDouble(),
    lng: (j['lng'] as num).toDouble(),
    name: j['name'] as String?,
    address: j['address'] as String?,
  );

  final double lat;
  final double lng;
  final String? name;
  final String? address;
}

/// The fields of a new or edited address.
class AddressInput {
  const AddressInput({
    required this.line1,
    required this.landmark,
    required this.lat,
    required this.lng,
    this.label,
    this.area,
    this.campusBuilding,
    this.contactName,
    this.contactPhone,
    this.isDefault,
  });

  final String line1;
  final String landmark;
  final double lat;
  final double lng;
  final String? label;
  final String? area;
  final String? campusBuilding;
  final String? contactName;
  final String? contactPhone;
  final bool? isDefault;

  Map<String, Object?> toJson() {
    String? blank(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    return {
      'line1': line1.trim(),
      'landmark': landmark.trim(),
      'lat': lat,
      'lng': lng,
      'label': blank(label),
      'area': blank(area),
      'campus_building': blank(campusBuilding),
      'contact_name': blank(contactName),
      'contact_phone': blank(contactPhone),
      'is_default': ?isDefault,
    };
  }
}

/// Saved addresses and address search.
class AddressRepository {
  AddressRepository(this._client);

  final ApiClient _client;

  Future<List<SavedAddress>> list() async {
    final data = await _client.send('GET', '/me/addresses');
    return (data is List ? data : const [])
        .map((e) => SavedAddress.fromJson(Map<String, Object?>.from(e as Map)))
        .toList();
  }

  Future<SavedAddress> create(AddressInput input) async =>
      SavedAddress.fromJson(
        await _client.postJson('/me/addresses', input.toJson()),
      );

  Future<SavedAddress> update(String id, AddressInput input) async {
    final data = await _client.send(
      'PATCH',
      '/me/addresses/$id',
      body: input.toJson(),
    );
    return SavedAddress.fromJson(Map<String, Object?>.from(data! as Map));
  }

  Future<void> makeDefault(String id) =>
      _client.send('PATCH', '/me/addresses/$id', body: {'is_default': true});

  Future<void> delete(String id) => _client.send('DELETE', '/me/addresses/$id');

  Future<PinInfo> pin(double lat, double lng) async => PinInfo.fromJson(
    await _client.getJson(
      Uri(
        path: '/me/places/reverse',
        queryParameters: {'lat': '$lat', 'lng': '$lng'},
      ).toString(),
    ),
  );

  /// Throws [ApiException] `places_unavailable` when search is off; the app then hides it.
  Future<List<PlaceSuggestion>> search(
    String query, {
    double? lat,
    double? lng,
    String? session,
  }) async {
    final data = await _client.send(
      'GET',
      Uri(
        path: '/me/places/autocomplete',
        queryParameters: {
          'q': query,
          if (lat != null && lng != null) ...{'lat': '$lat', 'lng': '$lng'},
          'session': ?session,
        },
      ).toString(),
    );
    return (data is List ? data : const [])
        .map(
          (e) => PlaceSuggestion.fromJson(Map<String, Object?>.from(e as Map)),
        )
        .toList();
  }

  Future<PlacePoint> place(String placeId, {String? session}) async =>
      PlacePoint.fromJson(
        await _client.getJson(
          Uri(
            path: '/me/places/$placeId',
            queryParameters: {'session': ?session},
          ).toString(),
        ),
      );
}

final addressRepositoryProvider = Provider<AddressRepository>(
  (ref) => AddressRepository(ref.watch(apiClientProvider)),
);

/// A random token grouping one search's keystrokes, so Google bills them as one session.
String newSearchSession([Random? random]) {
  final r = random ?? Random.secure();
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
}
