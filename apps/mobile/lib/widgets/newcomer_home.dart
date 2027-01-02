import 'package:flutter/material.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../screens/link_request_create_screen.dart';
import '../screens/link_requests_screen.dart' show linkRequestSentMessage;
import '../screens/start/ask_to_be_added_screen.dart';
import '../screens/start/qr_scan_screen.dart';
import '../screens/start/start_family_screen.dart';
import '../screens/start/waiting_screen.dart';
import '../services/bs_calendar.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/newcomer.dart';
import '../theme/app_theme.dart';
import 'look/look_parts.dart';
import 'newcomer_question.dart';
import 'old_account.dart';

/// Home for somebody not yet in the tree: what they asked for, and what the app
/// already offers while they wait. No relatives and no names are shown here.
class NewcomerHome extends StatefulWidget {
  const NewcomerHome(
      {super.key,
      required this.api,
      required this.onCalendar,
      required this.onProfile,
      this.onSignOut,
      this.onFind,
      this.stamp,
      this.now,
      this.invitationAwaited = false});

  final GenealogyApiService api;
  final VoidCallback onCalendar, onProfile;
  final Future<void> Function()? onSignOut;

  /// Opens the family search for their own name.
  final VoidCallback? onFind;

  /// Changes when Home was refreshed, so this asks again too.
  final Object? stamp;
  final DateTime Function()? now;

  /// A relative was asked about an invitation: Home has one card for that, and
  /// the other ways in are a step further.
  final bool invitationAwaited;

  @override
  State<NewcomerHome> createState() => _NewcomerHomeState();
}

class _NewcomerHomeState extends State<NewcomerHome> {
  List<WaitingItem>? _items;
  DateTime? _movedAt;

  /// Whether the question was already put off or answered; null while read.
  bool? _later;

  /// A relative's QR code can give this account its place.
  bool _qr = false;

  /// Anybody can start a family of their own.
  bool _canStart = false;

  @override
  void initState() {
    super.initState();
    _load();
    _readLater();
  }

  Future<void> _readLater() async {
    final later = await widget.api.lastSeen.get(newcomerLaterKey);
    // The question's height depends on what the server takes.
    final offered = await widget.api.capabilities();
    if (mounted) {
      _qr = offered.qrJoin;
      _canStart = offered.familiesStart;
      // Somebody who came by a join link is never asked about one.
      setState(() => _later =
          later?.value == true || widget.api.joinInvitation.serial > 0);
    }
  }

  void _putOff() {
    widget.api.lastSeen.put(newcomerLaterKey, true);
    setState(() => _later = true);
  }

