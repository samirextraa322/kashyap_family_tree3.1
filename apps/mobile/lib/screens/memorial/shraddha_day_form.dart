import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/calendar_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/family_date_picker.dart';
import 'shraddha_card.dart';
import 'shraddha_data.dart';

/// Opens the sheet where a relative types this year's day. Answers with the
/// page as saved, or null when nothing was saved.
Future<ShraddhaPage?> showShraddhaDayForm(
  BuildContext context, {
  required GenealogyApiService api,
  required String personId,
  ShraddhaDay? day,
}) =>
    showModalBottomSheet<ShraddhaPage>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.colors.sheet,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) =>
          _ShraddhaDayForm(api: api, personId: personId, day: day),
    );

class _ShraddhaDayForm extends StatefulWidget {
  const _ShraddhaDayForm(
      {required this.api, required this.personId, this.day});

  final GenealogyApiService api;
  final String personId;
  final ShraddhaDay? day;

  @override
  State<_ShraddhaDayForm> createState() => _ShraddhaDayFormState();
}

class _ShraddhaDayFormState extends State<_ShraddhaDayForm> {
  late final _place = TextEditingController(text: widget.day?.place);
  late final _note = TextEditingController(text: widget.day?.note);
  late String? _calendar = widget.day?.calendar;

  /// The day as it will be sent, in [_calendar]. Never filled in by the app.
  late String? _date = widget.day == null
      ? null
      : widget.day!.calendar == 'BS'
          ? widget.day!.dateBs
          : widget.day!.dateAd;
  late String? _time = widget.day?.time;
  late String _audience = widget.day?.audience ?? 'RELATIVES';
  DateTime? _picked;
  bool _busy = false;
  String? _error;
  late final int _session = widget.api.pushSessionGeneration;

  @override
  void initState() {
    super.initState();
    _picked = DateTime.tryParse(widget.day?.dateAd ?? '');
    widget.api.sessionChanges.addListener(_leave);
  }

