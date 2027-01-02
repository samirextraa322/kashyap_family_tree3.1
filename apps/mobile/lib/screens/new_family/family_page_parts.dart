import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';

/// Returns a trimmed value, or null when [value] is null or blank.
String? cleanTextOrNull(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

/// True when the phone's text setting asks for noticeably larger words.
bool usesLargeFamilyText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) > 20;

/// Shared top bar for the family connection and place screens: circular 48x48
/// back button, title, and an optional short pill that wraps under the title
/// on narrow screens or at large text sizes.
class FamilyPageTopBar extends StatelessWidget {
  const FamilyPageTopBar({
    super.key,
    required this.title,
    this.onBack,
    this.badge,
    this.trailing,
    this.backKey,
  });

  final String title;
  final VoidCallback? onBack;
  final String? badge;
  final Widget? trailing;
  final Key? backKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);
    final backButton = onBack == null
        ? null
        : IconButton(
            key: backKey,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            style: IconButton.styleFrom(
              backgroundColor: colors.stone,
              foregroundColor: colors.text,
              minimumSize: const Size(48, 48),
            ),
            onPressed: onBack,
            icon: Semantics(
              label: MaterialLocalizations.of(context).backButtonTooltip,
              child: AppIcon(
                AppGlyph.back,
                size: 24,
                color: colors.text,
              ),
            ),
          );

    final badgeWidget = badge == null
        ? null
        : SoftPill(
            badge!,
            background: colors.stone,
            foreground: colors.text,
          );

    final titleWidget = Semantics(
      header: true,
      child: Text(
        title,
        style: theme.textTheme.headlineSmall,
      ),
    );

    if (large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (backButton != null || badgeWidget != null || trailing != null)
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (backButton != null) backButton,
                if (badgeWidget != null) badgeWidget,
                if (trailing != null) trailing!,
              ],
            ),
          if (backButton != null || badgeWidget != null || trailing != null)
            const SizedBox(height: 8),
          titleWidget,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (backButton != null) ...[
          backButton,
          const SizedBox(width: 12),
        ],
        Expanded(child: titleWidget),
        if (badgeWidget != null) ...[
          const SizedBox(width: 8),
          badgeWidget,
        ],
        if (trailing != null) ...[
          const SizedBox(width: 8),
          trailing!,
        ],
      ],
    );
  }
}

/// Soft circular icon plate used inside cards.
class FamilyIconCircle extends StatelessWidget {
  const FamilyIconCircle({
    super.key,
    required this.child,
    this.size = 44,
    this.background,
  });

  final Widget child;
  final double size;
  final Color? background;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: background ?? context.colors.raised,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: child,
      );
}

/// Quiet helper note with a slim outline icon beside readable text.
class FamilyInfoNote extends StatelessWidget {
  const FamilyInfoNote({
    super.key,
    required this.text,
    this.glyph,
    this.icon,
  });

  final String text;
  final AppGlyph? glyph;
  final AppGlyph? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: glyph != null
              ? AppIcon(glyph!, size: 18, color: colors.muted)
              : AppIcon(
                  icon ?? AppGlyph.info,
                  size: 18,
                  color: colors.muted,
                ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// Calm inline error card with a retry button (at least 48 tall).
class FamilyErrorCard extends StatelessWidget {
  const FamilyErrorCard({
    super.key,
    required this.message,
    this.onRetry,
    this.retryKey,
    this.busy = false,
  });

  final String message;
  final VoidCallback? onRetry;
  final Key? retryKey;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: SoftCard(
        margin: EdgeInsets.zero,
        color: colors.softPeach,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AppIcon(
                      AppGlyph.warning,
                      size: 20,
                      color: colors.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.text,
                      ),
                    ),
                  ),
                ],
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 14),
                OutlinedButton(
                  key: retryKey,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: busy ? null : onRetry,
                  child: Text(
                    copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Quiet card-shaped loading state without a bare spinning wheel.
class FamilyLoadingBody extends StatelessWidget {
  const FamilyLoadingBody({
    super.key,
    this.cardCount = 2,
    this.showRows = false,
  });

  final int cardCount;
  final bool showRows;

  @override
  // Cut off at the bottom of a small page, never squeezed past it.
  Widget build(BuildContext context) => SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < cardCount; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            LoadingCard(height: i == 0 ? 148 : 116),
          ],
          if (showRows) ...[
            const SizedBox(height: 14),
            const LoadingRows(count: 3),
          ],
        ],
      ));
}

/// Soft dashed circle painter for unknown-person slots (no `Border.all`).
class FamilyDashedCirclePainter extends CustomPainter {
  const FamilyDashedCirclePainter({
    required this.color,
    required this.fillColor,
    this.strokeWidth = 1.7,
    this.dashes = 16,
  });

