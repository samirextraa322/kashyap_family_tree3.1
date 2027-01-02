import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../community/community_photo.dart';
import '../new_family/family_page_parts.dart';
import 'join_parts.dart';
import 'joins_screen.dart';
import 'join_visibility_screen.dart';

/// The big family's picture in a circle; initials while there is none or it
/// cannot be fetched.
class GroupPicture extends StatefulWidget {
  const GroupPicture(
      {super.key,
      required this.api,
      required this.path,
      required this.name,
      this.size = 96});
  final GenealogyApiService api;
  final String? path;
  final String name;
  final double size;

  @override
  State<GroupPicture> createState() => _GroupPictureState();
}

class _GroupPictureState extends State<GroupPicture> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(GroupPicture old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      _bytes = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final path = widget.path;
    final owner = widget.api.chatAccountId;
    if (path == null || owner == null) return;
    try {
      final bytes = await widget.api.downloadGroupPicture(path, owner);
      if (mounted && widget.path == path) setState(() => _bytes = bytes);
    } catch (_) {
      // The initials stay.
    }
  }

  @override
  Widget build(BuildContext context) => HeritageAvatar(
      name: widget.name,
      size: widget.size,
      decorative: true,
      photo: _bytes == null ? null : MemoryImage(_bytes!));
}

/// The big family: its branches, its name and picture, and suggestions of new
/// ones, which the owner of a second branch has to agree to.
class BigFamilyScreen extends StatelessWidget {
  const BigFamilyScreen({super.key, required this.api, this.familyId});

  final GenealogyApiService api;
  final String? familyId;

  Future<(Family, FamilyGroup?)> _load() async {
    final family = await joinFamily(api, familyId);
    return (family, await JoinApi(api, family.id).group());
  }

  @override
  Widget build(BuildContext context) => JoinPage<(Family, FamilyGroup?)>(
        api: api,
        title: context.launchText(ne: 'ठूलो परिवार', en: 'Big family'),
        load: _load,
        builder: (context, data, page) => _page(context, data.$1, data.$2, page),
      );

