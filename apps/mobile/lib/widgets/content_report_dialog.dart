import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'look/app_icon.dart';

/// Why something is reported: the kind, and the words the admins read.
typedef ReportReason = ({String category, String reason});

/// The server refuses fewer letters than this.
const minReasonLetters = 5;

/// Said while a button waits for words.
String reasonTooShort(BuildContext context) => context.launchText(
    ne: 'कम्तीमा ५ अक्षर लेख्नुहोस्।', en: 'Write at least 5 letters.');

/// The words sent are in English, because the admin portal is.
const _ready = <(String, String, String, String)>[
  ('SPAM', 'Spam or advertising', 'विज्ञापन वा अनावश्यक कुरा', 'Spam or advertising'),
  ('ABUSE', 'Hurtful or rude', 'मन दुखाउने वा अपमानजनक', 'Hurtful or rude'),
  ('PRIVACY', 'Shows something private', 'निजी कुरा देखाइएको', 'Shows something private'),
];

/// Asks for a reason, ready-made or in own words; null if cancelled.
Future<String?> askContentReportReason(
  BuildContext context, {
  required String titleNe,
  required String titleEn,
  required String hintNe,
  required String hintEn,
}) async =>
    (await askReport(context,
            titleNe: titleNe, titleEn: titleEn, hintNe: hintNe, hintEn: hintEn))
        ?.reason;

/// Like [askContentReportReason], with the kind of reason beside the words.
Future<ReportReason?> askReport(
  BuildContext context, {
  required String titleNe,
  required String titleEn,
  String hintNe = 'व्यवस्थापकले यो हेर्नुहुनेछ। लेख्ने व्यक्तिलाई तपाईंको नाम भनिँदैन।',
  String hintEn =
      'An admin will look at it. The writer is not told who reported it.',
}) {
  return showDialog<ReportReason>(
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
  static const _other = 'OTHER';
  final _controller = TextEditingController();
  String? _chosen;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _choice(String code, String label) {
    final chosen = _chosen == code;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: chosen,
      child: ListTile(
        key: ValueKey('content-report-$code'),
        contentPadding: EdgeInsets.zero,
        horizontalTitleGap: 8,
        leading: AppIcon(
          chosen ? AppGlyph.ringChosen : AppGlyph.ring,
          color: chosen ? context.colors.accent : context.colors.muted,
        ),
        title: Text(label),
        onTap: () => setState(() => _chosen = code),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final words = _controller.text.trim();
    final ready = _ready.where((entry) => entry.$1 == _chosen).firstOrNull;
    final missing = _chosen == null
        ? copy(ne: 'एउटा कारण छान्नुहोस्।', en: 'Choose a reason.')
        : ready == null && words.length < minReasonLetters
            ? reasonTooShort(context)
            : null;
    return AppDialog(
      scrollable: true,
      title: Text(copy(ne: widget.titleNe, en: widget.titleEn)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(copy(ne: widget.hintNe, en: widget.hintEn)),
          const SizedBox(height: 8),
          for (final (code, _, ne, en) in _ready)
            _choice(code, copy(ne: ne, en: en)),
          _choice(_other, copy(ne: 'अरू केही', en: 'Something else')),
          if (_chosen == _other)
            TextField(
              key: const Key('content-report-reason'),
              controller: _controller,
              autofocus: true,
              maxLength: 1000,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: copy(ne: 'के भयो?', en: 'What is wrong?'),
              ),
              onChanged: (_) => setState(() {}),
            ),
          if (missing != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(missing,
                  key: const Key('content-report-missing'),
                  style: Theme.of(context).textTheme.bodySmall),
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
          onPressed: missing == null
              ? () => Navigator.of(context).pop((
                    category: _chosen!,
                    reason: ready?.$2 ?? words,
                  ))
              : null,
          child: Text(copy(ne: 'पठाउनुहोस्', en: 'Send report')),
        ),
      ],
    );
  }
}
