import 'package:flutter/material.dart';

import '../../../localization/launch_copy.dart';
import '../../../services/event_days.dart';
import '../../../services/friendly_error.dart';
import '../../../services/friendly_time.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/app_dialog.dart';
import '../../../widgets/family_date_picker.dart';
import '../../../widgets/look/app_icon.dart';
import '../../../widgets/look/look_parts.dart';
import '../../../widgets/look/quiet_loading.dart';
import 'day_words.dart';

/// Somebody invited to the event, who may be chosen for one of its days.
class DayGuest {
  const DayGuest(this.id, this.name);
  final String id, name;
}

final _lastDay = DateTime.utc(2099, 12, 31);

/// What is missing on each card, in words. Empty when all can be sent.
Map<DayDraft, String> dayProblems(BuildContext context, List<DayDraft> drafts) {
  final copy = context.launchText;
  return {
    for (final day in drafts)
      if (day.name(context.usesNepali).trim().isEmpty)
        day: copy(ne: 'नाम लेख्नुहोस्।', en: 'Write a name.')
      else if (day.name(context.usesNepali).trim().length > 100)
        day: copy(ne: 'नाम छोटो लेख्नुहोस्।', en: 'Use a shorter name.')
      else if (day.day == null)
        day: copy(ne: 'मिति छान्नुहोस्।', en: 'Choose the date.'),
  };
}

/// The organizer's list of day cards. It changes [drafts] in place.
class DayListEditor extends StatefulWidget {
  const DayListEditor(
      {super.key,
      required this.drafts,
      required this.guests,
      required this.onChanged,
      this.enabled = true,
      this.errors = const {}});

  final List<DayDraft> drafts;

  /// Empty when there is nobody to choose among.
  final List<DayGuest> guests;
  final VoidCallback onChanged;
  final bool enabled;
  final Map<DayDraft, String> errors;

  @override
  State<DayListEditor> createState() => _DayListEditorState();
}

class _DayListEditorState extends State<DayListEditor> {
  final _keys = <DayDraft, GlobalKey>{};

  void _change(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  @override
  void didUpdateWidget(DayListEditor old) {
    super.didUpdateWidget(old);
    if (identical(old.errors, widget.errors) || widget.errors.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final day in widget.drafts) {
        if (!widget.errors.containsKey(day)) continue;
        final target = _keys[day]?.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(target, alignment: 0.05);
        }
        return;
      }
    });
  }

  Future<void> _remove(DayDraft day) async {
    if (!day.isEmpty) {
      final sure = await showDialog<bool>(
          context: context,
          builder: (dialog) {
            final copy = dialog.launchText;
            return AppDialog(
              scrollable: true,
              title: Text(copy(
                  ne: 'यो कार्यक्रम सूचीबाट हटाउने?',
                  en: 'Remove this program from the list?')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
                FilledButton(
                    key: const ValueKey('day-remove-yes'),
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove'))),
              ],
            );
          });
      if (sure != true || !mounted) return;
    }
    _change(() => widget.drafts.remove(day));
  }

  void _move(int at, int by) => _change(() {
        final day = widget.drafts.removeAt(at);
        widget.drafts.insert(at + by, day);
      });

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final drafts = widget.drafts;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < drafts.length; i++)
        KeyedSubtree(
          key: _keys.putIfAbsent(drafts[i], GlobalKey.new),
          child: _DayCard(
            key: ObjectKey(drafts[i]),
            index: i,
            count: drafts.length,
            day: drafts[i],
            guests: widget.guests,
            enabled: widget.enabled,
            // Said after a try to save, and gone once it is put right.
            error: widget.errors.containsKey(drafts[i])
                ? dayProblems(context, [drafts[i]])[drafts[i]]
                : null,
            onChanged: () => _change(() {}),
            onDate: () => _change(() => fillFromFirst(drafts, i)),
            onUp: i == 0 ? null : () => _move(i, -1),
            onDown: i == drafts.length - 1 ? null : () => _move(i, 1),
            onRemove: drafts.length == 1 ? null : () => _remove(drafts[i]),
          ),
        ),
      if (drafts.length < maxEventDays)
        OutlinedButton.icon(
            key: const ValueKey('day-add'),
            onPressed: widget.enabled
                ? () => _change(() => drafts.add(DayDraft()))
                : null,
            icon: const AppIcon(AppGlyph.addCircle),
            label: Text(
                copy(ne: 'अर्को कार्यक्रम थप्नुहोस्', en: 'Add a program'),
                textAlign: TextAlign.center)),
    ]);
  }
}

