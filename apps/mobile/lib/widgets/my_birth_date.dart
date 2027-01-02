import 'package:flutter/material.dart';

import '../localization/birth_date_words.dart';
import '../localization/launch_copy.dart';
import '../screens/change_request_screen.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'date_typing.dart';
import 'family_date_picker.dart';
import 'look/quiet_loading.dart';
import 'look/app_icon.dart';

/// The member's own birth date. The first one is saved at once; a recorded one
/// is changed only by asking, like every other family record.
class MyBirthDateCard extends StatefulWidget {
  const MyBirthDateCard(
      {super.key,
      required this.api,
      required this.profile,
      this.enabled = true});

  /// False while the page around it is saving.
  final bool enabled;

  final GenealogyApiService api;

  /// The signed-in member's own `/profile/me` answer.
  final Map<String, dynamic> profile;

  @override
  State<MyBirthDateCard> createState() => _MyBirthDateCardState();
}

enum _Result {
  saved,
  sentToRelatives,
  needsReview,
  alreadySet,
  invalid,
  failed
}

class _MyBirthDateCardState extends State<MyBirthDateCard> {
  final _typed = TextEditingController();
  late final int _session = widget.api.pushSessionGeneration;
  bool _bs = true;
  bool _saving = false;
  String? _recorded;
  bool _recordedBs = true;
  _Result? _result;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  Map get _person => widget.profile['person'] as Map? ?? const {};

  @override
  void initState() {
    super.initState();
    final bs = _person['birthDateBs'] ?? _person['birthYearBs'];
    final ad = _person['birthDateAd'];
    _recordedBs = bs != null;
    _recorded = (bs ?? ad)?.toString();
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final day = await showFamilyDatePicker(context,
        first: DateTime.utc(1913),
        last: DateTime.now().toUtc(),
        startInBs: _bs,
        startWithYear: true,
        title: context.launchText(ne: 'मेरो जन्म मिति', en: 'My birth date'));
    if (day == null || !mounted) return;
    final ad = day.ad.toIso8601String().substring(0, 10);
    final bs = day.bs;
    setState(() {
      _bs = bs != null;
      _typed.text = bs == null
          ? ad
          : '${bs.year}-${'${bs.month}'.padLeft(2, '0')}-${'${bs.day}'.padLeft(2, '0')}';
      _result = null;
    });
  }

