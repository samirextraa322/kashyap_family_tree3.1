import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/member_disputes_screen.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/qr_join.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'heritage.dart';

/// Close family who joined by a QR code lately, for the one who showed the code
/// and for the family: undo it, say it is wrong, say "I know them", or stop an
/// email that is being added to that account. Nothing is shown when there is
/// nobody, or no answer.
class QrJoinsCard extends StatefulWidget {
  const QrJoinsCard({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<QrJoinsCard> createState() => _QrJoinsCardState();
}

class _QrJoinsCardState extends State<QrJoinsCard> {
  late final int _session = widget.api.pushSessionGeneration;
  List<QrRecentJoin> _joins = const [];
  bool _busy = false;
  String? _said;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final joins = await widget.api.recentQrJoins();
      if (_current) setState(() => _joins = joins);
    } catch (_) {
      // An older server, or no signal: the rest of the page still works.
    }
  }

  Future<void> _do(
      {required String title,
      required String text,
      required String yes,
      required Future<void> Function() run,
      required String done}) async {
    if (_busy || !_current) return;
    final copy = context.launchText;
    final failed = copy(
        ne: 'पूरा भएन। फेरि प्रयास गर्नुहोस् वा परिवारको व्यवस्थापकलाई भन्नुहोस्।',
        en: 'That did not go through. Try again, or tell your family admin.');
    final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
                scrollable: true,
                title: Text(title),
                content: Text(text),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(copy(ne: 'पछाडि', en: 'Back'))),
                  FilledButton(
                      key: const Key('qr-joins-yes'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(yes)),
                ]));
    if (sure != true || !_current) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    var said = done;
    try {
      await run();
    } catch (_) {
      said = failed;
    }
    if (!_current) return;
    setState(() {
      _busy = false;
      _said = said;
    });
    await _load();
  }

  String _day(DateTime at) =>
      friendlyDateTime(at.toIso8601String(), nepali: context.usesNepali);

  Widget _card(QrRecentJoin join) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final person = join.person(context.usesNepali);
    final inviter = join.inviter(context.usesNepali);
    Widget button(String key, String label, VoidCallback onPressed,
            {bool strong = false, bool refusal = false}) =>
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: strong
                ? FilledButton(
                    key: Key('$key-${join.id}'),
                    onPressed: _busy ? null : onPressed,
                    child: Text(label, textAlign: TextAlign.center))
                : OutlinedButton(
                    key: Key('$key-${join.id}'),
                    style: refusal ? context.refusal : null,
                    onPressed: _busy ? null : onPressed,
                    child: Text(label, textAlign: TextAlign.center)));
    Widget note(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text, style: theme.bodyMedium));
    final undo = join.undoLeft > Duration.zero;
    return Card(
        key: Key('qr-join-${join.id}'),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      copy(
                          ne: '$person परिवारमा जोडिनुभयो',
                          en: '$person joined the family'),
                      style: theme.titleMedium),
                  Text(
                      join.mine
                          ? copy(ne: 'तपाईंले देखाएको QR कोडबाट', en: 'By the QR code you showed')
                          : copy(
                              ne: '$inviterले देखाएको QR कोडबाट',
                              en: 'By a QR code $inviter showed'),
                      style: theme.bodyMedium),
                  if (join.deletionAt case final at?)
                    note(copy(
                        ne: '$personको खाता ${_day(at)} मा हट्छ। उहाँले नै भन्नुभएको हो भनी सोध्नुहोस्। होइन भने तुरुन्तै परिवारको व्यवस्थापकलाई भन्नुहोस्।',
                        en: 'The account of $person will be deleted on ${_day(at)}. Ask them if they wanted this. If not, tell your family admin at once.')),
                  if (join.emailId case final email?) ...[
                    note(join.emailReady == null
                        ? copy(
                            ne: '$personको खातामा इमेल जोडिएको छ। उहाँले नै जोड्नुभएको हो भनी सोध्नुहोस्।',
                            en: 'An email was added to the account of $person. Ask them if they added it.')
                        : copy(
                            ne: '$personको खातामा ${_day(join.emailReady!)} मा इमेल जोडिँदै छ। उहाँले नै गर्नुभएको हो भनी सोध्नुहोस्।',
                            en: 'An email will be added to the account of $person on ${_day(join.emailReady!)}. Ask them if they did this.')),
                    button(
                        'qr-stop-email',
                        copy(ne: 'यो इमेल रोक्नुहोस्', en: 'Stop this email'),
                        () => _do(
                            title: copy(ne: 'यो इमेल रोक्ने?', en: 'Stop this email?'),
                            text: copy(
                                ne: 'त्यो इमेलबाट कोही भित्र आउन सक्दैन। $personको फोन भने चलिरहन्छ।',
                                en: 'Nobody can get in with that email. The phone of $person keeps working.'),
                            yes: copy(ne: 'रोक्नुहोस्', en: 'Stop it'),
                            run: () => widget.api.stopQrEmail(email),
                            done: copy(ne: 'इमेल रोकियो।', en: 'The email was stopped.'))),
                  ],
                  if (join.canConfirm) ...[
                    note(copy(
                        ne: 'सुरुका ७ दिन $personले अरूलाई बोलाउन वा पुष्टि गर्न पाउनुहुन्न। तपाईंले चिन्छु भन्नुभयो भने अहिले नै पाउनुहुन्छ।',
                        en: 'For the first 7 days $person cannot invite or confirm others. If you say you know them, they can now.')),
                    button(
                        'qr-know',
                        copy(ne: 'हो, उहाँलाई चिन्छु', en: 'Yes, I know them'),
                        () => _do(
                            title: copy(
                                ne: 'साँच्चै $person नै हुनुहुन्छ?',
                                en: 'Is it really $person?'),
                            text: copy(
                                ne: 'उहाँसँग कुरा गरेपछि मात्र “हो” भन्नुहोस्।',
                                en: 'Say yes only after you have spoken with them.'),
                            yes: copy(ne: 'हो', en: 'Yes'),
                            run: () => widget.api.confirmQrJoin(join.id),
                            done: copy(ne: 'धन्यवाद।', en: 'Thank you.')),
                        strong: true),
                  ],
                  if (undo)
                    button(
                        'qr-undo',
                        copy(ne: 'यो गलत भयो, हटाउनुहोस्', en: 'This is wrong, undo'),
                        () => _do(
                            title: copy(ne: 'जोडिएको हटाउने?', en: 'Undo this join?'),
                            text: copy(
                                ne: 'त्यो फोन साइन आउट हुन्छ र $personको ठाउँ फेरि खाली हुन्छ।',
                                en: 'That phone is signed out and the place of $person is free again.'),
                            yes: copy(ne: 'हटाउनुहोस्', en: 'Undo'),
                            run: () => widget.api.undoQrJoin(join.id),
                            done: copy(ne: 'हटाइयो।', en: 'Undone.')), refusal: true)
                  else
                    button(
                        'qr-wrong',
                        copy(ne: 'यो गलत हो', en: 'This is wrong'),
                        () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                                builder: (_) => MemberDisputesScreen(
                                    api: widget.api,
                                    personId: join.personId))), refusal: true),
                ])));
  }

  @override
  Widget build(BuildContext context) {
    if (!_current || (_joins.isEmpty && _said == null)) {
      return const SizedBox.shrink();
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_joins.isNotEmpty)
        HeritageHeading(context.launchText(
            ne: 'भर्खरै जोडिनुभएका', en: 'Joined lately')),
      if (_said != null)
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
                liveRegion: true,
                child: Text(_said!,
                    style: Theme.of(context)
                        .textTheme
                        .bodyLarge
                        ?.copyWith(color: context.colors.text)))),
      for (final join in _joins) _card(join),
      const SizedBox(height: 16),
    ]);
  }
}
