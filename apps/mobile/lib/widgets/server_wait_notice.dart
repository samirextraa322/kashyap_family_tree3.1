import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/server_wait.dart';
import '../theme/app_theme.dart';

/// Sits above the page without moving saved content or blocking navigation.
class ServerWaitNotice extends StatelessWidget {
  const ServerWaitNotice({super.key, required this.wait, required this.child});
  final ServerWait wait;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: child),
        ValueListenableBuilder<bool>(
          valueListenable: wait.slow,
          builder: (context, slow, _) => slow
              ? Positioned(
                  left: 16,
                  right: 16,
                  // Above the floating bar of the five main pages.
                  bottom: 96,
                  child: IgnorePointer(
                    child: SafeArea(
                      child: Material(
                        // Lighter than the page, so it is seen on a dark page too.
                        color: context.colors.raised,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: ValueListenableBuilder<bool>(
                            valueListenable: wait.fuller,
                            builder: (context, full, _) => Semantics(liveRegion: true, child: Text(
                              full
                                  ? context.launchText(
                                      ne: 'अलि समय लाग्दैछ, एक मिनेटसम्म लाग्न सक्छ। एप खुलै राख्नुहोस्।',
                                      en: 'This can take up to a minute. Please keep the app open.',
                                    )
                                  : context.launchText(
                                      ne: 'अलि समय लाग्दै छ। अझै प्रयास गर्दै छौँ।',
                                      en: 'Taking a little longer. Still trying.',
                                    ),
                              style: Theme.of(context).textTheme.bodyMedium,
                              textAlign: TextAlign.center,
                            )),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ]);
}
