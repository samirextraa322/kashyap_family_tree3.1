import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/phone_guard.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/person_avatar.dart';
import '../../widgets/person_finder.dart';
import '../../widgets/qr_picture.dart';
import '../access_invite_screen.dart' show inviteShareChannel;
import '../new_family/family_page_parts.dart';
import 'join_parts.dart';

/// The chosen ancestor, as the reader's own family recorded them.
class JoinAncestor extends StatelessWidget {
  const JoinAncestor(
      {super.key, required this.api, required this.person, this.familyId});
  final GenealogyApiService api;
  final String? familyId;
  final PersonSummary person;

  @override
  Widget build(BuildContext context) {
    final name = person.displayName(context.usesNepali);
    return JoinFace(
      name,
      line: context.launchText(ne: 'साझा पुर्खा', en: 'Shared ancestor'),
      photo: PersonAvatar(
          api: api,
          family: familyId == null ? null : joinScope(api, familyId!),
          personId: person.id,
          name: name,
          photoVersion: person.photoVersion,
          size: 88,
          decorative: true,
          deceased: person.livingStatus == LivingStatus.deceased),
    );
  }
}

/// Search of the reader's own tree for the shared ancestor.
class JoinAncestorFinder extends StatelessWidget {
  const JoinAncestorFinder(
      {super.key,
      required this.api,
      required this.familyId,
      required this.onChosen});
  final GenealogyApiService api;
  final String familyId;
  final ValueChanged<PersonSummary> onChosen;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return PersonFinder(
      key: const Key('join-ancestor-finder'),
      api: api,
      family: joinScope(api, familyId),
      label: copy(ne: 'पुर्खाको नाम खोज्नुहोस्', en: 'Search the ancestor’s name'),
      labelAbove: true,
      note: (person) => person.nameOnly ||
              person.askOnly ||
              person.fromConnectedFamily ||
              person.isMinorProtected
          ? copy(ne: 'यहाँ छान्न मिल्दैन।', en: 'Cannot be chosen here.')
          : null,
      trailing: (_) => const RowArrow(),
      onTap: onChosen,
    );
  }
}

/// Choose the ancestor, then show the invitation once.
class JoinStartScreen extends StatefulWidget {
  const JoinStartScreen(
      {super.key, required this.api, this.familyId, this.person});

  final GenealogyApiService api;
  final String? familyId;

  /// Already chosen on a person's page.
  final PersonSummary? person;

  @override
  State<JoinStartScreen> createState() => _JoinStartScreenState();
}

class _JoinStartScreenState extends State<JoinStartScreen> {
  late PersonSummary? _person = widget.person;

  /// The family this page was opened for, kept when the open family changes.
  late String? _familyId = widget.familyId;
  int _missing = 0;
  JoinInvite? _invite;
  bool _kept = false;

  @override
  void dispose() {
    if (_invite != null) unawaited(hideScreen(false));
    super.dispose();
  }

