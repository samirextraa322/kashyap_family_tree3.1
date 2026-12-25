import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/friendly_error.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/newcomer.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../access_invite_screen.dart' show inviteShareChannel;
import '../my_claims_screen.dart';
import 'ask_to_be_added_screen.dart';

/// The one place that says what was asked, who can answer, since when, and what
/// can be done now. Refusals name nobody.
class WaitingScreen extends StatefulWidget {
  const WaitingScreen({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<WaitingScreen> createState() => _WaitingScreenState();
}

class _WaitingScreenState extends State<WaitingScreen> {
  late final int _session;
  List<WaitingItem>? _items;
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
      if (_current) {
        setState(() {
          _items = items;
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

  Future<void> _takeBack(WaitingItem item) async {
    final copy = context.launchText;
    final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
                scrollable: true,
                title: Text(copy(
                    ne: 'अनुरोध फिर्ता लिने?', en: 'Take this request back?')),
                content: Text(copy(
                    ne: 'कसैलाई केही हुँदैन। तपाईं पछि फेरि पठाउन सक्नुहुन्छ।',
                    en: 'Nothing happens to anyone. You can send it again later.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(copy(ne: 'होइन', en: 'No'))),
                  TextButton(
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

  Future<void> _tell() async {
    final copy = context.launchText;
    // No names and no personal details leave the app.
    final text = copy(
        ne: 'मैले नेपाली वंशावली एपमा परिवारमा जोडिन अनुरोध पठाएको छु। एप खोलेर जवाफ दिनुहोला।',
        en: 'I asked to join the family on the Nepali Bansawali app. Please open the app and answer.');
    final copied = copy(
        ne: 'सन्देश कपी भयो। आफन्तलाई टाँसेर पठाउनुहोस्।',
        en: 'Message copied. Paste it and send it to your relative.');
    try {
      await inviteShareChannel.invokeMethod<Object?>('shareText', {
        'text': text,
        'chooserTitle': copy(ne: 'आफन्तलाई भन्नुहोस्', en: 'Tell them'),
      });
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (_current) setState(() => _told = copied);
    }
  }

  Future<void> _ask([WaitingItem? change]) async {
    await Navigator.push(
        context,
        MaterialPageRoute<bool>(
            builder: (_) =>
                AskToBeAddedScreen(api: widget.api, waiting: change)));
    if (_current) await _load();
  }

  String _day(DateTime since) {
    final bs = BsDay.today(since);
    return bs != null
        ? context.bsDayMonth(bs)
        : friendlyDate(since.toLocal(), nepali: context.usesNepali);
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
        ? copy(ne: 'परिवारका व्यवस्थापक', en: 'The family admin')
        : name ?? copy(ne: 'तपाईंको आफन्त', en: 'Your relative');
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
          ne: '$whoको जवाफ पर्खिँदै। ${_day(item.since)} देखि।',
          en: 'Waiting for an answer from: $who. Since ${_day(item.since)}.'),
    };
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
                  if (item.adminToo) ...[
                    const SizedBox(height: 8),
                    Text(
                        copy(
                            ne: 'केही दिनसम्म जवाफ नआएकाले परिवारका व्यवस्थापकलाई पनि खबर गरिएको छ।',
                            en: 'No answer for some days, so the family admin has been told too.'),
                        style: theme.textTheme.bodyMedium),
                  ],
                  const SizedBox(height: 8),
                  if (item.open) ...[
                    if (!item.admin)
                      OutlinedButton(
                          key: const Key('waiting-tell'),
                          onPressed: _tell,
                          child:
                              Text(copy(ne: 'उहाँलाई भन्नुहोस्', en: 'Tell them'))),
                    if (item.kind == 'ADD_ME')
                      TextButton(
                          key: const Key('waiting-change'),
                          onPressed: _busy ? null : () => _ask(item),
                          child: Text(copy(ne: 'बदल्नुहोस्', en: 'Change it'))),
                    if (item.kind == 'CLAIM')
                      TextButton(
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
            TextButton(
                onPressed: _load,
                child:
                    Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
          ],
          if (items != null && items.isEmpty) ...[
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
          if (_told != null) Semantics(liveRegion: true, child: Text(_told!)),
        ])));
  }
}
