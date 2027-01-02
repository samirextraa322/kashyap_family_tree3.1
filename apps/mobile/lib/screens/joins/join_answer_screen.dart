import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/qr_camera.dart';
import '../new_family/family_page_parts.dart';
import '../start/qr_scan_screen.dart' show QrCameraBuilder;
import 'join_detail_screen.dart';
import 'join_parts.dart';
import 'join_start_screen.dart';
import 'joins_screen.dart';

/// The other side: type or scan the invitation, pick the same ancestor in the
/// own tree, and agree to compare those two records. Nothing of the family
/// that asked is shown on any of these steps.
class JoinAnswerScreen extends StatefulWidget {
  const JoinAnswerScreen(
      {super.key, required this.api, this.familyId, this.camera});

  final GenealogyApiService api;
  final String? familyId;
  final QrCameraBuilder? camera;

  @override
  State<JoinAnswerScreen> createState() => _JoinAnswerScreenState();
}

class _JoinAnswerScreenState extends State<JoinAnswerScreen> {
  final _input = TextEditingController();

  /// The family this page was opened for, kept when the open family changes.
  late String? _familyId = widget.familyId;

  /// Set once the server has said the invitation works.
  Map<String, String>? _secret;
  String? _expiresAt;
  PersonSummary? _person;
  bool _scanning = false;
  String? _hint;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _look(JoinPageState<Family> page, Family family, String raw) async {
    final secret = joinSecretIn(raw);
    if (secret == null) {
      setState(() {
        _scanning = false;
        _hint = context.launchText(
            ne: 'यो कोड मिलेको देखिएन। १० वटा अक्षर र अंक जाँचेर फेरि लेख्नुहोस्।',
            en: 'This code does not look right. Check the 10 letters and digits and type it again.');
      });
      return;
    }
    setState(() {
      _scanning = false;
      _hint = null;
    });
    await page.run(() async {
      final expires = await JoinApi(widget.api, family.id).look(secret);
      if (mounted) {
        setState(() {
          _secret = secret;
          _expiresAt = expires;
        });
      }
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final secret = joinSecretIn(data?.text);
    _input.text = secret?['code'] ?? data?.text?.trim() ?? '';
  }

  Future<void> _accept(JoinPageState<Family> page, Family family) async {
    String? joinId;
    final done = await page.run(() async {
      joinId = await JoinApi(widget.api, family.id)
          .accept(_secret!, _person!.id);
    });
    if (!done || !mounted) return;
    await Navigator.pushReplacement<void, void>(
        context,
        MaterialPageRoute<void>(
            builder: (_) => joinId == null
                ? JoinsScreen(api: widget.api, familyId: family.id)
                : JoinDetailScreen(
                    api: widget.api, joinId: joinId!, familyId: family.id)));
  }

  @override
  Widget build(BuildContext context) => JoinPage<Family>(
        api: widget.api,
        title: _secret == null
            ? context.launchText(ne: 'निम्तो हेर्नुहोस्', en: 'Open the invitation')
            : context.launchText(ne: 'उही पुर्खा छान्नुहोस्', en: 'Pick the same ancestor'),
        load: () async {
          final family = await joinFamily(widget.api, _familyId);
          _familyId = family.id;
          return family;
        },
        builder: (context, family, page) => !mayJoinFamilies(family)
            ? [
                JoinNote(context.launchText(
                    ne: joinRefusals['JOIN_ADMIN_REQUIRED']!.$1,
                    en: joinRefusals['JOIN_ADMIN_REQUIRED']!.$2))
              ]
            : _secret == null
                ? _enter(context, family, page)
                : _choose(context, family, page),
      );

  List<Widget> _enter(
      BuildContext context, Family family, JoinPageState<Family> page) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    return [
      JoinText(copy(
          ne: '${family.name(nepali)}का लागि: अर्को परिवारले दिएको १० अक्षरको कोड लेख्नुहोस्, वा QR स्क्यान गर्नुहोस्।',
          en: 'For ${family.name(nepali)}: type the 10-letter code the other family gave you, or scan its QR.')),
      const SizedBox(height: 16),
      if (_scanning) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 300,
            child: (widget.camera ??
                (onText, onProblem) =>
                    QrCamera(onText: onText, onProblem: onProblem))(
              (text) {
                if (_scanning) _look(page, family, text);
              },
              (_) => setState(() {
                _scanning = false;
                _hint = copy(
                    ne: 'क्यामेरा खोल्न सकिएन। कोड लेख्नुहोस्।',
                    en: 'Could not open the camera. Type the code instead.');
              }),
            ),
          ),
        ),
        const SizedBox(height: 8),
        FamilyTertiaryButton(
            buttonKey: const Key('join-scan-stop'),
            label: copy(ne: 'स्क्यान बन्द गर्नुहोस्', en: 'Stop scanning'),
            onPressed: () => setState(() => _scanning = false)),
      ] else ...[
        TextField(
          key: const Key('join-code-input'),
          controller: _input,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => _look(page, family, v),
          decoration: InputDecoration(
              labelText: copy(ne: 'कोड', en: 'Code'),
              hintText: copy(ne: 'कोड यहाँ', en: 'Code here')),
        ),
        const SizedBox(height: 8),
        FamilyTertiaryButton(
            buttonKey: const Key('join-paste'),
            label: copy(ne: 'टाँस्नुहोस्', en: 'Paste'),
            onPressed: _paste),
        if (_hint != null) ...[
          const SizedBox(height: 8),
          FamilyErrorCard(key: const Key('join-hint'), message: _hint!),
        ],
        const SizedBox(height: 12),
        FamilyPrimaryButton(
            buttonKey: const Key('join-look'),
            label: copy(ne: 'कोड हेर्नुहोस्', en: 'Check the code'),
            onPressed: page.busy ? null : () => _look(page, family, _input.text)),
        const SizedBox(height: 10),
        FamilySecondaryButton(
            buttonKey: const Key('join-scan'),
            label: copy(ne: 'QR स्क्यान गर्नुहोस्', en: 'Scan QR'),
            icon: const AppIcon(AppGlyph.scan, size: 20),
            onPressed: () => setState(() {
                  _hint = null;
                  _scanning = true;
                })),
      ],
      const SizedBox(height: 16),
      JoinNote(_nothingShown(context), glyph: AppGlyph.lock),
    ];
  }

  String _nothingShown(BuildContext context) => context.launchText(
      ne: 'दुवैले हुन्छ नभनेसम्म अर्को परिवारको केही देखिँदैन।',
      en: 'Nothing of the other family is shown until both have said yes to comparing.');

  List<Widget> _choose(
      BuildContext context, Family family, JoinPageState<Family> page) {
    final copy = context.launchText;
    final person = _person;
    return [
      JoinText(copy(
          ne: 'निम्तो दिने व्यक्तिलाई सोध्नुहोस्: साझा पुर्खा को हुनुहुन्छ? अनि आफ्नै वंशवृक्षबाट उहाँलाई छान्नुहोस्।',
          en: 'Ask the person who invited you who the shared ancestor is. Then pick them from your own tree.')),
      const SizedBox(height: 8),
      JoinText(
          copy(
              ne: 'निम्तो ${joinDate(context, _expiresAt)} सम्म चल्छ।',
              en: 'The invitation works until ${joinDate(context, _expiresAt)}.'),
          muted: true),
      const SizedBox(height: 16),
      if (person == null)
        JoinAncestorFinder(
            api: widget.api,
            familyId: family.id,
            onChosen: (p) => setState(() => _person = p))
      else ...[
        JoinAncestor(api: widget.api, person: person, familyId: family.id),
        Center(
          child: TextButton(
              key: const Key('join-change-person'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => _person = null),
              child: Text(copy(ne: 'अर्को छान्नुहोस्', en: 'Choose another'))),
        ),
        const GoldLine(),
        JoinText(copy(
            ne: '“मिलाएर हेर्नुहोस्” थिच्दा यी एक जनाको विवरण मात्र दुवै परिवारले हेर्न पाउने अनुमति दिनुहुन्छ।',
            en: '“Compare” means you let both families look at these two records of this one person, and nothing else.')),
        const SizedBox(height: 16),
        FamilyPrimaryButton(
            buttonKey: const Key('join-accept'),
            label: copy(ne: 'यी दुई विवरण मिलाएर हेर्नुहोस्', en: 'Compare these two records'),
            onPressed: page.busy ? null : () => _accept(page, family)),
        const SizedBox(height: 12),
        JoinNote(_nothingShown(context), glyph: AppGlyph.lock),
      ],
      const SizedBox(height: 8),
      FamilyTertiaryButton(
          buttonKey: const Key('join-answer-back'),
          label: copy(ne: 'उहाँ मेरो वंशवृक्षमा हुनुहुन्न', en: 'They are not in my tree yet'),
          onPressed: () => Navigator.pop(context)),
    ];
  }
}
