import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';

/// Asks for a short reason and returns the trimmed text, or null if cancelled.
Future<String?> askContentReportReason(
  BuildContext context, {
  required String titleNe,
  required String titleEn,
  required String hintNe,
  required String hintEn,
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => _ContentReportDialog(
      titleNe: titleNe,
      titleEn: titleEn,
      hintNe: hintNe,
      hintEn: hintEn,
    ),
  );
}

class _ContentReportDialog extends StatefulWidget {
  const _ContentReportDialog({
    required this.titleNe,
    required this.titleEn,
    required this.hintNe,
    required this.hintEn,
  });

  final String titleNe;
  final String titleEn;
  final String hintNe;
  final String hintEn;

  @override
  State<_ContentReportDialog> createState() => _ContentReportDialogState();
}

class _ContentReportDialogState extends State<_ContentReportDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final valid = _controller.text.trim().length >= 5;
    return AlertDialog(
      scrollable: true,
      title: Text(copy(ne: widget.titleNe, en: widget.titleEn)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(copy(ne: widget.hintNe, en: widget.hintEn)),
          const SizedBox(height: 12),
          TextField(
            key: const Key('content-report-reason'),
            controller: _controller,
            maxLength: 1000,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: copy(ne: 'रिपोर्टको कारण', en: 'Reason'),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(copy(ne: 'रद्द', en: 'Cancel')),
        ),
        FilledButton(
          key: const Key('content-report-submit'),
          onPressed: valid
              ? () => Navigator.of(context).pop(_controller.text.trim())
              : null,
          child: Text(copy(ne: 'पठाउनुहोस्', en: 'Send report')),
        ),
      ],
    );
  }
}
