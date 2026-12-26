import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../screens/chat_screen.dart' show openDirectChatWithPerson;
import '../services/genealogy_api_service.dart';
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import 'heritage.dart';

/// The face of somebody who is not in the tree yet: initials in a dotted ring.
class WaitingFace extends StatelessWidget {
  const WaitingFace({super.key, required this.name, required this.size});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _DottedRing(context.colors.muted),
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              shape: BoxShape.circle, color: context.colors.background),
          child: Text(
            HeritageAvatar.initialsFor(name),
            textScaler: TextScaler.noScaling,
            style: TextStyle(
                fontSize: size * .34,
                fontWeight: FontWeight.w600,
                color: context.colors.muted),
          ),
        ),
      );
}

class _DottedRing extends CustomPainter {
  const _DottedRing(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5;
    final ring = (Offset.zero & size).deflate(2);
    final dots = math.max(12, (ring.width * math.pi / 9).round());
    final step = 2 * math.pi / dots;
    for (var i = 0; i < dots; i++) {
      canvas.drawArc(ring, i * step, step * .35, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DottedRing old) => old.color != color;
}

/// Whom a waiting addition can be chased with; `ask` when the request has to
/// be sent to the relatives first.
List<(CanConfirm, bool)> remindable(WaitingAddition item) => [
      if (item.waitingFor == 'RELATIVE')
        for (final person in item.canConfirm) (person, false),
      if (item.waitingFor == 'ADMIN')
        for (final person in item.canAsk) (person, true),
    ];

/// The message the member sends themself.
String reminderDraft(BuildContext context, String name) => context.launchText(
    ne: 'नमस्ते! मैले हाम्रो वंशवृक्षमा $name थपेको छु। एपमा “पारिवारिक सम्बन्ध” खोलेर सही भए पुष्टि गरिदिनुहोस् है।',
    en: 'Namaste! I added $name to our family tree. Please open “Family connections” in the app and confirm if it is right.');

/// Remembers which additions were reminded in the current session of [api],
/// weakly tied to [api] so it never leaks across sessions or tests.
final _remindedByApi = Expando<Map<int, Set<String>>>();

Set<String> _remindedSet(GenealogyApiService api) {
  final bySession = _remindedByApi[api] ??= {};
  return bySession.putIfAbsent(api.pushSessionGeneration, () => <String>{});
}

bool wasReminded(GenealogyApiService api, String requestId, String personId) =>
    _remindedSet(api).contains('$requestId:$personId');

void markReminded(GenealogyApiService api, String requestId, String personId) =>
    _remindedSet(api).add('$requestId:$personId');

/// Turns a server refusal from a reminder into plain words. Returns null for
/// unexpected errors so the caller can show its general message.
String? reminderBlockedMessage(BuildContext context, Object error) {
  final code = error is ApiRequestException ? error.errorCode : null;
  final copy = context.launchText;
  return switch (code) {
    'REMIND_TOO_SOON' => copy(
        ne: 'तपाईंले आज पहिले नै सम्झाइसक्नुभएको छ। भोलि फेरि सम्झाउन सकिन्छ।',
        en: 'You already reminded them today. You can remind them again tomorrow.'),
    'REMIND_LIMIT' => copy(
        ne: 'यो अनुरोधमा तीन पटक सम्झाइसकिएको छ।',
        en: 'This request has already been reminded three times.'),
    'REMINDER_ALREADY_SENT' => copy(
        ne: 'आज सम्झना पठाइसकिएको छ। भोलि फेरि पठाउन सकिन्छ।',
        en: 'A reminder was already sent today. You can send another tomorrow.'),
    'REMINDER_QUIET_HOURS' => copy(
        ne: 'राति सम्झना पठाइँदैन। नेपाल समय बिहान ७ बजेपछि पठाउन सकिन्छ।',
        en: 'Reminders are not sent at night. You can send it after 7:00 AM Nepal time.'),
    'NOTHING_TO_REMIND' => copy(
        ne: 'यो अनुरोध अब पर्खाइमा छैन।',
        en: 'This request is no longer waiting.'),
    _ => null,
  };
}

/// True when the server says another reminder cannot go right now.
bool isReminderAlreadySent(Object error) {
  final code = error is ApiRequestException ? error.errorCode : null;
  return code == 'REMIND_TOO_SOON' ||
      code == 'REMIND_LIMIT' ||
      code == 'REMINDER_ALREADY_SENT';
}

String notSent(BuildContext context) => context.launchText(
    ne: 'पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
    en: 'Could not send it. Try again.');

/// What the member chose for a waiting person.
enum WaitingChoice { addRelative, takenBack }

/// Says who must confirm, and offers to remind them, add a relative or take
/// the addition back. Null when the page was only looked at.
Future<WaitingChoice?> showWaitingPerson(
  BuildContext context, {
  required GenealogyApiService api,
  required WaitingAddition item,
  required WaitingAdditions all,
}) =>
    showModalBottomSheet<WaitingChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _WaitingSheet(page: context, api: api, item: item, all: all),
    );

class _WaitingSheet extends StatefulWidget {
  const _WaitingSheet(
      {required this.page,
      required this.api,
      required this.item,
      required this.all});

