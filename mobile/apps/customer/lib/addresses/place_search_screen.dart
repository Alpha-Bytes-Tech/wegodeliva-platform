import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'address_repository.dart';

/// Address search (spec 09 "places autocomplete"). Pops with the chosen [PlacePoint]. When
/// search is off on the server it says so and sends the customer back to the map pin.
class PlaceSearchScreen extends ConsumerStatefulWidget {
  const PlaceSearchScreen({super.key, required this.near});

  final ({double? lat, double? lng}) near;

  @override
  ConsumerState<PlaceSearchScreen> createState() => _PlaceSearchScreenState();
}

class _PlaceSearchScreenState extends ConsumerState<PlaceSearchScreen> {
  final _session = newSearchSession();
  Timer? _debounce;
  int _ticket = 0;
  List<PlaceSuggestion> _results = const [];
  bool _loading = false;
  bool _picking = false;
  String? _error;
  bool _unavailable = false;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      setState(() {
        _results = const [];
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(q));
  }

  Future<void> _run(String q) async {
    final ticket = ++_ticket;
    setState(() => _loading = true);
    try {
      final results = await ref
          .read(addressRepositoryProvider)
          .search(
            q,
            lat: widget.near.lat,
            lng: widget.near.lng,
            session: _session,
          );
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _results = results;
        _loading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted || ticket != _ticket) return;
      setState(() {
        _loading = false;
        _unavailable = e.code == 'places_unavailable';
        _error = e.code;
      });
    }
  }

  Future<void> _pick(PlaceSuggestion s) async {
    setState(() => _picking = true);
    try {
      final point = await ref
          .read(addressRepositoryProvider)
          .place(s.placeId, session: _session);
      if (mounted) Navigator.of(context).pop(point);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _error = e.code;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          enabled: !_unavailable,
          decoration: InputDecoration(
            hintText: l10n.searchAddressHint,
            border: InputBorder.none,
          ),
          textInputAction: TextInputAction.search,
          onChanged: _changed,
        ),
        bottom: _loading || _picking
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: _unavailable
          ? WgdStateView.empty(
              icon: Icons.location_searching,
              title: l10n.searchUnavailableTitle,
              message: l10n.searchUnavailableMessage,
              actionLabel: l10n.useMapPin,
              onAction: () => Navigator.of(context).pop(),
            )
          : ListView(
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(WgdSpacing.md),
                    child: WgdStatusMessage.error(
                      _error == 'place_not_found'
                          ? l10n.placeNotFound
                          : l10n.searchAddressFailed,
                    ),
                  ),
                for (final s in _results)
                  ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(s.title),
                    subtitle: s.subtitle == null ? null : Text(s.subtitle!),
                    onTap: _picking ? null : () => _pick(s),
                  ),
                ListTile(
                  leading: const Icon(Icons.pin_drop_outlined),
                  title: Text(l10n.useMapPin),
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
    );
  }
}
