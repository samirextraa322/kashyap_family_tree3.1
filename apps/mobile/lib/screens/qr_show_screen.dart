import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/qr_join.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/qr_picture.dart';

enum _Step { making, showing, over, joined, undone, failed }

/// The code a member shows the relative sitting beside them. It renews twice,
/// then ends; it closes when the page is left or the app is put away.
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _make());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _made++; // A code still being made is taken back when it arrives.
    _close();
    super.dispose();
  }

  /// Takes back the code on screen. Its five minutes end it anyway.
  void _close() {
    final code = _code;
    _code = null;
    if (code == null || widget.api.pushSessionGeneration != _session) return;
    unawaited(widget.api.cancelQrCode(code.id).catchError((Object _) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused) return;
    if (_step != _Step.showing && _step != _Step.making) return;
    _made++;
    _close();
    if (_current) setState(() => _step = _Step.over);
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
          unawaited(
              widget.api.cancelQrCode(code.id).catchError((Object _) {}));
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
    if (_step != _Step.showing) return;
    final over = !_now().isBefore(_ends!);
    setState(() {});
    if (over || _ticks % 3 == 0) await _ask(over);
  }

  /// Asks whether somebody scanned it; after its time, renews or ends.
  Future<void> _ask(bool over) async {
    if (_asking) return;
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
    if (!_current || _code != code) return;
    if (standing?.status == 'JOINED') {
      setState(() {
        _standing = standing;
        _undoEnds = _now().add(standing!.undoLeft);
        _step = _Step.joined;
      });
    } else if (standing != null && (over || standing.status != 'OPEN')) {
      // Never renewed without an answer: somebody may have just joined, and
      // this is where the undo is.
      _close();
      if (_renewed < QrShowScreen.renewals) {
        _renewed++;
        await _make();
      } else {
        setState(() => _step = _Step.over);
      }
    }
  }

  Future<void> _undo() async {
    final copy = context.launchText;
    final name = widget.name;
    final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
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

  Widget _secondary(String key, String label, VoidCallback? onPressed) =>
      OutlinedButton(
          key: Key(key),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center));

  List<Widget> _body(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final name = widget.name;
    Widget say(String text, TextStyle? style) =>
        Text(text, textAlign: TextAlign.center, style: style);
    Widget icon(IconData data) =>
        Icon(data, size: 64, color: context.colors.accent);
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
                  Icon(Icons.schedule, color: context.colors.accent),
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
            Icon(Icons.verified_user_outlined, color: context.colors.accent),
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
                          ne: 'यसको फोटो कसैलाई नपठाउनुहोस्। $nameको फोनमा एप खोलेर “परिवारको कोड स्क्यान गर्नुहोस्” थिच्नुहोस्। स्क्यान गर्नासाथ सिधै जोडिनुहुन्छ।',
                          en: 'Do not send a picture of it to anyone. On the phone of $name, open the app and tap “Scan a family member’s code”. Scanning it joins them straight away.'),
                      style: theme.bodyMedium),
                ])),
          ])),
          const SizedBox(height: 16),
          _secondary('qr-new', copy(ne: 'नयाँ कोड बनाउनुहोस्', en: 'Make a new code'),
              () {
            _renewed = 0;
            _close();
            _make();
          }),
          const SizedBox(height: 4),
          TextButton(
              key: const Key('qr-another-way'),
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                  copy(
                      ne: 'अर्को तरिकाले निम्तो दिनुहोस्',
                      en: 'Invite another way'),
                  textAlign: TextAlign.center)),
        ];
      case _Step.joined:
        final standing = _standing!;
        final left = _undoEnds!.difference(_now()).inSeconds;
        final who = [standing.account, standing.contact]
            .whereType<String>()
            .join(', ');
        return [
          const SizedBox(height: 24),
          icon(Icons.check_circle_outline),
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
                _busy ? null : _undo),
            const SizedBox(height: 8),
            say(
                copy(
                    ne: 'यहाँबाट अझै ${localDigits('${(left / 60).ceil()}', nepali: true)} मिनेटसम्म हटाउन मिल्छ।',
                    en: 'You can undo it here for ${(left / 60).ceil()} more minutes.'),
                theme.bodySmall),
          ],
        ];
      case _Step.undone:
        return [
          const SizedBox(height: 24),
          icon(Icons.undo),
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
          icon(_step == _Step.over ? Icons.timer_off_outlined : Icons.error_outline),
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
              () {
            _renewed = 0;
            _make();
          }),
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