class _DayCard extends StatefulWidget {
  const _DayCard(
      {super.key,
      required this.index,
      required this.count,
      required this.day,
      required this.guests,
      required this.enabled,
      required this.error,
      required this.onChanged,
      required this.onDate,
      required this.onUp,
      required this.onDown,
      required this.onRemove});

  final int index, count;
  final DayDraft day;
  final List<DayGuest> guests;
  final bool enabled;
  final String? error;
  final VoidCallback onChanged, onDate;
  final VoidCallback? onUp, onDown, onRemove;

  @override
  State<_DayCard> createState() => _DayCardState();
}

class _DayCardState extends State<_DayCard> {
  TextEditingController? _name;
  late final _place = TextEditingController(text: widget.day.place);
  late final _note = TextEditingController(text: widget.day.note);

  @override
  void dispose() {
    _name?.dispose();
    _place.dispose();
    _note.dispose();
    super.dispose();
  }

  DayDraft get day => widget.day;

  Future<void> _pickDate() async {
    final today = daysToday();
    final chosen = day.day;
    final picked = await showFamilyDatePicker(context,
        initial: chosen ?? today.add(const Duration(days: 1)),
        first: chosen != null && chosen.isBefore(today) ? chosen : today,
        last: _lastDay,
        startInBs: context.usesNepali);
    if (picked == null || !mounted) return;
    day
      ..date = DateTime.utc(picked.ad.year, picked.ad.month, picked.ad.day)
      ..solarDate = null;
    widget.onDate();
  }

