import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import 'access_invite_screen.dart';
import 'follow_manager_screen.dart';
import 'link_requests_screen.dart';
import 'read_only_tree_screen.dart';

/// Everything about the member's own family in one place: the tree,
/// connections, inviting and following.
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final session = widget.api.pushSessionGeneration;
    try {
      final id = (await widget.api.getMyProfile())['personId'];
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _personId = id is String ? id : null);
      }
    } catch (_) {
      // Without the profile the other choices still work.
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
          trailing: Icon(Icons.chevron_right, color: context.colors.muted),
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
            Icon(Icons.person_add_alt, color: context.colors.text),
            copy(
                ne: 'परिवारको सदस्यलाई निम्तो दिनुहोस्',
                en: 'Invite family member'),
            () => AccessInviteScreen(api: api),
          ),
        link(
          AppIcon(AppGlyph.bell, color: context.colors.text),
          copy(ne: 'अनुसरण', en: 'Following'),
          () => FollowManagerScreen(apiService: api),
        ),
      ]),
    );
  }
}
