import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'family_page_parts.dart';
import 'family_pages_models.dart';

/// Screen 10: lets a family admin review two records that look like the same
/// person. Nullable names are never exposed or guessed — a null name is shown
/// as "someone in the other family".
class PossibleDuplicateScreen extends StatefulWidget {
  const PossibleDuplicateScreen({
    super.key,
    this.info,
    this.isLoading = false,
    this.errorMessage,
    this.onSamePerson,
    this.onDifferentPeople,
    this.onNotSure,
    this.onUndoLink,
    this.onRetry,
    this.onBack,
  });

  final PossibleDuplicateInfo? info;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function()? onSamePerson;
  final Future<void> Function()? onDifferentPeople;
  final Future<void> Function()? onNotSure;
  final Future<void> Function()? onUndoLink;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<PossibleDuplicateScreen> createState() =>
      _PossibleDuplicateScreenState();
}

class _PossibleDuplicateScreenState extends State<PossibleDuplicateScreen> {
  bool _busy = false;
  bool _actionFailed = false;
  bool _linked = false;
  Future<void> Function()? _lastRetry;

  Future<void> _run(
    Future<void> Function()? action, {
    bool marksLinked = false,
    bool clearsLinked = false,
  }) async {
    if (_busy || action == null) return;
    _lastRetry = () => _run(
          action,
          marksLinked: marksLinked,
          clearsLinked: clearsLinked,
        );
    setState(() {
      _busy = true;
      _actionFailed = false;
    });
    try {
      await action();
      if (!mounted) return;
      if (marksLinked) setState(() => _linked = true);
      if (clearsLinked) setState(() => _linked = false);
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
                title: copy(ne: 'एउटै व्यक्ति हो?', en: 'Same person?'),
                badge: copy(ne: 'व्यवस्थापक', en: 'Admin'),
                onBack: widget.onBack,
                backKey: const Key('possible-duplicate-back'),
              ),
              const SizedBox(height: 16),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 2)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('possible-duplicate-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('possible-duplicate-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null)
                HeritageEmpty(
                  key: const Key('possible-duplicate-empty'),
                  icon: AppGlyph.done,
                  message: copy(
                    ne: 'अहिले जाँच्न बाँकी केही छैन।',
                    en: 'Nothing to check right now. All possible duplicates are sorted.',
                  ),
                )
              else ...[
                Text(
                  copy(
                    ne: 'वंशज एपले आफैं जोड्दैन। यी दुई विवरण एउटै व्यक्तिका हुन् कि हेर्नुहोस्।',
                    en: 'Bansaj never links people on its own. Check if these two records are the same person.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 18),
                if (_linked) ...[
                  Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      key: const Key('possible-duplicate-linked'),
                      margin: EdgeInsets.zero,
                      color: colors.softPeach,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              copy(
                                ne: 'दुवै विवरण जोडिए। गलत भए पछि हटाउन सकिन्छ।',
                                en: 'These two records are linked. You can undo this if needed.',
                              ),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.text,
                              ),
                            ),
                            if (widget.onUndoLink != null) ...[
                              const SizedBox(height: 12),
                              FamilySecondaryButton(
                                buttonKey: const Key('possible-duplicate-undo'),
                                background: colors.raised,
                                foreground: colors.accent,
                                label: copy(
                                  ne: 'जोडिएको हटाउनुहोस्',
                                  en: 'Undo link',
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _run(
                                          widget.onUndoLink,
                                          clearsLinked: true,
                                        ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                _CandidateComparison(first: info.first, second: info.second),
                const SizedBox(height: 16),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          copy(
                            ne: 'किन एउटै जस्तो देखियो',
                            en: 'Why these look alike',
                          ),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (info.reasons.isEmpty)
                          Text(
                            copy(
                              ne: 'अहिले मिल्दो विवरण देखाउन सकिँदैन।',
                              en: 'No matching details can be shown right now.',
                            ),
                            style: theme.textTheme.bodySmall,
                          )
                        else
                          for (var i = 0; i < info.reasons.length; i++) ...[
                            if (i > 0) const SizedBox(height: 10),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: colors.accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    info.reasons[i],
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.text,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FamilyInfoNote(
                  icon: AppGlyph.info,
                  text: copy(
                    ne: 'जोड्दा दुवै परिवारको नाम, फोटो र टिप्पणी आ-आफ्नै रहन्छ। गलत जोडिए पछि हटाउन सकिन्छ।',
                    en: "Linking keeps each family's own name, photo, and notes. A wrong link can be removed later.",
                  ),
                ),
                if (_actionFailed) ...[
                  const SizedBox(height: 16),
                  FamilyErrorCard(
                    key: const Key('possible-duplicate-action-error'),
                    message: copy(
                      ne: 'तपाईंको जवाफ सेभ भएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Your answer was not saved yet. Please try again.',
                    ),
                    busy: _busy,
                    retryKey: const Key('possible-duplicate-action-retry'),
                    onRetry: _lastRetry == null ? null : () => _lastRetry!(),
                  ),
                ],
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('possible-duplicate-same'),
                  label: copy(ne: 'एउटै व्यक्ति हुन्', en: 'Same person'),
                  onPressed: _busy || widget.onSamePerson == null
                      ? null
                      : () => _run(widget.onSamePerson, marksLinked: true),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('possible-duplicate-different'),
                  refusal: true,
                  label: copy(ne: 'फरक व्यक्ति हुन्', en: 'Different people'),
                  onPressed: _busy || widget.onDifferentPeople == null
                      ? null
                      : () => _run(widget.onDifferentPeople),
                ),
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('possible-duplicate-not-sure'),
                  background: colors.field,
                  foreground: colors.muted,
                  label: copy(ne: 'निश्चित छैन', en: 'Not sure'),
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
}

class _CandidateComparison extends StatelessWidget {
  const _CandidateComparison({
    required this.first,
    required this.second,
  });

  final DuplicateCandidateSide first;
  final DuplicateCandidateSide second;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = usesLargeFamilyText(context);

    final questionBadge = ExcludeSemantics(
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: colors.raised,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: colors.shadow.withValues(alpha: 0.12),
              blurRadius: 6,
            ),
          ],
        ),
        alignment: Alignment.center,
        child: Text(
          '?',
          style: theme.textTheme.titleMedium?.copyWith(
            color: colors.accent,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );

    if (large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CandidateCard(
            key: const Key('possible-duplicate-side-0'),
            side: first,
          ),
          const SizedBox(height: 8),
          Center(child: questionBadge),
          const SizedBox(height: 8),
          _CandidateCard(
            key: const Key('possible-duplicate-side-1'),
            side: second,
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 290) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CandidateCard(
                key: const Key('possible-duplicate-side-0'),
                side: first,
              ),
              const SizedBox(height: 8),
              Center(child: questionBadge),
              const SizedBox(height: 8),
              _CandidateCard(
                key: const Key('possible-duplicate-side-1'),
                side: second,
              ),
            ],
          );
        }
        return Stack(
          alignment: Alignment.center,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _CandidateCard(
                      key: const Key('possible-duplicate-side-0'),
                      side: first,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _CandidateCard(
                      key: const Key('possible-duplicate-side-1'),
                      side: second,
                    ),
                  ),
                ],
              ),
            ),
            questionBadge,
          ],
        );
      },
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({super.key, required this.side});

  final DuplicateCandidateSide side;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);

    final visibleName = cleanTextOrNull(side.name);
    final hiddenName = visibleName == null;
    final displayName = visibleName ??
        copy(
          ne: 'अर्को परिवारको एक व्यक्ति',
          en: 'someone in the other family',
        );

    final familyLabel = cleanTextOrNull(side.familyName) ??
        copy(ne: 'अर्को परिवार', en: 'Other family');

    final notAdded = copy(ne: 'लेखिएको छैन', en: 'Not added');
    final bornRaw = cleanTextOrNull(side.birthYear);
    final born = bornRaw == null ? notAdded : localDigits(bornRaw, nepali: nepali);
    final father = cleanTextOrNull(side.fatherName) ?? notAdded;
    final place = cleanTextOrNull(side.place) ?? notAdded;

    return SoftCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Column(
          children: [
            SoftPill(
              familyLabel,
              background: colors.raised,
              foreground: colors.text,
            ),
            const SizedBox(height: 12),
            if (hiddenName)
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: colors.field,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppIcon(
                  AppGlyph.user,
                  size: 24,
                  color: colors.muted,
                ),
              )
            else
              HeritageAvatar(name: visibleName, size: 48),
            const SizedBox(height: 10),
            Text(
              displayName,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              copy(ne: 'जन्म (वि.सं.): $born', en: 'Born (BS): $born'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            Text(
              copy(ne: 'बुबा: $father', en: 'Father: $father'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            Text(
              place,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
