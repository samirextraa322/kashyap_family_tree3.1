import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/phone_guard.dart';
import '../services/qr_join.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/heritage.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/qr_picture.dart';
import '../widgets/look/app_icon.dart';

enum _Step {
  making,
  showing,
  matching,
  joining,
  refused,
  over,
  joined,
  undone,
  failed
}

/// The code a member shows the relative sitting beside them. Whoever scans it
/// only asks: both phones show one number, and nobody joins before this member
/// says it matches. The code renews twice, then ends; it closes when the page
/// is left or the app is put away. A join made meanwhile is found again under
/// Family connections.
class QrShowScreen extends StatefulWidget {
  const QrShowScreen(
      {super.key,
      required this.api,
      required this.personId,
      required this.name,
      this.now});

  final GenealogyApiService api;
  final String personId, name;
  final DateTime Function()? now;

  /// New codes made on their own before a tap is asked for again, so a
  /// forgotten phone does not show codes for ever.
  static const renewals = 2;

  @override
  State<QrShowScreen> createState() => _QrShowScreenState();
}

class _QrShowScreenState extends State<QrShowScreen>
    with WidgetsBindingObserver {
  late final int _session;
  _Step _step = _Step.making;
  QrCodeIssued? _code;
  QrCodeStanding? _standing;
  DateTime? _ends, _undoEnds;
  Timer? _timer;
  int _ticks = 0, _renewed = 0, _made = 0;
  bool _asking = false, _busy = false;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    WidgetsBinding.instance.addObserver(this);
    unawaited(hideScreen(true));
    WidgetsBinding.instance.addPostFrameCallback((_) => _make());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(hideScreen(false));
    _made++; // A code still being made is taken back when it arrives.
    _close();
    super.dispose();
  }

  /// Takes back the code on screen, as the page is left. Its five minutes end
  /// it anyway.
  void _close() {
    final code = _code;
    _code = null;
    if (code == null || widget.api.pushSessionGeneration != _session) return;
    if (_step != _Step.showing && _step != _Step.matching) return;
    unawaited(_cancel(code.id));
  }

  Future<QrCodeStanding?> _cancel(String id) async {
    try {
      return await widget.api.cancelQrCode(id);
    } catch (_) {
      return null;
    }
  }

  /// Takes back the code and believes the server: when somebody joined just
  /// before, that is shown, with its undo, and true is answered.
  Future<bool> _takeBack() async {
    final code = _code;
    if (code == null) return false;
    final standing = await _cancel(code.id);
    if (!_current || _code != code) return true;
    if (standing != null &&
        (standing.status == 'JOINED' || standing.status == 'MATCHED')) {
      _use(standing);
      return true;
    }
    _code = null;
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused) return;
    if (_step == _Step.making) {
      _made++;
      if (_current) setState(() => _step = _Step.over);
    } else if (_step == _Step.showing) {
      setState(() => _step = _Step.over);
      unawaited(_takeBack());
    }
  }

  Future<void> _again() async {
    if (_busy) return;
    _renewed = 0;
    setState(() => _busy = true);
    final found = await _takeBack();
    if (!_current) return;
    setState(() => _busy = false);
    if (!found) await _make();
  }

  Future<void> _make() async {
    if (!_current) return;
    final mine = ++_made;
    setState(() {
      _step = _Step.making;
      _error = null;
    });
    try {
      final code = await widget.api.showQrCode(widget.personId);
      if (!_current || mine != _made) {
        if (widget.api.pushSessionGeneration == _session) {
          unawaited(_cancel(code.id));
        }
        return;
      }
      setState(() {
        _code = code;
        _ends = _now().add(code.lasts);
        _step = _Step.showing;
      });
    } catch (error) {
      if (!mounted || !_current || mine != _made) return;
      final words = _failure(error);
      setState(() {
        _error = words;
        _step = _Step.failed;
      });
    }
  }

  String _failure(Object error) {
    final copy = context.launchText;
    final name = widget.name;
    return switch (error is ApiRequestException ? error.errorCode : null) {
      'RELATIVE_INVITE_ALREADY_JOINED' => copy(
          ne: '$name पहिल्यै जोडिइसक्नुभयो।', en: '$name has already joined.'),
      'QR_TRIAL' => trialWords(context),
      'QR_CODE_DAILY_LIMIT' => copy(
          ne: 'आज धेरै कोड देखाइसकियो। भोलि फेरि प्रयास गर्नुहोस्।',
          en: 'Too many codes were shown today. Try again tomorrow.'),
      'RELATIVE_INVITE_NOT_ALLOWED' || 'RELATIVE_INVITE_NOT_POSSIBLE' => copy(
          ne: 'यहाँबाट $nameलाई निम्तो दिन मिल्दैन। परिवारको व्यवस्थापकलाई भन्नुहोस्।',
          en: '$name cannot be invited from here. Ask your family admin.'),
      _ => failureStatus(error) == 429
          ? copy(
              ne: 'धेरै पटक प्रयास भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
              en: 'Too many tries. Wait a while and try again.')
          : copy(
              ne: 'कोड बनाउन सकिएन। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
              en: 'Could not make the code. Check your internet and try again.'),
    };
  }

  Future<void> _tick() async {
    if (!_current) return;
    _ticks++;
    if (_step == _Step.joined) {
      setState(() {});
      return;
    }
    final waits = _step == _Step.matching || _step == _Step.joining;
    if (_step != _Step.showing && !waits) return;
    final over = !_now().isBefore(_ends!);
    setState(() {});
    if (over || _ticks % (_step == _Step.joining ? 1 : 2) == 0) await _ask(over);
  }

  /// Shows what the server says about the code on screen.
  void _use(QrCodeStanding standing) {
    setState(() {
      switch (standing.status) {
        case 'JOINED':
          _standing = standing;
          _undoEnds = _now().add(standing.undoLeft);
          _step = _Step.joined;
        case 'WAITING' when standing.matchNumber != null:
          _standing = standing;
          _step = _Step.matching;
        case 'MATCHED':
          _step = _Step.joining;
        case 'REFUSED':
          _step = _Step.refused;
        case 'OPEN':
          _step = _Step.showing;
        default:
          _step = _Step.over;
      }
    });
  }

  /// Asks whether somebody scanned it; after its time, renews or ends.
  Future<void> _ask(bool over) async {
    if (_asking || _busy) return;
    final code = _code;
    if (code == null) return;
    _asking = true;
    QrCodeStanding? standing;
    try {
      standing = await widget.api.qrCodeStanding(code.id);
    } catch (_) {
      // A weak signal: the code stays, and is asked about again.
    }
    _asking = false;
    if (!_current || _code != code || _busy || standing == null) return;
    final was = _step;
    // Never renewed without an answer: somebody may have just joined, and
    // this is where the undo is.
    final ended = standing.status == 'EXPIRED' ||
        standing.status == 'CLOSED' ||
        (over && standing.status == 'OPEN');
    if (!ended) return _use(standing);
    if (standing.status == 'OPEN') {
      // This phone's clock says it is over; the server may still have it open.
      _asking = true;
      final found = await _takeBack();
      _asking = false;
      if (found || !_current) return;
    } else {
      _code = null;
    }
    if (was == _Step.showing && _renewed < QrShowScreen.renewals) {
      _renewed++;
      await _make();
    } else {
      setState(() => _step = _Step.over);
    }
  }

  /// The two numbers were looked at.
  Future<void> _answer(bool matches) async {
    final code = _code, number = _standing?.matchNumber;
    if (_busy || code == null || number == null) return;
    final failed = context.launchText(
        ne: 'पठाउन सकिएन। फेरि थिच्नुहोस्।',
        en: 'That did not go through. Tap again.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final standing =
          await widget.api.answerQrCode(code.id, number, matches: matches);
      if (_current && _code == code) _use(standing);
    } catch (_) {
      if (_current) setState(() => _error = failed);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _undo() async {
    final copy = context.launchText;
    final name = widget.name;
    final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
                scrollable: true,
                title: Text(copy(ne: 'जोडिएको हटाउने?', en: 'Undo this join?')),
                content: Text(copy(
                    ne: 'त्यो फोन साइन आउट हुन्छ र $nameको ठाउँ फेरि खाली हुन्छ।',
                    en: 'That phone is signed out and the place of $name is free again.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(copy(ne: 'पछाडि', en: 'Back'))),
                  FilledButton(
                      key: const Key('qr-undo-yes'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(copy(ne: 'हटाउनुहोस्', en: 'Undo'))),
                ]));
    final code = _code;
    if (sure != true || !_current || code == null) return;
    final failed = copy(
        ne: 'हटाउन सकिएन। फेरि प्रयास गर्नुहोस् वा परिवारको व्यवस्थापकलाई भन्नुहोस्।',
        en: 'Could not undo. Try again, or tell your family admin.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.undoQrJoin(code.id);
      if (_current) setState(() => _step = _Step.undone);
    } catch (_) {
      if (_current) setState(() => _error = failed);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Widget _primary(String key, String label, VoidCallback? onPressed) =>
      FilledButton(
          key: Key(key),
          style:
              FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center));

  Widget _card(Widget child) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: context.colors.stone,
          borderRadius: BorderRadius.circular(24)),
      child: child);

  Widget _pill(Color color, Widget child) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
          color: color, borderRadius: BorderRadius.circular(999)),
      child: child);

  Widget _secondary(String key, String label, VoidCallback? onPressed,
          {bool refusal = false}) =>
      OutlinedButton(
          key: Key(key),
          style: refusal
              ? context.refusal.copyWith(
                  minimumSize:
                      const WidgetStatePropertyAll(Size.fromHeight(56)))
              : OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center));

  List<Widget> _body(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final name = widget.name;
    Widget say(String text, TextStyle? style) =>
        Text(text, textAlign: TextAlign.center, style: style);
    Widget icon(AppGlyph data) =>
        AppIcon(data,
            size: data == AppGlyph.shield ? 76 : 64,
            stroke: data == AppGlyph.shield ? 1.45 : null,
            color: context.colors.accent);
    switch (_step) {
      case _Step.making:
        return [
          const SizedBox(height: 120, child: LoadingPerson()),
          say(copy(ne: 'कोड बनाउँदै…', en: 'Making the code…'), theme.bodyLarge),
        ];
      case _Step.showing:
        final left = _ends!.difference(_now()).inSeconds.clamp(0, 300);
        final time = localDigits(
            '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}',
            nepali: context.usesNepali);
        return [
          _card(Wrap(
              spacing: 14,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  HeritageAvatar(name: name, size: 56),
                  const SizedBox(width: 14),
                  Flexible(child: Text(name, style: theme.titleLarge)),
                ]),
                _pill(context.colors.softPeach,
                    Text(copy(ne: '१ पटक चल्ने', en: 'Works once'),
                        style: theme.labelLarge)),
              ])),
          const SizedBox(height: 12),
          _card(Column(children: [
            QrPicture(
                key: const Key('qr-picture'),
                data: _code!.link,
                label: copy(
                    ne: '$nameका लागि QR कोड', en: 'QR code for $name')),
            const SizedBox(height: 14),
            _pill(
                context.colors.softPeach,
                Row(mainAxisSize: MainAxisSize.min, children: [
                  AppIcon(AppGlyph.clock, color: context.colors.accent),
                  const SizedBox(width: 8),
                  Flexible(
                      child: Text(copy(ne: '$time बाँकी', en: '$time left'),
                          key: const Key('qr-time-left'),
                          style: theme.titleMedium
                              ?.copyWith(color: context.colors.accent))),
                ])),
          ])),
          const SizedBox(height: 12),
          _card(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Drawn as large as the shield before it, in the same room.
            SizedBox.square(
                dimension: 24,
                child: OverflowBox(
                    maxWidth: 29,
                    maxHeight: 29,
                    child: AppIcon(AppGlyph.shield,
                        size: 29,
                        stroke: 1.45,
                        color: context.colors.accent))),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(
                      copy(
                          ne: 'आफ्नो छेउमा बसेको व्यक्तिलाई मात्र देखाउनुहोस्',
                          en: 'Show this only to the person beside you'),
                      style: theme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                      copy(
                          ne: '$nameको फोनमा एप खोलेर “परिवारको कोड स्क्यान गर्नुहोस्” थिच्नुहोस्। त्यसपछि दुवै फोनमा एउटै अंक देखिन्छ। तपाईंले “मिल्छ” भनेपछि मात्र उहाँ जोडिनुहुन्छ।',
                          en: 'On the phone of $name, open the app and tap “Scan a family member’s code”. Both phones then show the same number. They join only after you say it matches.'),
                      style: theme.bodyMedium),
                ])),
          ])),
          const SizedBox(height: 16),
          _secondary('qr-new', copy(ne: 'नयाँ कोड बनाउनुहोस्', en: 'Make a new code'),
              _busy ? null : _again),
          const SizedBox(height: 4),
          TextButton(style: context.redWords, 
              key: const Key('qr-another-way'),
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                  copy(
                      ne: 'अर्को तरिकाले निम्तो दिनुहोस्',
                      en: 'Invite another way'),
                  textAlign: TextAlign.center)),
        ];
      case _Step.matching:
        final standing = _standing!;
        final who = [standing.account, standing.contact]
            .whereType<String>()
            .join(', ');
        return [
          const SizedBox(height: 8),
          say(
              copy(
                  ne: '$nameको फोनमा पनि यही अंक छ?',
                  en: 'Does the phone of $name show this same number?'),
              theme.headlineSmall),
          const SizedBox(height: 16),
          MatchNumber(standing.matchNumber!),
          const SizedBox(height: 16),
          say(
              copy(
                  ne: 'उहाँको फोन आफ्नै आँखाले हेर्नुहोस्। अंक फरक छ वा उहाँको फोनमा अंक नै छैन भने “मिल्दैन” थिच्नुहोस्: अरू कसैले कोड स्क्यान गरेको हुन सक्छ।',
                  en: 'Look at their phone yourself. If the number is different, or their phone shows none, tap “No”: somebody else may have scanned the code.'),
              theme.bodyLarge),
          if (who.isNotEmpty) ...[
            const SizedBox(height: 12),
            say(
                copy(ne: 'जोडिन खोज्ने खाता: $who', en: 'The account that asks: $who'),
                theme.titleMedium),
          ],
          const SizedBox(height: 24),
          if (_error != null) ...[
            Semantics(
                liveRegion: true,
                child: say(_error!,
                    TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 12),
          ],
          _primary('qr-match-yes', copy(ne: 'हो, मिल्छ', en: 'Yes, it matches'),
              _busy ? null : () => _answer(true)),
          const SizedBox(height: 12),
          _secondary('qr-match-no', copy(ne: 'मिल्दैन', en: 'No, it does not match'),
              _busy ? null : () => _answer(false),
              refusal: true),
        ];
      case _Step.joining:
        return [
          const SizedBox(height: 48),
          const BusyLine(),
          const SizedBox(height: 16),
          Semantics(
              liveRegion: true,
              child: say(copy(ne: '$nameलाई जोड्दै…', en: 'Joining $name…'),
                  theme.titleLarge)),
        ];
      case _Step.refused:
        return [
          const SizedBox(height: 24),
          icon(AppGlyph.shield),
          const SizedBox(height: 16),
          Semantics(
              liveRegion: true,
              child: say(copy(ne: 'कोही जोडिएन', en: 'Nobody joined'),
                  theme.headlineSmall)),
          const SizedBox(height: 8),
          say(
              copy(
                  ne: 'त्यो कोड अब चल्दैन। $name छेउमै हुनुहुन्छ भने नयाँ कोड देखाउनुहोस्।',
                  en: 'That code does not work any more. If $name is beside you, show a new one.'),
              theme.bodyLarge),
          const SizedBox(height: 24),
          _primary('qr-again', copy(ne: 'नयाँ कोड देखाउनुहोस्', en: 'Show a new code'),
              _busy ? null : _again),
        ];
      case _Step.joined:
        final standing = _standing!;
        final left = _undoEnds!.difference(_now()).inSeconds;
        final who = [standing.account, standing.contact]
            .whereType<String>()
            .join(', ');
        return [
          const SizedBox(height: 24),
          icon(AppGlyph.done),
          const SizedBox(height: 16),
          Semantics(
              liveRegion: true,
              child: say(
                  copy(ne: '$name जोडिनुभयो', en: '$name has joined'),
                  theme.headlineSmall)),
          const SizedBox(height: 8),
          say(
              who.isEmpty
                  ? copy(
                      ne: 'एउटा फोन भर्खरै $nameको ठाउँमा जोडियो।',
                      en: 'A phone has just joined in the place of $name.')
                  : copy(
                      ne: '$who खाता $nameको ठाउँमा जोडियो।',
                      en: 'The account $who joined in the place of $name.'),
              theme.bodyLarge),
          const SizedBox(height: 24),
          if (_error != null) ...[
            Semantics(
                liveRegion: true,
                child: say(_error!,
                    TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 12),
          ],
          _primary('qr-done', copy(ne: 'ठीक छ', en: 'Done'),
              () => Navigator.pop(context, true)),
          if (left > 0) ...[
            const SizedBox(height: 12),
            _secondary(
                'qr-undo',
                copy(ne: 'यो गलत भयो, हटाउनुहोस्', en: 'This is wrong, undo'),
                _busy ? null : _undo, refusal: true),
            const SizedBox(height: 8),
            say(
                copy(
                    ne: 'यहाँबाट अझै ${localDigits('${(left / 60).ceil()}', nepali: true)} मिनेटसम्म हटाउन मिल्छ।',
                    en: 'You can undo it here for ${(left / 60).ceil()} more minutes.'),
                theme.bodySmall),
          ],
          const SizedBox(height: 12),
          say(
              copy(
                  ne: 'पछि हेर्न वा गलत भए भन्न “पारिवारिक सम्बन्ध” पृष्ठ खोल्नुहोस्।',
                  en: 'To see this again, or to say it is wrong, open “Family connections”.'),
              theme.bodySmall),
        ];
      case _Step.undone:
        return [
          const SizedBox(height: 24),
          icon(AppGlyph.undo),
          const SizedBox(height: 16),
          Semantics(
              liveRegion: true,
              child: say(
                  copy(
                      ne: 'हटाइयो। $nameको ठाउँ फेरि खाली छ।',
                      en: 'Undone. The place of $name is free again.'),
                  theme.headlineSmall)),
          const SizedBox(height: 24),
          _primary('qr-done', copy(ne: 'ठीक छ', en: 'Done'),
              () => Navigator.pop(context, false)),
        ];
      case _Step.over:
      case _Step.failed:
        return [
          const SizedBox(height: 24),
          icon(_step == _Step.over ? AppGlyph.clockOff : AppGlyph.warning),
          const SizedBox(height: 16),
          Semantics(
              liveRegion: true,
              child: say(
                  _step == _Step.over
                      ? copy(ne: 'कोडको समय सकियो', en: 'The time for the code is over')
                      : _error!,
                  theme.titleLarge)),
          const SizedBox(height: 24),
          _primary('qr-again', copy(ne: 'नयाँ कोड देखाउनुहोस्', en: 'Show a new code'),
              _busy ? null : _again),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const Scaffold();
    return Scaffold(
        appBar: AppBar(
            title: Text(context.launchText(
                ne: 'QR कोड देखाउनुहोस्', en: 'Show QR code'))),
        body: SafeArea(
            child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                children: _body(context))));
  }
}

/// The number on both phones, large enough to compare across a table.
class MatchNumber extends StatelessWidget {
  const MatchNumber(this.number, {super.key});
  final String number;

  @override
  Widget build(BuildContext context) {
    final shown = localDigits(number, nepali: context.usesNepali);
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
            color: context.colors.softPeach,
            borderRadius: BorderRadius.circular(24)),
        // Read out one digit at a time.
        child: Semantics(
            label: shown.split('').join(' '),
            excludeSemantics: true,
            child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(children: [
                  Text(shown,
                      key: const Key('qr-match-number'),
                      style: Theme.of(context).textTheme.displayMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 8,
                          color: context.colors.text)),
                ]))));
  }
}

/// Why somebody who has just joined by a code cannot do this yet.
String trialWords(BuildContext context) => context.launchText(
    ne: 'तपाईं भर्खरै जोडिनुभएको हो। यो काम ७ दिनपछि, वा अर्को आफन्तले “उहाँलाई चिन्छु” भनेपछि गर्न मिल्छ।',
    en: 'You joined a short time ago. You can do this after 7 days, or once another relative says they know you.');