  List<Widget> _page(BuildContext context, Family family, FamilyGroup? group,
      JoinPageState<(Family, FamilyGroup?)> page) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    if (group == null) {
      return [
        JoinText(
            copy(
                ne: 'तपाईंको परिवार अहिले कुनै ठूलो परिवारमा छैन।',
                en: 'Your family is not part of a big family yet.'),
            center: true),
        if (mayJoinFamilies(family)) ...[
          const SizedBox(height: 16),
          FamilyPrimaryButton(
              buttonKey: const Key('join-big-start'),
              label: copy(ne: joinTitleNe, en: joinTitleEn),
              onPressed: () => page.open(JoinsScreen(api: api, familyId: family.id))),
        ],
      ];
    }
    final server = JoinApi(api, family.id);
    final name = group.name(nepali).isEmpty
        ? copy(ne: 'नाम नराखिएको ठूलो परिवार', en: 'Big family with no name yet')
        : group.name(nepali);
    final asset = group.pictureAssetId;
    return [
      Center(
          child: GroupPicture(
              api: api,
              name: name,
              path: asset == null ? null : server.picturePath(group.id, asset))),
      const SizedBox(height: 12),
      JoinHeading(name, center: true),
      const GoldLine(),
      JoinHeading(copy(ne: 'शाखाहरू', en: 'Branches')),
      const SizedBox(height: 8),
      SoftCard(
        margin: EdgeInsets.zero,
        child: Column(children: [
          for (final branch in group.families)
            LinkRow(
              key: Key('join-branch-${branch.familyId}'),
              leading: HeritageAvatar(
                  name: branch.name(nepali), size: 44, decorative: true),
              title: branch.name(nepali),
              subtitle: _closeness(context, branch.closeness),
              arrow: false,
              onTap: null,
            ),
        ]),
      ),
      const SizedBox(height: 10),
      SoftCard(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: LinkRow(
          key: const Key('join-who-sees'),
          glyph: AppGlyph.eye,
          title: copy(ne: 'कसले के देख्छ', en: 'Who can see what'),
          onTap: () => page.open(JoinVisibilityScreen(api: api, familyId: family.id)),
        ),
      ),
      if (mayJoinFamilies(family)) ...[
        const SizedBox(height: 10),
        SoftCard(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: LinkRow(
            key: const Key('join-manage'),
            glyph: AppGlyph.link,
            title: copy(ne: 'जोड्ने वा छुट्टिने', en: 'Join more, or separate'),
            onTap: () => page.open(JoinsScreen(api: api, familyId: family.id)),
          ),
        ),
      ],
      // The joined tree and events between branches (J7 to J9) get their
      // place here when the server has them.
      if (group.proposals.isNotEmpty) ...[
        const SizedBox(height: 24),
        JoinHeading(copy(ne: 'नयाँ प्रस्ताव', en: 'Suggestions waiting')),
        const SizedBox(height: 8),
        for (final proposal in group.proposals)
          _proposal(context, family, group, proposal, page),
      ],
      if (group.canPropose) ...[
        const SizedBox(height: 20),
        FamilySecondaryButton(
            buttonKey: const Key('join-propose-name'),
            label: copy(ne: 'नयाँ नाम सुझाउनुहोस्', en: 'Suggest a new name'),
            onPressed: page.busy ? null : () => _proposeName(context, server, group, page)),
        const SizedBox(height: 10),
        FamilySecondaryButton(
            buttonKey: const Key('join-propose-picture'),
            label: copy(ne: 'नयाँ फोटो सुझाउनुहोस्', en: 'Suggest a new picture'),
            onPressed: page.busy ? null : () => _proposePicture(context, server, group, page)),
        const SizedBox(height: 8),
        JoinText(
            copy(
                ne: 'अर्को शाखाका प्रमुखले हुन्छ भनेपछि मात्र बदलिन्छ।',
                en: 'It changes only after the owner of another branch agrees.'),
            muted: true),
      ],
    ];
  }

  String _closeness(BuildContext context, String closeness) {
    final copy = context.launchText;
    return switch (closeness) {
      'OWN' => copy(ne: 'तपाईंको परिवार', en: 'Your family'),
      'CLOSE' => copy(ne: 'नजिकको शाखा', en: 'Close branch'),
      _ => copy(ne: 'टाढाको शाखा', en: 'Far branch'),
    };
  }

  Widget _proposal(BuildContext context, Family family, FamilyGroup group,
      GroupProposal proposal, JoinPageState<(Family, FamilyGroup?)> page) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final server = JoinApi(api, family.id);
    final from = group.families
        .where((f) => f.familyId == proposal.proposedByFamilyId)
        .firstOrNull
        ?.name(nepali);
    return Padding(
      key: Key('join-proposal-${proposal.id}'),
      padding: const EdgeInsets.only(bottom: 10),
      child: SoftCard(
        margin: EdgeInsets.zero,
        color: proposal.canApprove ? context.colors.softPeach : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            JoinText(proposal.isPicture
                ? copy(ne: 'नयाँ फोटो', en: 'A new picture')
                : copy(
                    ne: 'नयाँ नाम: ${proposal.name(nepali)}',
                    en: 'New name: ${proposal.name(nepali)}')),
            if (proposal.isPicture && proposal.pictureAssetId != null) ...[
              const SizedBox(height: 10),
              Center(
                  child: GroupPicture(
                      api: api,
                      name: group.name(nepali),
                      path: server.picturePath(group.id, proposal.pictureAssetId!))),
            ],
            const SizedBox(height: 4),
            if (from != null)
              JoinText(copy(ne: '$fromबाट', en: 'From $from'), muted: true),
            if (!proposal.canApprove && !proposal.canReject)
              JoinText(
                  copy(ne: 'अर्को शाखाका प्रमुखको पर्खाइमा', en: 'Waiting for another branch’s owner'),
                  muted: true),
            if (proposal.canApprove) ...[
              const SizedBox(height: 10),
              FamilyPrimaryButton(
                  buttonKey: Key('join-agree-${proposal.id}'),
                  label: copy(ne: 'हुन्छ', en: 'Agree'),
                  onPressed: page.busy
                      ? null
                      : () => page.run(() => server.decide(group.id, proposal.id, true))),
            ],
            if (proposal.canReject) ...[
              const SizedBox(height: 8),
              FamilySecondaryButton(
                  buttonKey: Key('join-reject-${proposal.id}'),
                  refusal: true,
                  label: copy(ne: 'हुँदैन', en: 'No'),
                  onPressed: page.busy
                      ? null
                      : () => page.run(() => server.decide(group.id, proposal.id, false))),
            ],
          ]),
        ),
      ),
    );
  }

  Future<void> _proposeName(BuildContext context, JoinApi server, FamilyGroup group,
      JoinPageState<(Family, FamilyGroup?)> page) async {
    // The words stay on their own page until the server has them.
    await page.open(_NameScreen(
        api: page.widget.api,
        send: (ne, en) => server.proposeName(group.id, ne, en)));
  }

  Future<void> _proposePicture(BuildContext context, JoinApi server, FamilyGroup group,
      JoinPageState<(Family, FamilyGroup?)> page) async {
    final CommunityPickedPhoto? photo;
    try {
      photo = await CommunityPickedPhoto.pick();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(context.launchText(
              ne: '५ MB सम्मको अर्को फोटो छान्नुहोस्।',
              en: 'Choose another photo, up to 5 MB.'))));
      return;
    }
    if (photo == null) return;
    await page.run(() => server.proposePicture(group.id, photo!.mimeType, photo.dataBase64));
  }
}

