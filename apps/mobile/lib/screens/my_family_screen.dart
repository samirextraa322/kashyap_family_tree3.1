import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/close_family.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../services/relation_to_me.dart';
import '../theme/app_theme.dart';
import '../widgets/add_relative.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/person_avatar.dart';
import '../widgets/stale_notice.dart';
import 'access_invite_screen.dart';
import 'add_close_family_screen.dart';
import 'link_requests_screen.dart';
import 'our_roots_screen.dart';
import 'person_detail_screen.dart';
import 'read_only_tree_screen.dart';

/// Everything about the member's own family in one place: the closest
/// relatives, the tree, connections and inviting.
class MyFamilyScreen extends StatefulWidget {
  const MyFamilyScreen({super.key, required this.api, this.canInvite = false});

  final GenealogyApiService api;

  /// Offered even before the profile says the member is in the tree.
  final bool canInvite;

  @override
  State<MyFamilyScreen> createState() => _MyFamilyScreenState();
}

class _MyFamilyScreenState extends State<MyFamilyScreen> {
  String? _personId;
  DateTime? _staleAt;
  bool _failed = false;

  /// The member's own record, whose parents, spouse and children are shown:
  /// the same answer, and so the same rules, as "My family" on Home.
  PersonDetail? _me;
  bool _familyFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final session = widget.api.pushSessionGeneration;
    bool current() => mounted && widget.api.pushSessionGeneration == session;
    if (_personId == null) {
      final saved = await widget.api.lastSeen.get('/profile/me');
      if (!current()) return;
      final id = saved?.value is Map ? (saved!.value as Map)['personId'] : null;
      if (id is String && id.isNotEmpty) {
        setState(() => _personId = id);
        await _showSavedFamily(id);
      }
    }
    try {
      final id = (await widget.api.getMyProfile())['personId'];
      if (current()) {
        setState(() {
          _personId = id is String && id.isNotEmpty ? id : null;
          _staleAt = null;
          _failed = false;
          if (_me?.id != _personId) _me = null;
        });
        await _loadFamily();
      }
    } catch (error) {
      final status = failureStatus(error);
      final refused = status == 401 || status == 403 || status == 404;
      final saved =
          refused ? null : await widget.api.lastSeen.get('/profile/me');
      if (!current()) return;
      setState(() {
        if (refused) {
          _personId = null;
          _me = null;
          _staleAt = null;
          _failed = true;
        } else if (saved != null) {
          _staleAt = saved.at;
          _failed = false;
        } else {
          _failed = _personId == null;
        }
      });
    }
  }

  Future<void> _showSavedFamily(String id) async {
    final session = widget.api.pushSessionGeneration;
    final saved = await widget.api.lastSeen.get('/genealogy/people/$id');
    if (!mounted ||
        widget.api.pushSessionGeneration != session ||
        saved == null ||
        _me != null) {
      return;
    }
    try {
      final me = PersonDetail.fromJson(
          Map<String, dynamic>.from(saved.value as Map));
      setState(() => _me = me);
    } catch (_) {
      // A copy that cannot be read is as good as none.
    }
  }

  Future<void> _loadFamily() async {
    final id = _personId;
    if (id == null) return;
    final session = widget.api.pushSessionGeneration;
    bool current() => mounted && widget.api.pushSessionGeneration == session;
    if (_familyFailed) setState(() => _familyFailed = false);
    try {
      final me = await widget.api.getPerson(id);
      if (current()) setState(() => _me = me);
    } catch (error) {
      final status = failureStatus(error);
      if (!current()) return;
      // A relative the server no longer shows must leave the screen.
      if (status == 401 || status == 403 || status == 404) {
        setState(() => _me = null);
      } else if (_me == null) {
        await _showSavedFamily(id);
      }
      if (current() && _me == null) setState(() => _familyFailed = true);
    }
  }

  List<Widget> _relatives(BuildContext context, String personId) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context).textTheme;
    final me = _me;
    if (me == null) {
      return [
        if (!_familyFailed)
          const LoadingFaces(key: Key('my-family-loading'))
        else ...[
          Text(
              copy(
                  ne: 'तपाईंको परिवार अहिले देखाउन सकिएन।',
                  en: 'We could not load your family just now.'),
              textAlign: TextAlign.center,
              style: theme.bodyLarge),
          TextButton(
              key: const ValueKey('my-family-retry'),
              onPressed: _loadFamily,
              child:
                  Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
        ],
      ];
    }
    final people = closeFamilyOf(me);
    final roles = closeFamilyRoles(me);
    final width =
        MediaQuery.textScalerOf(context).scale(1) > 1.2 ? 128.0 : 92.0;
    return [
      if (people.isEmpty)
        Text(
            copy(
                ne: 'यहाँ देखाउने आफन्त छैनन्। तपाईं आमाबुबा, जीवनसाथी वा सन्तान थप्न सक्नुहुन्छ।',
                en: 'No relatives to show here. You can add your parents, spouse or children.'),
            textAlign: TextAlign.center,
            style: theme.bodyLarge)
      else
        Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 12,
            children: [
              for (final p in people)
                SizedBox(
                  width: width,
                  child: InkWell(
                    key: ValueKey('my-family-person-${p.id}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => PersonDetailScreen(
                                  personId: p.id,
                                  apiService: widget.api,
                                  viewerPersonId: personId)));
                      if (mounted) await _loadFamily();
                    },
                    child: Column(children: [
                      PersonAvatar(
                          api: widget.api,
                          personId: p.id,
                          photoVersion: p.photoVersion,
                          name: p.displayName(nepali),
                          size: 66,
                          deceased: p.livingStatus == LivingStatus.deceased),
                      const SizedBox(height: 8),
                      Text(p.displayName(nepali).split(RegExp(r'\s+')).first,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: theme.titleSmall),
                      if (closeRoleLabel(roles[p.id],
                              nepali: nepali, gender: p.gender)
                          case final role?)
                        Text(role,
                            textAlign: TextAlign.center,
                            style: theme.bodySmall),
                    ]),
                  ),
                ),
            ]),
      const SizedBox(height: 12),
      FilledButton.icon(
        key: const Key('my-family-add-close'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: () async {
          await openAddCloseFamily(context, widget.api);
          if (mounted) await _loadFamily();
        },
        icon: const AppIcon(AppGlyph.family, color: AppTheme.onSindoor),
        label: Text(
            copy(
                ne: 'मेरो नजिकको परिवार थप्नुहोस्', en: 'Add my close family'),
            textAlign: TextAlign.center),
      ),
      const SizedBox(height: 4),
      Center(
        child: TextButton.icon(
          key: const Key('my-family-add-relative'),
          onPressed: () async {
            await showAddRelative(context,
                api: widget.api,
                personId: personId,
                personName: me.displayName(nepali));
            if (mounted) await _loadFamily();
          },
          icon: const AppIcon(AppGlyph.plus),
          label: Text(copy(ne: 'नातेदार थप्नुहोस्', en: 'Add relative')),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final api = widget.api;
    final personId = _personId;
    Widget link(Widget icon, String title, Widget Function() page) => ListTile(
          minTileHeight: 64,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: icon,
          title: Text(title),
          trailing: AppIcon(AppGlyph.next, color: context.colors.muted),
          onTap: () => Navigator.push(
              context, MaterialPageRoute<void>(builder: (_) => page())),
        );
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'मेरो परिवार', en: 'My family')),
      ),
      body: ListView(children: [
        if (_staleAt != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: StaleNotice(
              retryKey: 'my-family',
              savedAt: _staleAt!,
              onRetry: _load,
            ),
          ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    copy(
                      ne: 'अहिले ताजा जानकारी आएन।',
                      en: 'Could not refresh right now.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: _load,
                  child: Text(
                      copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                ),
              ],
            ),
          ),
        if (personId != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _relatives(context, personId)),
          ),
        link(
          Icon(Icons.temple_hindu_outlined, color: context.colors.text),
          copy(ne: 'हाम्रो वंश', en: 'Our roots'),
          () => OurRootsScreen(api: api),
        ),
        if (personId != null)
          link(
            AppIcon(AppGlyph.tree, color: context.colors.text),
            copy(ne: 'मेरो वंशवृक्ष', en: 'My tree'),
            () => ReadOnlyTreeScreen(
                rootPersonId: personId, apiService: api, myPersonId: personId),
          ),
        link(
          AppIcon(AppGlyph.family, color: context.colors.text),
          copy(ne: 'पारिवारिक सम्बन्ध', en: 'Family connections'),
          () => LinkRequestsScreen(api: api),
        ),
        if (widget.canInvite || personId != null)
          link(
            AppIcon(AppGlyph.addPerson, color: context.colors.text),
            copy(
                ne: 'परिवारको सदस्यलाई निम्तो दिनुहोस्',
                en: 'Invite family member'),
            () => AccessInviteScreen(api: api),
          ),
      ]),
    );
  }
}
