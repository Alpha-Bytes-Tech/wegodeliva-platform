import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import 'orders_repository.dart';

/// What the customer reads for each order status (spec 09 "Track order"). Pickup orders say
/// "ready for pickup" and "collected" where delivery orders say "on the way" and "delivered".
String statusLabel(
  AppLocalizations l10n,
  CustomerOrder order,
) => switch (order.status) {
  'awaiting_payment' => l10n.statusAwaitingPayment,
  'awaiting_review' => l10n.statusAwaitingReview,
  'scheduled' => l10n.statusScheduled,
  'placed' => l10n.statusPlaced,
  'accepted' => l10n.statusAccepted,
  'ready' => order.isDelivery ? l10n.statusReady : l10n.statusReadyForPickup,
  'picked_up' => l10n.statusOnTheWay,
  'delivered' => order.isDelivery ? l10n.statusDelivered : l10n.statusCollected,
  'cancelled' => l10n.statusCancelled,
  'failed' => l10n.statusFailed,
  'requested' => l10n.statusRequested,
  'confirmed' => l10n.statusConfirmed,
  'in_progress' => l10n.statusInProgress,
  'completed' => l10n.statusCompleted,
  'disputed' => l10n.statusDisputed,
  _ => order.status,
};

/// The steps shown as progress for a food or shop order. Other kinds show the status only.
List<String> progressSteps(CustomerOrder order) => order.isDelivery
    ? const ['placed', 'accepted', 'ready', 'picked_up', 'delivered']
    : const ['placed', 'accepted', 'ready', 'delivered'];

/// How far along the steps the order is, or null when it is off the normal path (cancelled,
/// failed, waiting for payment or review, scheduled, a booking or a parcel).
int? progressIndex(CustomerOrder order) {
  if (order.isBooking || order.isParcel) return null;
  final i = progressSteps(order).indexOf(order.status);
  return i < 0 ? null : i;
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.order});

  final CustomerOrder order;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (order.status) {
      'cancelled' ||
      'failed' ||
      'disputed' => (scheme.errorContainer, scheme.onErrorContainer),
      'delivered' ||
      'completed' => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
      _ => (scheme.primaryContainer, scheme.onPrimaryContainer),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        statusLabel(l10n, order),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }
}