  /// The page below: a chat opens from there, where a refusal can be read.
  final BuildContext page;

  final GenealogyApiService api;
  final WaitingAddition item;
  final WaitingAdditions all;

  @override
  State<_WaitingSheet> createState() => _WaitingSheetState();
}

class _WaitingSheetState extends State<_WaitingSheet> {
  late final int _session = widget.api.pushSessionGeneration;
  bool _busy = false;
  String? _failed;
  String? _told;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session;
  }

  /// The one the relatives are asked about now.
  WaitingAddition get _asked => widget.all.rootOf(widget.item);

  String _explain(BuildContext context) {
    final copy = context.launchText;
    final name = widget.item.name(context);
    final asked = _asked;
    final askedName = asked.name(context);
    final names = [
      for (final person in asked.canConfirm)
        if (person.name(context.usesNepali) case final name?) name,
    ];
    final who = asked.waitingFor != 'RELATIVE'
        ? copy(
            ne: 'परिवारको व्यवस्थापकले $askedNameलाई जाँच्नेछन्।',
            en: 'A family admin will check $askedName.')
        : names.isEmpty
            ? copy(
                ne: 'नजिकका नातेदारले $askedNameलाई चिन्छु भनेर पुष्टि गर्नुपर्छ।',
                en: 'A close relative must say yes to $askedName.')
            : copy(
                ne: '${namesOr(context, names)}ले $askedNameलाई पुष्टि गर्नुपर्छ।',
                en: '${namesOr(context, names)} must say yes to $askedName.');
    return [
      who,
      if (asked.id != widget.item.id)
        copy(
            ne: 'त्यसपछि मात्र $nameको बारेमा सोधिन्छ।',
            en: 'Only then are they asked about $name.'),
      copy(
          ne: 'त्यतिन्जेल यो तपाईंलाई मात्र देखिन्छ।',
          en: 'Until then, only you see this.'),
    ].join(' ');
  }

  Future<void> _remind(CanConfirm person) async {
    final item = _asked;
    if (wasReminded(widget.api, item.id, person.personId)) return;
    final who = person.name(context.usesNepali) ??
        context.launchText(ne: 'नातेदार', en: 'your relative');
    final copy = context.launchText;
    setState(() {
      _busy = true;
      _failed = null;
      _told = null;
    });
    try {
      await widget.api.askRelatives(item.id);
      if (!_current) return;
      markReminded(widget.api, item.id, person.personId);
      setState(() {
        _busy = false;
        _told = copy(ne: '$whoलाई सम्झना पठाइयो।', en: 'Reminder sent to $who.');
      });
    } catch (error) {
      if (!mounted || !_current) return;
      final blocked = reminderBlockedMessage(context, error);
      final alreadySent = isReminderAlreadySent(error);
      if (alreadySent) markReminded(widget.api, item.id, person.personId);
      setState(() {
        _busy = false;
        if (alreadySent && blocked != null) {
          _told = blocked;
          _failed = null;
        } else {
          _failed = blocked ?? notSent(context);
        }
      });
    }
  }

