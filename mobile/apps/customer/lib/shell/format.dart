import 'package:flutter/material.dart';

/// A date and time in the phone's language and time zone, e.g. "Sat, Dec 27, 2026, 2:30 PM".
String formatDateTime(BuildContext context, DateTime at) {
  final loc = MaterialLocalizations.of(context);
  final local = at.toLocal();
  return '${loc.formatFullDate(local).replaceFirst(RegExp(r',? \d{4}$'), '')}, '
      '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