  Future<void> _addMe() async {
    final sent = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
            builder: (_) => AskToBeAddedScreen(api: widget.api)));
    if (!mounted) return;
    if (sent == true) _putOff();
    await _load();
  }

  Future<void> _codeAccepted() async {
    final sent = await Navigator.push<String>(
        context,
        MaterialPageRoute<String>(
            builder: (_) => LinkRequestCreateScreen(
                api: widget.api, ownPersonId: null, codeAccepted: true)));
    if (!mounted || sent == null) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(linkRequestSentMessage(context, sent))));
    _putOff();
    await _load();
  }

  Future<void> _startFamily() async {
    final navigator = Navigator.of(context);
    final said = await openStartFamily(context, widget.api,
        onSignOut: widget.onSignOut);
    if (said == joinInstead && navigator.mounted && mounted) {
      await _openInvited();
    } else if (mounted) {
      await _load();
    }
  }

  /// The question about an invitation, on a page of its own. With [every], the
  /// other ways in that Home shows itself are on it too.
  Future<void> _openInvited({bool every = false}) => _open(Builder(
      builder: (page) => Scaffold(
          appBar: AppBar(),
          body: SafeArea(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(children: [
                  InvitedQuestion(
                      api: widget.api,
                      centred: true,
                      alreadyInvited: every,
                      showLater: !every,
                      onFind: widget.onFind == null
                          ? null
                          : () {
                              Navigator.pop(page);
                              widget.onFind!();
                            },
                      onAddMe: () {
                        Navigator.pop(page);
                        _addMe();
                      },
                      onCodeAccepted: () {
                        Navigator.pop(page);
                        _codeAccepted();
                      },
                      onLater: () => Navigator.pop(page)),
                  if (every) ...[
                    const SizedBox(height: 16),
                    if (_qr) _scanRow(),
                    // Not "start a family": with a family of one's own the relative's
                    // yes could no longer connect this account. Stop waiting first.
                  ],
                  ]))))));

  Widget _scanRow() => RowsCard(children: [
        LinkRow(
            key: const Key('newcomer-scan-qr'),
            icon: Icons.qr_code_scanner_outlined,
            title: context.launchText(
                ne: 'परिवारको कोड स्क्यान गर्नुहोस्',
                en: 'Scan a family member’s code'),
            subtitle: context.launchText(
                ne: 'आफन्त छेउमै हुनुहुन्छ भने',
                en: 'When your relative is beside you'),
            // Home is told by the API service once the place is given.
            onTap: () =>
                _open(QrScanScreen(api: widget.api, onJoined: () {}))),
      ]);

  Widget _startRow() => RowsCard(children: [
        LinkRow(
            key: const Key('newcomer-start-family'),
            icon: Icons.account_tree_outlined,
            title: context.launchText(
                ne: 'मेरो परिवार सुरु गर्नुहोस्', en: 'Start my family'),
            subtitle: context.launchText(
                ne: 'अझै कसैले सुरु नगरेको भए आफैँबाट सुरु गर्नुहोस्',
                en: 'If nobody has started yours, begin with yourself'),
            onTap: _startFamily),
      ]);

  @override
  void didUpdateWidget(covariant NewcomerHome old) {
    super.didUpdateWidget(old);
    if (old.stamp != widget.stamp) _load();
  }

  Future<void> _load() async {
    final session = widget.api.pushSessionGeneration;
    try {
      final state = await widget.api.joinState();
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() {
          _items = state.items;
          _movedAt = state.movedAt;
        });
      }
    } catch (_) {
      // No answer: show the ways to join instead of an empty space.
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _items ??= const []);
      }
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute<Object?>(builder: (_) => page));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final now = widget.now?.call();
    final bs = BsDay.today(now);
    final items = _items;
    final awaited = widget.invitationAwaited;
    // The invitation already has its card above.
    final first = items
        ?.where((item) => !awaited || item.kind != 'INVITE')
        .firstOrNull;
    final later = _later;
    // The question until it is put off, then the same ways as two quiet rows.
    final ask = later == false
        ? Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: InvitedQuestion(
                api: widget.api,
                onFind: widget.onFind,
                onAddMe: _addMe,
                onCodeAccepted: _codeAccepted,
                onLater: () => setState(() => _later = true),
                showLater: false))
        : RowsCard(children: [
            LinkRow(
                key: const Key('newcomer-invited'),
                icon: Icons.mail_outline,
                title: copy(
                    ne: 'परिवारले बोलाउनुभएको हो?',
                    en: 'Did your family invite you?'),
                subtitle: copy(
                    ne: 'लिङ्क वा पारिवारिक कोड यहाँ हाल्नुहोस्',
                    en: 'Put in the link or family code here'),
                onTap: _openInvited),
            LinkRow(
                key: const Key('newcomer-ask'),
                icon: Icons.person_add_alt,
                title: copy(ne: 'थपिदिन अनुरोध', en: 'Ask to be added'),
                subtitle: copy(
                    ne: 'वंशावलीमा आफू नभेटिए',
                    en: 'If you cannot find yourself in the tree'),
                onTap: () => _open(AskToBeAddedScreen(api: widget.api))),
          ]);
    return Column(
        key: const Key('newcomer-home'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          if (_qr && !awaited) _scanRow(),
          if (_movedAt case final moved?)
            SoftCard(
                key: const Key('newcomer-moved'),
                margin: const EdgeInsets.only(bottom: 16),
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        copy(
                            ne: '${friendlyDate(moved.toLocal(), nepali: true)} मा व्यवस्थापकले वंशावलीमा तपाईंको ठाउँ अर्को खातामा सारे। त्यो तपाईंको नयाँ खाता हो भने त्यसैबाट साइन इन गर्नुहोस्। तपाईंले भन्नुभएको होइन भने परिवारको व्यवस्थापकलाई तुरुन्त भन्नुहोस्।',
                            en: 'On ${friendlyDate(moved.toLocal(), nepali: false)} an admin moved your place in the family tree to another account. If that is your new account, sign in with it. If you did not ask for this, tell the family admin now.'),
                        style: theme.textTheme.bodyLarge))),
          if (first != null)
            RowsCard(children: [
              LinkRow(
                  key: const Key('newcomer-asked'),
                  icon: Icons.hourglass_empty_rounded,
                  title: copy(ne: 'मेरो अनुरोध', en: 'What I asked'),
                  subtitle: switch (first.state) {
                    'REFUSED' => copy(
                        ne: 'स्वीकार भएन। अब के गर्ने, हेर्नुहोस्।',
                        en: 'Not accepted. See what to do next.'),
                    'EXPIRED' => copy(
                        ne: 'जवाफ आएन। अब के गर्ने, हेर्नुहोस्।',
                        en: 'No answer came. See what to do next.'),
                    'MORE_NEEDED' => copy(
                        ne: 'थप जानकारी मागिएको छ।',
                        en: 'More information was asked for.'),
                    _ => copy(
                        ne: 'जवाफ पर्खिँदै। बदल्न वा फिर्ता लिन सकिन्छ।',
                        en: 'Waiting for an answer. You can change it or take it back.'),
                  },
                  onTap: () => _open(WaitingScreen(api: widget.api))),
            ])
          else if (!awaited)
            // Its room is kept while the server answers, so nothing below
            // moves under a finger.
            Visibility(
                key: const Key('newcomer-ask-room'),
                visible: items != null && later != null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: ask),
          // Not for somebody who came by an invitation, or is waiting for an
          // answer: they are never led away from it.
          if (_canStart &&
              !awaited &&
              widget.api.joinInvitation.token == null &&
              items != null &&
              items.every((item) =>
                  item.state == 'REFUSED' || item.state == 'EXPIRED'))
            _startRow(),
          if (awaited)
            TextButton(
                key: const Key('newcomer-other-ways'),
                style: TextButton.styleFrom(
                    foregroundColor: context.colors.muted,
                    minimumSize: const Size.fromHeight(48)),
                onPressed: () => _openInvited(every: true),
                child: Text(
                    copy(
                        ne: 'जवाफ आएन? जोडिने अरू तरिका',
                        en: 'No answer? Other ways to join'),
                    textAlign: TextAlign.center)),
          if (first == null && later != true && !awaited)
            Visibility(
                visible: items != null && later == false,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextButton(
                          key: const Key('family-step-skip'),
                          style: TextButton.styleFrom(
                              foregroundColor: context.colors.muted,
                              minimumSize: const Size.fromHeight(48)),
                          onPressed: _putOff,
                          child: Text(copy(ne: 'पछि', en: 'Later'))),
                      const SizedBox(height: 8),
                    ])),
          Text(
              [
                if (bs != null) context.bsDayMonth(bs),
                friendlyWeekdayDate(nepalTodayDate(now),
                    nepali: context.usesNepali),
              ].join(' · '),
              key: const Key('newcomer-today'),
              style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          RowsCard(children: [
            LinkRow(
                key: const Key('newcomer-calendar'),
                icon: Icons.calendar_month_outlined,
                title: copy(ne: 'पात्रो', en: 'Calendar'),
                subtitle: copy(
                    ne: 'नेपाली मिति र पारिवारिक कार्यक्रम',
                    en: 'Nepali dates and family events'),
                onTap: widget.onCalendar),
            LinkRow(
                key: const Key('newcomer-profile'),
                icon: Icons.account_circle_outlined,
                title: copy(ne: 'मेरो प्रोफाइल र फोटो', en: 'My profile and photo'),
                onTap: widget.onProfile),
            LinkRow(
                key: const Key('newcomer-used-before'),
                icon: Icons.history,
                title: copy(
                    ne: 'पहिले पनि एप चलाएको थिएँ', en: 'I used the app before'),
                subtitle: copy(
                    ne: 'यो खाता नयाँ हो। पुरानोमा फर्किने तरिका',
                    en: 'This account is new. How to get back to the old one'),
                onTap: () async {
                  await showOldAccountHelp(context,
                      api: widget.api, onSignOut: widget.onSignOut);
                  if (mounted) await _load();
                }),
          ]),
          Text(
              copy(
                  ne: 'यो एपमा परिवारको वंशावली, जन्मदिन र कार्यक्रम एकै ठाउँमा हुन्छ। परिवारले पक्का गरेपछि तपाईंका लागि खुल्छ।',
                  en: 'This app keeps the family tree, birthdays and gatherings in one place. They open for you once your family confirms you.'),
              key: const Key('newcomer-what'),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: context.colors.muted)),
        ]);
  }
}