  Future<void> _pickTime() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final now = day.minutes;
    final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(
            hour: now == null ? 10 : now ~/ 60,
            minute: now == null ? 0 : now % 60));
    if (time == null || !mounted) return;
    day.minutes = time.hour * 60 + time.minute;
    widget.onChanged();
  }

  Future<void> _pickGuests() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await Navigator.of(context).push<({Set<String>? guests})>(
        MaterialPageRoute(
            builder: (_) =>
                _DayGuestScreen(guests: widget.guests, chosen: day.guests)));
    if (picked == null || !mounted) return;
    day.guests = picked.guests;
    widget.onChanged();
  }

  String _invited(BuildContext context) {
    final copy = context.launchText;
    final chosen = day.guests;
    if (chosen == null) {
      return copy(ne: 'बोलाइएका सबै', en: 'Everyone invited');
    }
    final count = localDigits('${chosen.length}', nepali: context.usesNepali);
    return copy(
        ne: '$count जना छानिएका',
        en: chosen.length == 1 ? '1 person chosen' : '$count people chosen');
  }

  Widget _move(AppGlyph glyph, String label, String key, VoidCallback? act) =>
      IconButton(
          key: ValueKey(key),
          tooltip: label,
          onPressed: widget.enabled ? act : null,
          icon: AppIcon(glyph));

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final nepali = context.usesNepali;
    final number = localDigits('${widget.index + 1}', nepali: nepali);
    final i = widget.index;
    _name ??= TextEditingController(text: day.name(nepali));
    final enabled = widget.enabled;
    const gap = SizedBox(height: 12);
    return SoftCard(
      key: ValueKey('day-card-$i'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
        child: OnCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                        copy(ne: 'कार्यक्रम $number', en: 'Program $number'),
                        style: theme.textTheme.titleMedium),
                  ),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    _move(
                        AppGlyph.up,
                        copy(
                            ne: 'कार्यक्रम $number माथि सार्नुहोस्',
                            en: 'Move program $number up'),
                        'day-up-$i',
                        widget.onUp),
                    _move(
                        AppGlyph.down,
                        copy(
                            ne: 'कार्यक्रम $number तल सार्नुहोस्',
                            en: 'Move program $number down'),
                        'day-down-$i',
                        widget.onDown),
                    _move(
                        AppGlyph.removeCircle,
                        copy(
                            ne: 'कार्यक्रम $number हटाउनुहोस्',
                            en: 'Remove program $number'),
                        'day-remove-$i',
                        widget.onRemove),
                  ]),
                ]),
            Container(
                height: 1, color: AppTheme.gold.withValues(alpha: .35)),
            gap,
            TextField(
                key: ValueKey('day-name-$i'),
                controller: _name,
                enabled: enabled,
                minLines: 1,
                maxLines: 4,
                onChanged: (value) {
                  day.rename(value, nepali);
                  widget.onChanged();
                },
                decoration: InputDecoration(
                    labelText: copy(ne: 'नाम', en: 'Name'))),
            gap,
            FamilyDateField(
                key: ValueKey('day-date-$i'),
                label: copy(ne: 'मिति', en: 'Date'),
                placeholder: copy(ne: 'छान्न थिच्नुहोस्', en: 'Tap to choose'),
                value: day.day == null ? null : dayLine(context, day.day),
                enabled: enabled,
                onTap: _pickDate),
            gap,
            FamilyDateFieldLike(
                key: ValueKey('day-time-$i'),
                label: copy(ne: 'समय (नेपाल)', en: 'Time (Nepal)'),
                value: day.time == null
                    ? copy(ne: 'खाली छोड्न सकिन्छ', en: 'Optional')
                    : TimeOfDay(
                            hour: day.minutes! ~/ 60, minute: day.minutes! % 60)
                        .format(context),
                glyph: AppGlyph.clock,
                onTap: enabled ? _pickTime : null),
            if (day.time != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                    key: ValueKey('day-time-clear-$i'),
                    onPressed: enabled
                        ? () {
                            day.minutes = null;
                            widget.onChanged();
                          }
                        : null,
                    child: Text(copy(ne: 'समय हटाउनुहोस्', en: 'Remove time'))),
              ),
            gap,
            TextField(
                key: ValueKey('day-place-$i'),
                controller: _place,
                enabled: enabled,
                maxLength: 255,
                buildCounter: _noCounter,
                onChanged: (value) {
                  day.place = value;
                  widget.onChanged();
                },
                decoration: InputDecoration(
                    labelText: copy(ne: 'ठाउँ', en: 'Place'))),
            gap,
            TextField(
                key: ValueKey('day-note-$i'),
                controller: _note,
                enabled: enabled,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                buildCounter: _noCounter,
                onChanged: (value) {
                  day.note = value;
                  widget.onChanged();
                },
                decoration: InputDecoration(
                    labelText: copy(ne: 'टिपोट', en: 'Note'))),
            if (widget.guests.isNotEmpty || day.guests != null) ...[
              gap,
              FamilyDateFieldLike(
                  key: ValueKey('day-guests-$i'),
                  label: copy(ne: 'कसलाई बोलाउने', en: 'Who is invited'),
                  value: _invited(context),
                  onTap: enabled ? _pickGuests : null),
            ],
            if (widget.error != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(widget.error!,
                    style: TextStyle(color: theme.colorScheme.error)),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  static Widget? _noCounter(BuildContext context,
          {required int currentLength,
          required bool isFocused,
          required int? maxLength}) =>
      null;
}

/// A read-only field that opens a page or a clock, with its own drawing.
class FamilyDateFieldLike extends StatelessWidget {
  const FamilyDateFieldLike(
      {super.key,
      required this.label,
      required this.value,
      this.onTap,
      this.glyph = AppGlyph.next});

  final AppGlyph glyph;
  final String label, value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        value: value,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: InputDecorator(
            decoration: InputDecoration(
                labelText: label,
                suffixIcon: AppIcon(glyph,
                    size: 20, color: context.colors.muted)),
            child: Text(value),
          ),
        ),
      );
}

class _DayGuestScreen extends StatefulWidget {
  const _DayGuestScreen({required this.guests, required this.chosen});

  final List<DayGuest> guests;
  final Set<String>? chosen;

