import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Longest caption we store/send (F8). Enforced by the field's `maxLength`.
const int kMaxCaptionLength = 200;

/// What the user chose in a [PreSendMediaSheet] when they tapped Send.
class PreSendResult {
  /// Whether to send this attachment as view-once.
  final bool viewOnce;

  /// Trimmed caption, or null when the field was left empty.
  final String? caption;

  const PreSendResult({required this.viewOnce, this.caption});
}

/// F8 pre-send bottom sheet: after the user picks a file or snaps a photo, this
/// previews it and lets them (a) flip view-once per-send (pre-filled from the
/// Settings default, only when the mime supports it) and (b) add an optional
/// caption — before anything is actually sent. Returns a [PreSendResult] via
/// `Navigator.pop` on Send, or `null` when discarded/dismissed.
///
/// Deliberately plugin-free (takes already-read [bytes]) so it is widget-
/// testable without the file/image pickers.
class PreSendMediaSheet extends StatefulWidget {
  const PreSendMediaSheet({
    super.key,
    required this.bytes,
    required this.name,
    required this.mime,
    required this.canViewOnce,
    required this.defaultViewOnce,
  });

  final Uint8List bytes;
  final String name;
  final String mime;

  /// Whether view-once is even offered for this mime (images/video/pdf/audio).
  final bool canViewOnce;

  /// Initial state of the toggle (the Settings default), applied only when
  /// [canViewOnce].
  final bool defaultViewOnce;

  /// Shows the sheet modally and resolves to the chosen options, or `null` if
  /// the user discarded/dismissed it.
  static Future<PreSendResult?> show(
    BuildContext context, {
    required Uint8List bytes,
    required String name,
    required String mime,
    required bool canViewOnce,
    required bool defaultViewOnce,
  }) {
    return showModalBottomSheet<PreSendResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PreSendMediaSheet(
        bytes: bytes,
        name: name,
        mime: mime,
        canViewOnce: canViewOnce,
        defaultViewOnce: defaultViewOnce,
      ),
    );
  }

  @override
  State<PreSendMediaSheet> createState() => _PreSendMediaSheetState();
}

class _PreSendMediaSheetState extends State<PreSendMediaSheet> {
  late bool _viewOnce = widget.canViewOnce && widget.defaultViewOnce;
  final _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  bool get _isImage => widget.mime.startsWith('image/');

  void _send() {
    final text = _caption.text.trim();
    Navigator.of(context).pop(
      PreSendResult(viewOnce: _viewOnce, caption: text.isEmpty ? null : text),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Lift the sheet above the keyboard so the caption field stays visible.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isImage)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    widget.bytes,
                    key: const Key('pre-send-image-preview'),
                    height: 180,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => _fileTile(),
                  ),
                )
              else
                _fileTile(),
              const SizedBox(height: 8),
              if (widget.canViewOnce)
                SwitchListTile(
                  key: const Key('pre-send-view-once-toggle'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('View once'),
                  subtitle: const Text(
                    'Recipient can open it a single time, then it’s gone',
                  ),
                  value: _viewOnce,
                  onChanged: (v) => setState(() => _viewOnce = v),
                ),
              TextField(
                key: const Key('pre-send-caption-field'),
                controller: _caption,
                maxLength: kMaxCaptionLength,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.newline,
                decoration: const InputDecoration(
                  hintText: 'Add a caption…',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      key: const Key('pre-send-discard'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Discard'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('pre-send-send'),
                      onPressed: _send,
                      icon: const Icon(Icons.send),
                      label: const Text('Send'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fileTile() {
    return ListTile(
      key: const Key('pre-send-file-tile'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.insert_drive_file),
      title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${widget.bytes.length} bytes'),
    );
  }
}
