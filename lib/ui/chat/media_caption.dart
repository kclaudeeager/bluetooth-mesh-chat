import 'package:flutter/material.dart';

/// Renders a media message's optional sender-authored caption (F8) beneath the
/// media content (file card / voice note / view-once stub). Renders nothing
/// when [caption] is null or blank, so callers can drop it in unconditionally.
///
/// Pass a per-message [key] (e.g. `Key('caption-<messageId>')`) when several
/// captions may coexist in the same list, so the element tree stays stable.
class MediaCaption extends StatelessWidget {
  const MediaCaption(this.caption, {super.key, this.color});

  final String? caption;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final text = caption?.trim();
    if (text == null || text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
      ),
    );
  }
}