  Future<void> _save() async {
    if (!_current || _saving) return;
    final value = typedDate(_typed.text);
    final whole = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value);
    if (!whole && !(_bs && RegExp(r'^\d{4}$').hasMatch(value))) {
      setState(() => _result = _Result.invalid);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _result = null;
    });
    _Result result;
    try {
      final answer = await widget.api.requestJson(
          '/change-requests/my-birth-date',
          method: 'POST',
          data: {'calendar': _bs ? 'BS' : 'AD', 'value': value});
      final sent = answer is Map ? answer['sentToRelatives'] : null;
      result =
          sent is int && sent > 0 ? _Result.sentToRelatives : _Result.saved;
    } on ApiRequestException catch (error) {
      result = switch (error.errorCode) {
        'BIRTH_DATE_NEEDS_REVIEW' => _Result.needsReview,
        'BIRTH_DATE_ALREADY_SET' => _Result.alreadySet,
        'INVALID_BIRTH_DATE' => _Result.invalid,
        _ => _Result.failed,
      };
    } catch (_) {
      result = _Result.failed;
    }
    if (!_current) return;
    setState(() {
      _saving = false;
      _result = result;
      if (result == _Result.saved || result == _Result.sentToRelatives) {
        _recorded = value;
        _recordedBs = _bs;
      }
    });
  }

  void _askToChange() {
    final name =
        _person[context.usesNepali ? 'primaryNameNepali' : 'primaryNameEnglish']
                ?.toString() ??
            '';
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ChangeRequestScreen(
            personId: widget.profile['personId'] as String,
            personName: name,
            recordedBirth: _recorded == null
                ? null
                : (value: _recorded!, bs: _recordedBs),
            apiService: widget.api)));
  }

  String _message(BuildContext context, _Result result) {
    final copy = context.launchText;
    return switch (result) {
      _Result.saved => copy(ne: 'जन्म मिति राखियो।', en: 'Birth date saved.'),
      _Result.sentToRelatives => copy(
          ne: 'जन्म मिति राखियो। अब तपाईंका नातेदारले तपाईंले पठाएको कुरा पुष्टि गर्न सक्छन्।',
          en: 'Birth date saved. Your relatives can now confirm what you sent.'),
      _Result.needsReview => copy(
          ne: 'यो विवरण सुरक्षित राखिएको छ, त्यसैले केही बदलिएन। परिवारका व्यवस्थापकले जाँच्नुपर्छ।',
          en: 'This record is protected, so nothing was changed. A family admin needs to check it.'),
      _Result.alreadySet => copy(
          ne: 'जन्म मिति पहिल्यै राखिएको छ।',
          en: 'A birth date is already recorded.'),
      _Result.invalid => _bs
          ? copy(
              ne: 'साल मात्र, वा साल महिना गते लेख्नुहोस्।',
              en: 'Write the year, or year, month and day.')
          : copy(
              ne: 'साल महिना दिन पूरा लेख्नुहोस्।',
              en: 'Write the whole date: year, month and day.'),
      _Result.failed => copy(
          ne: 'राख्न सकिएन। फेरि प्रयास गर्नुहोस्।',
          en: 'Could not save. Please try again.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final recorded = _recorded;
    final good = _result == _Result.saved || _result == _Result.sentToRelatives;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(copy(ne: 'मेरो जन्म मिति', en: 'My birth date'),
            style: theme.titleMedium),
        const SizedBox(height: 6),
        if (recorded != null) ...[
          Text(
            key: const Key('my-birth-date-recorded'),
            birthDateWords(context,
                    bs: _recordedBs ? recorded : null,
                    ad: _recordedBs ? null : recorded) ??
                recorded,
            style: theme.bodyLarge,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('my-birth-date-change'),
              style: TextButton.styleFrom(
                  foregroundColor: context.colors.text),
              onPressed: _current ? _askToChange : null,
              child: Text(
                  copy(ne: 'सच्याउन अनुरोध गर्नुहोस्', en: 'Ask to change it')),
            ),
          ),
        ] else ...[
          Text(
              copy(
                  ne: 'यो भएपछि नातेदारले तपाईंले थपेको परिवार पुष्टि गर्न सक्छन्। साल मात्र लेखे पनि हुन्छ।',
                  en: 'With it, relatives can confirm the family you add. The year alone is enough.'),
              style: theme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final bs in [true, false])
              ChoiceChip(
                key: Key('my-birth-date-${bs ? 'bs' : 'ad'}'),
                label: Text(bs
                    ? copy(ne: 'वि.सं.', en: 'Nepali (BS)')
                    : copy(ne: 'ई.सं.', en: 'English (AD)')),
                selected: _bs == bs,
                onSelected: _saving ? null : (_) => setState(() => _bs = bs),
              ),
          ]),
          const SizedBox(height: 8),
          TextField(
            key: const Key('my-birth-date-field'),
            controller: _typed,
            enabled: widget.enabled && !_saving,
            keyboardType: TextInputType.datetime,
            inputFormatters: dateTyping,
            decoration: InputDecoration(
              hintText: dateTypingHint(context, bs: _bs),
              hintMaxLines: 3,
              suffixIcon: IconButton(
                tooltip: copy(
                    ne: 'पात्रोबाट छान्नुहोस्', en: 'Pick from the calendar'),
                icon: const AppIcon(AppGlyph.event),
                onPressed: _saving ? null : _pick,
              ),
            ),
          ),
          TypedDateWords(_typed, bs: _bs),
          const SizedBox(height: 8),
          // A failure is said above the button that was pressed.
          if (_result case final result? when !good)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                key: const Key('my-birth-date-message'),
                _message(context, result),
                style: theme.bodyMedium?.copyWith(
                    color: good ? context.colors.green : context.colors.accent,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ),
          FilledButton(
            key: const Key('my-birth-date-save'),
            onPressed: _saving || !widget.enabled ? null : _save,
            child: Text(_saving
                ? copy(ne: 'राख्दै…', en: 'Saving…')
                : copy(ne: 'जन्म मिति राख्नुहोस्', en: 'Save birth date')),
          ),
        ],
        if (_result case final result? when good)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                key: const Key('my-birth-date-message'),
                _message(context, result),
                style: theme.bodyMedium?.copyWith(
                    color: good ? context.colors.green : context.colors.accent,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ),
        if (_result == _Result.needsReview)
          TextButton(
            onPressed: _askToChange,
            child: Text(copy(
                ne: 'सच्याउन अनुरोध गर्नुहोस्', en: 'Send it to an admin')),
          ),
      ],
    );
  }
}

/// Just the birth date, for someone sent here to add it.
class MyBirthDateScreen extends StatefulWidget {
  const MyBirthDateScreen({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<MyBirthDateScreen> createState() => _MyBirthDateScreenState();
}

class _MyBirthDateScreenState extends State<MyBirthDateScreen> {
  late Future<Map<String, dynamic>> _profile = widget.api.getMyProfile();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(
                context.launchText(ne: 'मेरो जन्म मिति', en: 'My birth date'))),
        body: FutureBuilder(
          future: _profile,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LoadingRows.page();
            }
            final profile = snapshot.data;
            return ListView(padding: const EdgeInsets.all(20), children: [
              if (profile == null)
                TextButton(
                  onPressed: () => setState(() {
                    _profile = widget.api.getMyProfile();
                  }),
                  child: Text(context.launchText(
                      ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                )
              else
                MyBirthDateCard(api: widget.api, profile: profile),
            ]);
          },
        ),
      );
}