class _NameScreen extends StatefulWidget {
  const _NameScreen({required this.api, required this.send});
  final GenealogyApiService api;
  final Future<void> Function(String ne, String en) send;

  @override
  State<_NameScreen> createState() => _NameScreenState();
}

class _NameScreenState extends State<_NameScreen> {
  final _ne = TextEditingController(), _en = TextEditingController();
  String? _hint;
  bool _sending = false;
  late final int _session = widget.api.pushSessionGeneration;

  @override
  void initState() {
    super.initState();
    _session;
  }

  @override
  void dispose() {
    _ne.dispose();
    _en.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    if (_sending || widget.api.pushSessionGeneration != _session) return;
    final ne = _ne.text.trim(), en = _en.text.trim();
    if (ne.isEmpty && en.isEmpty) {
      setState(() => _hint = context.launchText(ne: 'नाम लेख्नुहोस्।', en: 'Write a name.'));
      return;
    }
    setState(() {
      _sending = true;
      _hint = null;
    });
    try {
      await widget.send(ne, en);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _hint = joinError(error, nepali: context.usesNepali);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(title: BarTitle(copy(ne: 'नयाँ नाम', en: 'New name'))),
      body: ListView(
        padding: balancedPageInsets(context, const EdgeInsets.fromLTRB(20, 12, 20, 32)),
        children: [
          if (_sending) const BusyLine(),
          JoinText(copy(ne: 'कुनै एक भाषामा लेखे पुग्छ।', en: 'One language is enough.')),
          const SizedBox(height: 16),
          TextField(
              key: const Key('join-name-ne'),
              controller: _ne,
              maxLength: 80,
              decoration: InputDecoration(labelText: copy(ne: 'नेपालीमा', en: 'In Nepali'))),
          const SizedBox(height: 8),
          TextField(
              key: const Key('join-name-en'),
              controller: _en,
              maxLength: 80,
              decoration: InputDecoration(labelText: copy(ne: 'अंग्रेजीमा', en: 'In English'))),
          if (_hint != null) ...[
            const SizedBox(height: 8),
            FamilyErrorCard(message: _hint!),
          ],
          const SizedBox(height: 16),
          FamilyPrimaryButton(
              buttonKey: const Key('join-name-send'),
              label: copy(ne: 'सुझाउनुहोस्', en: 'Suggest'),
              onPressed: _sending ? null : _done),
        ],
      ),
    );
  }
}