  @override
  State<_DayGuestScreen> createState() => _DayGuestScreenState();
}

class _DayGuestScreenState extends State<_DayGuestScreen> {
  late bool _everyone = widget.chosen == null;
  late final Set<String> _chosen = {...?widget.chosen};

  Widget _option(
          {required Key key,
          required String title,
          required bool on,
          required bool one,
          required VoidCallback onTap}) =>
      Semantics(
        checked: on,
        inMutuallyExclusiveGroup: one,
        child: ListTile(
          key: key,
          onTap: onTap,
          leading: AppIcon(
              one
                  ? (on ? AppGlyph.ringChosen : AppGlyph.ring)
                  : (on ? AppGlyph.done : AppGlyph.ring),
              color: on ? context.colors.accent : context.colors.muted),
          title: Text(title),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
          title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(copy(ne: 'कसलाई बोलाउने', en: 'Who is invited')))),
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: ListView(children: [
              _option(
                  key: const ValueKey('day-everyone'),
                  title: copy(ne: 'बोलाइएका सबै', en: 'Everyone invited'),
                  on: _everyone,
                  one: true,
                  onTap: () => setState(() => _everyone = true)),
              _option(
                  key: const ValueKey('day-some'),
                  title: copy(ne: 'केही मानिस मात्र', en: 'Only some people'),
                  on: !_everyone,
                  one: true,
                  onTap: () => setState(() => _everyone = false)),
              if (!_everyone) ...[
                const Divider(),
                for (final guest in widget.guests)
                  _option(
                      key: ValueKey('day-guest-${guest.id}'),
                      title: guest.name,
                      on: _chosen.contains(guest.id),
                      one: false,
                      onTap: () => setState(() {
                            if (!_chosen.remove(guest.id)) {
                              _chosen.add(guest.id);
                            }
                          })),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: FilledButton(
                key: const ValueKey('day-guests-done'),
                onPressed: () => Navigator.pop<({Set<String>? guests})>(
                    context, (guests: _everyone ? null : _chosen)),
                child: Text(copy(ne: 'भयो', en: 'Done'))),
          ),
        ]),
      ),
    );
  }
}

/// Where to start: the server's suggestions, the family's own ways, or empty.
class EventTemplatePicker extends StatefulWidget {
  const EventTemplatePicker(
      {super.key,
      required this.days,
      required this.familyId,
      required this.onPick,
      this.enabled = true});

  final EventDaysApi days;
  final String? familyId;
  final ValueChanged<List<DayDraft>> onPick;
  final bool enabled;

  @override
  State<EventTemplatePicker> createState() => _EventTemplatePickerState();
}

