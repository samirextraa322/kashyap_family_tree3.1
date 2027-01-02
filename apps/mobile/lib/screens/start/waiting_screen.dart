import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../localization/record_labels.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/friendly_error.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/newcomer.dart';
import '../../services/waiting_additions.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../access_invite_screen.dart' show inviteShareChannel;
import '../calendar_events_screen.dart';
import '../link_requests_screen.dart';
import '../my_change_requests_screen.dart';
import '../my_claims_screen.dart';
import '../my_photo_screen.dart';
import 'ask_to_be_added_screen.dart';

/// The one place that says what was asked, who can answer, since when, and what
/// can be done now. Refusals name nobody.
class WaitingScreen extends StatefulWidget {
  const WaitingScreen({super.key, required this.api, this.now});
  final GenealogyApiService api;
  final DateTime Function()? now;

  @override
  State<WaitingScreen> createState() => _WaitingScreenState();
}

class _WaitingScreenState extends State<WaitingScreen> {
  late final int _session;
  List<WaitingItem>? _items;

  /// What else this account asked that is still open; each is shown on its own
  /// page. Null when the server could not say.
  List<_Other>? _others;
  WaitingAdditions _waiting = WaitingAdditions.none;
  String? _error, _told;
  bool _busy = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.api.waitingToJoin();
      final others = await _otherRequests({for (final item in items) item.id});
      final waiting =
          others != null && others.any((other) => other.row != null)
              ? await _loadWaiting()
              : WaitingAdditions.none;
      if (_current) {
        setState(() {
          _items = items;
          _others = others;
          _waiting = waiting;
          _error = null;
        });
      }
    } catch (error) {
      if (_current) {
        setState(() =>
            _error = friendlyError(error, nepali: context.usesNepali));
      }
    }
  }

  /// Who can answer open family additions. Best effort: an older server has no
  /// answer and the row keeps its general status text.
  Future<WaitingAdditions> _loadWaiting() async {
    try {
      return await widget.api.myWaitingAdditions();
    } catch (_) {
      return WaitingAdditions.none;
    }
  }

  static const _openChanges = {
    'SUBMITTED',
    'PENDING',
    'CORRECTION_REQUESTED',
    'RESUBMITTED',
    'ESCALATED',
    'CONFLICT_DETECTED',
    'ON_HOLD',
  };

  /// Additions and changes, connections and "this is me" that are not among the
  /// [shown] cards. Somebody already in the tree has only these.
  Future<List<_Other>?> _otherRequests(Set<String> shown) async {
    try {
      final account = widget.api.chatAccountId;
      final changes = await widget.api
          .requestJson('/change-requests', boundAccountId: account);
      final links = await widget.api
          .requestJson(linkRequestsPath, boundAccountId: account);
      final claims = await widget.api
          .requestJson('/claims/mine', boundAccountId: account);
      final claimRows = claims is Map ? claims['items'] : claims;
      return [
        if (changes is List)
          for (final row in changes.whereType<Map>())
            if (row['requesterUserId'] == account &&
                _openChanges.contains(row['status']) &&
                !shown.contains(row['id']))
              _Other.change(row),
        if (links is Map && links['outgoing'] is List)
          for (final raw in links['outgoing'] as List)
            if (LinkRequest.parse(raw) case final link
                when link.open && !shown.contains(link.id))
              const _Other.link(),
        if (claimRows is List)
          for (final row in claimRows.whereType<Map>())
            if (_openClaims.contains(row['status']) &&
                !shown.contains(row['id']))
              const _Other.claim(),
      ];
    } catch (_) {
      return null;
    }
  }

  static const _openClaims = {
    'PENDING_TIER1',
    'PENDING_TIER2',
    'CORRECTION_REQUESTED',
    'RESUBMITTED',
    'ESCALATED',
  };

  String _changeSubtitle(BuildContext context, Map row) {
    final id = row['id'];
    final asked = id is String ? _waiting.byId(id) : null;
    if (asked != null &&
        const {'PENDING', 'ON_HOLD'}.contains(row['status'])) {
      final status = waitingLine(context, asked, _waiting, everyone: true);
      final note = saidNotRightLine(context, asked);
      return note == null ? status : '$status\n$note';
    }
    return row['status'] == 'PENDING' && row['confirmation'] == 'RELATIVE'
        ? context.launchText(
            ne: 'नातेदार वा व्यवस्थापकको पुष्टि बाँकी',
            en: 'Waiting for a relative or an admin')
        : changeStatusLabel(context, row['status']);
  }

  List<Widget> _otherRows(BuildContext context, List<_Other> others) {
    final copy = context.launchText;
    final links = others.where((other) => other.kind == 'LINK').length;
    final claims = others.where((other) => other.kind == 'CLAIM').length;
    Future<void> open(Widget page) async {
      await _open(page);
      if (_current) await _load();
    }

    String name(Map row) {
      final proposed = row['proposedChanges'];
      if (proposed is! Map) return '';
      final ne = proposed['primaryNameNepali']?.toString().trim() ?? '';
      final en = proposed['primaryNameEnglish']?.toString().trim() ?? '';
      final first = context.usesNepali ? ne : en;
      final said = first.isNotEmpty ? first : (context.usesNepali ? en : ne);
      return said.isEmpty ? '' : ': $said';
    }

    return [
      RowsCard(
          title: copy(ne: 'अझै पर्खाइमा', en: 'Still waiting'),
          children: [
            for (final other in others)
              if (other.row case final row?)
                LinkRow(
                    key: ValueKey('waiting-other-${row['id']}'),
                    glyph: AppGlyph.edit,
                    title: '${changeTypeLabel(context, row['type'])}${name(row)}',
                    subtitle: _changeSubtitle(context, row),
                    onTap: () => open(MyChangeRequestsScreen(
                        api: widget.api, initialId: '${row['id']}'))),
            if (links > 0)
              LinkRow(
                  key: const Key('waiting-other-links'),
                  glyph: AppGlyph.family,
                  title: copy(ne: 'पारिवारिक सम्बन्ध', en: 'Family connections'),
                  subtitle: copy(
                      ne: '${context.bsNumber(links)} वटा अनुरोध पर्खाइमा',
                      en: links == 1
                          ? '1 request is waiting'
                          : '$links requests are waiting'),
                  onTap: () => open(LinkRequestsScreen(api: widget.api))),
            if (claims > 0)
              LinkRow(
                  key: const Key('waiting-other-claims'),
                  glyph: AppGlyph.search,
                  title: copy(ne: '"यो म हुँ" अनुरोध', en: '“This is me”'),
                  subtitle: copy(ne: 'पर्खाइमा', en: 'Waiting'),
                  onTap: () => open(MyClaimsScreen(api: widget.api))),
          ]),
    ];
  }

  Future<void> _takeBack(WaitingItem item) async {
    final copy = context.launchText;
    final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
                scrollable: true,
                title: Text(copy(
                    ne: 'अनुरोध फिर्ता लिने?', en: 'Take this request back?')),
                content: Text(copy(
                    ne: 'कसैलाई केही हुँदैन। तपाईं पछि फेरि पठाउन सक्नुहुन्छ।',
                    en: 'Nothing happens to anyone. You can send it again later.')),
                actions: [
                  TextButton(style: context.refusal, 
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(copy(ne: 'होइन', en: 'No'))),
                  FilledButton(
                      key: const Key('waiting-take-back-yes'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back'))),
                ]));
    if (yes != true || !_current || _busy) return;
    setState(() => _busy = true);
    String? failed;
    try {
      await widget.api.takeBack(item);
    } catch (error) {
      if (mounted && _current) {
        failed = friendlyError(error, nepali: context.usesNepali);
      }
    }
    if (!_current) return;
    await _load();
    if (_current) {
      setState(() {
        _busy = false;
        _error = failed ?? _error;
      });
    }
  }

  Future<void> _remind(WaitingItem item) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _told = null;
    });
    final done = context.launchText(
        ne: 'ठीक छ। भोलि फेरि सम्झाउन सकिन्छ।',
        en: 'Done. You can remind them again tomorrow.');
    final nepali = context.usesNepali;
    String? failed;
    try {
      await widget.api.remindAbout(item);
    } catch (error) {
      failed = friendlyError(error, nepali: nepali);
      final code = error is ApiRequestException ? error.errorCode : null;
      // The card below already says why.
      if (code == 'REMIND_TOO_SOON' || code == 'REMIND_LIMIT') failed = '';
    }
    if (!_current) return;
    await _load();
    if (_current) {
      setState(() {
        _busy = false;
        if (failed == null) _told = done;
        if (failed != null && failed.isNotEmpty) _error = failed;
      });
    }
  }

  Future<void> _tell() async {
    final copy = context.launchText;
    // No names and no personal details leave the app.
    final text = copy(
        ne: 'मैले वंशज एपमा परिवारमा जोडिन अनुरोध पठाएको छु। एप खोलेर जवाफ दिनुहोला।',
        en: 'I asked to join the family on the Bansaj app. Please open the app and answer.');
    final copied = copy(
        ne: 'सन्देश कपी भयो। आफन्तलाई टाँसेर पठाउनुहोस्।',
        en: 'Message copied. Paste it and send it to your relative.');
    try {
      await inviteShareChannel.invokeMethod<Object?>('shareText', {
        'text': text,
        'chooserTitle':
            copy(ne: 'आफन्तलाई पठाउनुहोस्', en: 'Send to a relative'),
      });
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (_current) setState(() => _told = copied);
    }
  }

  Future<void> _open(Widget page) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _ask([WaitingItem? change]) async {
    await Navigator.push(
        context,
        MaterialPageRoute<bool>(
            builder: (_) =>
                AskToBeAddedScreen(api: widget.api, waiting: change)));
    if (_current) await _load();
  }

  /// Both calendars, for the day it was in Nepal.
  String _day(DateTime since) {
    final bs = BsDay.today(since);
    final ad =
        friendlyDayMonth(nepalWallClock(since), nepali: context.usesNepali);
    return bs == null ? ad : '${context.bsDayMonth(bs)} · $ad';
  }

  Widget _card(WaitingItem item) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final name = item.name(context.usesNepali);
    final asked = switch (item.kind) {
      'ADD_ME' => copy(
          ne: 'वंशावलीमा थपिदिन अनुरोध', en: 'You asked to be added to the tree'),
      'CLAIM' => name == null
          ? copy(ne: '"यो म हुँ" अनुरोध', en: 'You said “this is me”')
          : copy(ne: '"$name म हुँ" अनुरोध', en: 'You said you are $name'),
      _ => name == null
          ? copy(ne: 'आफन्तलाई पठाएको अनुरोध', en: 'You asked a relative')
          : copy(ne: '$nameलाई पठाएको अनुरोध', en: 'You asked $name'),
    };
    final who = item.admin
        ? copy(ne: 'परिवारका व्यवस्थापक', en: 'A family admin')
        : name ?? copy(ne: 'एक आफन्त', en: 'A relative');
    final state = switch (item.state) {
      'REFUSED' => copy(
          ne: 'यो अनुरोध स्वीकार भएन। तपाईंको खातामा केही बिग्रेको छैन। विवरण जाँचेर फेरि पठाउनुहोस्, वा कुनै आफन्तलाई फोन गर्नुहोस्।',
          en: 'This request was not accepted. Nothing is wrong with your account. Check your details and send it again, or call a relative.'),
      'EXPIRED' => copy(
          ne: 'धेरै दिनसम्म जवाफ आएन, त्यसैले यो अनुरोध सकियो। फेरि पठाउनुहोस्, वा व्यवस्थापकलाई भन्नुहोस्।',
          en: 'Nobody answered for a long time, so this request ended. Send it again, or ask the family admin.'),
      'MORE_NEEDED' => copy(
          ne: 'थप जानकारी मागिएको छ। तल खोलेर पठाउनुहोस्।',
          en: 'More information was asked for. Open it below and send it.'),
      _ => copy(
          ne: 'हो भन्न सक्ने: $who। ${_day(item.since)} देखि जवाफ पर्खिँदै।',
          en: 'Who can say yes: $who. Waiting since ${_day(item.since)}.'),
    };
    // What was written when asking to be added.
    final wrote = [
      if (item.kind == 'ADD_ME') ...[
        if (name != null) copy(ne: 'आफन्त: $name', en: 'Relative: $name'),
        if (item.fatherName case final father?)
          copy(ne: 'बुबा: $father', en: 'Father: $father'),
        if (item.motherName case final mother?)
          copy(ne: 'आमा: $mother', en: 'Mother: $mother'),
      ]
    ];
    final next = [
      item.kind == 'CLAIM'
          ? copy(
              ne: 'दुई जनाले जाँचेर हो भनेपछि तपाईं परिवारमा जोडिनुहुन्छ।',
              en: 'When two people have checked and said yes, you are joined to your family.')
          : copy(
              ne: 'हो भनेपछि तपाईं परिवारमा जोडिनुहुन्छ र वंशावली खुल्छ।',
              en: 'When they say yes, you are joined and the family tree opens for you.'),
      // Once the days are over, only the server says whether anybody was told.
      if (item.adminAfterDays case final days? when !item.adminToo)
        (widget.now?.call() ?? DateTime.now()).difference(item.since) <
                Duration(days: days)
            ? copy(
                ne: '${context.bsNumber(days)} दिनसम्म जवाफ नआए परिवारका व्यवस्थापकलाई खबर जान्छ।',
                en: 'If nobody answers in $days days, the family admins are told.')
            : copy(ne: 'अहिलेसम्म जवाफ आएको छैन।', en: 'No answer yet.'),
    ].join(' ');
    final left = item.remindLeft;
    final canRemind = left != null &&
        left > 0 &&
        !(item.remindAfter?.isAfter(widget.now?.call() ?? DateTime.now()) ??
            false);
    return SoftCard(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                key: Key('waiting-${item.kind}-${item.state}'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(asked, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(state, style: theme.textTheme.bodyMedium),
                  if (item.open) ...[
                    if (wrote.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                          [
                            copy(ne: 'तपाईंले पठाउनुभएको:', en: 'You sent:'),
                            ...wrote
                          ].join('\n'),
                          style: theme.textTheme.bodyMedium),
                    ],
                    const SizedBox(height: 8),
                    Text(next, style: theme.textTheme.bodyMedium),
                  ],
                  if (item.adminToo) ...[
                    const SizedBox(height: 8),
                    Text(
                        copy(
                            ne: 'परिवारका व्यवस्थापकहरूलाई खबर गरिएको छ।',
                            en: 'The family admins have been told.'),
                        style: theme.textTheme.bodyMedium),
                  ],
                  const SizedBox(height: 8),
                  if (item.open) ...[
                    if (canRemind) ...[
                      FilledButton(
                          key: const Key('waiting-remind'),
                          onPressed: _busy ? null : () => _remind(item),
                          child: Text(
                              copy(ne: 'सम्झाउनुहोस्', en: 'Remind them'))),
                      const SizedBox(height: 8),
                    ] else if (left != null)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                              left > 0
                                  ? copy(
                                      ne: 'भोलि सम्झाउन सकिन्छ।',
                                      en: 'You can remind them tomorrow.')
                                  : copy(
                                      ne: 'तपाईंले तीन पटक सम्झाइसक्नुभयो।',
                                      en: 'You have reminded them three times.'),
                              key: const Key('waiting-remind-later'),
                              style: theme.textTheme.bodyMedium)),
                    if (!item.admin)
                      OutlinedButton(
                          key: const Key('waiting-tell'),
                          onPressed: _tell,
                          child: Text(
                              copy(
                                  ne: 'आफैँ सन्देश पठाउनुहोस्',
                                  en: 'Send them a message yourself'),
                              textAlign: TextAlign.center)),
                    if (item.kind == 'ADD_ME')
                      TextButton(style: context.redWords, 
                          key: const Key('waiting-change'),
                          onPressed: _busy ? null : () => _ask(item),
                          child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change it'))),
                    if (item.kind == 'CLAIM')
                      TextButton(style: context.redWords, 
                          key: const Key('waiting-claim'),
                          onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) =>
                                      MyClaimsScreen(api: widget.api))),
                          child:
                              Text(copy(ne: 'विवरण हेर्नुहोस्', en: 'Open it'))),
                    TextButton(
                        key: const Key('waiting-take-back'),
                        onPressed: _busy ? null : () => _takeBack(item),
                        child: Text(copy(
                            ne: 'गलत भयो, फिर्ता लिनुहोस्',
                            en: 'That was wrong, take it back'))),
                  ] else
                    OutlinedButton(
                        key: const Key('waiting-again'),
                        onPressed: () => _ask(),
                        child: Text(copy(
                            ne: 'थपिदिन अनुरोध गर्नुहोस्',
                            en: 'Ask to be added'))),
                ])));
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final items = _items;
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(ne: 'मेरो अनुरोध', en: 'What I asked'))),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(20), children: [
          if (items == null && _error == null) const LoadingRows(count: 2),
          if (_error != null) ...[
            Semantics(
                liveRegion: true,
                child: Text(_error!,
                    style: TextStyle(color: context.colors.muted))),
            TextButton(style: context.redWords, 
                onPressed: _load,
                child:
                    Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
          ],
          if (items != null && items.isEmpty && (_others?.isEmpty ?? false)) ...[
            Text(
                copy(
                    ne: 'अहिले कुनै अनुरोध पर्खाइमा छैन।',
                    en: 'Nothing is waiting for an answer.'),
                style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 16),
            OutlinedButton(
                key: const Key('waiting-again'),
                onPressed: () => _ask(),
                child: Text(copy(
                    ne: 'थपिदिन अनुरोध गर्नुहोस्', en: 'Ask to be added'))),
          ],
          for (final item in items ?? const <WaitingItem>[]) _card(item),
          if (_others case final others? when others.isNotEmpty)
            ..._otherRows(context, others),
          if (items != null && _others == null) ...[
            Text(
                copy(
                    ne: 'तपाईंका अरू अनुरोध जाँच्न सकिएन।',
                    en: 'Could not check your other requests.'),
                key: const Key('waiting-others-failed'),
                style: TextStyle(color: context.colors.muted)),
            TextButton(style: context.redWords, 
                onPressed: _load,
                child:
                    Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
          ],
          if (_told != null) Semantics(liveRegion: true, child: Text(_told!)),
          if (items != null && items.any((item) => item.open)) ...[
            const SizedBox(height: 8),
            RowsCard(
                title: copy(ne: 'त्यतिन्जेल', en: 'Meanwhile'),
                children: [
                  LinkRow(
                      key: const Key('waiting-calendar'),
                      glyph: AppGlyph.event,
                      title: copy(
                          ne: 'पात्रो हेर्नुहोस्', en: 'Look at the calendar'),
                      onTap: () => _open(
                          CalendarEventsScreen(apiService: widget.api))),
                  LinkRow(
                      key: const Key('waiting-photo'),
                      glyph: AppGlyph.camera,
                      title:
                          copy(ne: 'आफ्नो फोटो राख्नुहोस्', en: 'Add your photo'),
                      onTap: () => _open(MyPhotoScreen(api: widget.api))),
                ]),
          ],
        ])));
  }
}

/// An open request that has its own page.
class _Other {
  const _Other.change(this.row) : kind = 'CHANGE';
  const _Other.link()
      : kind = 'LINK',
        row = null;
  const _Other.claim()
      : kind = 'CLAIM',
        row = null;

  final String kind;
  final Map? row;
}
