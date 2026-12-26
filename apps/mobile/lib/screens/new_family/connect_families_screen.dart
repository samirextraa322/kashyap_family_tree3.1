import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Screen 7: preview what two families will see before sending a connection
/// request through a marriage.
class ConnectFamiliesScreen extends StatefulWidget {
  const ConnectFamiliesScreen({
    super.key,
    this.info,
    this.isLoading = false,
    this.errorMessage,
    this.onAskToConnect,
    this.onWithdrawRequest,
    this.onRetry,
    this.onCancel,
    this.onBack,
  });

  final ConnectionRequestInfo? info;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onAskToConnect;
  final Future<void> Function()? onWithdrawRequest;
  final Future<void> Function()? onRetry;
  final VoidCallback? onCancel;
  final VoidCallback? onBack;

  @override
  State<ConnectFamiliesScreen> createState() => _ConnectFamiliesScreenState();
}

class _ConnectFamiliesScreenState extends State<ConnectFamiliesScreen> {
  bool _busy = false;
  bool _actionFailed = false;

  Future<void> _run(Future<void> Function()? action) async {
    if (_busy || action == null) return;
    setState(() {
      _busy = true;
      _actionFailed = false;
    });
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      setState(() => _actionFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final info = widget.info;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FamilyPageTopBar(
                title: copy(ne: 'परिवार जोड्नुहोस्', en: 'Connect families'),
                onBack: widget.onBack ?? widget.onCancel,
                backKey: const Key('connect-families-back'),
              ),
              const SizedBox(height: 20),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 3)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('connect-families-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('connect-families-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null)
                HeritageEmpty(
                  key: const Key('connect-families-empty'),
                  icon: Icons.family_restroom_outlined,
                  message: copy(
                    ne: 'दुई परिवार जोड्न पहिला जीवनसाथीको विवरण थप्नुहोस्।',
                    en: 'Add the spouse first to connect two families.',
                  ),
                )
              else ...[
                _FamilyBridgeCard(info: info),
                const SizedBox(height: 22),
                Semantics(
                  header: true,
                  child: Text(
                    copy(
                      ne: 'दुवैतिरबाट के देखिनेछ',
                      en: 'What each side will see',
                    ),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 12),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            FamilyIconCircle(
                              child: Icon(
                                Icons.visibility_outlined,
                                size: 22,
                                color: colors.accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'सुरुमा नजिकका परिवारजन मात्र',
                                  en: 'Only close family at first',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _CheckItem(
                          text: copy(
                            ne: 'जीवनसाथी (${info.firstPersonName} वा ${info.secondPersonName})',
                            en: 'The spouse (${info.firstPersonName} or ${info.secondPersonName})',
                          ),
                        ),
                        const SizedBox(height: 10),
                        _CheckItem(
                          text: copy(
                            ne: 'जीवनसाथीका आमाबुबा',
                            en: "The spouse's parents",
                          ),
                        ),
                        const SizedBox(height: 10),
                        _CheckItem(
                          text: copy(
                            ne: 'जीवनसाथीका दाजुभाइ र दिदीबहिनी',
                            en: "The spouse's brothers and sisters",
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            FamilyIconCircle(
                              child: Icon(
                                Icons.visibility_off_outlined,
                                size: 22,
                                color: colors.muted,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'अरू केही साझा हुनेछैन',
                                  en: 'Nothing else is shared',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          copy(
                            ne: 'अन्य आफन्त, पोस्ट, कार्यक्रम र कुराकानी आ-आफ्नै परिवारभित्र निजी रहनेछन्।',
                            en: 'Other relatives, posts, events, and chats stay inside each family until they choose to open more.',
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FamilyInfoNote(
                  glyph: AppGlyph.bell,
                  text: copy(
                    ne: 'पहिला ${info.firstPersonName} र ${info.secondPersonName}ले सहमति दिनुहुन्छ। त्यसपछि दुवै परिवारका व्यवस्थापकलाई खबर जानेछ र आपत्ति जनाउन सक्नुहुनेछ।',
                    en: '${info.firstPersonName} and ${info.secondPersonName} say yes first. Then both family admins get a notice and can object.',
                  ),
                ),
                if (_actionFailed) ...[
                  const SizedBox(height: 16),
                  FamilyErrorCard(
                    key: const Key('connect-families-action-error'),
                    message: copy(
                      ne: 'अनुरोध पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Request was not sent. Please try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('connect-families-action-retry'),
                    onRetry: info.isPending
                        ? (widget.onWithdrawRequest == null
                            ? null
                            : () => _run(widget.onWithdrawRequest))
                        : (widget.onAskToConnect == null
                            ? null
                            : () => _run(widget.onAskToConnect)),
                  ),
                ],
                const SizedBox(height: 24),
                if (info.isPending) ...[
                  Center(
                    child: SoftPill(
                      copy(
                        ne: '${info.firstPersonName} र ${info.secondPersonName}को सहमतिको प्रतीक्षामा',
                        en: 'Waiting for ${info.firstPersonName} and ${info.secondPersonName} to say yes',
                      ),
                      background: colors.softPeach,
                      foreground: colors.accent,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FamilyTertiaryButton(
                    buttonKey: const Key('connect-families-withdraw'),
                    foreground: colors.accent,
                    label: copy(
                      ne: 'अनुरोध फिर्ता लिनुहोस्',
                      en: 'Withdraw request',
                    ),
                    onPressed: _busy || widget.onWithdrawRequest == null
                        ? null
                        : () => _run(widget.onWithdrawRequest),
                  ),
                ] else ...[
                  FamilyPrimaryButton(
                    buttonKey: const Key('connect-families-ask'),
                    label: copy(
                      ne: 'जोड्न अनुरोध पठाउनुहोस्',
                      en: 'Ask to connect',
                    ),
                    onPressed: _busy || widget.onAskToConnect == null
                        ? null
                        : () => _run(widget.onAskToConnect),
                  ),
                  const SizedBox(height: 6),
                  FamilyTertiaryButton(
                    buttonKey: const Key('connect-families-cancel'),
                    label: copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                    onPressed: _busy ? null : widget.onCancel,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FamilyBridgeCard extends StatelessWidget {
  const _FamilyBridgeCard({required this.info});

  final ConnectionRequestInfo info;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    Widget side(String familyName) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HeritageAvatar(name: familyName, size: 52),
            const SizedBox(height: 8),
            Text(
              familyName,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        );

    final linkMark = FamilyIconCircle(
      size: 40,
      background: colors.raised,
      child: FamilyLinkGlyph(color: colors.accent, size: 18),
    );

    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (large) ...[
              side(info.firstFamilyName),
              const SizedBox(height: 10),
              Center(child: linkMark),
              const SizedBox(height: 10),
              side(info.secondFamilyName),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: side(info.firstFamilyName)),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _DottedConnector(color: colors.fieldOutline),
                        linkMark,
                        _DottedConnector(color: colors.fieldOutline),
                      ],
                    ),
                  ),
                  Expanded(child: side(info.secondFamilyName)),
                ],
              ),
            const SizedBox(height: 14),
            Text(
              copy(
                ne: '${info.firstPersonName} र ${info.secondPersonName}को विवाहको माध्यमबाट',
                en: 'Through the marriage of ${info.firstPersonName} and ${info.secondPersonName}',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _DottedConnector extends StatelessWidget {
  const _DottedConnector({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          width: 24,
          height: 4,
          child: CustomPaint(painter: _DotsPainter(color)),
        ),
      );
}

class _DotsPainter extends CustomPainter {
  const _DotsPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    for (var x = 4.0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, y), Offset(x + 2, y), paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter oldDelegate) => oldDelegate.color != color;
}

class _CheckItem extends StatelessWidget {
  const _CheckItem({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: AppIcon(AppGlyph.check, size: 18, color: colors.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
          ),
        ),
      ],
    );
  }
}
