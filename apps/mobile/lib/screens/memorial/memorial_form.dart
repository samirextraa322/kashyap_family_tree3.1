import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../widgets/date_typing.dart';

import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/family_date_picker.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import 'memorial_data.dart';
import '../../widgets/throw_away_question.dart';

/// Multi-step form to propose a memorial for an existing person via
/// `POST /change-requests` with `type: 'MEMORIAL'`.
///
/// Pops with `true` once submitted for review. Keeps every entered value after
/// a failure, sends at most once per tap, and clears everything on session
/// change. Does not offer adding a new person.
class MemorialForm extends StatefulWidget {
  const MemorialForm({
    super.key,
    required this.api,
    required this.personId,
    required this.personName,
    this.today,
  });

  final GenealogyApiService api;
  final String personId;
  final String personName;

  /// Optional `YYYY-MM-DD` override for deterministic tests.
  final String? today;

  @override
  State<MemorialForm> createState() => _MemorialFormState();
}

class _MemorialFormState extends State<MemorialForm> {
  static const int _totalSteps = 4;

  late final GenealogyApiService _api;
  late final int _generation;

  final TextEditingController _birthDate = TextEditingController();
  final TextEditingController _deathDate = TextEditingController();
  final TextEditingController _tithiText = TextEditingController();
  final TextEditingController _tithiNote = TextEditingController();
  final TextEditingController _biography = TextEditingController();
  final TextEditingController _reason = TextEditingController();

