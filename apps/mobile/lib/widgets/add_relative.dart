import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/add_close_family_screen.dart';
import '../screens/change_request_screen.dart';
import '../screens/link_request_create_screen.dart';
import '../services/genealogy_api_service.dart';

/// "Add parent / child / spouse", then whether that relative uses the app.
/// Starts from [personId]. With [type] the first question is already answered,
/// and with [usesApp] the second. [waitsForId] is one of the member's own
/// additions still waiting; only somebody new can be added to them.
Future<void> showAddRelative(
  BuildContext context, {
  required GenealogyApiService api,
  required String personId,
  required String personName,
  String? type,
  String? waitsForId,
  bool? usesApp,
}) async {
  final picked = await showModalBottomSheet<(String, bool)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _AddRelativeSheet(
        type: type,
        usesApp: waitsForId == null ? usesApp : false,
        closeFamily: type == null && waitsForId == null && usesApp == null),
  );
  if (picked == null || !context.mounted) return;
  final (relative, onApp) = picked;
  if (relative == _closeFamily) {
    await openAddCloseFamily(context, api);
    return;
  }
  if (!onApp) {
    await _open(
        context,
        ChangeRequestScreen(
            personId: personId,
            personName: personName,
            initialType: relative,
            waitsForId: waitsForId,
            apiService: api));
    return;
  }
  String? own;
  try {
    final profile = await api.getMyProfile();
    own = profile['personId'] as String?;
  } catch (_) {
    own = null;
  }
  if (!context.mounted) return;
  // Only a parent or child of your own can be asked directly.
  if (own == personId && relative != 'ADD_SPOUSE') {
    await _open(
        context,
        LinkRequestCreateScreen(
            api: api, ownPersonId: own, childFirst: relative == 'ADD_CHILD'));
  } else if (relative != 'ADD_CHILD') {
    await _open(
        context,
        ChangeRequestScreen(
            personId: personId,
            personName: personName,
            initialType: relative,
            existingRelative: true,
            apiService: api));
  } else {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(context.launchText(
            ne: 'उहाँलाई अनुरोध पठाउन भन्नुहोस्',
            en: 'Ask them to send the request')),
        content: Text(context.launchText(
            ne: 'उहाँले आफ्नो फोनमा “पारिवारिक सम्बन्ध” खोलेर आफ्ना आमाबुबालाई अनुरोध पठाउन सक्नुहुन्छ।',
            en: 'On their own phone they can open “Family connections” and send a request to their parent.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(context.launchText(ne: 'ठीक छ', en: 'OK'))),
        ],
      ),
    );
  }
}

/// The sheet's answer for the whole close family at once.
const _closeFamily = 'CLOSE_FAMILY';

/// The worry of somebody who married in, answered in one line.
class OwnFamilyStays extends StatelessWidget {
  const OwnFamilyStays({super.key, this.align});
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Text(
        context.launchText(
            ne: 'तपाईंको आफ्नो परिवार तपाईंकै रहन्छ।',
            en: 'Your own family stays yours.'),
        key: const Key('own-family-stays'),
        textAlign: align,
        style: Theme.of(context).textTheme.bodyMedium,
      );
}

Future<void> _open(BuildContext context, Widget screen) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

class _AddRelativeSheet extends StatefulWidget {
  const _AddRelativeSheet(
      {this.type, this.usesApp, this.closeFamily = false});
  final String? type;
  final bool? usesApp;

  /// Offers the one page for the whole close family first.
  final bool closeFamily;
  @override
  State<_AddRelativeSheet> createState() => _AddRelativeSheetState();
}

class _AddRelativeSheetState extends State<_AddRelativeSheet> {
  late String? _type = widget.type;

  /// The second question is left out when its answer is known.
  void _choose(String type) => widget.usesApp == null
      ? setState(() => _type = type)
      : Navigator.pop(context, (type, widget.usesApp!));

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final title = Theme.of(context).textTheme.titleMedium;
    Widget row(String key, IconData icon, String label, VoidCallback onTap) =>
        ListTile(
          key: ValueKey(key),
          leading: Icon(icon),
          title: Text(label),
          onTap: onTap,
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                  _type == null
                      ? copy(ne: 'उहाँ को हुनुहुन्छ?', en: 'Who are they?')
                      : copy(ne: 'उहाँ एप चलाउनुहुन्छ?', en: 'Do they use the app?'),
                  style: title),
            ),
            if (_type == null) ...[
              if (widget.closeFamily)
                row(
                    'add-close-family',
                    Icons.groups_outlined,
                    copy(
                        ne: 'मेरो नजिकको परिवार थप्नुहोस्',
                        en: 'Add my close family'),
                    () => Navigator.pop(context, (_closeFamily, false))),
              row('add-parent', Icons.north, copy(ne: 'आमाबुबा', en: 'Parent'),
                  () => _choose('ADD_PARENT')),
              row('add-child', Icons.south, copy(ne: 'सन्तान', en: 'Child'),
                  () => _choose('ADD_CHILD')),
              row('add-spouse', Icons.favorite_border,
                  copy(ne: 'जीवनसाथी', en: 'Spouse'),
                  () => _choose('ADD_SPOUSE')),
            ] else ...[
              row(
                  'add-uses-app',
                  Icons.phone_android,
                  copy(
                      ne: 'उहाँ एप चलाउनुहुन्छ (सोध्नुहोस्)',
                      en: 'They use the app (ask them)'),
                  () => Navigator.pop(context, (_type!, true))),
              row(
                  'add-no-app',
                  Icons.edit_note,
                  copy(
                      ne: 'उहाँसँग एप छैन, वा दिवंगत हुनुहुन्छ',
                      en: 'They do not have the app, or have died'),
                  () => Navigator.pop(context, (_type!, false))),
            ],
          ],
        ),
      ),
    );
  }
}
