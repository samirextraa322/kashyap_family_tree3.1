import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import 'header_metrics.dart';
import 'opening.dart';

/// The app's small rounded emblem used in main-tab headers.
///
/// Always hidden from screen readers as decoration, except [AppLogo.brand]
/// (used on Home), which lets the word "Bansaj" / "वंशज" be read once.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = HeaderMetrics.logo}) : showWordmark = false;

  const AppLogo.brand({super.key, this.size = HeaderMetrics.brandLogo})
      : showWordmark = true;

  static const asset = 'assets/heritage/app_icon.png';

  final double size;
  final bool showWordmark;

  Widget _mark(BuildContext context) {
    final radius = size * 0.3;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: context.colors.shadow.withValues(alpha: 0.18),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Image.asset(
            asset,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * ratio).ceil(),
            gaplessPlayback: true,
            excludeFromSemantics: true,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mark = _mark(context);
    if (!showWordmark) return mark;
    return SizedBox(
        height: HeaderMetrics.firstLine,
        child: Row(
          key: const Key('home-brand'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            OpeningHomeTarget(child: mark),
            const SizedBox(width: HeaderMetrics.gap),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  context.launchText(ne: 'वंशज', en: 'Bansaj'),
                  key: const Key('home-brand-word'),
                  maxLines: 1,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontSize: MediaQuery.textScalerOf(context).scale(10) > 12
                            ? 21
                            : HeaderMetrics.brandTitle,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.1,
                        height: 1.15,
                        color: context.colors.accent,
                      ),
                ),
              ),
            ),
          ],
        ));
  }
}
