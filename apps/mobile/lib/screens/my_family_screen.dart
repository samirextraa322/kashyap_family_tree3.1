import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/stale_notice.dart';
import 'access_invite_screen.dart';
import 'link_requests_screen.dart';
import 'our_roots_screen.dart';
import 'read_only_tree_screen.dart';

/// Everything about the member's own family in one place: the tree,
/// connections and inviting.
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
      }
    }
    try {
      final id = (await widget.api.getMyProfile())['personId'];
      if (current()) {
        setState(() {
          _personId = id is String && id.isNotEmpty ? id : null;
          _staleAt = null;
          _failed = false;
        });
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
          AppIcon(AppGlyph.people, color: context.colors.text),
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
