import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'branch_pages_models.dart';
import 'family_page_parts.dart';

/// Screen 14: private switch for a branch. Only a branch admin sees the switch
/// and save button. Clearly explains what others will and will not see, that
/// everyone in the branch is told, and that connected households keep seeing
/// each other.
class BranchPrivacyScreen extends StatefulWidget {
  const BranchPrivacyScreen({
    super.key,
    this.info,
    this.branchWord = const BranchWord(),
    this.isLoading = false,
    this.errorMessage,
    this.onSavePrivacy,
    this.onRetry,
    this.onBack,
  });

  final BranchPrivacyInfo? info;
  final BranchWord branchWord;
  final bool isLoading;
  final String? errorMessage;
  final Future<void> Function(bool isPrivate)? onSavePrivacy;
  final Future<void> Function()? onRetry;
  final VoidCallback? onBack;

  @override
  State<BranchPrivacyScreen> createState() => _BranchPrivacyScreenState();
}

class _BranchPrivacyScreenState extends State<BranchPrivacyScreen> {
  late bool _isPrivate;
  bool _busy = false;
  bool _actionFailed = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _isPrivate = widget.info?.isPrivate ?? false;
  }

  @override
  void didUpdateWidget(covariant BranchPrivacyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.info?.branchName != oldWidget.info?.branchName ||
        widget.info?.isPrivate != oldWidget.info?.isPrivate) {
      _isPrivate = widget.info?.isPrivate ?? false;
      _saved = false;
    }
  }

  Future<void> _run(
    Future<void> Function()? action, {
    bool marksSaved = false,
  }) async {
    if (_busy || action == null) return;
    setState(() {
      _busy = true;
      _actionFailed = false;
      if (marksSaved) _saved = false;
    });
    try {
      await action();
      if (!mounted) return;
      if (marksSaved) setState(() => _saved = true);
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
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final info = widget.info;
    final word = widget.branchWord.singular(nepali: nepali);
    final words = widget.branchWord.plural(nepali: nepali);
    final wordCap = widget.branchWord.capitalized(nepali: nepali);
    final large = usesLargeFamilyText(context);

    final isAdmin = info?.isBranchAdmin ?? false;
    final canEdit = isAdmin && !(info?.changedToday ?? false);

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
                title: copy(
                  ne: '$wordCapको गोपनीयता',
                  en: '$wordCap privacy',
                ),
                badge: isAdmin
                    ? copy(ne: 'व्यवस्थापक', en: 'Admin')
                    : null,
                onBack: widget.onBack,
                backKey: const Key('branch-privacy-back'),
              ),
              const SizedBox(height: 18),
              if (widget.isLoading)
                const FamilyLoadingBody(cardCount: 3)
              else if (widget.errorMessage != null)
                FamilyErrorCard(
                  key: const Key('branch-privacy-error'),
                  message: widget.errorMessage!,
                  busy: _busy,
                  retryKey: const Key('branch-privacy-retry'),
                  onRetry: widget.onRetry == null
                      ? null
                      : () => _run(widget.onRetry),
                )
              else if (info == null)
                HeritageEmpty(
                  key: const Key('branch-privacy-empty'),
                  icon: Icons.lock_outline,
                  message: copy(
                    ne: 'अहिले गोपनीयता सेटिङ उपलब्ध छैन।',
                    en: 'Privacy settings are not available right now.',
                  ),
                )
              else if (!info.isBranchAdmin)
                _NonAdminView(
                  info: info,
                  word: word,
                )
              else ...[
                SoftCard(
                  margin: EdgeInsets.zero,
                  color: colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: large
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  FamilyIconCircle(
                                    background: colors.raised,
                                    child: AppIcon(
                                      AppGlyph.lock,
                                      size: 20,
                                      color: colors.accent,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      copy(
                                        ne: 'निजी $word',
                                        en: 'Private $word',
                                      ),
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _isPrivate
                                    ? copy(
                                        ne: '${info.branchName} छुट्टै राखिएको छ',
                                        en: '${info.branchName} is separate',
                                      )
                                    : copy(
                                        ne: '${info.branchName} अरू $wordsका लागि खुला छ',
                                        en: '${info.branchName} is open to other $words',
                                      ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.text,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Switch(
                                  key: const Key('branch-privacy-switch'),
                                  value: _isPrivate,
                                  onChanged: _busy || !canEdit
                                      ? null
                                      : (value) => setState(() {
                                            _isPrivate = value;
                                            _saved = false;
                                          }),
                                ),
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              FamilyIconCircle(
                                background: colors.raised,
                                child: AppIcon(
                                  AppGlyph.lock,
                                  size: 20,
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
                                        ne: 'निजी $word',
                                        en: 'Private $word',
                                      ),
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _isPrivate
                                          ? copy(
                                              ne: '${info.branchName} छुट्टै राखिएको छ',
                                              en: '${info.branchName} is separate',
                                            )
                                          : copy(
                                              ne: '${info.branchName} अरू $wordsका लागि खुला छ',
                                              en: '${info.branchName} is open to other $words',
                                            ),
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: colors.text,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Switch(
                                key: const Key('branch-privacy-switch'),
                                value: _isPrivate,
                                onChanged: _busy || !canEdit
                                    ? null
                                    : (value) => setState(() {
                                          _isPrivate = value;
                                          _saved = false;
                                        }),
                              ),
                            ],
                          ),
                  ),
                ),
                if (info.changedToday) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      key: const Key('branch-privacy-cooldown'),
                      margin: EdgeInsets.zero,
                      color: colors.marigoldSoft,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: FamilyInfoNote(
                          glyph: AppGlyph.clock,
                          text: copy(
                            ne: 'यो सेटिङ आजै बदलिसकिएको छ। २४ घण्टापछि फेरि प्रयास गर्नुहोस्।',
                            en: 'This setting was changed today. Try again after 24 hours.',
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            FamilyIconCircle(
                              size: 40,
                              background: colors.raised,
                              child: Icon(
                                Icons.visibility_outlined,
                                size: 20,
                                color: colors.text,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'अरू $wordsले के देख्नेछन्',
                                  en: 'What other $words will see',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _PrivacyBullet(
                          glyph: AppGlyph.check,
                          color: colors.accent,
                          text: copy(
                            ne: '$wordCapको नाम (${info.branchName})',
                            en: 'The $word name (${info.branchName})',
                          ),
                        ),
                        const SizedBox(height: 8),
                        _PrivacyBullet(
                          glyph: AppGlyph.check,
                          color: colors.accent,
                          text: copy(
                            ne: 'पहिलो पुर्खा (${info.firstAncestorName})',
                            en: 'The first ancestor (${info.firstAncestorName})',
                          ),
                        ),
                        const SizedBox(height: 8),
                        _PrivacyBullet(
                          glyph: AppGlyph.check,
                          color: colors.accent,
                          text: copy(
                            ne: '${info.firstAncestorName}भन्दा माथिका साझा पुर्खा',
                            en: 'Shared ancestors above ${info.firstAncestorName}',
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
                          children: [
                            FamilyIconCircle(
                              size: 40,
                              background: colors.raised,
                              child: Icon(
                                Icons.visibility_off_outlined,
                                size: 20,
                                color: colors.muted,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'अरू $wordsले के देख्नेछैनन्',
                                  en: 'What other $words will not see',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _PrivacyBullet(
                          icon: Icons.visibility_off_outlined,
                          color: colors.muted,
                          text: copy(
                            ne: '${info.branchName}का अरू जीवित सदस्य',
                            en: 'Other living people in ${info.branchName}',
                          ),
                        ),
                        const SizedBox(height: 8),
                        _PrivacyBullet(
                          icon: Icons.visibility_off_outlined,
                          color: colors.muted,
                          text: copy(
                            ne: '${info.branchName}लाई पठाइएका पोस्ट र कार्यक्रम',
                            en: 'Posts and events sent to ${info.branchName}',
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          copy(
                            ne: 'यो नियम दुवैतिर बराबर लागू हुन्छ।',
                            en: 'This works both ways for other $words too.',
                          ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SoftCard(
                  margin: EdgeInsets.zero,
                  color: colors.green.withValues(alpha: 0.12),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            FamilyIconCircle(
                              size: 40,
                              background: colors.raised,
                              child: FamilyLinkGlyph(
                                color: colors.green,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'जोडिएका नातेदारहरू एकअर्कालाई देखिरहन्छन्',
                                  en: 'Connected relatives still see each other',
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          copy(
                            ne: 'नजिकका नातेदार र विवाहबाट जोडिएका घरपरिवार एकअर्कालाई देख्न, कुरा गर्न र कार्यक्रममा निम्ता पठाउन सक्छन्। ती घरपरिवार मात्र जोडिइरहन्छन्।',
                            en: 'Close relatives and married-in households keep seeing each other, chatting, and inviting each other to events. Only those households stay connected.',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.text,
                          ),
                        ),
                        if (!info.hasConnectedHouseholds) ...[
                          const SizedBox(height: 10),
                          Text(
                            copy(
                              ne: '${info.branchName}का कुनै घरपरिवार अहिले अरू $wordsसँग जोडिएका छैनन्। पछि विवाह वा नजिकको नाता जोडिएमा ती घरपरिवार एकअर्कालाई देखिरहनेछन्।',
                              en: 'No households in ${info.branchName} are connected to other $words yet. When a marriage or close link is added later, those households will still see each other.',
                            ),
                            key: const Key('branch-privacy-no-connections'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FamilyInfoNote(
                  glyph: AppGlyph.clock,
                  text: copy(
                    ne: '$wordCapका सबै सदस्य र परिवारका मुख्य व्यवस्थापकलाई खबर जान्छ। दिनमा एक पटक मात्र बदल्न सकिन्छ।',
                    en: 'Everyone in the $word and the family owner are told. This can be changed back once a day.',
                  ),
                ),
                if (_saved) ...[
                  const SizedBox(height: 14),
                  Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      key: const Key('branch-privacy-saved'),
                      margin: EdgeInsets.zero,
                      color: colors.green.withValues(alpha: 0.12),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            AppIcon(
                              AppGlyph.check,
                              size: 18,
                              color: colors.green,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'गोपनीयता सेटिङ सुरक्षित भयो।',
                                  en: 'Privacy setting saved.',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.text,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                if (_actionFailed) ...[
                  const SizedBox(height: 14),
                  FamilyErrorCard(
                    key: const Key('branch-privacy-action-error'),
                    message: copy(
                      ne: 'सेटिङ सुरक्षित भएन। ${info.branchName} पहिलेकै अवस्थामा छ।',
                      en: 'Setting not saved. ${info.branchName} stays as before.',
                    ),
                    busy: _busy,
                    retryKey: const Key('branch-privacy-action-retry'),
                    onRetry: widget.onSavePrivacy == null || !canEdit
                        ? null
                        : () => _run(
                              () => widget.onSavePrivacy!(_isPrivate),
                              marksSaved: true,
                            ),
                  ),
                ],
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('branch-privacy-save'),
                  label: copy(
                    ne: 'गोपनीयता सेटिङ सुरक्षित गर्नुहोस्',
                    en: 'Save privacy setting',
                  ),
                  onPressed: _busy || !canEdit || widget.onSavePrivacy == null
                      ? null
                      : () => _run(
                            () => widget.onSavePrivacy!(_isPrivate),
                            marksSaved: true,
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

class _NonAdminView extends StatelessWidget {
  const _NonAdminView({
    required this.info,
    required this.word,
  });

  final BranchPrivacyInfo info;
  final String word;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final admins = info.adminNames
        .map(cleanTextOrNull)
        .whereType<String>()
        .toList();

    return SoftCard(
      key: const Key('branch-privacy-non-admin'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: FamilyIconCircle(
                size: 56,
                background: colors.softPeach,
                child: AppIcon(
                  AppGlyph.lock,
                  size: 24,
                  color: colors.accent,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              info.branchName,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Center(
              child: SoftPill(
                info.isPrivate
                    ? copy(ne: 'निजी $word', en: 'Private $word')
                    : copy(ne: 'खुला $word', en: 'Open $word'),
                background: info.isPrivate ? colors.softPeach : colors.raised,
                foreground: info.isPrivate ? colors.accent : colors.text,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              copy(
                ne: '${info.branchName}का व्यवस्थापकले मात्र यो सेटिङ बदल्न सक्नुहुन्छ।',
                en: 'Only a ${info.branchName} admin can change this setting.',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.text),
            ),
            if (admins.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                copy(
                  ne: 'व्यवस्थापक: ${admins.join(', ')}',
                  en: 'Admins: ${admins.join(', ')}',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PrivacyBullet extends StatelessWidget {
  const _PrivacyBullet({
    this.glyph,
    this.icon,
    required this.color,
    required this.text,
  });

  final AppGlyph? glyph;
  final IconData? icon;
  final Color color;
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
          child: glyph != null
              ? AppIcon(glyph!, size: 17, color: color)
              : Icon(
                  icon ?? Icons.info_outline,
                  size: 17,
                  color: color,
                ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.text),
          ),
        ),
      ],
    );
  }
}
