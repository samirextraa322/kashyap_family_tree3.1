import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../services/our_roots.dart';
import '../theme/app_theme.dart';
import '../widgets/localized_counter.dart';
import '../widgets/look/look_parts.dart';

String rootsTopicTitle(BuildContext context, RootsTopic topic) {
  final copy = context.launchText;
  return switch (topic) {
    RootsTopic.kuldevta => copy(ne: 'कुलदेवता (चलेको भए)', en: 'Kuldevta (if used)'),
    RootsTopic.village => copy(ne: 'पुर्ख्यौली थलो', en: 'Original village'),
    RootsTopic.pravar => copy(ne: 'प्रवर (चलेको भए)', en: 'Pravar (if used)'),
    RootsTopic.customs => copy(ne: 'परिवारको चलन', en: 'Family customs'),
    RootsTopic.surname => copy(
        ne: 'थर वा पारिवारिक नामको कथा',
        en: 'Story of your surname or family name'),
  };
}

String rootsTopicQuestion(BuildContext context, RootsTopic topic) {
  final copy = context.launchText;
  return switch (topic) {
    RootsTopic.kuldevta => copy(
        ne: 'तपाईंको परिवारमा कुलदेवता मानिन्छन् भने को हुनुहुन्छ? कसरी सम्झने वा मनाउने गरिन्छ?',
        en: 'If your family honours a kuldevta, who is it, and how is it remembered or observed?'),
    RootsTopic.village => copy(
        ne: 'तपाईंको परिवारका पुर्खा कहाँ बस्थे? त्यहाँबाट कहिले र किन सरे?',
        en: 'Where did your family’s ancestors live? When and why did they move?'),
    RootsTopic.pravar => copy(
        ne: 'तपाईंको परिवारमा प्रवरको चलन छ भने कसरी भनिन्छ?',
        en: 'If your family uses a pravar, how is it said in your home?'),
    RootsTopic.customs => copy(
        ne: 'तपाईंको घरमा मनाइने खास चलन वा परम्परा के छन्?',
        en: 'What special customs or traditions does your family observe?'),
    RootsTopic.surname => copy(
        ne: 'तपाईंको परिवारको थर वा नाम कसरी रह्यो भनेर के सुन्नुभएको छ?',
        en: 'What have you heard about how your surname or family name began?'),
  };
}

/// Where a member writes what they know about one topic, in their own words.
/// Returns true once it is sent.
class RootsTextEditor extends StatefulWidget {
  const RootsTextEditor({
    super.key,
    required this.api,
    required this.topic,
    required this.vansha,
    this.old,
  });

  final GenealogyApiService api;
  final RootsTopic topic;
  final Vansha vansha;

  /// The writer's own text to say better; null for a new one.
  final RootsText? old;

  @override
  State<RootsTextEditor> createState() => _RootsTextEditorState();
}

class _RootsTextEditorState extends State<RootsTextEditor> {
  late final _text = TextEditingController(text: widget.old?.text);
  late final _toldBy = TextEditingController(text: widget.old?.toldBy);
  late bool _forGotra = widget.vansha.branchNepali == null &&
      widget.vansha.branchEnglish == null;
  bool _sending = false, _leaving = false;
  String? _error;

  bool get _changed =>
      _text.text.trim() != (widget.old?.text ?? '') ||
      _toldBy.text.trim() != (widget.old?.toldBy ?? '');

