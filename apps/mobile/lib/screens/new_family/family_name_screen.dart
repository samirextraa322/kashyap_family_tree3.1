import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'new_family_draft.dart';

/// Screen 2 of the new-family flow: optional family name with a live preview.
class FamilyNameScreen extends StatefulWidget {
  const FamilyNameScreen({
    super.key,
    this.initialName = '',
    required this.onContinue,
    required this.onSkip,
    required this.onBack,
    this.onChanged,
    this.problem,
  });

  /// Why the name was not taken, when it was sent.
  final String? problem;

  final String initialName;
  final ValueChanged<String?> onContinue;
  final VoidCallback onSkip;
  final VoidCallback onBack;
  final ValueChanged<String?>? onChanged;

  @override
  State<FamilyNameScreen> createState() => _FamilyNameScreenState();
}

class _FamilyNameScreenState extends State<FamilyNameScreen> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
    _controller.addListener(_handleChange);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleChange);
    _controller.dispose();
    super.dispose();
  }

  void _handleChange() {
    final trimmed = _controller.text.trim();
    widget.onChanged?.call(trimmed.isEmpty ? null : _controller.text);
    setState(() {});
  }

  bool get _tooLong =>
      _controller.text.trim().runes.length >
      NewFamilyDraft.maxFamilyNameLength;

  void _submit() {
    if (_tooLong) return;
    final trimmed = _controller.text.trim();
    widget.onContinue(trimmed.isEmpty ? null : trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final typed = _controller.text.trim();
    final previewName = typed.isEmpty
        ? copy(ne: 'मेरो परिवार', en: 'My Family')
        : typed;
    final stepText = copy(
      ne: 'चरण ${localDigits('1', nepali: true)} / ${localDigits('3', nepali: true)}',
      en: 'Step 1 of 3',
    );
    final maxCount = localDigits(
      '${NewFamilyDraft.maxFamilyNameLength}',
      nepali: nepali,
    );

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StepTopBar(
                backKey: const Key('family-name-back'),
                skipKey: const Key('family-name-skip-top'),
                onBack: widget.onBack,
                onSkip: widget.onSkip,
              ),
              const SizedBox(height: 12),
              _StepProgressBar(
                step: 1,
                total: 3,
                semanticLabel: stepText,
              ),
              const SizedBox(height: 18),
              Text(
                stepText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                header: true,
                child: Text(
                  copy(
                    ne: 'परिवारको नाम के राख्ने?',
                    en: 'What should we call your family?',
                  ),
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                copy(
                  ne: 'घरपरिवारलाई चिन्न सजिलो हुने नाम राख्नुहोस्। पछि जहिले पनि फेर्न सकिन्छ।',
                  en: 'Pick a name relatives will recognize. You can change it anytime.',
                ),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 24),
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        copy(ne: 'परिवारको नाम', en: 'Family name'),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('family-name-input'),
                        controller: _controller,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.words,
                        onSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          hintText: copy(
                            ne: 'उदाहरण: तामाङ परिवार',
                            en: 'Example: Tamang Family',
                          ),
                        ),
                      ),
                      if (widget.problem != null && !_tooLong) ...[
                        const SizedBox(height: 10),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            widget.problem!,
                            key: const Key('family-name-refused'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                      if (_tooLong) ...[
                        const SizedBox(height: 10),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            copy(
                              ne: 'सबैको फोनमा राम्रोसँग देखियोस् भनेर नाम $maxCount अक्षरभन्दा छोटो राख्नुहोस्।',
                              en: "Keep the name under $maxCount letters so it fits cleanly on everyone's phone.",
                            ),
                            key: const Key('family-name-error'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                        copy(
                          ne: 'थर, गाउँ वा घरको नाम — जे सजिलो लाग्छ, त्यही लेख्नुहोस्।',
                          en: 'A surname, village, or house name — whatever feels right.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SoftCard(
                key: const Key('family-name-preview'),
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy(
                          ne: 'एपमा यसरी देखिनेछ',
                          en: 'How it will look in the app',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          HeritageAvatar(name: previewName, size: 48),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  previewName,
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  copy(
                                    ne: '${localDigits('1', nepali: true)} सदस्य · भर्खरै सुरु भएको',
                                    en: '1 member · Just started',
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 28),
              FilledButton(
                key: const Key('family-name-continue'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                ),
                onPressed: _tooLong ? null : _submit,
                child: Text(
                  copy(ne: 'अगाडि बढ्नुहोस्', en: 'Continue'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('family-name-skip-bottom'),
                style: TextButton.styleFrom(
                  foregroundColor: colors.muted,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: widget.onSkip,
                child: Text(
                  copy(ne: 'अहिले छोड्नुहोस्', en: 'Skip for now'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Top navigation bar shared by the step screens: circular back button on the
/// left and Skip button on the right, both with at least 48x48 touch targets.
class _StepTopBar extends StatelessWidget {
  const _StepTopBar({
    required this.backKey,
    required this.skipKey,
    required this.onBack,
    required this.onSkip,
  });

  final Key backKey;
  final Key skipKey;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final copy = context.launchText;

    return Row(
      children: [
        Semantics(
          button: true,
          label: MaterialLocalizations.of(context).backButtonTooltip,
          excludeSemantics: true,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Material(
                color: colors.stone,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: backKey,
                  onTap: onBack,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: AppIcon(
                        AppGlyph.back,
                        size: 22,
                        color: colors.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: skipKey,
              style: TextButton.styleFrom(
                foregroundColor: colors.muted,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: onSkip,
              child: Text(
                copy(ne: 'छोड्नुहोस्', en: 'Skip'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StepProgressBar extends StatelessWidget {
  const _StepProgressBar({
    required this.step,
    required this.total,
    required this.semanticLabel,
  });

  final int step;
  final int total;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Row(
        children: [
          for (var i = 1; i <= total; i++) ...[
            if (i > 1) const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 4,
                decoration: BoxDecoration(
                  color: i <= step ? colors.accent : colors.outline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
