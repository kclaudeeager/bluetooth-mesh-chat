import 'package:flutter/material.dart';

import '../../data/app_database.dart' hide Contact;
import '../widgets/delivery_tick.dart';

/// One chat message, aligned right (and in the theme's primary-ish
/// container color) for messages sent by this device ([isMine]), or left
/// (in a neutral surface color) for everything else -- the other party's
/// DMs, or anyone else's post in the Nearby broadcast channel.
///
/// Only MY messages show a [DeliveryTick] (an incoming/`'received'`
/// message has no "was this delivered" concept from the recipient's own
/// point of view).
class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.onRetry,
  });

  final Message message;
  final bool isMine;

  /// Forwarded to [DeliveryTick.onRetry] when [message] is mine and its
  /// status is `'failed'`.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bubbleColor = isMine
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHighest;
    final textColor = isMine
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisAlignment: isMine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.75,
            ),
            child: Column(
              crossAxisAlignment: isMine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Container(
                  key: Key('message-bubble-${message.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: bubbleColor,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    message.body ?? '',
                    style: TextStyle(color: textColor),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formatClockTime(message.createdAt),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      if (isMine) ...[
                        const SizedBox(width: 4),
                        DeliveryTick(status: message.status, onRetry: onRetry),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Formats [epochMillis] as a bare 24h `HH:mm` clock time (no date -- the
/// chat screen groups messages within one conversation, not across days),
/// using the device's local time zone.
String _formatClockTime(int epochMillis) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMillis);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