  @override
  void dispose() {
    _text.dispose();
    _toldBy.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final copy = context.launchText;
    final text = _text.text.trim(), toldBy = _toldBy.text.trim();
    if (text.isEmpty) {
      setState(() => _error =
          copy(ne: 'पहिले केही लेख्नुहोस्।', en: 'Write something first.'));
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final old = widget.old;
    try {
      if (old == null) {
        await writeRootsText(widget.api, widget.topic,
            text: text,
            toldBy: toldBy.isEmpty ? null : toldBy,
            forGotra: _forGotra);
      } else {
        await rewriteRootsText(widget.api, old.id,
            text: text, toldBy: toldBy.isEmpty ? null : toldBy);
      }
      if (!mounted) return;
      _leaving = true;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = failureStatus(error) == 409
            ? copy(
                ne: 'यस विषयमा तपाईंले पहिले लेखेको कुरा जाँच हुँदै छ। त्यो सकिएपछि फेरि लेख्नुहोस्।',
                en: 'What you wrote about this before is still being checked. Write again after that.')
            : friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _askToLeave() async {
    final copy = context.launchText;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy(ne: 'लेखेको कुरा हटाउने?', en: 'Throw this away?')),
        content: Text(copy(
            ne: 'तपाईंले लेखेको कुरा पठाइएको छैन।',
            en: 'What you wrote has not been sent.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(copy(ne: 'हटाउनुहोस्', en: 'Throw away'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(copy(ne: 'लेख्दै गर्नुहोस्', en: 'Keep writing'))),
        ],
      ),
    );
    if (leave == true && mounted) {
      setState(() => _leaving = true);
      Navigator.pop(context, false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final vansha = widget.vansha;
    final gotra = vansha.gotraConfirmed ? vansha.gotra : null;
    final branch = vansha.branch(nepali: context.usesNepali);
    final choose = widget.old == null && gotra != null && branch != null;
    final forGotra = widget.old?.forGotra ?? _forGotra;
    return PopScope(
      canPop: _leaving || !_changed && !_sending,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_sending) _askToLeave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(rootsTopicTitle(context, widget.topic)),
        ),
        body: ListView(
          padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
          children: [
            Text(rootsTopicQuestion(context, widget.topic),
                style: theme.titleLarge),
            const SizedBox(height: 16),
            Text(copy(ne: 'यहाँ लेख्नुहोस्', en: 'Write here')),
            const SizedBox(height: 8),
            Semantics(
              label: copy(ne: 'यहाँ लेख्नुहोस्', en: 'Write here'),
              child: TextField(
                key: const Key('roots-text'),
                controller: _text,
                enabled: !_sending,
                minLines: 5,
                maxLines: null,
                maxLength: 2000,
                buildCounter: localizedCounter,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              copy(
                ne: 'कसले सुनाउनुभयो? (ऐच्छिक)',
                en: 'Who told you? (optional)',
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
              label: copy(
                ne: 'कसले सुनाउनुभयो? (ऐच्छिक)',
                en: 'Who told you? (optional)',
              ),
              child: TextField(
                key: const Key('roots-told-by'),
                controller: _toldBy,
                enabled: !_sending,
                maxLength: 200,
                buildCounter: localizedCounter,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: copy(
                    ne: 'थाहा भए मात्र लेख्नुहोस्।',
                    en: 'Only if you know.',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (choose) ...[
              Text(copy(ne: 'यो कसको कुरा हो?', en: 'Whose story is this?'),
                  style: theme.titleMedium),
              RadioGroup<bool>(
                groupValue: _forGotra,
                onChanged: (value) {
                  if (!_sending) setState(() => _forGotra = value ?? false);
                },
                child: Column(children: [
                  RadioListTile<bool>(
                      key: const Key('roots-for-branch'),
                      value: false,
                      contentPadding: EdgeInsets.zero,
                      title: Text(copy(ne: 'हाम्रो शाखाको', en: 'Our branch’s')),
                      subtitle: Text(branch)),
                  RadioListTile<bool>(
                      key: const Key('roots-for-gotra'),
                      value: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(copy(ne: 'हाम्रो गोत्रको', en: 'Our gotra’s')),
                      subtitle: Text(gotra)),
                ]),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              forGotra
                  ? copy(
                      ne: 'स्वीकृत भएपछि तपाईंको गोत्रका सदस्यले मात्र पढ्न सक्छन्।',
                      en: 'If approved, only members of your gotra can read it.')
                  : copy(
                      ne: 'स्वीकृत भएपछि तपाईंको शाखाका सदस्यले मात्र पढ्न सक्छन्।',
                      en: 'If approved, only members of your branch can read it.'),
              style: theme.bodyMedium?.copyWith(color: context.colors.muted),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(_error!,
                    key: const Key('roots-error'),
                    style: theme.bodyMedium
                        ?.copyWith(color: context.colors.accent)),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('roots-send'),
              onPressed: _sending ? null : _send,
              child: Text(_sending
                  ? copy(ne: 'पठाउँदै…', en: 'Sending…')
                  : copy(ne: 'जाँचका लागि पठाउनुहोस्', en: 'Send for review')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for the member's own gotra to be recorded, through the same change
/// requests as everything else in the tree. Returns true once it is sent.
class GotraRequestSheet extends StatefulWidget {
  const GotraRequestSheet({super.key, required this.api, required this.vansha});

  final GenealogyApiService api;
  final Vansha vansha;

  @override
  State<GotraRequestSheet> createState() => _GotraRequestSheetState();
}

class _GotraRequestSheetState extends State<GotraRequestSheet> {
  late final _gotra = TextEditingController(text: widget.vansha.gotra);
  final _toldBy = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _gotra.dispose();
    _toldBy.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final copy = context.launchText;
    final gotra = _gotra.text.trim(), toldBy = _toldBy.text.trim();
    if (gotra.isEmpty) {
      setState(() =>
          _error = copy(ne: 'गोत्रको नाम लेख्नुहोस्।', en: 'Write the gotra.'));
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.api.submitChangeRequest(
        targetPersonId: widget.vansha.personId,
        type: 'EDIT_PERSON',
        proposedChanges: {'gotra': gotra},
        reason: toldBy.isEmpty
            ? copy(ne: 'मेरो गोत्र', en: 'My gotra')
            : copy(
                ne: 'मेरो गोत्र। सुनाउनुभएको: $toldBy',
                en: 'My gotra. Told by: $toldBy'),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            20, 14, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                copy(
                    ne: 'तपाईंको गोत्र (परिवारमा चलेको भए)',
                    en: 'Your gotra (if your family uses one)'),
                style: theme.headlineSmall),
            const SizedBox(height: 8),
            Text(
                copy(
                    ne: 'सबै परिवारमा गोत्र हुँदैन। तपाईंको परिवारमा छ र थाहा नभए घरका पाकालाई सोध्नुहोस्; थर हेरेर अनुमान नगर्नुहोस्।',
                    en: 'Not every family uses a gotra. If yours does and you are unsure, ask your elders at home. Please do not guess from the surname.'),
                style: theme.bodyMedium),
            const SizedBox(height: 16),
            TextField(
              key: const Key('gotra-name'),
              controller: _gotra,
              enabled: !_sending,
              maxLength: 100,
              buildCounter: localizedCounter,
              decoration: InputDecoration(
                  labelText: copy(ne: 'गोत्र (ऐच्छिक)', en: 'Gotra (optional)'),
                  helperText: copy(
                      ne: 'परिवारमा चलेको भए मात्र लेख्नुहोस्।',
                      en: 'Only if your family uses it.')),
            ),
            TextField(
              key: const Key('gotra-told-by'),
              controller: _toldBy,
              enabled: !_sending,
              maxLength: 100,
              buildCounter: localizedCounter,
              decoration: InputDecoration(
                  labelText: copy(ne: 'कसले सुनाउनुभयो?', en: 'Who told you?'),
                  helperText: copy(
                      ne: 'थाहा भए मात्र लेख्नुहोस्।', en: 'Only if you know.')),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(_error!,
                    style: theme.bodyMedium
                        ?.copyWith(color: context.colors.accent)),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('gotra-send'),
              onPressed: _sending ? null : _send,
              child: Text(_sending
                  ? copy(ne: 'पठाउँदै…', en: 'Sending…')
                  : copy(ne: 'पठाउनुहोस्', en: 'Send')),
            ),
            const SizedBox(height: 8),
            Text(
                copy(
                    ne: 'अर्को एक जनाले हेरेपछि वंशावलीमा लेखिन्छ।',
                    en: 'It is written in the family record after another person checks it.'),
                textAlign: TextAlign.center,
                style: theme.bodySmall),
          ],
        ),
      ),
    );
  }
}
