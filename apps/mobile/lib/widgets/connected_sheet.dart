import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';

/// Two relatives have just been joined: both faces on one gold line.
Future<void> showConnected(BuildContext context,
    {required Widget me, required Widget other, required String name}) {
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) {
      final copy = sheet.launchText;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    me,
                    Container(width: 48, height: 2, color: AppTheme.gold),
                    other,
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Semantics(
                liveRegion: true,
                child: Text(
                  copy(
                      ne: 'तपाईं र $name अब जोडिनुभयो।',
                      en: 'You and $name are now connected.'),
                  key: const Key('connected-words'),
                  textAlign: TextAlign.center,
                  style: Theme.of(sheet).textTheme.headlineSmall,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('connected-done'),
                onPressed: () => Navigator.pop(sheet),
                child: Text(copy(ne: 'ठीक छ', en: 'Done')),
              ),
            ],
          ),
        ),
      );
    },
  );
}