  Future<void> _share(String code) async {
    final copy = context.launchText;
    final text = copy(
      ne: 'हाम्रा परिवारको साझा पुर्खा छ। परिवार जोड्ने निम्तो (७ दिनसम्म, एक पटक मात्र चल्छ)। एपमा "मेरो परिवार" → "साझा पुर्खाबाट जोड्नुहोस्" → "मसँग निम्तो छ" खोलेर यो कोड राख्नुहोस्:\n${joinCodeShown(code)}',
      en: 'Our families share an ancestor. Invitation to join our families (works once, for 7 days). In the app open My family → "Join through a shared ancestor" → "I have an invitation" and type this code:\n${joinCodeShown(code)}',
    );
    try {
      final sent = await inviteShareChannel.invokeMethod<Object?>('shareText', {
        'text': text,
        'chooserTitle': copy(ne: 'निम्तो पठाउनुहोस्', en: 'Send invitation'),
      });
      if (sent == false) throw PlatformException(code: 'share');
      if (mounted) setState(() => _kept = true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(copy(
              ne: 'पठाउन सकिएन। कोड कपी गरेर पठाउनुहोस्।',
              en: 'Could not send. Copy the code and send it instead.'))));
    }
  }

  Future<void> _copy(String code) async {
    final said = context.launchText(ne: 'कोड कपी भयो।', en: 'Code copied.');
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    setState(() => _kept = true);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _leave() async {
    final copy = context.launchText;
    if (_invite == null || _kept) return Navigator.pop(context);
    final close = await askJoin(context,
        title: copy(ne: 'कोड पठाउनुभयो?', en: 'Did you send the code?'),
        body: copy(
            ne: 'यो पाना बन्द गरेपछि यो कोड फेरि देखिँदैन।',
            en: 'Once you close this page, the code is not shown again.'),
        yes: copy(ne: 'बन्द गर्नुहोस्', en: 'Close'));
    if (close && mounted) {
      setState(() => _kept = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _invite == null || _kept,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: JoinPage<Family>(
          api: widget.api,
          title: _invite == null
              ? context.launchText(ne: 'निम्तो बनाउनुहोस्', en: 'Make an invitation')
              : context.launchText(ne: 'तपाईंको निम्तो', en: 'Your invitation'),
          load: () async {
            final family = await joinFamily(widget.api, _familyId);
            _familyId = family.id;
            return family;
          },
          builder: (context, family, page) => mayJoinFamilies(family)
              ? (_invite == null
                  ? _choose(context, family, page)
                  : _show(context, _invite!))
              : [
                  JoinNote(context.launchText(
                      ne: joinRefusals['JOIN_ADMIN_REQUIRED']!.$1,
                      en: joinRefusals['JOIN_ADMIN_REQUIRED']!.$2))
                ],
        ),
      );

  List<Widget> _choose(
      BuildContext context, Family family, JoinPageState<Family> page) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final person = _person;
    return [
      JoinText(copy(
          ne: '${family.name(nepali)}का लागि: दुवै परिवारले चिनेको साझा पुर्खा छान्नुहोस्। उहाँ महिला वा पुरुष जो पनि हुन सक्नुहुन्छ।',
          en: 'For ${family.name(nepali)}: choose the ancestor both families share. The ancestor may be a woman or a man.')),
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
        JoinHeading(copy(
            ne: 'बीचमा पुस्ता थाहा छैन?', en: 'Generations not known?')),
        const SizedBox(height: 4),
        JoinText(
            copy(
                ne: 'यो पुर्खा र तपाईंको परिवारको बीचमा केही पुस्ता थाहा नभए मात्र संख्या राख्नुहोस्।',
                en: 'Only if some generations between this ancestor and your family are unknown, say how many.'),
            muted: true),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(
              key: const Key('join-missing-less'),
              tooltip: copy(ne: 'घटाउनुहोस्', en: 'One less'),
              onPressed: _missing > 0 ? () => setState(() => _missing--) : null,
              icon: const AppIcon(AppGlyph.minus)),
          ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 56),
              child: Text(context.bsNumber(_missing),
                  key: const Key('join-missing'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall)),
          IconButton(
              key: const Key('join-missing-more'),
              tooltip: copy(ne: 'बढाउनुहोस्', en: 'One more'),
              onPressed: _missing < 50 ? () => setState(() => _missing++) : null,
              icon: const AppIcon(AppGlyph.plus)),
        ]),
        const SizedBox(height: 16),
        JoinNote(
            copy(
                ne: 'दुवै परिवारले हेरेर हुन्छ नभनेसम्म केही जोडिँदैन, र अर्को परिवारको केही देखिँदैन।',
                en: 'Nothing joins until both families have looked and said yes, and nothing of the other family is shown before that.'),
            glyph: AppGlyph.lock),
        const SizedBox(height: 20),
        FamilyPrimaryButton(
          buttonKey: const Key('join-make-invite'),
          label: copy(ne: 'निम्तो बनाउनुहोस्', en: 'Make the invitation'),
          onPressed: page.busy
              ? null
              : () => page.run(() async {
                    final invite = await JoinApi(widget.api, family.id)
                        .create(person.id, _missing);
                    unawaited(hideScreen(true));
                    if (mounted) setState(() => _invite = invite);
                  }),
        ),
      ],
    ];
  }

  List<Widget> _show(BuildContext context, JoinInvite invite) {
    final copy = context.launchText;
    return [
      if (_person != null) ...[
        JoinAncestor(api: widget.api, person: _person!, familyId: _familyId),
        const SizedBox(height: 16),
      ],
      QrPicture(
          key: const Key('join-qr'),
          data: joinQrData(invite.token),
          label: copy(ne: 'परिवार जोड्ने QR कोड', en: 'QR code to join families')),
      const SizedBox(height: 16),
      JoinText(copy(ne: 'वा यो कोड पढेर सुनाउनुहोस्', en: 'Or read out this code'),
          center: true, muted: true),
      const SizedBox(height: 4),
      // Read out letter by letter, never as a word.
      Semantics(
        label: invite.code.split('').join(' '),
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(joinCodeShown(invite.code),
              key: const Key('join-code'),
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  letterSpacing: 3, color: context.colors.text)),
        ),
      ),
      const GoldLine(),
      JoinText(
          copy(
              ne: '${joinDate(context, invite.expiresAt)} सम्म, एक पटक मात्र चल्छ। अर्को परिवारका प्रमुख वा व्यवस्थापकलाई मात्र दिनुहोस्। कोड अहिले मात्र देखिन्छ।',
              en: 'Works once, until ${joinDate(context, invite.expiresAt)}. Give it only to the owner or an admin of the other family. The code is shown only now.'),
          center: true),
      const SizedBox(height: 16),
      FamilyPrimaryButton(
          buttonKey: const Key('join-share'),
          label: copy(ne: 'निम्तो पठाउनुहोस्', en: 'Send invitation'),
          icon: const AppIcon(AppGlyph.share, size: 20),
          onPressed: () => _share(invite.code)),
      const SizedBox(height: 10),
      FamilySecondaryButton(
          buttonKey: const Key('join-copy'),
          label: copy(ne: 'कोड कपी गर्नुहोस्', en: 'Copy code'),
          icon: const AppIcon(AppGlyph.copy, size: 20),
          onPressed: () => _copy(invite.code)),
      const SizedBox(height: 10),
      FamilyTertiaryButton(
          buttonKey: const Key('join-code-done'),
          label: copy(ne: 'ठीक छ', en: 'Done'),
          onPressed: _leave),
    ];
  }
}