  void _leave() {
    if (mounted && widget.api.pushSessionGeneration != _session) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_leave);
    _place.dispose();
    _note.dispose();
    super.dispose();
  }

  static String _iso(int year, int month, int day) =>
      '$year-${'$month'.padLeft(2, '0')}-${'$day'.padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final now = nepalWallClock(DateTime.now().toUtc());
    final first = DateTime.utc(now.year, now.month, now.day);
    final picked = await showFamilyDatePicker(
      context,
      initial: _picked,
      first: first,
      last: first.add(const Duration(days: 400)),
      startInBs: _calendar == null ? context.usesNepali : _calendar == 'BS',
    );
    if (picked == null || !mounted) return;
    final bs = picked.bs;
    setState(() {
      _picked = picked.ad;
      _calendar = bs != null ? 'BS' : 'AD';
      _date = bs != null
          ? _iso(bs.year, bs.month, bs.day)
          : _iso(picked.ad.year, picked.ad.month, picked.ad.day);
      _error = null;
    });
  }

  Future<void> _pickTime() async {
    final parts = _time?.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: parts == null
          ? const TimeOfDay(hour: 10, minute: 0)
          : TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
    );
    if (picked == null || !mounted) return;
    setState(() => _time =
        '${'${picked.hour}'.padLeft(2, '0')}:${'${picked.minute}'.padLeft(2, '0')}');
  }

  Future<void> _save() async {
    final copy = context.launchText;
    if (_date == null) {
      setState(() => _error =
          copy(ne: 'पहिले दिन छान्नुहोस्।', en: 'Choose the day first.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final body = <String, dynamic>{
      'calendar': _calendar,
      'date': _date,
      'time': _time,
      'place': _place.text.trim(),
      'note': _note.text.trim(),
      'audience': _audience,
    };
    try {
      final day = widget.day;
      final page = day == null
          ? await widget.api.shraddhaEnter(widget.personId, body)
          : await widget.api
              .shraddhaCorrect(day.id, {...body, 'version': day.version});
      if (mounted) Navigator.of(context).pop(page);
    } catch (error) {
      if (!mounted) return;
      final code = error is ApiRequestException ? error.errorCode : null;
      setState(() {
        _busy = false;
        _error = switch (code) {
          'SHRADDHA_ALREADY_ENTERED' => copy(
              ne: 'त्यो वर्षको दिन अर्को नातेदारले लेखिसक्नुभएको छ। बन्द गरेर फेरि हेर्नुहोस्।',
              en: 'Another relative already entered that year. Close this and look again.'),
          'SHRADDHA_CHANGED_MEANWHILE' => copy(
              ne: 'अर्को नातेदारले भर्खरै यो बदल्नुभयो। बन्द गरेर फेरि हेर्नुहोस्।',
              en: 'Another relative just changed this. Close this and look again.'),
          'SHRADDHA_DATE_OUT_OF_RANGE' => copy(
              ne: 'आज वा अबको एक वर्षभित्रको दिन छान्नुहोस्।',
              en: 'Choose today or a day within the next year.'),
          _ => copy(
              ne: 'सुरक्षित भएन। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
              en: 'Not saved. Check your connection and try again.'),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final day = _date == null
        ? null
        : ShraddhaDay(
            id: '',
            version: 0,
            daysAway: 0,
            calendar: _calendar!,
            dateBs: _calendar == 'BS' ? _date : null,
            dateAd: _date!);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                copy(
                    ne: 'यो वर्षको सम्झनाको दिन',
                    en: 'This year’s remembrance day'),
                style: text.titleLarge,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              copy(
                  ne: 'परिवारले तय गरेको दिन लेख्नुहोस्। आवश्यक भए आफ्नो पण्डित वा धार्मिक अगुवालाई सोध्नुहोस्।',
                  en: 'Enter the day your family chooses. If you use a calendar or guide, check with them first.'),
              style: text.bodyMedium?.copyWith(color: context.colors.muted),
            ),
            const SizedBox(height: 18),
            FamilyDateField(
              key: const Key('shraddha-date'),
              label: copy(ne: 'दिन', en: 'Day'),
              value: day == null ? null : shraddhaDateText(context, day),
              placeholder: copy(ne: 'छान्न थिच्नुहोस्', en: 'Tap to choose'),
              enabled: !_busy,
              onTap: _pickDate,
            ),
            const SizedBox(height: 12),
            FamilyDateField(
              key: const Key('shraddha-time'),
              label: copy(ne: 'समय (चाहेमा)', en: 'Time (optional)'),
              value: shraddhaTimeText(context, _time),
              enabled: !_busy,
              onTap: _pickTime,
              onClear: () => setState(() => _time = null),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('shraddha-place'),
              controller: _place,
              enabled: !_busy,
              maxLength: 200,
              decoration: InputDecoration(
                  counterText: '',
                  labelText: copy(ne: 'ठाउँ (चाहेमा)', en: 'Place (optional)')),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('shraddha-note'),
              controller: _note,
              enabled: !_busy,
              maxLength: 500,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(
                  counterText: '',
                  labelText:
                      copy(ne: 'छोटो टिप्पणी (चाहेमा)', en: 'Short note (optional)')),
            ),
            const SizedBox(height: 16),
            Text(copy(ne: 'कसले देख्ने?', en: 'Who sees it?'),
                style: text.titleMedium),
            RadioGroup<String>(
              groupValue: _audience,
              onChanged: (value) {
                if (!_busy && value != null) setState(() => _audience = value);
              },
              child: Column(children: [
                for (final (value, label) in [
                  ('CLOSE', copy(ne: 'नजिकको परिवार', en: 'Close family')),
                  ('RELATIVES', copy(ne: 'आफन्तहरू', en: 'Relatives')),
                  ('LINE', copy(ne: 'पूरै वंश', en: 'Whole family line')),
                ])
                  RadioListTile<String>(
                    key: ValueKey('shraddha-audience-$value'),
                    contentPadding: EdgeInsets.zero,
                    value: value,
                    title: Text(label),
                  ),
              ]),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_error!,
                      key: const Key('shraddha-error'),
                      style: text.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.error)),
                ),
              ),
            FilledButton(
              key: const Key('shraddha-save'),
              onPressed: _busy ? null : _save,
              child: Text(copy(ne: 'सुरक्षित गर्नुहोस्', en: 'Save')),
            ),
          ],
        ),
      ),
    );
  }
}
