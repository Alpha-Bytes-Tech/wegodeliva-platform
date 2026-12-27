import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// A map with a fixed pin in the middle: the customer drags the map until the pin sits on their
/// door. [onMoved] fires when the map comes to rest. Changing [lat]/[lng] from outside (a search
/// result, "my location") moves the map.
typedef PinMapBuilder =
    Widget Function({
      required double lat,
      required double lng,
      required void Function(double lat, double lng) onMoved,
      required String semanticLabel,
    });

/// Tests swap the Google map for a stand-in; the real one needs a device.
final pinMapBuilderProvider = Provider<PinMapBuilder>(
  (ref) =>
      ({
        required lat,
        required lng,
        required onMoved,
        required semanticLabel,
      }) => GooglePinMap(
        lat: lat,
        lng: lng,
        onMoved: onMoved,
        semanticLabel: semanticLabel,
      ),
);

class GooglePinMap extends StatefulWidget {
  const GooglePinMap({
    super.key,
    required this.lat,
    required this.lng,
    required this.onMoved,
    required this.semanticLabel,
  });

  final double lat;
  final double lng;
  final void Function(double lat, double lng) onMoved;
  final String semanticLabel;

  @override
  State<GooglePinMap> createState() => _GooglePinMapState();
}

class _GooglePinMapState extends State<GooglePinMap> {
  GoogleMapController? _controller;
  late LatLng _target = LatLng(widget.lat, widget.lng);

  @override
  void didUpdateWidget(GooglePinMap old) {
    super.didUpdateWidget(old);
    final next = LatLng(widget.lat, widget.lng);
    // Only a move from outside the map; the map's own moves come back equal.
    if (_distance(next, _target) > 0.00001) {
      _target = next;
      _controller?.animateCamera(CameraUpdate.newLatLng(next));
    }
  }

  static double _distance(LatLng a, LatLng b) =>
      (a.latitude - b.latitude).abs() + (a.longitude - b.longitude).abs();

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: widget.semanticLabel,
      child: Stack(
        alignment: Alignment.center,
        children: [
          GoogleMap(
            initialCameraPosition: CameraPosition(target: _target, zoom: 17),
            onMapCreated: (c) => _controller = c,
            onCameraMove: (p) => _target = p.target,
            onCameraIdle: () =>
                widget.onMoved(_target.latitude, _target.longitude),
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            buildingsEnabled: true,
          ),
          // The pin's tip marks the point, so lift it by half its height.
          IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 40),
              child: Icon(
                Icons.location_pin,
                size: 44,
                color: theme.colorScheme.primary,
                shadows: const [Shadow(blurRadius: 4)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