  final Color color;
  final Color fillColor;
  final double strokeWidth;
  final int dashes;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - strokeWidth;
    canvas.drawCircle(center, radius, Paint()..color = fillColor);

    final dashPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final step = (2 * math.pi) / dashes;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * step, step * 0.55, false, dashPaint);
    }
  }

  @override
  bool shouldRepaint(FamilyDashedCirclePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.dashes != dashes;
}

/// Soft solid ring painter used around the viewer and target avatars on
/// Screen 16 without adding card outlines.
class FamilyRingPainter extends CustomPainter {
  const FamilyRingPainter({
    required this.color,
    this.strokeWidth = 2.0,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero),
      (size.shortestSide - strokeWidth) / 2,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(FamilyRingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}

/// Slim outlined chain-link mark for Screen 7.
class FamilyLinkGlyph extends StatelessWidget {
  const FamilyLinkGlyph({
    super.key,
    required this.color,
    this.size = 20,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _LinkPainter(color)),
        ),
      );
}

class _LinkPainter extends CustomPainter {
  const _LinkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-math.pi / 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-4 * s, 0),
          width: 10 * s,
          height: 6.4 * s,
        ),
        Radius.circular(3.2 * s),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(4 * s, 0),
          width: 10 * s,
          height: 6.4 * s,
        ),
        Radius.circular(3.2 * s),
      ),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LinkPainter oldDelegate) => oldDelegate.color != color;
}

/// Slim outlined QR mark for Screen 17.
class FamilyQrGlyph extends StatelessWidget {
  const FamilyQrGlyph({
    super.key,
    required this.color,
    this.size = 20,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _QrPainter(color)),
        ),
      );
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    RRect box(double l, double t, double w, double h) =>
        RRect.fromRectAndRadius(
          Rect.fromLTWH(l * s, t * s, w * s, h * s),
          Radius.circular(1.5 * s),
        );

    canvas.drawRRect(box(4, 4, 6.5, 6.5), paint);
    canvas.drawRRect(box(13.5, 4, 6.5, 6.5), paint);
    canvas.drawRRect(box(4, 13.5, 6.5, 6.5), paint);
    canvas.drawLine(Offset(14 * s, 14 * s), Offset(16.5 * s, 14 * s), paint);
    canvas.drawLine(Offset(19.5 * s, 14 * s), Offset(19.5 * s, 17 * s), paint);
    canvas.drawLine(Offset(14 * s, 17.5 * s), Offset(16 * s, 17.5 * s), paint);
    canvas.drawLine(Offset(17.5 * s, 19.5 * s), Offset(20 * s, 19.5 * s), paint);
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.color != color;
}

/// Full-width primary action pill that keeps at least 54px height.
class FamilyPrimaryButton extends StatelessWidget {
  const FamilyPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.buttonKey,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? icon;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(54),
    );
    if (icon != null) {
      return FilledButton.icon(
        key: buttonKey,
        style: style,
        onPressed: onPressed,
        icon: icon!,
        label: Text(label, textAlign: TextAlign.center),
      );
    }
    return FilledButton(
      key: buttonKey,
      style: style,
      onPressed: onPressed,
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}

/// Full-width secondary soft pill button with no outline (at least 52px tall).
class FamilySecondaryButton extends StatelessWidget {
  const FamilySecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.buttonKey,
    this.background,
    this.foreground,
    this.icon,
    this.refusal = false,
  });

  /// The answer "no" to the button above it.
  final bool refusal;

  final String label;
  final VoidCallback? onPressed;
  final Key? buttonKey;
  final Color? background;
  final Color? foreground;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = refusal ? context.refusal.copyWith(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(52)),
    ) : FilledButton.styleFrom(
      backgroundColor: background ?? colors.stone,
      foregroundColor: foreground ?? colors.text,
      disabledBackgroundColor: colors.field,
      disabledForegroundColor: colors.muted,
      minimumSize: const Size.fromHeight(52),
    );
    if (icon != null) {
      return FilledButton.icon(
        key: buttonKey,
        style: style,
        onPressed: onPressed,
        icon: icon!,
        label: Text(label, textAlign: TextAlign.center),
      );
    }
    return FilledButton(
      key: buttonKey,
      style: style,
      onPressed: onPressed,
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}

/// Quiet tertiary full-width button (no outline around cards or buttons).
class FamilyTertiaryButton extends StatelessWidget {
  const FamilyTertiaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.buttonKey,
    this.foreground,
    this.refusal = false,
  });

  final bool refusal;

  final String label;
  final VoidCallback? onPressed;
  final Key? buttonKey;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return TextButton(
      key: buttonKey,
      style: refusal
          ? context.refusal.copyWith(
              minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)))
          : TextButton.styleFrom(
              foregroundColor: foreground ?? colors.muted,
              minimumSize: const Size.fromHeight(48),
            ),
      onPressed: onPressed,
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}
