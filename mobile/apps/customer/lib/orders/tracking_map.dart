import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'orders_repository.dart';

/// The map on an order: the store and, for deliveries, the drop-off. The rider's marker joins
/// when riders share their location (Phase 5).
typedef TrackingMapBuilder =
    Widget Function({
      required OrderPlace store,
      required OrderPlace? dropOff,
      required String semanticLabel,
    });

/// Tests swap the Google map for a stand-in; the real one needs a device.
final trackingMapBuilderProvider = Provider<TrackingMapBuilder>(
  (ref) =>
      ({required store, required dropOff, required semanticLabel}) =>
          GoogleTrackingMap(
            store: store,
            dropOff: dropOff,
            semanticLabel: semanticLabel,
          ),
);

class GoogleTrackingMap extends StatelessWidget {
  const GoogleTrackingMap({
    super.key,
    required this.store,
    required this.dropOff,
    required this.semanticLabel,
  });

  final OrderPlace store;
  final OrderPlace? dropOff;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final points = [
      if (store.hasPoint) (place: store, hue: BitmapDescriptor.hueOrange),
      if (dropOff?.hasPoint ?? false)
        (place: dropOff!, hue: BitmapDescriptor.hueAzure),
    ];
    if (points.isEmpty) return const SizedBox.shrink();
    final lats = points.map((p) => p.place.lat!);
    final lngs = points.map((p) => p.place.lng!);
    final bounds = LatLngBounds(
      southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
      northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
    );
    final centre = LatLng(
      (bounds.southwest.latitude + bounds.northeast.latitude) / 2,
      (bounds.southwest.longitude + bounds.northeast.longitude) / 2,
    );
    return Semantics(
      label: semanticLabel,
      child: GoogleMap(
        initialCameraPosition: CameraPosition(target: centre, zoom: 14),
        markers: {
          for (final (i, p) in points.indexed)
            Marker(
              markerId: MarkerId('m$i'),
              position: LatLng(p.place.lat!, p.place.lng!),
              icon: BitmapDescriptor.defaultMarkerWithHue(p.hue),
              infoWindow: InfoWindow(
                title: p.place.title,
                snippet: p.place.subtitle,
              ),
            ),
        },
        onMapCreated: (controller) {
          if (points.length > 1) {
            controller.moveCamera(CameraUpdate.newLatLngBounds(bounds, 56));
          }
        },
        myLocationButtonEnabled: false,
        zoomControlsEnabled: false,
        mapToolbarEnabled: false,
      ),
    );
  }
}
