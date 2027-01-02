import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_error.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';
import '../../services/distant_join.dart' show aloneNoticeEn, aloneNoticeNe;
import 'family_page_parts.dart';
import 'family_pages_models.dart';
import '../../widgets/look/app_icon.dart';

/// Screen 17: second confirmation where a closer relative confirms a distant
/// relative before that person joins the tree spot.
class SecondYesScreen extends StatefulWidget {
  const SecondYesScreen({
    super.key,
    this.info,
    this.isLoading = false,
    this.errorMessage,
    this.onConfirmYes,
    this.onSomeoneElse,
    this.onNotSure,
    this.onRetry,
    this.onBack,
  });

  final SecondYesInfo? info;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onConfirmYes;
  final Future<void> Function()? onSomeoneElse;
  final Future<void> Function()? onNotSure;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<SecondYesScreen> createState() => _SecondYesScreenState();
}

class _SecondYesScreenState extends State<SecondYesScreen> {
  bool _busy = false;
  String? _actionError;
  Future<void> Function()? _lastAction;

  Future<void> _run(Future<void> Function()? action) async {
    if (_busy || action == null) return;
    _lastAction = action;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      setState(() => _actionError = friendlyError(error, nepali: context.usesNepali));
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

    final title = info == null
        ? copy(ne: 'पुष्टि गर्नुहोस्', en: 'Confirm relative')
        : copy(
            ne: 'के यो ${info.personName} हुन्?',
            en: 'Is this ${info.personName}?',
          );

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
                title: title,
                badge: copy(ne: 'पुष्टि', en: 'Confirm'),
                onBack: widget.onBack,
                backKey: const Key('second-yes-back'),
              ),
              const SizedBox(height: 12),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 2)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('second-yes-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('second-yes-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null)
                HeritageEmpty(
                  key: const Key('second-yes-empty'),
                  icon: AppGlyph.shield,
                  message: copy(
                    ne: 'अहिले कुनै टाढाका आफन्त पुष्टि हुन बाँकी छैनन्।',
                    en: 'No distant relatives are waiting for confirmation right now.',
                  ),
                )
              else if (info.alreadyAnswered)
                HeritageEmpty(
                  key: const Key('second-yes-answered'),
                  icon: AppGlyph.done,
                  message: copy(
                    ne: 'अर्का आफन्तले यस अनुरोधको जवाफ दिइसक्नुभएको छ।',
                    en: 'Another relative already answered this request.',
                  ),
                )
              else if (info.isExpired)
                HeritageEmpty(
                  key: const Key('second-yes-expired'),
                  icon: AppGlyph.info,
                  message: copy(
                    ne: 'यो QR निम्ताको म्याद सकियो। ${info.inviterName}लाई नयाँ निम्ता पठाउन भन्नुहोस्।',
                    en: 'This QR invite expired. Ask ${info.inviterName} to send a fresh invite.',
                  ),
                )
              else ...[
                Text(
                  copy(
                    ne: 'टाढाको आफन्त पक्का गर्न नजिकको आफन्तको सहमति चाहिन्छ।',
                    en: 'A closer relative must confirm a distant relative.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 18),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        HeritageAvatar(name: info.personName, size: 58),
                        const SizedBox(height: 12),
                        Text(
                          info.personName,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall,
                        ),
                        if (cleanTextOrNull(info.fatherName) != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            copy(
                              ne: 'बुबा: ${info.fatherName}',
                              en: 'Father: ${info.fatherName}',
                            ),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (_placeAndFamilyLine(info) != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            _placeAndFamilyLine(info)!,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        if (info.pathSteps.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _PathStrip(steps: info.pathSteps),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  margin: EdgeInsets.zero,
                  color: colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FamilyIconCircle(
                          size: 40,
                          background: colors.raised,
                          child: info.isViaQr
                              ? FamilyQrGlyph(color: colors.accent, size: 19)
                              : AppIcon(
                                  AppGlyph.mail,
                                  size: 19,
                                  color: colors.accent,
                                ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                copy(
                                  ne: 'निम्ता पठाउने: ${info.inviterName}',
                                  en: 'Invited by: ${info.inviterName}',
                                ),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                info.isViaQr
                                    ? copy(
                                        ne: '${info.inviterName}ले ${info.personName}को लागि QR कोडबाट निम्ता पठाउनुभयो। ${info.personName}ले "यो मै हुँ" भनिसक्नुभएको छ।',
                                        en: '${info.inviterName} sent a QR invite for ${info.personName}. ${info.personName} already said "This is me".',
                                      )
                                    : copy(
                                        ne: '${info.inviterName}ले ${info.personName}को लागि निम्ता पठाउनुभयो। ${info.personName}ले "यो मै हुँ" भनिसक्नुभएको छ।',
                                        en: '${info.inviterName} sent an invite for ${info.personName}. ${info.personName} already said "This is me".',
                                      ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FamilyInfoNote(
                  icon: AppGlyph.info,
                  text: copy(
                    ne: 'पक्का चिनेमा मात्र "हो, ${info.personName} हुन्" थिच्नुहोस्। गलत व्यक्ति भए रोक्न सकिन्छ।',
                    en: 'Tap "Yes, this is ${info.personName}" only when sure. If wrong, you can stop it.',
                  ),
                ),
                if (_actionError != null) ...[
                  const SizedBox(height: 16),
                  FamilyErrorCard(
                    key: const Key('second-yes-action-error'),
                    message: _actionError!,
                    busy: _busy,
                    retryKey: const Key('second-yes-action-retry'),
                    onRetry: _lastAction == null
                        ? null
                        : () => _run(_lastAction),
                  ),
                ],
                if (info.alone) ...[
                  const SizedBox(height: 14),
                  FamilyInfoNote(
                    key: const Key('second-yes-alone'),
                    icon: AppGlyph.info,
                    text: copy(ne: aloneNoticeNe, en: aloneNoticeEn),
                  ),
                ],
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('second-yes-confirm'),
                  label: copy(
                    ne: 'हो, ${info.personName} हुन्',
                    en: 'Yes, this is ${info.personName}',
                  ),
                  onPressed: _busy || widget.onConfirmYes == null
                      ? null
                      : () => _run(widget.onConfirmYes),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('second-yes-someone-else'),
                  refusal: true,
                  label: copy(
                    ne: 'होइनन्, अर्कै व्यक्ति हुन्',
                    en: 'No, this is someone else',
                  ),
                  onPressed: _busy || widget.onSomeoneElse == null
                      ? null
                      : () => _run(widget.onSomeoneElse),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('second-yes-not-sure'),
                  background: colors.field,
                  foreground: colors.muted,
                  label: copy(ne: 'मलाई पक्का छैन', en: 'I am not sure'),
                  onPressed: _busy || widget.onNotSure == null
                      ? null
                      : () => _run(widget.onNotSure),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String? _placeAndFamilyLine(SecondYesInfo info) {
    final parts = [
      if (cleanTextOrNull(info.place) != null) info.place!.trim(),
      if (cleanTextOrNull(info.familyName) != null) info.familyName!.trim(),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

class _PathStrip extends StatelessWidget {
  const _PathStrip({required this.steps});

  final List<RelationPathStep> steps;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final unknownLabel = copy(ne: 'नाम थाहा छैन', en: 'Name not known');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0)
              Text(
                '›',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                ),
              ),
            Text(
              cleanTextOrNull(steps[i].name) ?? unknownLabel,
              style: theme.textTheme.bodySmall?.copyWith(
                color: steps[i].isTarget
                    ? colors.accent
                    : cleanTextOrNull(steps[i].name) == null
                        ? colors.muted
                        : colors.text,
                fontWeight:
                    steps[i].isTarget ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
