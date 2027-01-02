import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';

/// Asks before unsent words are lost. True means throw them away.
Future<bool> askToThrowAway(BuildContext context) async {
  final copy = context.launchText;
  final leave = await showDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      scrollable: true,
      title: Text(copy(ne: 'लेखेको कुरा हटाउने?', en: 'Throw this away?')),
      content: Text(copy(
          ne: 'तपाईंले लेखेको कुरा पठाइएको छैन।',
          en: 'What you wrote has not been sent.')),
      actions: [
        TextButton(style: context.refusal, 
            onPressed: () => Navigator.pop(context, true),
            child: Text(copy(ne: 'हटाउनुहोस्', en: 'Throw away'))),
        FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(copy(ne: 'लेख्दै गर्नुहोस्', en: 'Keep writing'))),
      ],
    ),
  );
  return leave == true;
}

/// Back asks first while [typed] says something would be lost.
class AskBeforeThrowingAway extends StatelessWidget {
  const AskBeforeThrowingAway(
      {super.key, required this.typed, required this.child});

  final bool Function() typed;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) async {
          if (popped) return;
          if (typed() && !await askToThrowAway(context)) return;
          if (context.mounted) Navigator.pop(context);
        },
        child: child,
      );
}