  /// Families usually remember these dates in Bikram Sambat. Never converted.
  bool _inBs = true;
  TithiSource? _tithiSource;
  int _step = 0;
  bool _expired = false;
  bool _submitting = false;
  bool _submitted = false;
  String? _stepError;
  String? _submitError;
  String? _idempotencyKey;
  String? _idempotencyFor;

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.api, _api) &&
      _api.pushSessionGeneration == _generation;

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_onSessionChanged);
    _tithiText.addListener(_onFieldChanged);
    _tithiNote.addListener(_onFieldChanged);
    _biography.addListener(_onFieldChanged);
  }

  @override
  void didUpdateWidget(covariant MemorialForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api) ||
        oldWidget.personId != widget.personId) {
      _expireSession();
    }
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_onSessionChanged);
    _tithiText.removeListener(_onFieldChanged);
    _tithiNote.removeListener(_onFieldChanged);
    _biography.removeListener(_onFieldChanged);
    _birthDate.dispose();
    _deathDate.dispose();
    _tithiText.dispose();
    _tithiNote.dispose();
    _biography.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _onFieldChanged() {
    if (mounted && !_expired) {
      setState(() {});
    }
  }

  void _onSessionChanged() {
    if (mounted && !_current) {
      _expireSession();
    }
  }

  void _expireSession() {
    _birthDate.clear();
    _deathDate.clear();
    _tithiText.clear();
    _tithiNote.clear();
    _biography.clear();
    _reason.clear();
    if (!mounted) {
      _expired = true;
      return;
    }
    setState(() {
      _expired = true;
      _tithiSource = null;
      _stepError = null;
      _submitError = null;
      _idempotencyKey = null;
      _idempotencyFor = null;
      _submitting = false;
    });
  }

  String _todayIso() {
    final override = widget.today;
    if (override != null && override.isNotEmpty) {
      return override;
    }
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatAdIso(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _pickDate({required bool isBirth}) async {
    if (!_current || _submitting) {
      return;
    }
    final copy = context.launchText;
    final controller = isBirth ? _birthDate : _deathDate;
    final other = isBirth ? _deathDate : _birthDate;
    final raw = controller.text.trim();
    final initial = _inBs ? BsDay.parse(raw)?.ad : parseIsoDateOnly(raw);
    final nepalNow = nepalWallClock(DateTime.now());
    final last = parseIsoDateOnly(_todayIso()) ??
        DateTime.utc(nepalNow.year, nepalNow.month, nepalNow.day);

    final picked = await showFamilyDatePicker(
      context,
      initial: initial,
      first: DateTime.utc(1900, 1, 1),
      last: last,
      startInBs: _inBs,
      startWithYear: true,
      title: isBirth
          ? copy(ne: 'जन्म मिति छान्नुहोस्', en: 'Choose birth date')
          : copy(ne: 'निधन मिति छान्नुहोस्', en: 'Choose death date'),
    );
    if (!mounted || !_current || picked == null) {
      return;
    }
    if (_inBs) {
      final bs = picked.bs ?? BsDay.fromAd(picked.ad);
      if (bs != null) {
        setState(() {
          controller.text = bs.iso;
          _stepError = null;
        });
      } else if (other.text.trim().isEmpty) {
        setState(() {
          _inBs = false;
          controller.text = _formatAdIso(picked.ad);
          _stepError = null;
        });
      } else {
        setState(() {
          _stepError = context.launchText(
            ne: 'यो मिति वि.सं. पात्रो बाहिर छ। ई.सं. छान्नुहोस्।',
            en: 'This date is outside the BS table. Switch to AD.',
          );
        });
      }
    } else {
      setState(() {
        controller.text = _formatAdIso(picked.ad);
        _stepError = null;
      });
    }
  }

  String? _validateDates(BuildContext context) {
    final copy = context.launchText;
    final birth = _birthDate.text.trim();
    final death = _deathDate.text.trim();
    final today = _todayIso();
    final valid = _inBs ? isPlausibleBsDay : isValidIsoCalendarDay;
    final calendarNe = _inBs ? 'वि.सं.' : 'ई.सं.';
    final calendarEn = _inBs ? 'a real BS date' : 'a real AD date';
    if (birth.isNotEmpty && !valid(birth)) {
      return copy(
        ne: 'जन्म मिति $calendarNe मा मिल्दैन। साल, महिना र दिन फेरि हेर्नुहोस्।',
        en: 'Birth date must be $calendarEn: year, month and day.',
      );
    }
    if (death.isNotEmpty && !valid(death)) {
      return copy(
        ne: 'निधन मिति $calendarNe मा मिल्दैन। साल, महिना र दिन फेरि हेर्नुहोस्।',
        en: 'Death date must be $calendarEn: year, month and day.',
      );
    }
    // Future BS dates are checked by the server, which owns the calendar.
    if (!_inBs && birth.isNotEmpty && birth.compareTo(today) > 0) {
      return copy(
        ne: 'जन्म मिति भविष्यको हुन सक्दैन।',
        en: 'The birth date cannot be in the future.',
      );
    }
    if (!_inBs && death.isNotEmpty && death.compareTo(today) > 0) {
      return copy(
        ne: 'निधन मिति भविष्यको हुन सक्दैन।',
        en: 'The death date cannot be in the future.',
      );
    }
    if (birth.isNotEmpty && death.isNotEmpty && death.compareTo(birth) < 0) {
      return copy(
        ne: 'निधन मिति जन्म मितिभन्दा अघिको हुन सक्दैन।',
        en: 'The death date cannot be before the birth date.',
      );
    }
    return null;
  }

  String? _validateTithi(BuildContext context) {
    final copy = context.launchText;
    final text = _tithiText.text.trim();
    final note = _tithiNote.text.trim();
    if (text.isEmpty && note.isNotEmpty) {
      return copy(
        ne: 'टिपोट लेख्नका लागि पहिले पुण्यतिथि लेख्नुहोस्।',
        en: 'Enter the death Tithi before adding a note.',
      );
    }
    if (text.length > MemorialLimits.tithiTextMax) {
      return copy(
        ne: 'पुण्यतिथि १०० अक्षरभन्दा बढी हुन सक्दैन।',
        en: 'Death Tithi must be at most 100 characters.',
      );
    }
    if (text.isNotEmpty && _tithiSource == null) {
      return copy(
        ne: 'यो पुण्यतिथिको स्रोत छान्नुहोस्।',
        en: 'Select where this Tithi came from.',
      );
    }
    if (note.length > MemorialLimits.tithiNoteMax) {
      return copy(
        ne: 'पुण्यतिथिको टिपोट ५०० अक्षरभन्दा बढी हुन सक्दैन।',
        en: 'The Tithi note must be at most 500 characters.',
      );
    }
    return null;
  }

  String? _validateBiography(BuildContext context) {
    if (_biography.text.trim().length > MemorialLimits.biographyMax) {
      return context.launchText(
        ne: 'जीवन कथा ४००० अक्षरभन्दा बढी हुन सक्दैन।',
        en: 'Life story must be at most 4000 characters.',
      );
    }
    return null;
  }

  void _goNext() {
    if (!_current || _submitting) {
      return;
    }
    final error = switch (_step) {
      0 => _validateDates(context),
      1 => _validateTithi(context),
      2 => _validateBiography(context),
      _ => null,
    };
    if (error != null) {
      setState(() {
        _stepError = error;
      });
      return;
    }
    setState(() {
      _stepError = null;
      _submitError = null;
      if (_step < _totalSteps - 1) {
        _step++;
      }
    });
  }

  void _goBack() {
    if (!_current || _submitting) {
      return;
    }
    if (_step == 0) {
      Navigator.of(context).maybePop(false);
      return;
    }
    setState(() {
      _stepError = null;
      _submitError = null;
      _step--;
    });
  }

  Map<String, dynamic> _buildProposedChanges() {
    final birth = _birthDate.text.trim();
    final death = _deathDate.text.trim();
    final tithi = _tithiText.text.trim();
    final note = _tithiNote.text.trim();
    final bio = _biography.text.trim();
    return <String, dynamic>{
      if (birth.isNotEmpty) (_inBs ? 'birthDateBs' : 'birthDateAd'): birth,
      if (death.isNotEmpty) (_inBs ? 'deathDateBs' : 'deathDateAd'): death,
      if (tithi.isNotEmpty && _tithiSource != null)
        'deathTithi': <String, dynamic>{
          'text': tithi,
          'source': _tithiSource!.apiValue,
          if (note.isNotEmpty) 'note': note,
        },
      if (bio.isNotEmpty) 'biography': bio,
    };
  }

  String _newIdempotencyKey() {
    final random = Random.secure();
    return List<String>.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> _submit() async {
    if (!_current || _submitting || _submitted) {
      return;
    }
    final copy = context.launchText;
    final validationError = _validateDates(context) ??
        _validateTithi(context) ??
        _validateBiography(context);
    if (validationError != null) {
      setState(() {
        _submitError = validationError;
      });
      return;
    }
    final proposed = _buildProposedChanges();
    if (proposed.isEmpty) {
      setState(() {
        _submitError = copy(
          ne: 'पठाउनुअघि कम्तीमा मिति, पुण्यतिथि वा जीवन कथा थप्नुहोस्।',
          en: 'Add at least a date, death Tithi, or life story before sending.',
        );
      });
      return;
    }
    final reason = _reason.text.trim();
    if (reason.isEmpty) {
      setState(() {
        _submitError = copy(
          ne: 'परिवार समीक्षकहरूका लागि छोटो टिपोट अनिवार्य छ।',
          en: 'Add a short note for family reviewers before sending.',
        );
      });
      return;
    }

    final body = <String, dynamic>{
      'targetPersonId': widget.personId,
      'type': 'MEMORIAL',
      'proposedChanges': proposed,
      'reason': reason,
    };
    final identity = json.encode(body);
    if (_idempotencyFor != identity) {
      _idempotencyFor = identity;
      _idempotencyKey = _newIdempotencyKey();
    }

    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      await _api.postIdempotent(
        '/change-requests',
        idempotencyKey: _idempotencyKey!,
        data: body,
      );
      if (!mounted || !_current) {
        return;
      }
      setState(() {
        _submitting = false;
        _submitted = true;
      });
      Navigator.of(context).pop(true);
    } on StateError {
      if (mounted && !_current) {
        _expireSession();
      } else if (mounted && _current) {
        setState(() {
          _submitting = false;
          _submitError = memorialErrorMessage(context, const FormatException());
        });
      }
    } catch (error) {
      if (!mounted || !_current) {
        return;
      }
      setState(() {
        _submitting = false;
        _submitError = memorialErrorMessage(context, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (!_current || _api.authToken == null) {
      return Scaffold(
        backgroundColor: context.colors.background,
        appBar: AppBar(
          title: Text(copy(ne: 'स्मृति पृष्ठ थप्नुहोस्', en: 'Add a memorial page')),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              copy(
                ne: 'तपाईंको साइन इन बदलियो। यो फारम फेरि खोल्नुहोस्।',
                en: 'Your sign-in changed. Reopen this form.',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.colors.muted,
                  ),
            ),
          ),
        ),
      );
    }

    final disableMotion = MediaQuery.disableAnimationsOf(context);
    // The phone's back goes back a step, and asks before the words are lost.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || _submitting) return;
        if (_step > 0) {
          _goBack();
          return;
        }
        final typed = _tithiSource != null ||
            [_birthDate, _deathDate, _tithiText, _tithiNote, _biography, _reason]
                .any((c) => c.text.trim().isNotEmpty);
        if (typed && !await askToThrowAway(context)) return;
        if (context.mounted) Navigator.pop(context, false);
      },
      child: Scaffold(
      backgroundColor: context.colors.background,
      appBar: AppBar(
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: Semantics(
            label: MaterialLocalizations.of(context).backButtonTooltip,
            child: const AppIcon(AppGlyph.back, size: 24),
          ),
          onPressed: _submitting ? null : _goBack,
        ),
        title: Text(copy(ne: 'स्मृति पृष्ठ थप्नुहोस्', en: 'Add a memorial page')),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StepProgress(step: _step, totalSteps: _totalSteps),
                  const SizedBox(height: 20),
                  AnimatedSwitcher(
                    duration: disableMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    child: KeyedSubtree(
                      key: ValueKey<int>(_step),
                      child: _buildCurrentStep(context),
                    ),
                  ),
                  if (_stepError != null) ...[
                    const SizedBox(height: 16),
                    _FormErrorBanner(
                      key: const Key('memorial-step-error'),
                      message: _stepError!,
                    ),
                  ],
                  if (_submitError != null) ...[
                    const SizedBox(height: 16),
                    _FormErrorBanner(
                      key: const Key('memorial-submit-error'),
                      message: _submitError!,
                    ),
                  ],
                  const SizedBox(height: 24),
                  _buildActions(context),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
  }

  Widget _buildCurrentStep(BuildContext context) {
    return switch (_step) {
      0 => _DatesStep(
          personName: widget.personName,
          birthDate: _birthDate,
          deathDate: _deathDate,
          inBs: _inBs,
          onCalendar: (inBs) => setState(() {
            _inBs = inBs;
            _stepError = null;
          }),
          onPickBirth: () => _pickDate(isBirth: true),
          onPickDeath: () => _pickDate(isBirth: false),
          enabled: !_submitting,
        ),
      1 => _TithiStep(
          tithiText: _tithiText,
          tithiNote: _tithiNote,
          source: _tithiSource,
          enabled: !_submitting,
          onSelectSource: (source) {
            setState(() {
              _tithiSource = source;
              _stepError = null;
            });
          },
        ),
      2 => _BiographyStep(
          biography: _biography,
          enabled: !_submitting,
        ),
      _ => _ReviewStep(
          personName: widget.personName,
          birthDate: _birthDate.text.trim(),
          deathDate: _deathDate.text.trim(),
          inBs: _inBs,
          tithiText: _tithiText.text.trim(),
          tithiSource: _tithiSource,
          tithiNote: _tithiNote.text.trim(),
          biography: _biography.text.trim(),
          reason: _reason,
          enabled: !_submitting,
        ),
    };
  }

  Widget _buildActions(BuildContext context) {
    final copy = context.launchText;
    final isLast = _step == _totalSteps - 1;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        OutlinedButton(
          key: const Key('memorial-form-back'),
          onPressed: _submitting ? null : _goBack,
          child: Text(
            _step == 0
                ? copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')
                : copy(ne: 'अघिल्लो', en: 'Back'),
            textAlign: TextAlign.center,
          ),
        ),
        FilledButton(
          key: Key(isLast ? 'memorial-form-submit' : 'memorial-form-next'),
          onPressed:
              _submitting || _submitted ? null : (isLast ? _submit : _goNext),
          child: Text(
            isLast
                ? (_submitting
                    ? copy(ne: 'पठाउँदैछ…', en: 'Sending…')
                    : copy(
                        ne: 'समीक्षाका लागि पठाउनुहोस्',
                        en: 'Send for review',
                      ))
                : copy(ne: 'अर्को', en: 'Continue'),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class _StepProgress extends StatelessWidget {
  const _StepProgress({required this.step, required this.totalSteps});

  final int step;
  final int totalSteps;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy(
            ne: localDigits('चरण ${step + 1} / $totalSteps', nepali: true),
            en: 'Step ${step + 1} of $totalSteps',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var index = 0; index < totalSteps; index++) ...[
              if (index > 0) const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: index <= step ? context.colors.accent : context.colors.outline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _DatesStep extends StatelessWidget {
  const _DatesStep({
    required this.personName,
    required this.birthDate,
    required this.deathDate,
    required this.inBs,
    required this.onCalendar,
    required this.onPickBirth,
    required this.onPickDeath,
    required this.enabled,
  });

  final String personName;
  final TextEditingController birthDate;
  final TextEditingController deathDate;
  final bool inBs;
  final ValueChanged<bool> onCalendar;
  final VoidCallback onPickBirth;
  final VoidCallback onPickDeath;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          personName,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        Text(
          copy(
            ne: 'जीवन मितिहरू (ऐच्छिक)',
            en: 'Life dates (optional)',
          ),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          copy(
            ne: 'परिवारले सम्झेको मिति जस्ताको तस्तै लेख्नुहोस्। थाहा नभए खाली छोड्नुहोस्।',
            en: 'Enter the dates as your family remembers them. Leave blank if unknown.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              key: const Key('memorial-calendar-bs'),
              label: Text(copy(ne: 'वि.सं.', en: 'BS')),
              selected: inBs,
              onSelected: enabled ? (_) => onCalendar(true) : null,
            ),
            ChoiceChip(
              key: const Key('memorial-calendar-ad'),
              label: Text(copy(ne: 'ई.सं.', en: 'AD')),
              selected: !inBs,
              onSelected: enabled ? (_) => onCalendar(false) : null,
            ),
          ],
        ),
        const SizedBox(height: 18),
        TextField(
          key: const Key('memorial-birth-date-ad'),
          controller: birthDate,
          enabled: enabled,
          keyboardType: TextInputType.number,
          inputFormatters: dateTyping,
          decoration: InputDecoration(
            labelText: inBs
                ? copy(ne: 'जन्म मिति (वि.सं.)', en: 'Birth date (BS)')
                : copy(ne: 'जन्म मिति (ई.सं.)', en: 'Birth date (AD)'),
            hintText: dateTypingHint(context, bs: inBs),
            helper: TypedDateWords(birthDate, bs: inBs),
            suffixIcon: IconButton(
              key: const Key('memorial-birth-date-pick'),
              tooltip: copy(ne: 'पात्रोबाट छान्नुहोस्', en: 'Pick from calendar'),
              icon: const AppIcon(AppGlyph.event),
              onPressed: enabled ? onPickBirth : null,
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('memorial-death-date-ad'),
          controller: deathDate,
          enabled: enabled,
          keyboardType: TextInputType.number,
          inputFormatters: dateTyping,
          decoration: InputDecoration(
            labelText: inBs
                ? copy(ne: 'निधन मिति (वि.सं.)', en: 'Death date (BS)')
                : copy(ne: 'निधन मिति (ई.सं.)', en: 'Death date (AD)'),
            hintText: dateTypingHint(context, bs: inBs),
            helper: TypedDateWords(deathDate, bs: inBs),
            suffixIcon: IconButton(
              key: const Key('memorial-death-date-pick'),
              tooltip: copy(ne: 'पात्रोबाट छान्नुहोस्', en: 'Pick from calendar'),
              icon: const AppIcon(AppGlyph.event),
              onPressed: enabled ? onPickDeath : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _TithiStep extends StatelessWidget {
  const _TithiStep({
    required this.tithiText,
    required this.tithiNote,
    required this.source,
    required this.enabled,
    required this.onSelectSource,
  });

  final TextEditingController tithiText;
  final TextEditingController tithiNote;
  final TithiSource? source;
  final bool enabled;
  final ValueChanged<TithiSource> onSelectSource;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final textLength = tithiText.text.trim().length;
    final noteLength = tithiNote.text.trim().length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy(
            ne: 'पुण्यतिथि (ऐच्छिक)',
            en: 'Death Tithi (optional)',
          ),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          copy(
            ne: 'तपाईंको परिवारमा तिथि मानिन्छ भने थाहा भए अनुसार नै लेख्नुहोस्। परिवार समीक्षकले पुष्टि नगरेसम्म यसलाई अपुष्ट रूपमा देखाइनेछ।',
            en: 'If your family observes a Tithi, write it exactly as your family knows it. It will be shown as not yet verified until a family reviewer confirms it.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 18),
        TextField(
          key: const Key('memorial-tithi-input'),
          controller: tithiText,
          enabled: enabled,
          decoration: InputDecoration(
            labelText: copy(ne: 'पुण्यतिथि', en: 'Death Tithi'),
            helperText: '$textLength / ${MemorialLimits.tithiTextMax}',
          ),
        ),
        const SizedBox(height: 16),
        Text(
          copy(
            ne: 'यो तिथि कहाँबाट थाहा भयो?',
            en: 'Where did this Tithi come from?',
          ),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in TithiSource.values)
              ChoiceChip(
                key: Key('memorial-tithi-source-${option.apiValue}'),
                label: Text(option.label(context)),
                selected: source == option,
                onSelected: enabled ? (_) => onSelectSource(option) : null,
              ),
          ],
        ),
        const SizedBox(height: 18),
        TextField(
          key: const Key('memorial-tithi-note-input'),
          controller: tithiNote,
          enabled: enabled,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: copy(
              ne: 'तिथिबारे छोटो टिपोट (ऐच्छिक)',
              en: 'Note about this Tithi (optional)',
            ),
            helperText: '$noteLength / ${MemorialLimits.tithiNoteMax}',
          ),
        ),
      ],
    );
  }
}

class _BiographyStep extends StatelessWidget {
  const _BiographyStep({
    required this.biography,
    required this.enabled,
  });

  final TextEditingController biography;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final length = biography.text.trim().length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy(
            ne: 'जीवन कथा (ऐच्छिक)',
            en: 'Life story (optional)',
          ),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          copy(
            ne: 'छोटो सम्झना, उहाँको जीवन वा परिवारले सम्झन चाहने कुरा लेख्नुहोस्।',
            en: 'Share a short remembrance or what your family wants to keep about their life.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 18),
        TextField(
          key: const Key('memorial-biography-input'),
          controller: biography,
          enabled: enabled,
          minLines: 5,
          maxLines: 10,
          decoration: InputDecoration(
            labelText: copy(ne: 'जीवन कथा', en: 'Life story'),
            alignLabelWithHint: true,
            helperText: '$length / ${MemorialLimits.biographyMax}',
          ),
        ),
      ],
    );
  }
}

class _ReviewStep extends StatelessWidget {
  const _ReviewStep({
    required this.personName,
    required this.birthDate,
    required this.deathDate,
    required this.inBs,
    required this.tithiText,
    required this.tithiSource,
    required this.tithiNote,
    required this.biography,
    required this.reason,
    required this.enabled,
  });

  final String personName;
  final String birthDate;
  final String deathDate;
  final bool inBs;
  final String tithiText;
  final TithiSource? tithiSource;
  final String tithiNote;
  final String biography;
  final TextEditingController reason;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final hasAny = birthDate.isNotEmpty ||
        deathDate.isNotEmpty ||
        tithiText.isNotEmpty ||
        biography.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy(ne: 'जाँच्नुहोस्', en: 'Review'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 12),
        Container(
          key: const Key('memorial-review-notice'),
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.colors.stone,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            copy(
              ne: 'यो देखिनुअघि परिवार समीक्षकहरूले जाँच गर्नुहुनेछ।',
              en: 'Family reviewers will check this before it appears.',
            ),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: context.colors.text,
                ),
          ),
        ),
        const SizedBox(height: 18),
        _ReviewItem(
          label: copy(ne: 'व्यक्ति', en: 'Person'),
          value: personName,
        ),
        if (birthDate.isNotEmpty)
          _ReviewItem(
            label: inBs
                ? copy(ne: 'जन्म मिति (वि.सं.)', en: 'Birth date (BS)')
                : copy(ne: 'जन्म मिति (ई.सं.)', en: 'Birth date (AD)'),
            value: birthDate,
          ),
        if (deathDate.isNotEmpty)
          _ReviewItem(
            label: inBs
                ? copy(ne: 'निधन मिति (वि.सं.)', en: 'Death date (BS)')
                : copy(ne: 'निधन मिति (ई.सं.)', en: 'Death date (AD)'),
            value: deathDate,
          ),
        if (tithiText.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                copy(ne: 'पुण्यतिथि', en: 'Death Tithi'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              SoftPill(
                copy(ne: 'अपुष्ट', en: 'Not yet verified'),
                background: context.colors.marigoldSoft,
                foreground: context.colors.marigoldInk,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            tithiText,
            key: const Key('memorial-review-tithi'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (tithiSource != null)
            Text(
              '${copy(ne: 'स्रोत', en: 'Source')}: ${tithiSource!.label(context)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (tithiNote.isNotEmpty)
            Text(
              tithiNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
        if (biography.isNotEmpty)
          _ReviewItem(
            label: copy(ne: 'जीवन कथा', en: 'Life story'),
            value: biography,
          ),
        if (!hasAny) ...[
          const SizedBox(height: 12),
          Text(
            copy(
              ne: 'अहिलेसम्म कुनै विवरण थपिएको छैन। अघिल्लो चरणमा फर्किएर कम्तीमा एउटा विवरण थप्नुहोस्।',
              en: 'No details have been added yet. Go back and add at least one detail.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 20),
        TextField(
          key: const Key('memorial-reason-input'),
          controller: reason,
          enabled: enabled,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: copy(
              ne: 'परिवार समीक्षकहरूका लागि टिपोट',
              en: 'Note for family reviewers',
            ),
            hintText: copy(
              ne: 'यो जानकारी कहाँबाट प्राप्त भयो छोटकरीमा लेख्नुहोस्',
              en: 'Briefly explain where this information comes from',
            ),
          ),
        ),
      ],
    );
  }
}

class _ReviewItem extends StatelessWidget {
  const _ReviewItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(value, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}

class _FormErrorBanner extends StatelessWidget {
  const _FormErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.colors.softPeach,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          message,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.colors.accent,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }
}