  Future<void> _message(CanConfirm person) async {
    final item = _asked;
    final name = item.name(context);
    final draft = reminderDraft(context, name);
    final page = widget.page, api = widget.api, session = _session;
    if (!mounted) return;
    Navigator.pop(context);
    if (!page.mounted) return;
    await openDirectChatWithPerson(
      context: page,
      api: api,
      personId: person.personId,
      isCurrent: () => page.mounted && api.pushSessionGeneration == session,
      initialDraft: draft,
    );
  }

  Future<void> _takeBack() async {
    final copy = context.launchText;
    final name = widget.item.name(context);
    final others = widget.all.hangingOn(widget.item);
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(copy(ne: '$nameलाई फिर्ता लिने?', en: 'Take back $name?')),
        content: Text([
          copy(
              ne: 'उहाँ वंशवृक्षमा थपिनुहुन्न। पछि फेरि थप्न सकिन्छ।',
              en: 'They will not be added. You can add them again later.'),
          if (others > 0)
            copy(
                ne: 'उहाँसँग जोडेर थपेका ${context.bsNumber(others)} जना पनि फिर्ता हुन्छन्।',
                en: others == 1
                    ? 'The person you added to them is taken back too.'
                    : 'The $others people you added to them are taken back too.'),
        ].join('\n\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'पछाडि', en: 'Back'))),
          FilledButton(
              key: const Key('waiting-take-back-yes'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back'))),
        ],
      ),
    );
    if (yes != true || !_current) return;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await widget.api.takeBackAddition(widget.item.id);
      if (mounted) Navigator.pop(context, WaitingChoice.takenBack);
    } catch (_) {
      if (_current) {
        setState(() {
          _busy = false;
          _failed = context.launchText(
              ne: 'फिर्ता लिन सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not take it back. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final item = widget.item;
    final name = item.name(context);
    final asked = _asked;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              WaitingFace(name: name, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: theme.titleMedium),
                    Text(waitingLine(context, item, widget.all),
                        style: theme.bodySmall),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Text(_explain(context),
                key: const Key('waiting-explain'), style: theme.bodyLarge),
            if (_told case final told?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(told,
                      key: const Key('waiting-reminded-note'),
                      style: theme.bodyMedium
                          ?.copyWith(color: context.colors.accent)),
                ),
              ),
            if (_failed case final failed?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(failed,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              ),
            const Divider(height: 24),
            for (final (person, _) in remindable(asked))
              if (person.name(context.usesNepali) case final who?) ...[
                Builder(builder: (context) {
                  final reminded =
                      wasReminded(widget.api, asked.id, person.personId);
                  return ListTile(
                    key: ValueKey('waiting-remind-${person.personId}'),
                    leading: Icon(reminded
                        ? Icons.check_circle_outline
                        : Icons.notifications_none_outlined),
                    title: Text(reminded
                        ? copy(ne: 'सम्झाइयो', en: 'Reminded')
                        : copy(ne: '$whoलाई सम्झाउनुहोस्', en: 'Remind $who')),
                    onTap: _busy || reminded ? null : () => _remind(person),
                  );
                }),
                ListTile(
                  key: ValueKey('waiting-message-${person.personId}'),
                  leading: const Icon(Icons.chat_bubble_outline),
                  title: Text(copy(
                      ne: '$whoलाई सन्देश लेख्नुहोस्', en: 'Message $who')),
                  onTap: _busy ? null : () => _message(person),
                ),
              ],
            ListTile(
              key: const Key('waiting-add-relative'),
              leading: const Icon(Icons.person_add_alt),
              title: Text(copy(
                  ne: '$nameको नातेदार थप्नुहोस्',
                  en: 'Add a relative of $name')),
              onTap: _busy
                  ? null
                  : () => Navigator.pop(context, WaitingChoice.addRelative),
            ),
            ListTile(
              key: const Key('waiting-take-back'),
              leading: const Icon(Icons.undo),
              title: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Take back')),
              onTap: _busy ? null : _takeBack,
            ),
          ],
        ),
      ),
    );
  }
}