class _EventTemplatePickerState extends State<EventTemplatePicker> {
  List<EventTemplate>? _builtIn, _family;
  Object? _error;
  String? _deleteError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final found = await widget.days.templates(widget.familyId);
      if (!mounted) return;
      setState(() {
        _builtIn = found.builtIn;
        _family = found.family;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _delete(EventTemplate template) async {
    final nepali = context.usesNepali;
    final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) {
          final copy = dialog.launchText;
          return AppDialog(
            scrollable: true,
            title: Text(copy(
                ne: 'यो तरिका हटाउने?', en: 'Remove this saved way?')),
            content: Text(template.name(nepali) ?? ''),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog, false),
                  child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
              FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove'))),
            ],
          );
        });
    if (sure != true || !mounted) return;
    setState(() => _deleteError = null);
    try {
      await widget.days.deleteTemplate(template.id!);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        setState(() =>
            _deleteError = friendlyError(error, nepali: context.usesNepali));
      }
    }
  }

  Widget _row(BuildContext context, EventTemplate template) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final name = template.name(nepali) ?? copy(ne: 'सूची', en: 'List');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Row(children: [
          Expanded(
            child: ListTile(
              key: ValueKey('day-template-${template.key}'),
              title: Text(name),
              onTap: widget.enabled
                  ? () => widget.onPick(template.drafts())
                  : null,
              trailing: template.canDelete ? null : const RowArrow(),
            ),
          ),
          if (template.canDelete)
            IconButton(
                key: ValueKey('day-template-delete-${template.id}'),
                tooltip: copy(ne: '$name हटाउनुहोस्', en: 'Remove $name'),
                onPressed: widget.enabled ? () => _delete(template) : null,
                icon: const AppIcon(AppGlyph.removeCircle)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final builtIn = _builtIn;
    final own = _family ?? const <EventTemplate>[];
    final empty = builtIn?.any((t) => t.key == 'EMPTY') == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        header: true,
        child: Text(copy(ne: 'कसरी सुरु गर्ने?', en: 'How shall we start?'),
            style: theme.textTheme.titleMedium),
      ),
      const SizedBox(height: 8),
      if (own.isNotEmpty) ...[
        Text(copy(ne: 'हाम्रो परिवारको तरिका', en: 'Our family’s way'),
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        for (final template in own) _row(context, template),
      ],
      if (builtIn != null)
        for (final template in builtIn) _row(context, template),
      if (_deleteError != null)
        Text(_deleteError!, style: TextStyle(color: theme.colorScheme.error)),
      if (builtIn == null && _error == null) const BusyLine(),
      if (_error != null) ...[
        Text(
            copy(
                    ne: 'सुझावहरू आउन सकेनन्। ${friendlyError(_error!, nepali: true)}',
                    en: 'The suggestions did not load. ${friendlyError(_error!, nepali: false)}'),
            key: const ValueKey('day-templates-failed')),
        TextButton.icon(
            style: context.redWords,
            onPressed: _load,
            icon: const AppIcon(AppGlyph.refresh),
            label:
                Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
      ],
      // Starting empty needs nothing from the server.
      if (!empty)
        OutlinedButton(
            key: const ValueKey('day-template-none'),
            onPressed: widget.enabled ? () => widget.onPick([DayDraft()]) : null,
            child: Text(copy(ne: 'खाली सूचीबाट', en: 'Start with an empty list'),
                textAlign: TextAlign.center)),
    ]);
  }
}

/// "Keep this as our family's way", offered after saving a new event.
Future<void> offerToKeepTemplate(BuildContext context, EventDaysApi days,
        String? familyId, List<DayDraft> drafts) =>
    showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _KeepTemplateDialog(days, familyId, drafts));

class _KeepTemplateDialog extends StatefulWidget {
  const _KeepTemplateDialog(this.days, this.familyId, this.drafts);

  final EventDaysApi days;
  final String? familyId;
  final List<DayDraft> drafts;

  @override
  State<_KeepTemplateDialog> createState() => _KeepTemplateDialogState();
}

class _KeepTemplateDialogState extends State<_KeepTemplateDialog> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name.text.isEmpty) {
      _name.text = context.launchText(
          ne: 'हाम्रो परिवारको तरिका', en: 'Our family’s way');
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 100) {
      setState(() => _error = context.launchText(
          ne: 'छोटो नाम लेख्नुहोस्।', en: 'Write a short name.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.days.keepTemplate(widget.familyId, name, widget.drafts);
      if (!mounted) return;
      final done = context.launchText(
          ne: 'अर्को पटकका लागि राखियो।', en: 'Kept for next time.');
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error, nepali: context.usesNepali);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return AppDialog(
      scrollable: true,
      title: Text(copy(
          ne: 'अर्को पटकका लागि राख्ने?', en: 'Keep this for next time?')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(copy(
            ne: 'कार्यक्रमका नाम र दिनको दूरी मात्र राखिन्छ। मानिस र ठाउँ राखिँदैन।',
            en: 'Only the program names and the days between them are kept. No people or places.')),
        const SizedBox(height: 12),
        TextField(
            key: const ValueKey('keep-template-name'),
            controller: _name,
            enabled: !_busy,
            // A long name takes another line, never half a word.
            minLines: 1,
            maxLines: 4,
            decoration:
                InputDecoration(labelText: copy(ne: 'नाम', en: 'Name'))),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ]),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(copy(ne: 'अहिले होइन', en: 'Not now'))),
        FilledButton(
            key: const ValueKey('keep-template-save'),
            onPressed: _busy ? null : _save,
            child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
      ],
    );
  }
}
