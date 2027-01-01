import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/quiet_loading.dart';

class AccountCopyScreen extends StatefulWidget {
  const AccountCopyScreen({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<AccountCopyScreen> createState() => _AccountCopyScreenState();
}

class _AccountCopyScreenState extends State<AccountCopyScreen> {
  static const _files = MethodChannel('kashyap/chat_attachments');
  late final GenealogyApiService _api = widget.api;
  late final int _session = _api.pushSessionGeneration;
  late final String? _account = _api.chatAccountId;
  final _saveTag = 'account-copy-${DateTime.now().microsecondsSinceEpoch}';
  final _answer = GlobalKey();
  bool _busy = false;
  String? _outcome;
  int? _wait;
  bool get _current =>
      mounted &&
      identical(_api, widget.api) &&
      _api.authToken != null &&
      _api.pushSessionGeneration == _session &&
      _api.chatAccountId == _account;

  @override
  void initState() {
    super.initState();
    _api.sessionChanges.addListener(_changed);
  }

  void _cancelPhoneSave() {
    _files.invokeMethod<void>(
        'cancelSave', {'saveTag': _saveTag}).catchError((Object _) {});
  }

  void _changed() {
    if (!_current) {
      _cancelPhoneSave();
      if (mounted) {
        setState(() {
          _busy = false;
          _outcome = null;
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant AccountCopyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _changed();
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_changed);
    _cancelPhoneSave();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _outcome = null;
      _wait = null;
    });
    try {
      // This answer is never cached, put in state, or included in an error.
      Object? answer =
          await _api.requestJson('/profile/export', boundAccountId: _account);
      if (!_current) {
        answer = null;
        return;
      }
      if (answer is! Map || answer['format'] != 'kashyap-account-export') {
        answer = null;
        throw const FormatException('Copy unavailable');
      }
      String? encoded = base64Encode(utf8.encode(jsonEncode(answer)));
      answer = null;
      final date = DateTime.now().toIso8601String().substring(0, 10);
      final saving = _files.invokeMethod<bool>('save', {
        'dataBase64': encoded,
        'mimeType': 'application/json',
        'fileName': 'bansaj-my-copy-$date.json',
        'saveTag': _saveTag,
      });
      encoded = null;
      final saved = await saving;
      if (_current) {
        setState(() => _outcome = saved == true
            ? 'saved'
            : saved == null
                ? 'closed'
                : 'failed');
      }
    } catch (error) {
      if (!_current) return;
      setState(() {
        if (error is ApiRequestException && error.statusCode == 429) {
          _outcome = 'limit';
          _wait = error.retryAfterSeconds;
        } else {
          _outcome = isConnectionProblem(error) ? 'offline' : 'failed';
        }
      });
    } finally {
      if (_current) {
        setState(() => _busy = false);
        // A long answer at large text may not fit beside the button.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final answer = _answer.currentContext;
          if (answer != null && answer.mounted) {
            Scrollable.ensureVisible(answer, alignment: .2);
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    // Rounded up: a promise of "1 minute" must be true after one minute.
    final minutes = ((_wait ?? 0) / 60).ceil().clamp(1, 60);
    final result = switch (_outcome) {
      'saved' => copy(ne: 'फाइल राखियो।', en: 'The file was saved.'),
      'closed' => copy(
          ne: 'फोनको फाइल राख्ने झ्याल बन्द भएकाले फाइल राखिएन।',
          en: 'The file was not saved because the phone’s save window was closed.'),
      'limit' => _wait == null
          ? copy(
              ne:
                  'प्रति दस मिनेटमा एक पटक मात्र बनाउन मिल्छ; केही बेरपछि फेरि प्रयास गर्नुहोस्।',
              en: 'A copy can be made once every ten minutes; try again later.')
          : copy(
              ne: '${localDigits('$minutes', nepali: true)} मिनेटपछि अर्को प्रति बनाउन मिल्छ।',
              en: 'You can make another copy in $minutes ${minutes == 1 ? 'minute' : 'minutes'}.'),
      'offline' => copy(
          ne: 'इन्टरनेट नभएकाले प्रति बनाउन सकिएन।',
          en: 'The copy could not be made because there is no internet connection.'),
      'failed' => copy(
          ne: 'फाइल तयार गरेर राख्न सकिएन।',
          en: 'The file could not be prepared and saved.'),
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
          title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(copy(
                  ne: 'मेरो विवरणको प्रति', en: 'A copy of my information')))),
      body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(copy(ne: 'प्रतिमा के हुन्छ', en: 'What is in the copy'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            ..._lines(copy(
              ne: 'तपाईंको खाता, सम्पर्क र रोजाइहरू\nतपाईंको आफ्नै व्यक्तिगत विवरण र नाम, उपलब्ध भए\nतपाईंले पठाएका दाबी, परिवारमा जोडिने अनुरोध र उजुरी, र तिनको अवस्था\nतपाईंले लेखेका सन्देश, पोस्ट, टिप्पणी र परिवारका लेख\nनिमन्त्रणामा तपाईंले दिएका जवाफ\nतपाईंले अपलोड गरेका फाइलहरूको सूची\nधेरै सामग्री भए केही छुट्न सक्छ; के छुट्यो फाइलमै लेखिन्छ',
              en: 'Your account, contact details and choices\nYour own personal details and names, where available\nClaims, requests to join a family and reports you sent, and their status\nMessages, posts, comments and family writing by you\nYour answers to invitations\nA list of the files you uploaded\nIf there is very much, some may be left out; the file says what',
            )),
            const SizedBox(height: 20),
            Text(copy(ne: 'प्रतिमा के हुँदैन', en: 'What is not in the copy'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            ..._lines(copy(
              ne: 'फोटो र अरू फाइलहरू आफैँ\nअरूका निजी विवरण र सन्देश\nउजुरी जाँच्ने व्यक्तिका टिप्पणी\nपासवर्ड र साइन इनका गोप्य विवरण',
              en: 'The photos and other files themselves\nOther people’s private details and messages\nNotes of the person who checks a report\nPasswords and sign-in secrets',
            )),
            const SizedBox(height: 20),
            Text(copy(
                ne: 'यो फाइल पाउने जोसुकैले यसलाई पढ्न सक्छ। यसलाई सुरक्षित ठाउँमा राख्नुहोस्।',
                en: 'Anybody who gets this file can read it. Keep it somewhere safe.')),
            const SizedBox(height: 20),
            if (_busy) const BusyLine(),
            // Above the button: below it, large text would hide the answer.
            if (result != null)
              Semantics(
                  key: _answer,
                  liveRegion: true,
                  child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(result,
                          key: const Key('account-copy-result'),
                          style: TextStyle(color: context.colors.text)))),
            FilledButton(
                key: const Key('account-copy-save'),
                onPressed: _current && !_busy ? _save : null,
                child: Text(copy(ne: 'फाइल राख्नुहोस्', en: 'Save the file'))),
          ])),
    );
  }

  List<Widget> _lines(String text) => [
        for (final line in text.split('\n'))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const ExcludeSemantics(child: Text('•  ')),
              Expanded(child: Text(line)),
            ]),
          ),
      ];
}
