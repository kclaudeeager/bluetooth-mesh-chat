import 'package:flutter/material.dart';

/// Maps a persisted `Message.status` (`'sending'` | `'sent'` |
/// `'delivered'` | `'failed'` | `'received'`) to the small delivery-state
/// icon shown next to one of MY outgoing chat bubbles (see
/// `lib/ui/chat/message_bubble.dart`) or a conversation's last-message row
/// on the Chats tab (see `lib/ui/home/home_screen.dart`).
///
/// Pure: given a status string (and an optional tap callback for the
/// failed-retry affordance), this renders exactly one [Icon] with no
/// provider/BuildContext dependencies beyond [Theme] -- easy to
/// widget-test in isolation, one status at a time.
///
/// `'received'` (an incoming message) has no meaningful "delivery" concept
/// from the recipient's own point of view, so callers are expected not to
/// render a [DeliveryTick] next to incoming messages at all; if one ever
/// is (e.g. a future status this widget doesn't yet know), an empty
/// same-sized box is rendered rather than guessing.
class DeliveryTick extends StatelessWidget {
  const DeliveryTick({
    super.key,
    required this.status,
    this.onRetry,
    this.size = 14,
  });

  /// The `Message.status` this tick reflects.
  final String status;

  /// Tapped when [status] is `'failed'`. Currently a stub the caller may
  /// leave `null` -- TODO(retry): wire this to an actual `ChatService`
  /// resend once a retry flow exists; for now this only renders the failed
  /// state and, if provided, reports the tap.
  final VoidCallback? onRetry;

  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    switch (status) {
      case 'sending':
        return Icon(
          key: const Key('delivery-tick-sending'),
          Icons.schedule,
          size: size,
          color: colorScheme.onSurfaceVariant,
        );
      case 'sent':
        return Icon(
          key: const Key('delivery-tick-sent'),
          Icons.check,
          size: size,
          color: colorScheme.onSurfaceVariant,
        );
      case 'delivered':
        return Icon(
          key: const Key('delivery-tick-delivered'),
          Icons.done_all,
          size: size,
          color: colorScheme.primary,
        );
      case 'failed':
        return InkWell(
          key: const Key('delivery-tick-failed'),
          onTap: onRetry,
          customBorder: const CircleBorder(),
          child: Icon(
            Icons.error_outline,
            size: size,
            color: colorScheme.error,
          ),
        );
      default:
        return SizedBox(
          key: const Key('delivery-tick-unknown'),
          width: size,
          height: size,
        );
    }
  }
}
