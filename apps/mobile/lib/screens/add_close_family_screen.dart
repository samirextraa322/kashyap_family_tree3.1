import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/birth_date_words.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import '../services/families.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import '../widgets/notification_invite.dart';
import '../widgets/date_typing.dart';
import '../widgets/other_parent.dart';
import '../widgets/family_date_picker.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import 'access_invite_screen.dart';
import 'community/community_photo.dart' show communityUploadId;
import 'my_change_requests_screen.dart';
import '../widgets/my_birth_date.dart';

/// The most people one sending may carry; the server holds the same limit.
const familySendingLimit = 12;

Future<void> openAddCloseFamily(BuildContext context, GenealogyApiService api) =>
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => AddCloseFamilyScreen(api: api)));

/// Somebody who is already in the tree, or already waiting to be: shown filled
/// in and not to be typed again.
class _Known {
  const _Known(this.name, this.gender,
      {this.personId, this.requestId, this.waiting = false});
  final String name, gender;
  final String? personId, requestId;
  final bool waiting;
}

/// What is typed in one row.
class _Entry {
  _Entry(this.id);
  final String id;
  final name = TextEditingController(), born = TextEditingController();
  String? living, gender, existingId, existingName;
  String? secondParent;
  String calendar = 'BS';
  bool notTheSame = false, more = false;

  bool get empty =>
      existingId == null && name.text.trim().isEmpty && typedDate(born.text).isEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name.text,
        'born': born.text,
        'calendar': calendar,
        if (secondParent != null) 'secondParent': secondParent,
        if (living != null) 'living': living,
        if (gender != null) 'gender': gender,
        if (existingId != null) 'existingId': existingId,
        if (existingName != null) 'existingName': existingName,
        if (notTheSame) 'notTheSame': true,
      };

  void dispose() {
    name.dispose();
    born.dispose();
  }
}

/// One person of the answer, with what the finish page needs about them.
class _Sent {
  const _Sent(this.slot, this.title, this.name, this.living, this.status,
      this.confirmation, this.needsBirthDate);
  final String slot, title, name, status;
  final String? confirmation;
  final bool living, needsBirthDate;

  /// In the tree already: nobody had to say yes.
  bool get added => confirmation == _added;
  static const _added = 'ADDED';
}

enum _Step { form, check, done }

/// Father, mother, spouse, children and grandparents on one page, sent once.
/// The server checks each of them exactly like a single addition.
class AddCloseFamilyScreen extends StatefulWidget {
  const AddCloseFamilyScreen({
    super.key,
    required this.api,
    this.focus,
    this.personId,
    this.countsAtOnce,
  });

  final GenealogyApiService api;

  /// The place to bring into view: `f`, `m`, `s`, or `c` for a child.
  final String? focus;

  /// Optional known person id from the caller to start fetching in parallel.
  final String? personId;

  /// Optional initial answer for whether additions apply immediately.
  final bool? countsAtOnce;

  @override
  State<AddCloseFamilyScreen> createState() => _AddCloseFamilyScreenState();
}

class _AddCloseFamilyScreenState extends State<AddCloseFamilyScreen> {
  late final int _session;
  late final _family = widget.api.captureFamily();
  late final _draft = widget.api.familyDraft;
  _Step _step = _Step.form;
  bool _loading = true, _failed = false, _outside = false, _sending = false;
  bool _expired = false;
  String? _personId, _message;

  /// Nobody else is in the member's own family yet, so what is sent is added.
  bool _atOnce = false;

  /// Parents of the member, and of each of those parents. A list per place:
  /// `''` for the member's own parents, then by the parent's slot.
  final Map<String, List<_Known>> _parentsOf = {};
  List<_Known> _spouses = [], _children = [];

  final Map<String, _Entry> _entries = {};
  final Map<String, String> _errors = {};
  final Map<String, GlobalKey> _keys = {};
  final Set<String> _open = {};

  /// Parents sent while this draft lives, so their own parents can follow.
  Map<String, Map<String, dynamic>> _sentParents = {};
  String _sendingId = communityUploadId();
  Timer? _saving;
  final List<_Sent> _results = [];

  /// Rows the server held back, by slot: the people it found, or none when the
  /// row only waits for its parent.
  final Map<String, List<Map<String, dynamic>>> _held = {};
  final Set<String> _settled = {};

