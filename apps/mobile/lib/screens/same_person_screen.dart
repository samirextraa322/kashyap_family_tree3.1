import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/person_avatar.dart';

/// Both people, before the family admin is told they may be the same person.
/// Nothing in the tree changes from here. Pops `true` after the receipt.
class SamePersonScreen extends StatefulWidget {
  const SamePersonScreen(
      {super.key,
      required this.api,
      required this.first,
      required this.secondId});

  final GenealogyApiService api;
  final PersonDetail first;
  final String secondId;

  @override
  State<SamePersonScreen> createState() => _SamePersonScreenState();
}

class _SamePersonScreenState extends State<SamePersonScreen> {
  late final int _session = widget.api.pushSessionGeneration;
  final _note = TextEditingController();
  PersonDetail? _second;
  Object? _loadError;
  Object? _sendError;
  bool _sending = false;

  /// The server's answer, and whether a note was typed when it was asked.
  ({String outcome, bool noted})? _receipt;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final person = await widget.api.getPerson(widget.secondId);
      if (_current) setState(() => _second = person);
    } catch (error) {
      if (_current) setState(() => _loadError = error);
    }
  }

  Future<void> _send() async {
    if (_sending || !_current) return;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    final note = _note.text.trim();
    try {
      final outcome = await widget.api
          .reportSamePerson(widget.first.id, widget.secondId, note: note);
      if (_current) {
        setState(() => _receipt = (outcome: outcome, noted: note.isNotEmpty));
      }
    } catch (error) {
      if (_current) setState(() => _sendError = error);
    } finally {
      if (_current) setState(() => _sending = false);
    }
  }

  Widget _person(BuildContext context, PersonDetail person) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final name = person.displayName(nepali);
    final text = Theme.of(context).textTheme;
    final parents = [
      for (final parent in person.parents)
        if (parent.person?.displayName(nepali).trim() case final known?
            when known.isNotEmpty)
          known,
    ].join(', ');
    String digits(int value) => localDigits('$value', nepali: nepali);
    return SoftCard(
      key: ValueKey('same-person-${person.id}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PersonAvatar(
                api: widget.api,
                personId: person.id,
                photoVersion: person.photoVersion,
                name: name,
                deceased: person.livingStatus == LivingStatus.deceased,
                decorative: true),
            const SizedBox(height: 8),
            Text(name, style: text.titleMedium),
            if (person.generation case final generation?)
              Text(copy(
                  ne: 'पुस्ता ${digits(generation)}',
                  en: 'Generation $generation')),
            if (person.birthYearBs case final year?)
              Text(copy(
                  ne: 'जन्म वि.सं. ${digits(year)}', en: 'Born $year BS')),
            if (parents.isNotEmpty)
              Text(copy(ne: 'आमाबुबा: $parents', en: 'Parents: $parents')),
          ],
        ),
      ),
    );
  }

  String _receiptWords(BuildContext context, ({String outcome, bool noted}) r) {
    final copy = context.launchText;
    final words = switch (r.outcome) {
      'ALREADY_WAITING' => copy(
          ne: 'यी दुई पहिले नै परिवारका व्यवस्थापकले जाँच्न बाँकी सूचीमा छन्।',
          en: 'These two are already waiting for the family admin to check.'),
      'ALREADY_CHECKED' => copy(
          ne: 'परिवारका व्यवस्थापकले यी दुईलाई पहिले नै जाँचिसक्नुभएको छ। केही पठाइएन।',
          en: 'The family admin has already checked these two. Nothing was sent.'),
      _ => copy(
          ne: 'परिवारका व्यवस्थापकलाई पठाइयो। उहाँले जाँच्नुहुनेछ। अहिले केही बदलिएको छैन।',
          en: 'Sent to the family admin, who will check. Nothing has changed yet.'),
    };
    if (r.outcome != 'ALREADY_WAITING' || !r.noted) return words;
    return '$words ${copy(ne: 'तपाईंको नयाँ टिप्पणी थपिएन।', en: 'Your new note was not added.')}';
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final second = _second;
    final receipt = _receipt;
    // Two columns only while each still holds a name without breaking words.
    final sideBySide = MediaQuery.sizeOf(context).width /
            MediaQuery.textScalerOf(context).scale(1) >=
        300;
    return Scaffold(
      appBar: AppBar(
          title: Text(copy(ne: 'एउटै व्यक्ति?', en: 'Same person?'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            if (receipt != null) ...[
              Semantics(
                  liveRegion: true,
                  child: Text(_receiptWords(context, receipt),
                      key: const Key('same-person-receipt'),
                      style: Theme.of(context).textTheme.titleMedium)),
              const SizedBox(height: 20),
              FilledButton(
                  key: const Key('same-person-done'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(copy(ne: 'ठीक छ', en: 'OK'))),
            ] else if (_loadError != null) ...[
              Text(friendlyError(_loadError!, nepali: nepali)),
              const SizedBox(height: 12),
              OutlinedButton(
                  onPressed: _load,
                  child: Text(copy(
                      ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
            ] else if (second == null)
              const LoadingRows(count: 2)
            else ...[
              if (sideBySide)
                IntrinsicHeight(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _person(context, widget.first)),
                        const SizedBox(width: 8),
                        Expanded(child: _person(context, second)),
                      ]),
                )
              else ...[
                _person(context, widget.first),
                const SizedBox(height: 8),
                _person(context, second),
              ],
              const SizedBox(height: 16),
              Text(copy(
                  ne: 'परिवारका व्यवस्थापकले जाँच्नुहुनेछ। अहिले वंशवृक्षमा केही बदलिँदैन।',
                  en: 'The family admin will check. Nothing in the tree changes now.')),
              const SizedBox(height: 16),
              // A wrapping label above the box stays readable with large text.
              Text(copy(ne: 'टिप्पणी (चाहे मात्र)', en: 'Note (if you like)')),
              const SizedBox(height: 4),
              Semantics(
                label: copy(ne: 'टिप्पणी', en: 'Note'),
                child: TextField(
                    key: const Key('same-person-note'),
                    controller: _note,
                    enabled: !_sending,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 300),
              ),
              if (_sendError != null)
                Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(
                            friendlyError(_sendError!, nepali: nepali),
                            style: TextStyle(
                                color:
                                    Theme.of(context).colorScheme.error)))),
              FilledButton(
                  key: const Key('same-person-send'),
                  onPressed: _sending ? null : _send,
                  child: Text(
                      _sending
                          ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                          : copy(
                              ne: 'व्यवस्थापकलाई भन्नुहोस्',
                              en: 'Tell the family admin'),
                      textAlign: TextAlign.center)),
            ],
          ],
        ),
      ),
    );
  }
}
