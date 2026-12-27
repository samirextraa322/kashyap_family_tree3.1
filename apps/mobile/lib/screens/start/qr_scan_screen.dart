import 'dart:async';

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../widgets/notification_invite.dart';
import '../../services/friendly_error.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/qr_join.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/arch_frame.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/qr_camera.dart';
import '../qr_show_screen.dart' show MatchNumber;

enum _Step {
  intro,
  scanning,
  denied,
  noCamera,
  opening,
  asking,
  waiting,
  wrongCode,
  gone,
  alreadyIn,
  notAllowed,
  failed,
  joined
}

typedef QrCameraBuilder = Widget Function(
    ValueChanged<String> onText, ValueChanged<QrCameraProblem> onProblem);

/// The newcomer's side: read the code on a relative's phone, see who invites
/// and whose place it is, and say yes. Then show the relative the number on
/// this screen: they let the phone in. No email or password is asked.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen(
      {super.key, required this.api, required this.onJoined, this.camera});

  final GenealogyApiService api;

  /// Called once this phone, or this account, has its place.
  final VoidCallback onJoined;
  final QrCameraBuilder? camera;

  /// Stands in for the camera where there is none.
  @visibleForTesting
  static QrCameraBuilder? testCamera;

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  late final int _session;
  _Step _step = _Step.intro;
  String? _token;
  QrPreview? _preview;
  bool _busy = false, _ofAge = false;
  String? _error;
  QrRequest? _request;
  DateTime? _ends;
  Timer? _timer;

  /// Signed out, a yes starts a new session here; only other changes of the
  /// session end this page.
  bool get _current =>
      mounted && (_busy || widget.api.pushSessionGeneration == _session);

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
  }

  @override
  void dispose() {
    _timer?.cancel();
    final request = _request;
    if (request != null && _step == _Step.waiting) {
      unawaited(widget.api.stopQrCode(request.secret).catchError((_) {}));
    }
    super.dispose();
  }

  void _show(_Step step) {
    if (_current) setState(() => _step = step);
  }

  Future<void> _read(String text) async {
    if (_step != _Step.scanning) return;
    final token = qrTokenIn(text);
    // Any other code is named as such and goes nowhere.
    if (token == null) return _show(_Step.wrongCode);
    _token = token;
    await _open();
  }

  Future<void> _open() async {
    _show(_Step.opening);
    try {
      final preview = QrPreview.parse(await widget.api.openQrCode(_token!));
      if (!_current) return;
      setState(() {
        _preview = preview;
        _ofAge = false;
        _error = null;
        _step = _Step.asking;
      });
    } catch (error) {
      if (_current) _show(_refused(error));
    }
  }

  _Step _refused(Object error) =>
      switch (error is ApiRequestException ? error.errorCode : null) {
        'QR_CODE_UNAVAILABLE' => _Step.gone,
        'ALREADY_IN_FAMILY' => _Step.alreadyIn,
        'QR_JOIN_ACCOUNT_NOT_ALLOWED' => _Step.notAllowed,
        _ => _Step.failed,
      };

  Future<void> _yes() async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final request = await widget.api.askQrCode(_token!, ofAge: _ofAge);
      _token = null;
      if (!mounted) return;
      setState(() {
        _request = request;
        _ends = DateTime.now().add(request.lasts);
        _step = _Step.waiting;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _look());
    } catch (error) {
      if (!mounted) return;
      final next = _refused(error);
      final tooMany = failureStatus(error) == 429;
      setState(() {
        if (tooMany) {
          _error = context.launchText(
              ne: 'धेरै पटक प्रयास भयो। एक मिनेटपछि फेरि प्रयास गर्नुहोस्।',
              en: 'Too many tries. Wait a minute and try again.');
        } else {
          _step = next;
        }
      });
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  /// Whether the relative has said the numbers match.
  Future<void> _look() async {
    final request = _request;
    if (_busy || !_current || request == null || _step != _Step.waiting) return;
    // Set while the answer is on its way: it may sign this phone in.
    setState(() => _busy = true);
    try {
      if (await widget.api.finishQrCode(request.secret) && mounted) {
        markNotificationWorthyAct(widget.api);
        _stop(_Step.joined);
      }
    } catch (error) {
      if (!mounted) return;
      final next = _refused(error);
      // A weak signal is tried again until the code's time is over.
      if (next != _Step.failed || !DateTime.now().isBefore(_ends!)) {
        _stop(next == _Step.failed ? _Step.gone : next);
      }
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  void _stop(_Step step) {
    _timer?.cancel();
    _request = null;
    if (mounted) setState(() => _step = step);
  }

  Future<void> _stopWaiting() async {
    final request = _request;
    _stop(_Step.intro);
    if (request != null) {
      try {
        await widget.api.stopQrCode(request.secret);
      } catch (_) {
        // The code expires on its own if this phone cannot reach the server.
      }
    }
  }

  void _finish() {
    final joined = widget.onJoined;
    Navigator.pop(context);
    joined();
  }

  Widget _primary(String key, String label, VoidCallback? onPressed) =>
      FilledButton(
          key: Key(key),
          style:
              FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center));

  Widget _secondary(String key, String label, VoidCallback? onPressed) =>
      OutlinedButton(
          key: Key(key),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center));

  List<Widget> _message(IconData icon, String title, String body,
      List<Widget> actions) {
    final theme = Theme.of(context).textTheme;
    return [
      const SizedBox(height: 24),
      Icon(icon, size: 64, color: context.colors.accent),
      const SizedBox(height: 20),
      Semantics(
          liveRegion: true,
          child: Text(title,
              textAlign: TextAlign.center, style: theme.headlineSmall)),
      const SizedBox(height: 10),
      Text(body, textAlign: TextAlign.center, style: theme.bodyLarge),
      const SizedBox(height: 28),
      for (final action in actions) ...[action, const SizedBox(height: 12)],
    ];
  }

  String get _linkInstead => context.launchText(
      ne: 'क्यामेरा नचले पनि हुन्छ: आफन्तलाई निम्तोको लिङ्क पठाउन भन्नुहोस् र त्यो लिङ्क थिच्नुहोस्।',
      en: 'Without the camera you can still join: ask your relative to send you the invitation link, and tap it.');

  List<Widget> _body() {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final scan = _primary('qr-start',
        copy(ne: 'कोड स्क्यान गर्नुहोस्', en: 'Scan the code'),
        () => _show(_Step.scanning));
    final ok = _primary('qr-ok', copy(ne: 'ठीक छ', en: 'OK'),
        () => Navigator.pop(context));
    switch (_step) {
      case _Step.intro:
        return _message(
            Icons.qr_code_scanner_outlined,
            copy(ne: 'आफन्तको छेउमा बस्नुहोस्', en: 'Sit beside your relative'),
            copy(
                ne: 'उहाँलाई आफ्नो फोनमा तपाईंको नाम खोलेर “QR कोड देखाउनुहोस्” थिच्न भन्नुहोस्। क्यामेरा कोड पढ्न मात्र चल्छ; कुनै फोटो राखिँदैन।',
                en: 'Ask them to open your name on their phone and tap “Show a QR code”. The camera only reads the code; no picture is kept.'),
            [
              scan,
              Text(_linkInstead,
                  textAlign: TextAlign.center, style: theme.bodyMedium)
            ]);
      case _Step.scanning:
        final camera = widget.camera ??
            QrScanScreen.testCamera ??
            (onText, onProblem) =>
                QrCamera(onText: onText, onProblem: onProblem);
        return [
          Text(
              copy(
                  ne: 'आफन्तको फोनको कोड यो घेराभित्र राख्नुहोस्',
                  en: 'Hold the code on your relative’s phone in the frame'),
              textAlign: TextAlign.center,
              style: theme.titleLarge),
          const SizedBox(height: 16),
          Semantics(
              label: copy(ne: 'क्यामेरा', en: 'Camera'),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: AspectRatio(
                      aspectRatio: 3 / 4,
                      child: camera(
                          _read,
                          (problem) => _show(problem == QrCameraProblem.denied
                              ? _Step.denied
                              : _Step.noCamera))))),
          const SizedBox(height: 12),
          _secondary('qr-stop', copy(ne: 'रोक्नुहोस्', en: 'Stop'),
              () => _show(_Step.intro)),
        ];
      case _Step.denied:
        return _message(
            Icons.no_photography_outlined,
            copy(ne: 'क्यामेरा चलाउन दिइएन', en: 'The camera is not allowed'),
            copy(
                ne: 'कोड पढ्न क्यामेरा चाहिन्छ। फेरि प्रयास गरेर “अनुमति दिनुहोस्” थिच्नुहोस्, वा फोनको सेटिङमा गएर यो एपलाई क्यामेरा दिनुहोस्।',
                en: 'Reading the code needs the camera. Try again and tap “Allow”, or allow the camera for this app in your phone’s settings.'),
            [
              scan,
              Text(_linkInstead,
                  textAlign: TextAlign.center, style: theme.bodyMedium)
            ]);
      case _Step.noCamera:
        return _message(
            Icons.no_photography_outlined,
            copy(ne: 'क्यामेरा खोल्न सकिएन', en: 'Could not open the camera'),
            _linkInstead,
            [scan]);
      case _Step.wrongCode:
        return _message(
            Icons.qr_code_2_outlined,
            copy(ne: 'यो परिवारको कोड होइन', en: 'This is not a family code'),
            copy(
                ne: 'आफन्तको फोनमा यो एपले देखाएको कोड स्क्यान गर्नुहोस्।',
                en: 'Scan the code this app shows on your relative’s phone.'),
            [scan]);
      case _Step.gone:
        return _message(
            Icons.timer_off_outlined,
            copy(ne: 'यो कोड अब चल्दैन', en: 'This code does not work any more'),
            copy(
                ne: 'तपाईं अझै भित्र आउनुभएको छैन। आफन्तलाई नयाँ कोड देखाउन भन्नुहोस्। उहाँको फोनले “जोडिनुभयो” भन्यो भने पहिले त्यहाँ “हटाउनुहोस्” थिच्न भन्नुहोस्।',
                en: 'You are not in yet. Ask your relative to show a new one. If their phone says you joined, ask them to tap “undo” first.'),
            [scan]);
      case _Step.alreadyIn:
        return _message(
            Icons.check_circle_outline,
            copy(
                ne: 'तपाईं पहिल्यै परिवारमा हुनुहुन्छ',
                en: 'You are already in the family'),
            copy(ne: 'तपाईंलाई कोड चाहिँदैन।', en: 'You do not need a code.'),
            [ok]);
      case _Step.notAllowed:
        return _message(
            Icons.block_outlined,
            copy(
                ne: 'यो खाता कोडबाट जोडिन मिल्दैन',
                en: 'This account cannot join by a code'),
            copy(
                ne: 'परिवारको अर्को व्यवस्थापकलाई भन्नुहोस्।',
                en: 'Ask another family admin.'),
            [ok]);
      case _Step.failed:
        return _message(
            Icons.wifi_off,
            copy(ne: 'पूरा हुन सकेन', en: 'That did not go through'),
            copy(
                ne: 'इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'Check your internet and try again.'),
            [
              if (_token != null)
                _primary('qr-retry',
                    copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'), _open),
              _secondary(
                  'qr-rescan',
                  copy(ne: 'फेरि स्क्यान गर्नुहोस्', en: 'Scan again'),
                  () => _show(_Step.scanning)),
            ]);
      case _Step.opening:
        return const [SizedBox(height: 200, child: LoadingPerson())];
      case _Step.asking:
        return _question();
      case _Step.waiting:
        final inviter = _preview!.inviter(context.usesNepali);
        return [
          Text(
              copy(
                  ne: '$inviterलाई यो अंक देखाउनुहोस्',
                  en: 'Show this number to $inviter'),
              textAlign: TextAlign.center,
              style: theme.headlineSmall),
          const SizedBox(height: 16),
          MatchNumber(_request!.matchNumber),
          const SizedBox(height: 16),
          Text(
              copy(
                  ne: 'उहाँको फोनमा पनि यही अंक हुनुपर्छ। उहाँले “हो, मिल्छ” थिचेपछि तपाईं भित्र आउनुहुन्छ।',
                  en: 'The same number must be on their phone. When they tap “Yes, it matches”, you are in.'),
              textAlign: TextAlign.center,
              style: theme.bodyLarge),
          const SizedBox(height: 16),
          const BusyLine(),
          const SizedBox(height: 16),
          _secondary('qr-stop-waiting', copy(ne: 'रोक्नुहोस्', en: 'Stop'),
              _stopWaiting),
        ];
      case _Step.joined:
        return _message(
            Icons.check_circle_outline,
            copy(ne: 'तपाईं परिवारमा जोडिनुभयो', en: 'You are in the family'),
            copy(
                ne: 'फोन हराए पनि फेरि भित्र आउन अहिले नै सेटिङमा गएर इमेल जोड्नुहोस्। पछि जोड्दा दुई दिन लाग्छ।',
                en: 'Add an email in Settings now, so you can get back in if you lose this phone. Added later, it takes two days.'),
            [
              _primary(
                  'qr-enter', copy(ne: 'खोल्नुहोस्', en: 'Open'), _finish)
            ]);
    }
  }

  List<Widget> _question() {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final nepali = context.usesNepali;
    final preview = _preview!;
    final inviter = preview.inviter(nepali);
    final age = preview.minimumAge;
    final shownAge = localDigits('${age ?? ''}', nepali: nepali);
    return [
      Center(child: RoundFrame(child: HeritageAvatar(name: inviter, size: 112))),
      const SizedBox(height: 20),
      Text(
          copy(
              ne: '$inviterले तपाईंलाई परिवारमा बोलाउनुभएको छ',
              en: '$inviter invited you to the family'),
          textAlign: TextAlign.center,
          style: theme.headlineSmall),
      const SizedBox(height: 20),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: context.colors.softPeach,
            borderRadius: BorderRadius.circular(24)),
        child: Column(children: [
          Text(copy(ne: 'तपाईंको ठाउँ', en: 'Your place'),
              textAlign: TextAlign.center, style: theme.bodyMedium),
          const SizedBox(height: 4),
          Text(preview.person(nepali),
              key: const Key('qr-person'),
              textAlign: TextAlign.center,
              style: theme.headlineSmall),
        ]),
      ),
      const SizedBox(height: 20),
      if (age != null)
        CheckboxListTile(
            key: const Key('qr-age'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _ofAge,
            onChanged:
                _busy ? null : (v) => setState(() => _ofAge = v == true),
            title: Text(copy(
                ne: 'म कम्तीमा $shownAge वर्षको भएँ',
                en: 'I am at least $shownAge years old'))),
      if (_error != null)
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
                liveRegion: true,
                child: Text(_error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error)))),
      _primary('qr-yes', copy(ne: 'हो, यो म हुँ', en: 'Yes, this is me'),
          _busy || (age != null && !_ofAge) ? null : _yes),
      const SizedBox(height: 12),
      _secondary('qr-no', copy(ne: 'यो म होइन', en: 'This is not me'),
          _busy ? null : () => Navigator.pop(context)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!_current && _step != _Step.joined) return const Scaffold();
    return PopScope(
        // A yes that is on its way, or done, is not walked away from.
        canPop: !_busy && _step != _Step.joined,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _step == _Step.joined) _finish();
        },
        child: Scaffold(
            appBar: AppBar(
                automaticallyImplyLeading: _step != _Step.joined,
                title: Text(context.launchText(
                    ne: 'परिवारको कोड', en: 'Family code'))),
            body: SafeArea(
                child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                    children: _body()))));
  }
}