  bool get _current =>
      mounted && !_expired && widget.api.pushSessionGeneration == _session&&
      _family.isCurrent;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _family;
    _draft;
    _atOnce = widget.countsAtOnce ?? false;
    widget.api.sessionChanges.addListener(_sessionChanged);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    if (_saving?.isActive ?? false) {
      _saving!.cancel();
      unawaited(_save());
    }
    for (final entry in _entries.values) {
      entry.dispose();
    }
    super.dispose();
  }

  void _sessionChanged() {
    if (!mounted || _expired || _current) return;
    _saving?.cancel();
    setState(() {
      _expired = true;
      for (final entry in _entries.values) {
        entry.name.clear();
        entry.born.clear();
      }
      _parentsOf.clear();
      _spouses = [];
      _children = [];
      _results.clear();
      _held.clear();
    });
  }

  // ------------------------------------------------------------------ loading

  Future<(T?, Object?)> _capture<T>(Future<T> work) async {
    try {
      return (await work, null);
    } catch (error) {
      return (null, error);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    // Kick off independent calls in parallel so the form does not wait on a
    // long chain of sequential round trips.
    final draftWork = _capture(_draft.read());
    final waitingWork = _capture(widget.api.myWaitingAdditions());
    final hintedId = widget.personId;
    final hintedMeWork = hintedId != null && hintedId.isNotEmpty
        ? _capture(widget.api.getPerson(hintedId))
        : null;
    // Only used for hint text on step 2; never blocks showing the form.
    unawaited(loadActiveFamily(widget.api).then((family) {
      if (_current && family != null && _atOnce != family.additionsCountAtOnce) {
        setState(() => _atOnce = family.additionsCountAtOnce);
      }
    }).catchError((Object _) {}));
    try {
      final id = (await widget.api.getMyProfile())['personId'];
      if (!_current) return;
      if (id is! String || id.isEmpty) {
        setState(() {
          _outside = true;
          _loading = false;
        });
        return;
      }
      _personId = id;
      final draftResult = await draftWork;
      if (!_current) return;
      if (draftResult.$2 != null) throw draftResult.$2!;
      final draft = draftResult.$1;
      if (draft != null && _entries.isEmpty) _restore(draft);

      final meWork = (hintedMeWork != null && id == hintedId)
          ? hintedMeWork
          : _capture(widget.api.getPerson(id));
      final (meResult, waitingResult) = await (meWork, waitingWork).wait;
      if (!_current) return;
      if (meResult.$2 != null) throw meResult.$2!;
      if (waitingResult.$2 != null) throw waitingResult.$2!;
      await _loadFamily(
        preloadedMe: meResult.$1,
        preloadedWaiting: waitingResult.$1,
      );
      if (!_current) return;
      // A place that is taken now keeps nothing that was typed for it.
      _entries.removeWhere((slot, entry) => !_hasRow(slot));
      final focus = widget.focus;
      if (focus == 'c' && _childSlots.isEmpty) _entry('c1');
      setState(() => _loading = false);
      if (focus != null) {
        _showRow(focus == 'c' ? _childSlots.first : focus);
      }
    } catch (_) {
      if (_current) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  void _restore(Map<String, dynamic> draft) {
    if (draft['sendingId'] case final String id) _sendingId = id;
    if (draft['sent'] case final Map sent) {
      _sentParents = {
        for (final entry in sent.entries)
          if (entry.value is Map)
            '${entry.key}': Map<String, dynamic>.from(entry.value as Map),
      };
    }
    if (draft['entries'] case final Map entries) {
      for (final item in entries.entries) {
        final raw = item.value;
        if (raw is! Map || raw['id'] is! String) continue;
        final entry = _Entry(raw['id'] as String)
          ..name.text = '${raw['name'] ?? ''}'
          ..born.text = '${raw['born'] ?? ''}'
          ..secondParent = raw['secondParent'] as String?
          ..calendar = raw['calendar'] == 'AD' ? 'AD' : 'BS'
          ..living = raw['living'] as String?
          ..gender = raw['gender'] as String?
          ..existingId = raw['existingId'] as String?
          ..existingName = raw['existingName'] as String?
          ..notTheSame = raw['notTheSame'] == true;
        entry.more = entry.born.text.isNotEmpty;
        _watch(entry);
        _entries['${item.key}'] = entry;
      }
    }
  }

  Future<void> _loadFamily({
    PersonDetail? preloadedMe,
    WaitingAdditions? preloadedWaiting,
  }) async {
    late final PersonDetail me;
    late final WaitingAdditions waiting;
    if (preloadedMe != null && preloadedWaiting != null) {
      me = preloadedMe;
      waiting = preloadedWaiting;
    } else {
      final results = await (
        preloadedMe != null
            ? Future.value(preloadedMe)
            : widget.api.getPerson(_personId!),
        preloadedWaiting != null
            ? Future.value(preloadedWaiting)
            : widget.api.myWaitingAdditions(),
      ).wait;
      me = results.$1;
      waiting = results.$2;
    }
    if (!mounted || !_current) return;
    final nepali = context.usesNepali;
    _Known inTree(PersonSummary? person, String id) => _Known(
        person?.displayName(nepali) ?? '', person?.gender.name.toUpperCase() ?? '',
        personId: id);
    List<_Known> parentsIn(PersonDetail person) =>
        [for (final r in person.parents) inTree(r.person, r.targetPersonId)];
    _Known pending(WaitingAddition item) => _Known(
        item.name(context), item.gender,
        requestId: item.id, waiting: true);
    List<_Known> waitingOn(Iterable<WaitingAddition> items, String type) =>
        [for (final item in items) if (item.type == type) pending(item)];

    // A sent parent that is no longer waiting was added or refused. One chosen
    // from the tree is never in that list, so it stays until the server says.
    _sentParents.removeWhere((_, sent) =>
        sent['chosen'] != true && waiting.byId('${sent['requestId']}') == null);
    final own = waiting.on(_personId!);
    _parentsOf[''] = [
      ...parentsIn(me),
      ...waitingOn(own, 'ADD_PARENT'),
    ];
    _spouses = [
      for (final r in me.spouses) inTree(r.person, r.targetPersonId),
      ...waitingOn(own, 'ADD_SPOUSE'),
    ];
    _children = [
      for (final r in me.children) inTree(r.person, r.targetPersonId),
      ...waitingOn(own, 'ADD_CHILD'),
    ];
    final blocks = [
      for (final block in _blocks())
        if (block.known != null) block,
    ];
    final fetchedParents = await Future.wait([
      for (final block in blocks)
        block.known!.personId != null
            ? _capture(widget.api.getPerson(block.known!.personId!))
            : Future.value((null, null)),
    ]);
    if (!_current) return;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final parent = block.known!;
      final above = <_Known>[];
      if (parent.personId != null) {
        final person = fetchedParents[i].$1;
        if (person is PersonDetail) {
          above.addAll(parentsIn(person));
        }
        above.addAll(waitingOn(waiting.on(parent.personId!), 'ADD_PARENT'));
      } else {
        above.addAll(
            waitingOn(waiting.onWaiting(parent.requestId!), 'ADD_PARENT'));
      }
      _parentsOf[block.slot] = above;
    }
  }

  // ------------------------------------------------------------------ places

  /// The known father, mother and anybody else among [people].
  static (_Known?, _Known?, List<_Known>) _bySex(List<_Known> people) {
    _Known? father, mother;
    final others = <_Known>[];
    for (final person in people) {
      if (person.gender == 'MALE' && father == null) {
        father = person;
      } else if (person.gender == 'FEMALE' && mother == null) {
        mother = person;
      } else {
        others.add(person);
      }
    }
    return (father, mother, others);
  }

  /// The member's parents: known ones, and a row for each one still missing.
  List<({String slot, _Known? known})> _blocks() {
    final people = _parentsOf[''] ?? const <_Known>[];
    final (father, mother, others) = _bySex(people);
    final room = people.length < 2;
    final sentFather = _sentParent('f'), sentMother = _sentParent('m');
    return [
      if ((father ?? sentFather) != null || room)
        (slot: 'f', known: father ?? sentFather),
      if ((mother ?? sentMother) != null || room)
        (slot: 'm', known: mother ?? sentMother),
      for (var i = 0; i < others.length; i++) (slot: 'p$i', known: others[i]),
    ];
  }

  _Known? _sentParent(String slot) {
    final sent = _sentParents[slot];
    return sent == null
        ? null
        : _Known('${sent['name']}', '',
            requestId: sent['requestId'] as String?, waiting: true);
  }

  /// The rows for the parents of one parent; a known one has no row.
  List<({String slot, _Known? known})> _above(String parent) {
    final people = _parentsOf[parent] ?? const <_Known>[];
    final (father, mother, others) = _bySex(people);
    final room = people.length < 2;
    return [
      if (father != null || room) (slot: '${parent}f', known: father),
      if (mother != null || room) (slot: '${parent}m', known: mother),
      for (var i = 0; i < others.length; i++)
        (slot: '$parent-p$i', known: others[i]),
    ];
  }

  List<String> get _childSlots =>
      [for (final slot in _entries.keys) if (slot.startsWith('c')) slot];

  /// Every row that can be typed in, parents before their parents.
  List<String> _rowSlots() {
    final blocks = _blocks();
    return [
      for (final block in blocks)
        if (block.known == null) block.slot,
      for (final block in blocks)
        for (final row in _above(block.slot))
          if (row.known == null) row.slot,
      if (_spouses.isEmpty && _sentParents['s'] == null) 's',
      ..._childSlots,
    ];
  }

  bool _hasRow(String slot) => _rowSlots().contains(slot);

  _Entry _entry(String slot) => _entries.putIfAbsent(slot, () {
        final entry = _Entry(communityUploadId().substring(0, 8));
        _watch(entry);
        return entry;
      });

  void _watch(_Entry entry) {
    entry.name.addListener(_changed);
    entry.born.addListener(_changed);
  }

  String _typed = '';

  /// Keeps what was typed, and takes the old mistake away.
  void _changed() {
    final now = [for (final e in _entries.values) '${e.name.text}|${e.born.text}']
        .join('\n');
    if (now == _typed || !_current) return;
    _typed = now;
    _later();
    setState(() {});
  }

  void _later() {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() {
    final kept = {
      for (final item in _entries.entries)
        if (!item.value.empty || item.key.startsWith('c'))
          item.key: item.value.toJson(),
    };
    return _draft.write(kept.isEmpty
        ? null
        : {'sendingId': _sendingId, 'entries': kept, 'sent': _sentParents});
  }

  void _set(VoidCallback change) {
    if (!_current || _sending) return;
    setState(change);
    _later();
  }

  // ------------------------------------------------------------------ words

  String _title(String slot) {
    final copy = context.launchText;
    switch (slot) {
      case 'f':
        return copy(ne: 'बुबा', en: 'Father');
      case 'm':
        return copy(ne: 'आमा', en: 'Mother');
      case 's':
        return copy(ne: 'जीवनसाथी', en: 'Spouse');
      case 'ff':
        return copy(ne: 'बुबाको बुबा', en: 'Father’s father');
      case 'fm':
        return copy(ne: 'बुबाको आमा', en: 'Father’s mother');
      case 'mf':
        return copy(ne: 'आमाको बुबा', en: 'Mother’s father');
      case 'mm':
        return copy(ne: 'आमाको आमा', en: 'Mother’s mother');
    }
    if (slot.startsWith('c')) return copy(ne: 'सन्तान', en: 'Child');
    if (slot.length == 2 && slot.startsWith('p')) {
      return copy(ne: 'आमाबुबा', en: 'Parent');
    }
    // The parents of a parent recorded as neither man nor woman.
    final parent = slot.substring(0, 2);
    final name = _blocks()
            .where((b) => b.slot == parent)
            .firstOrNull
            ?.known
            ?.name ??
        '';
    if (slot.contains('-')) return copy(ne: '$nameका आमाबुबा', en: 'Parent of $name');
    return slot.endsWith('f')
        ? copy(ne: '$nameको बुबा', en: '$name’s father')
        : copy(ne: '$nameको आमा', en: '$name’s mother');
  }

  String _parentsTitle(String parent) {
    final copy = context.launchText;
    return switch (parent) {
      'f' => copy(ne: 'बुबाका आमाबुबा', en: 'Father’s parents'),
      'm' => copy(ne: 'आमाका आमाबुबा', en: 'Mother’s parents'),
      _ => () {
          final name =
              _blocks().firstWhere((b) => b.slot == parent).known?.name ?? '';
          return copy(ne: '$nameका आमाबुबा', en: '$name’s parents');
        }(),
    };
  }

  /// The parent's slot of a grandparent's slot, or null.
  static String? _parentSlot(String slot) => switch (slot) {
        'ff' || 'fm' => 'f',
        'mf' || 'mm' => 'm',
        _ when slot.length == 3 && slot.startsWith('p') => slot.substring(0, 2),
        _ => null,
      };

  String _nameOf(_Entry entry) => entry.existingName ?? entry.name.text.trim();

  // ------------------------------------------------------------------ sending

  /// The rows in the order the server keeps: a parent before their parent.
  List<String> _filled() => [
        for (final slot in _rowSlots())
          if (_entries[slot] case final entry? when !entry.empty) slot,
      ];

  String? _wrong(String slot) {
    final copy = context.launchText;
    final entry = _entries[slot]!;
    if (entry.existingId == null) {
      if (entry.name.text.trim().isEmpty) {
        return copy(ne: 'नाम लेख्नुहोस्।', en: 'Write the name.');
      }
      if (entry.living == null) {
        return copy(
            ne: 'जीवित कि दिवंगत, छान्नुहोस्।',
            en: 'Choose living or passed away.');
      }
      final born = typedDate(entry.born.text);
      if (born.isNotEmpty &&
          !validBirthDate(born, entry.calendar) &&
          !(entry.calendar == 'BS' && RegExp(r'^\d{4}$').hasMatch(born))) {
        return entry.calendar == 'BS'
            ? copy(
                ne: 'पूरा मिति वा साल मात्र लेख्नुहोस्।',
                en: 'Write the whole date, or only the year.')
            : copy(
                ne: 'पूरा जन्म मिति लेख्नुहोस्: साल महिना दिन।',
                en: 'Write the whole birth date: year, month and day.');
      }
    }
    final parent = _parentSlot(slot);
    if (parent != null &&
        _blocks().where((b) => b.slot == parent).firstOrNull?.known == null &&
        (_entries[parent]?.empty ?? true)) {
      return parent == 'f'
          ? copy(ne: 'पहिले बुबाको नाम लेख्नुहोस्।', en: 'Write your father’s name first.')
          : copy(ne: 'पहिले आमाको नाम लेख्नुहोस्।', en: 'Write your mother’s name first.');
    }
    return null;
  }

  Future<void> _pickBorn(_Entry entry) async {
    if (!_current || _sending) return;
    final bs = entry.calendar == 'BS';
    final typed = typedDate(entry.born.text);
    final nepalNow = nepalWallClock(DateTime.now());
    final today = DateTime.utc(nepalNow.year, nepalNow.month, nepalNow.day);
    final picked = await showFamilyDatePicker(
      context,
      initial: bs
          ? (BsDay.parse(typed) ?? BsDay.parse('$typed-01-01'))?.ad
          : parseIsoDateOnly(typed),
      first: DateTime.utc(1900),
      last: today,
      startInBs: bs,
      startWithYear: true,
      title: context.launchText(ne: 'जन्म मिति छान्नुहोस्', en: 'Choose birth date'),
    );
    if (!_current || _sending || picked == null) return;
    _set(() {
      entry.calendar = picked.bs == null ? 'AD' : 'BS';
      entry.born.text =
          picked.bs?.iso ?? picked.ad.toIso8601String().substring(0, 10);
    });
  }

  void _check() {
    if (!_current) return;
    final filled = _filled();
    setState(() {
      _errors.clear();
      _message = null;
      for (final slot in filled) {
        if (_wrong(slot) case final why?) _errors[slot] = why;
      }
      if (filled.isEmpty) {
        _message = context.launchText(
            ne: 'कम्तीमा एक जनाको नाम लेख्नुहोस्।',
            en: 'Write at least one name.');
      } else if (filled.length > familySendingLimit) {
        _message = context.launchText(
            ne: 'एक पटकमा बढीमा १२ जना पठाउन सकिन्छ। बाँकी पछि पठाउनुहोस्।',
            en: 'At most 12 people can be sent at once. Send the others later.');
      }
      if (_errors.isEmpty && _message == null) _step = _Step.check;
    });
    if (_errors.isNotEmpty) _showRow(_errors.keys.first);
    unawaited(_save());
  }

  void _showRow(String slot) {
    final parent = _parentSlot(slot);
    if (parent != null) setState(() => _open.add(parent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _keys[slot]?.currentContext;
      if (mounted && box != null) Scrollable.ensureVisible(box, alignment: .2);
    });
  }

  Map<String, dynamic> _row(String slot) {
    final entry = _entries[slot]!;
    String key(String s) => '$s-${_entries[s]!.id}';
    final parent = _parentSlot(slot);
    final above = parent == null
        ? null
        : _blocks().where((b) => b.slot == parent).firstOrNull?.known;
    final name = entry.name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final born = typedDate(entry.born.text);
    return {
      'key': key(slot),
      'relation': slot == 's'
          ? 'SPOUSE'
          : slot.startsWith('c')
              ? 'CHILD'
              : 'PARENT',
      if (parent != null)
        'of': above == null
            ? {'key': key(parent)}
            : above.personId != null
                ? {'personId': above.personId}
                : {'requestId': above.requestId},
      if (entry.existingId != null) 'existingPersonId': entry.existingId,
      // Only somebody still recorded as a husband or wife: a kept draft may be older than that.
      if (slot.startsWith('c') &&
          _spouses.any((s) => s.personId != null && s.personId == entry.secondParent))
        'secondParentPersonId': entry.secondParent,
      if (entry.existingId == null) ...{
        RegExp('[\u0900-\u097F]').hasMatch(name)
            ? 'primaryNameNepali'
            : 'primaryNameEnglish': name,
        'livingStatus': entry.living,
        // The row says father or mother; a spouse or child is only what was said.
        'gender': slot == 's' || slot.startsWith('c')
            ? entry.gender ?? 'UNKNOWN'
            : slot.endsWith('f')
                ? 'MALE'
                : 'FEMALE',
        if (born.isNotEmpty && entry.calendar == 'AD') 'birthDateAd': born,
        if (born.isNotEmpty && entry.calendar == 'BS')
          born.length == 4 ? 'birthYearBs' : 'birthDateBs':
              born.length == 4 ? int.parse(born) : born,
        if (entry.notTheSame) 'notTheSame': true,
      },
    };
  }

  Future<void> _send() => _family.run(_sendInFamily);

  Future<void> _sendInFamily() async {
    if (!_current || _sending) return;
    final filled = _filled();
    if (filled.isEmpty) return;
    setState(() {
      _sending = true;
      _message = null;
    });
    await _save();
    final rows = [for (final slot in filled) _row(slot)];
    final slots = {
      for (var i = 0; i < filled.length; i++) rows[i]['key'] as String: filled[i]
    };
    // Said before anything changes, while the rows are still as typed.
    final said = {
      for (final slot in filled)
        slot: (
          title: _title(slot),
          name: _nameOf(_entries[slot]!),
          living: _entries[slot]!.living == 'LIVING',
          chosen: _entries[slot]!.existingId != null,
        ),
    };
    try {
      final answer = await widget.api.requestJson('/change-requests/family-sending',
          method: 'POST', data: {'sendingId': _sendingId, 'people': rows});
      if (!_current) return;
      if (answer is! Map || answer['people'] is! List) {
        throw const FormatException('Malformed answer');
      }
      _held.clear();
      _settled.clear();
      var anyAdded = false;
      for (final row in answer['people'] as List) {
        if (row is! Map) continue;
        final slot = slots[row['key']];
        if (slot == null) continue;
        final status = '${row['status']}';
        final who = said[slot]!;
        if (status == 'DUPLICATE' || status == 'NEEDS_PARENT') {
          _held[slot] = [
            if (row['candidates'] case final List people)
              for (final p in people)
                if (p is Map) Map<String, dynamic>.from(p),
          ];
          continue;
        }
        _results.removeWhere((r) => r.slot == slot);
        final added = row['added'] == true;
        anyAdded |= added;
        _results.add(_Sent(
            slot,
            who.title,
            who.name,
            who.living,
            status,
            added ? _Sent._added : row['confirmation'] as String?,
            row['confirmationReason'] == 'REQUESTER_BIRTH_DATE_MISSING'));
        markNotificationWorthyAct(widget.api);
        if (!added &&
            row['requestId'] is String &&
            (slot == 'f' || slot == 'm' || slot == 's')) {
          _sentParents[slot] = {
            'requestId': row['requestId'],
            'name': who.name,
            if (who.chosen) 'chosen': true,
          };
        }
        _entries.remove(slot)?.dispose();
      }
      if (_entries.values.every((entry) => entry.empty)) {
        // Everything is with the server: the phone keeps nothing.
        for (final entry in _entries.values) {
          entry.dispose();
        }
        _entries.clear();
        _sentParents = {};
        _sendingId = communityUploadId();
      }
      await _save();
      try {
        await _loadFamily();
      } catch (_) {
        // The finish page stands without it.
      }
      if (!_current) return;
      setState(() => _step = _Step.done);
      // A grandparent waited for a parent who is in the tree already now: it
      // goes straight on. Each time somebody is added, so this ends.
      if (anyAdded &&
          _held.isNotEmpty &&
          _held.entries.every((h) =>
              h.value.isEmpty &&
              _blocks().any((b) =>
                  b.slot == _parentSlot(h.key) && b.known?.personId != null))) {
        _sending = false;
        await _send();
      }
    } catch (error) {
      if (!_current) return;
      final rowKey = error is ApiRequestException ? error.rowKey : null;
      final slot = slots[rowKey];
      setState(() {
        if (slot != null) {
          _step = _Step.form;
          _errors
            ..clear()
            ..[slot] = _refusal(error);
          _message = context.launchText(
              ne: 'केही पनि पठाइएको छैन। तल देखाइएको ठाउँ मिलाउनुहोस्।',
              en: 'Nothing was sent. Put right the row marked below.');
        } else {
          _message = isConnectionProblem(error)
              ? context.launchText(
                  ne: 'जवाफ आएन। फेरि “पठाउनुहोस्” थिच्नुहोस्; कोही दुई पटक थपिँदैन।',
                  en: 'No answer came. Press Send again; nobody is added twice.')
              : _refusal(error);
        }
      });
      if (error is ApiRequestException &&
          (error.errorCode?.startsWith('WAITING_PERSON_') ?? false) &&
          slot != null) {
        // The parent it stood on was decided meanwhile.
        _sentParents.remove(_parentSlot(slot));
        try {
          await _loadFamily();
        } catch (_) {}
        if (!_current) return;
        setState(() {});
        await _save();
      }
      if (slot != null) _showRow(slot);
    } finally {
      if (_current) setState(() => _sending = false);
    }
  }

  String _refusal(Object error) {
    final copy = context.launchText;
    return switch (error is ApiRequestException ? error.errorCode : null) {
      'FAMILY_SENDING_SAME_TWICE' =>
        copy(ne: 'यही नाम दुई पटक लेखिएको छ।', en: 'This name is written twice.'),
      'REQUESTER_NOT_LINKED' => copy(
          ne: 'पहिले वंशवृक्षमा जोडिनुहोस्।',
          en: 'Join the family tree first.'),
      _ => friendlyError(error, nepali: context.usesNepali),
    };
  }

  // ------------------------------------------------------------------ pages

  Widget _chips(String keyName, List<(String, String)> choices, String? value,
          ValueChanged<String> onTap) =>
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final (code, label) in choices)
          ChoiceChip(
              key: Key('$keyName-$code'),
              label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
              selected: value == code,
              onSelected: (_) => onTap(code)),
      ]);

  Widget _knownCard(String slot, _Known person) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return SoftCard(
      key: Key('family-known-$slot'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: MergeSemantics(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_title(slot), style: theme.bodySmall),
                Text(person.name, style: theme.titleMedium),
                const SizedBox(height: 4),
                Row(children: [
                  AppIcon(person.waiting ? AppGlyph.waiting : AppGlyph.lock,
                      size: 18, color: context.colors.muted),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text(
                          person.waiting
                              ? copy(
                                  ne: 'थपिन पर्खँदै',
                                  en: 'Waiting to be added')
                              : copy(
                                  ne: 'वंशवृक्षमा हुनुहुन्छ',
                                  en: 'Already in the tree'),
                          style: theme.bodySmall)),
                ]),
              ]),
        ),
      ),
    );
  }

  Widget _rowCard(String slot) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final entry = _entry(slot);
    final asked = slot == 's' || slot.startsWith('c');
    final written = entry.name.text.trim().isNotEmpty;
    final error = _errors[slot];
    return KeyedSubtree(
      key: _keys.putIfAbsent(slot, GlobalKey.new),
      child: SoftCard(
        key: Key('family-row-$slot'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_title(slot), style: theme.titleMedium),
                const SizedBox(height: 8),
                if (entry.existingId != null) ...[
                  Text(entry.existingName ?? '', style: theme.bodyLarge),
                  Text(
                      copy(
                          ne: 'वंशवृक्षबाट छानिएको',
                          en: 'Chosen from the tree'),
                      style: theme.bodySmall),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(style: context.redWords, 
                        key: Key('family-unchoose-$slot'),
                        onPressed: () => _set(() {
                              entry.existingId = null;
                              entry.existingName = null;
                            }),
                        child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change'))),
                  ),
                ] else ...[
                  Text(
                      copy(
                          ne: 'नाम (नेपाली वा अंग्रेजी)',
                          en: 'Name, in Nepali or English'),
                      style: theme.bodySmall),
                  const SizedBox(height: 4),
                  TextField(
                    key: Key('family-name-$slot'),
                    controller: entry.name,
                    maxLength: 100,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(counterText: ''),
                  ),
                  if (slot.startsWith('c'))
                    OtherParentQuestion(
                      spouses: {for (final spouse in _spouses)
                        if (spouse.personId != null) spouse.personId!: spouse.name},
                      value: entry.secondParent,
                      onChanged: _sending ? null : (value) => _set(() => entry.secondParent = value),
                    ),
                  if (written) ...[
                    const SizedBox(height: 8),
                    _chips(
                        'family-living-$slot',
                        [
                          ('LIVING', copy(ne: 'जीवित', en: 'Living')),
                          ('DECEASED', copy(ne: 'दिवंगत', en: 'Passed away')),
                        ],
                        entry.living,
                        (code) => _set(() {
                              entry.living = code;
                              _errors.remove(slot);
                            })),
                  ],
                  if (written && asked) ...[
                    const SizedBox(height: 8),
                    Text(
                        copy(
                            ne: 'पुरुष कि महिला (नछाने पनि हुन्छ)',
                            en: 'Man or woman (you may leave this)'),
                        style: theme.bodySmall),
                    _chips(
                        'family-gender-$slot',
                        [
                          ('MALE', copy(ne: 'पुरुष', en: 'Man')),
                          ('FEMALE', copy(ne: 'महिला', en: 'Woman')),
                        ],
                        entry.gender,
                        (code) => _set(() => entry.gender =
                            entry.gender == code ? null : code)),
                  ],
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(style: context.redWords, 
                        key: Key('family-more-$slot'),
                        onPressed: () => _set(() => entry.more = !entry.more),
                        icon: AppIcon(
                            entry.more ? AppGlyph.collapse : AppGlyph.expand),
                        label: Text(entry.more
                            ? copy(ne: 'कम देखाउनुहोस्', en: 'Less')
                            : copy(ne: 'थप (जन्म मिति)', en: 'More (birth date)'))),
                  ),
                  if (entry.more) ...[
                    _chips(
                        'family-calendar-$slot',
                        [
                          ('BS', copy(ne: 'वि.सं.', en: 'BS')),
                          ('AD', copy(ne: 'ई.सं.', en: 'AD')),
                        ],
                        entry.calendar,
                        (code) => _set(() => entry.calendar = code)),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(style: context.redWords, 
                          key: Key('family-born-pick-$slot'),
                          onPressed: _sending ? null : () => _pickBorn(entry),
                          icon: const AppIcon(AppGlyph.calendar, size: 20),
                          label: Text(copy(
                              ne: 'पात्रोबाट मिति छान्नुहोस्',
                              en: 'Choose the date'))),
                    ),
                    TextField(
                      key: Key('family-born-$slot'),
                      controller: entry.born,
                      keyboardType: TextInputType.datetime,
                      inputFormatters: dateTyping,
                      decoration: InputDecoration(
                          // Said to be an example, so it is not read as filled in.
                          hintText: copy(
                              ne: entry.calendar == 'BS'
                                  ? 'जस्तै २०४०-०५-१४'
                                  : 'जस्तै १९८३-०८-३०',
                              en: entry.calendar == 'BS'
                                  ? 'Example: 2040-05-14'
                                  : 'Example: 1983-08-30'),
                          hintMaxLines: 2),
                    ),
                    Text(
                        entry.calendar == 'BS'
                            ? copy(
                                ne: 'मिति यहाँ लेख्न पनि सकिन्छ। पूरा मिति थाहा नभए साल मात्र लेखे पुग्छ।',
                                en: 'You can also type the date here. If you do not know the day, the year is enough.')
                            : dateTypingHint(context, bs: false),
                        style: theme.bodySmall),
                    TypedDateWords(entry.born, bs: entry.calendar == 'BS'),
                  ],
                ],
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(error,
                        key: Key('family-error-$slot'),
                        style: theme.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.error)),
                  ),
                ],
              ]),
        ),
      ),
    );
  }

  Widget _place(({String slot, _Known? known}) place) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: place.known == null
            ? _rowCard(place.slot)
            : _knownCard(place.slot, place.known!),
      );

  List<Widget> _form() {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return [
      Text(
          copy(
              ne: 'जति थाहा छ त्यति मात्र लेख्नुहोस्। अरू खाली छोड्न सकिन्छ।',
              en: 'Write only those you know. The rest can stay empty.'),
          style: theme.bodyLarge),
      const SizedBox(height: 16),
      for (final block in _blocks()) ...[
        _place(block),
        if (_open.contains(block.slot) ||
            _above(block.slot).any((row) =>
                row.known != null || !(_entries[row.slot]?.empty ?? true)))
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final row in _above(block.slot)) _place(row)]),
          )
        else if (_above(block.slot).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: OutlinedButton.icon(
                key: Key('family-above-${block.slot}'),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52)),
                onPressed: () => _set(() => _open.add(block.slot)),
                icon: const AppIcon(AppGlyph.plus),
                label: Text(_parentsTitle(block.slot))),
          ),
      ],
      for (var i = 0; i < _spouses.length; i++) _place((slot: 's', known: _spouses[i])),
      if (_spouses.isEmpty)
        _place((slot: 's', known: _sentParent('s'))),
      for (var i = 0; i < _children.length; i++)
        _place((slot: 'c-known$i', known: _children[i])),
      for (final slot in _childSlots) _place((slot: slot, known: null)),
      OutlinedButton.icon(
          key: const Key('family-add-child'),
          style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52)),
          onPressed: _childSlots.length >= familySendingLimit
              ? null
              : () => _set(() {
                    var n = 1;
                    while (_entries.containsKey('c$n')) {
                      n++;
                    }
                    _entry('c$n');
                  }),
          icon: const AppIcon(AppGlyph.plus),
          label: Text(_childSlots.isEmpty
              ? copy(ne: 'सन्तान थप्नुहोस्', en: 'Add a child')
              : copy(ne: 'अर्को सन्तान', en: 'Another child'))),
      const SizedBox(height: 20),
      ..._said(),
      FilledButton(
          key: const Key('family-check'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _check,
          child: Text(copy(ne: 'जाँच्नुहोस्', en: 'Check'))),
    ];
  }

  List<Widget> _said() => [
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
                liveRegion: true,
                child: Text(_message!,
                    key: const Key('family-message'),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: Theme.of(context).colorScheme.error))),
          ),
      ];

  List<Widget> _checkPage() {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final nepali = context.usesNepali;
    return [
      Text(copy(ne: 'पठाउनुअघि हेर्नुहोस्', en: 'Look before you send'),
          style: theme.titleLarge),
      const SizedBox(height: 8),
      Text(
          _atOnce
              ? copy(
                  ne: 'तपाईंले पठाउनेबित्तिकै वंशवृक्षमा थपिनेछन्।',
                  en: 'They are added to your tree as soon as you send.')
              : copy(
                  ne: 'नातेदार वा परिवारको व्यवस्थापकले “हो” भनेपछि मात्र वंशवृक्षमा देखिन्छन्।',
                  en: 'They show in the tree only after a relative or a family admin says yes.'),
          style: theme.bodyLarge),
      const SizedBox(height: 16),
      for (final slot in _filled())
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SoftCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: MergeSemantics(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(_title(slot), style: theme.bodySmall),
                      Text(_nameOf(_entries[slot]!), style: theme.titleMedium),
                      Text(
                          [
                            if (_entries[slot]!.existingId != null)
                              copy(
                                  ne: 'वंशवृक्षबाट छानिएको',
                                  en: 'Chosen from the tree')
                            else ...[
                              _entries[slot]!.living == 'LIVING'
                                  ? copy(ne: 'जीवित', en: 'Living')
                                  : copy(ne: 'दिवंगत', en: 'Passed away'),
                              if (_entries[slot]!.gender == 'MALE')
                                copy(ne: 'पुरुष', en: 'Man'),
                              if (_entries[slot]!.gender == 'FEMALE')
                                copy(ne: 'महिला', en: 'Woman'),
                              if (birthDateWords(context,
                                      bs: _entries[slot]!.calendar == 'BS'
                                          ? _entries[slot]!.born.text.trim()
                                          : '',
                                      ad: _entries[slot]!.calendar == 'AD'
                                          ? _entries[slot]!.born.text.trim()
                                          : '')
                                  case final born?)
                                '${nepali ? 'जन्म' : 'Born'} $born',
                            ],
                          ].join(' · '),
                          style: theme.bodyMedium),
                    ]),
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      ..._said(),
      if (_sending) const BusyLine(),
      FilledButton(
          key: const Key('family-send'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _sending ? null : _send,
          child: Text(_atOnce
              ? copy(ne: 'थप्नुहोस्', en: 'Add them')
              : copy(ne: 'पठाउनुहोस्', en: 'Send'))),
      const SizedBox(height: 8),
      TextButton(style: context.redWords, 
          key: const Key('family-change'),
          onPressed: _sending
              ? null
              : () => setState(() {
                    _step = _Step.form;
                    _message = null;
                  }),
          child: Text(copy(ne: 'केही बदल्नुहोस्', en: 'Change something'))),
    ];
  }

  String _waitingWords(_Sent person) {
    final copy = context.launchText;
    if (person.added) {
      return copy(ne: 'वंशवृक्षमा थपियो', en: 'Added to the tree');
    }
    if (person.status == 'ALREADY_WAITING') {
      return copy(
          ne: 'पहिले नै पठाइएको थियो। “मेरा अनुरोधहरू” मा हेर्नुहोस्।',
          en: 'This was sent before. See it in My requests.');
    }
    final parent = _parentSlot(person.slot);
    return switch (person.confirmation) {
      'RELATIVE' => copy(ne: 'नातेदारको पुष्टि बाँकी', en: 'Waiting for a relative'),
      'FIRST' => parent == null
          ? copy(ne: 'पर्खँदै', en: 'Waiting')
          : copy(
              ne: '${_title(parent)} थपिएपछि जाँचिन्छ',
              en: 'Checked after ${_title(parent)} is added'),
      _ => copy(
          ne: 'परिवारको व्यवस्थापकले हेर्न बाँकी',
          en: 'Waiting for a family admin'),
    };
  }

  List<Widget> _heldCard(String slot) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final entry = _entries[slot];
    final people = _held[slot]!;
    if (entry == null || people.isEmpty) return const [];
    final parent = _parentSlot(slot);
    // Only a parent or spouse, standing on somebody who is in the tree, may be
    // chosen from it; the server holds the same rule.
    final mayChoose = !slot.startsWith('c') &&
        (parent == null ||
            _blocks()
                    .where((b) => b.slot == parent)
                    .firstOrNull
                    ?.known
                    ?.personId !=
                null);
    String describe(Map<String, dynamic> person) {
      final names = person['name'];
      final name = names is Map
          ? '${context.usesNepali ? names['ne'] ?? names['en'] ?? '' : names['en'] ?? names['ne'] ?? ''}'
          : '';
      final born = person['birthYearBs'];
      return born == null
          ? name
          : '$name · ${context.launchText(ne: 'जन्म', en: 'Born')} ${birthDateWords(context, bs: '$born') ?? born}';
    }

    void settle(VoidCallback change) => _set(() {
          change();
          _settled.add(slot);
        });

    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SoftCard(
          key: Key('family-duplicate-$slot'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${_title(slot)}: ${_nameOf(entry)}',
                      style: theme.titleMedium),
                  const SizedBox(height: 8),
                  if (_settled.contains(slot))
                    Text(
                        entry.existingId != null
                            ? copy(
                                ne: 'वंशवृक्षको व्यक्ति छानियो।',
                                en: 'The person in the tree is chosen.')
                            : copy(
                                ne: 'अर्कै व्यक्ति भनेर पठाइन्छ।',
                                en: 'Will be sent as somebody else.'),
                        style: theme.bodyLarge)
                  else ...[
                    Text(
                        copy(
                            ne: 'यस्तै नामको व्यक्ति वंशवृक्षमा पहिल्यै हुनुहुन्छ। उहाँ नै हुनुहुन्छ?',
                            en: 'Someone like this is already in the tree. Is it them?'),
                        style: theme.bodyLarge),
                    for (final person in people) ...[
                      const SizedBox(height: 12),
                      Text(describe(person), style: theme.titleSmall),
                      const SizedBox(height: 4),
                      OutlinedButton(
                          key: Key('family-same-$slot-${person['personId']}'),
                          onPressed: () => mayChoose
                              ? settle(() {
                                  entry.existingId = '${person['personId']}';
                                  entry.existingName =
                                      describe(person).split(' · ').first;
                                })
                              : _set(() {
                                  _entries.remove(slot)?.dispose();
                                  _held.remove(slot);
                                }),
                          child: Text(
                              mayChoose
                                  ? copy(ne: 'हो, उहाँ नै हुनुहुन्छ', en: 'Yes, that is them')
                                  : copy(
                                      ne: 'हो, थप्नु पर्दैन',
                                      en: 'Yes, leave this one out'),
                              textAlign: TextAlign.center)),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton(
                        key: Key('family-other-$slot'),
                        style: context.refusal,
                        onPressed: () => settle(() => entry.notTheSame = true),
                        child: Text(
                            copy(ne: 'होइन, अर्कै हो', en: 'No, somebody else'),
                            textAlign: TextAlign.center)),
                  ],
                ]),
          ),
        ),
      ),
    ];
  }

  List<Widget> _donePage() {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final after = [
      for (final slot in _held.keys)
        if (_entries[slot] != null && _held[slot]!.isEmpty) slot,
    ];
    final undecided = _held.entries
        .any((h) => h.value.isNotEmpty && !_settled.contains(h.key));
    final rest = _held.keys.any(_entries.containsKey);
    final allAdded = _results.isNotEmpty && _results.every((r) => r.added);
    return [
      Semantics(
        liveRegion: true,
        child: Text(
            allAdded && !rest
                ? copy(ne: 'थपियो', en: 'Added')
                : _results.isEmpty
                ? copy(ne: 'अझै केही पठाइएको छैन', en: 'Nothing is sent yet')
                : rest
                    ? copy(ne: 'केही पठाइयो', en: 'Some are sent')
                    : copy(ne: 'पठाइयो', en: 'Sent'),
            textAlign: TextAlign.center,
            style: theme.headlineSmall),
      ),
      const SizedBox(height: 16),
      for (final slot in _held.keys) ..._heldCard(slot),
      for (final slot in after)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
              copy(
                  ne: '${_title(slot)}: ${_nameOf(_entries[slot]!)} — ${_title(_parentSlot(slot)!)}को कुरा मिलेपछि पठाइन्छ।',
                  en: '${_title(slot)}: ${_nameOf(_entries[slot]!)} — goes once ${_title(_parentSlot(slot)!)} is settled.'),
              style: theme.bodyLarge),
        ),
      if (rest) ...[
        ..._said(),
        if (_sending) const BusyLine(),
        FilledButton(
            key: const Key('family-send-rest'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: undecided || _sending ? null : _send,
            child: Text(copy(ne: 'बाँकी पठाउनुहोस्', en: 'Send the rest'),
                textAlign: TextAlign.center)),
        const SizedBox(height: 16),
      ],
      for (final person in _results)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SoftCard(
            key: Key('family-sent-${person.slot}'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(person.title, style: theme.bodySmall),
                    Text(person.name, style: theme.titleMedium),
                    Text(_waitingWords(person), style: theme.bodyMedium),
                    if (person.living && person.status == 'SENT')
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(style: context.redWords, 
                            key: Key('family-invite-${person.slot}'),
                            onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                    builder: (_) =>
                                        AccessInviteScreen(api: widget.api))),
                            icon: const AppIcon(AppGlyph.addPerson),
                            label: Text(copy(ne: 'निम्तो', en: 'Invite'))),
                      ),
                  ]),
            ),
          ),
        ),
      if (_results.any((r) => r.needsBirthDate)) ...[
        const SizedBox(height: 8),
        Text(
            copy(
                ne: 'आफ्नो जन्म मिति थप्नुहोस्, अनि तपाईंका नातेदारले नै पुष्टि गर्न सक्छन्।',
                en: 'Add your birth date, and your relatives can confirm it themselves.'),
            textAlign: TextAlign.center,
            style: theme.bodyLarge),
        const SizedBox(height: 8),
        FilledButton(
            key: const Key('family-birth-date'),
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => MyBirthDateScreen(api: widget.api))),
            child: Text(copy(ne: 'जन्म मिति थप्नुहोस्', en: 'Add my birth date'),
                textAlign: TextAlign.center)),
      ],
      const SizedBox(height: 16),
      rest
          ? TextButton(
              key: const Key('family-done'),
              onPressed: () => Navigator.maybePop(context),
              child: Text(copy(ne: 'पछि गर्छु', en: 'Later')))
          : FilledButton(
              key: const Key('family-done'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52)),
              onPressed: () => Navigator.maybePop(context),
              child: Text(copy(ne: 'सकियो', en: 'Done'))),
      if (!allAdded) ...[
        const SizedBox(height: 8),
        TextButton(style: context.redWords, 
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => MyChangeRequestsScreen(api: widget.api))),
            child: Text(
                copy(ne: 'मेरा अनुरोधहरू हेर्नुहोस्', en: 'See my requests'))),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    Widget center(String text, [Widget? action]) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(text,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge),
              if (action != null) ...[const SizedBox(height: 16), action],
            ]),
          ),
        );
    return PopScope(
      canPop: _step != _Step.check,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_sending) setState(() => _step = _Step.form);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(copy(ne: 'नजिकको परिवार', en: 'Close family')),
        ),
        body: _expired
            ? center(copy(
                ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.'))
            : _loading
                ? const Padding(
                    padding: EdgeInsets.all(20), child: LoadingFaces())
                : _failed
                    ? center(
                        copy(
                            ne: 'तपाईंको परिवार अहिले देखाउन सकिएन।',
                            en: 'We could not load your family just now.'),
                        TextButton(style: context.redWords, 
                            key: const Key('family-retry'),
                            onPressed: _load,
                            child: Text(copy(
                                ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))))
                    : _outside
                        ? center(copy(
                            ne: 'वंशवृक्षमा जोडिएपछि आफ्नो परिवार थप्न सकिन्छ।',
                            en: 'You can add your family once you are in the tree.'))
                        : SingleChildScrollView(
                            key: ValueKey(_step),
                            padding: pageInsets(
                                context, const EdgeInsets.fromLTRB(20, 12, 20, 24)),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: switch (_step) {
                                  _Step.form => _form(),
                                  _Step.check => _checkPage(),
                                  _Step.done => _donePage(),
                                }),
                          ),
      ),
    );
  }
}
