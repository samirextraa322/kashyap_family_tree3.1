import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';

/// Screen 1 of the new-family flow: choose between accepting an invitation or
/// starting a new family tree.
class StartChoiceScreen extends StatelessWidget {
  const StartChoiceScreen({
    super.key,
    required this.onInvited,
    required this.onStartNew,
    this.onChangeLanguage,
    this.onLater,
    this.isOffline = false,
  });

  /// Somebody who only wants to look around can.
  final VoidCallback? onLater;

  final VoidCallback onInvited;
  final VoidCallback onStartNew;
  final VoidCallback? onChangeLanguage;
  final bool isOffline;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 21;
    final bottomInset = pageInsets(context, const EdgeInsets.only(bottom: 24));

    return Scaffold(
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(bottom: bottomInset.bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.accent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: AppIcon(
                          AppGlyph.tree,
                          size: 22,
                          color: colors.background,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          copy(ne: 'वंशज', en: 'Bansaj'),
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text(
                      copy(
                        ne: 'तपाईं कहाँबाट सुरु गर्न चाहनुहुन्छ?',
                        en: 'Where would you like to begin?',
                      ),
                      style: largeText
                          ? theme.textTheme.headlineMedium
                          : theme.textTheme.headlineLarge,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    copy(
                      ne: 'यहाँ सबै परिवारको स्वागत छ। पहिले सुरु भएको वृक्षमा जोडिनुहोस् वा आफ्नै सुरु गर्नुहोस्।',
                      en: 'Every family is welcome here. Join a tree someone began, or start your own today.',
                    ),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!largeText) ...[
                    const SizedBox(height: 8),
                    _DiamondDivider(color: colors.accent),
                    const SizedBox(height: 20),
                  ] else
                    const SizedBox(height: 12),
                  if (isOffline) ...[
                    Semantics(
                      liveRegion: true,
                      child: SoftCard(
                        key: const Key('start-choice-offline'),
                        margin: EdgeInsets.zero,
                        color: colors.softPeach,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.wifi_off,
                                  size: 20,
                                  color: colors.accent,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  copy(
                                    ne: 'अहिले इन्टरनेट छैन। जोडिएपछि फेरि प्रयास गर्नुहोस्।',
                                    en: 'No connection right now. Try again when you are back online.',
                                  ),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.text,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  _ChoiceCard(
                    key: const Key('start-choice-invited'),
                    glyph: AppGlyph.mail,
                    title: copy(
                      ne: 'मेरो परिवारले निम्तो पठाएको छ',
                      en: 'My family invited me',
                    ),
                    body: copy(
                      ne: 'मसँग आफन्तले पठाएको लिंक, कोड वा क्यूआर कोड छ।',
                      en: 'I have a link, a family code, or a QR code from a relative.',
                    ),
                    onTap: onInvited,
                  ),
                  const SizedBox(height: 14),
                  _ChoiceCard(
                    key: const Key('start-choice-new'),
                    glyph: AppGlyph.tree,
                    title: copy(
                      ne: 'मेरो परिवारको वृक्ष सुरु गर्नुहोस्',
                      en: "Start my family's tree",
                    ),
                    body: copy(
                      ne: 'आफैंबाट सुरु गरेर नजिकका परिवारजन एक-एक गरी थप्नुहोस्।',
                      en: 'Begin with yourself and add your close family one by one.',
                    ),
                    onTap: onStartNew,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: AppIcon(
                          AppGlyph.lock,
                          size: 18,
                          color: colors.muted,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          copy(
                            ne: 'यो सुरुदेखि नै निजी रहन्छ। तपाईंले स्वीकार गरेका व्यक्तिले मात्र देख्न सक्नेछन्।',
                            en: 'Private by default. Only people you welcome can see your family.',
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  if (onLater != null) ...[
                    const SizedBox(height: 16),
                    TextButton(
                      key: const Key('start-choice-later'),
                      style: TextButton.styleFrom(
                        foregroundColor: colors.muted,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: onLater,
                      child: Text(copy(ne: 'पछि', en: 'Later')),
                    ),
                  ],
                  if (onChangeLanguage != null) ...[
                    const SizedBox(height: 24),
                    Center(
                      child: OutlinedButton.icon(
                        key: const Key('start-choice-language'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: colors.stone,
                          foregroundColor: colors.text,
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                        ),
                        onPressed: onChangeLanguage,
                        icon: Icon(
                          Icons.language,
                          size: 20,
                          color: colors.text,
                        ),
                        label: Text(
                          copy(
                            ne: 'भाषा बदल्नुहोस्',
                            en: 'Change language',
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    super.key,
    required this.glyph,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final AppGlyph glyph;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 21;

    return Semantics(
      button: true,
      label: '$title. $body',
      excludeSemantics: true,
      child: SoftCard(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 88),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (!largeText) ...[
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: colors.raised,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: AppIcon(glyph, size: 24, color: colors.accent),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.text,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          body,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppIcon(AppGlyph.next, size: 20, color: colors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle three-diamond horizontal accent echoed from the approved mockup.
class _DiamondDivider extends StatelessWidget {
  const _DiamondDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: 12,
          width: double.infinity,
          child: CustomPaint(painter: _DiamondDividerPainter(color)),
        ),
      );
}

class _DiamondDividerPainter extends CustomPainter {
  const _DiamondDividerPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final cx = size.width / 2;
    final linePaint = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    canvas.drawLine(Offset(cx - 56, cy), Offset(cx - 22, cy), linePaint);
    canvas.drawLine(Offset(cx + 22, cy), Offset(cx + 56, cy), linePaint);

    void diamond(double x, double r, {bool filled = false}) {
      final path = Path()
        ..moveTo(x, cy - r)
        ..lineTo(x + r, cy)
        ..lineTo(x, cy + r)
        ..lineTo(x - r, cy)
        ..close();
      final paint = Paint()
        ..color = color.withValues(alpha: filled ? 0.55 : 0.32)
        ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 1.1;
      canvas.drawPath(path, paint);
    }

    diamond(cx - 12, 3);
    diamond(cx, 4, filled: true);
    diamond(cx + 12, 3);
  }

  @override
  bool shouldRepaint(_DiamondDividerPainter oldDelegate) =>
      oldDelegate.color != color;
}
