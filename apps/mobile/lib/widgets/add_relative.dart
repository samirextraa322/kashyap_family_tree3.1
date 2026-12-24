import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/change_request_screen.dart';
import '../screens/link_request_create_screen.dart';
import '../services/genealogy_api_service.dart';

/// "Add parent / child / spouse", then whether that relative uses the app.
/// Starts from [personId]. With [type] the first question is already answered.
Future<void> showAddRelative(
  BuildContext context, {
  required GenealogyApiService api,
  required String personId,
  required String personName,
  String? type,
}) async {
  final picked = await showModalBottomSheet<(String, bool)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _AddRelativeSheet(type: type),
  );
  if (picked == null || !context.mounted) return;
  final (relative, usesApp) = picked;
  if (!usesApp) {
    await _open(
        context,
        ChangeRequestScreen(
            personId: personId,
            personName: personName,
            initialType: relative,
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
            ne: 'उहाँले आफ्नो फोनमा “पारिवारिक सम्बन्ध” खोलेर आफ्नो अभिभावकलाई अनुरोध पठाउन सक्नुहुन्छ।',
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

Future<void> _open(BuildContext context, Widget screen) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

class _AddRelativeSheet extends StatefulWidget {
  const _AddRelativeSheet({this.type});
  final String? type;
  @override
  State<_AddRelativeSheet> createState() => _AddRelativeSheetState();
}

class _AddRelativeSheetState extends State<_AddRelativeSheet> {
  late String? _type = widget.type;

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
                      ? copy(ne: 'कसलाई थप्ने?', en: 'Who do you want to add?')
                      : copy(ne: 'उहाँ एप चलाउनुहुन्छ?', en: 'Do they use the app?'),
                  style: title),
            ),
            if (_type == null) ...[
              row('add-parent', Icons.north, copy(ne: 'अभिभावक', en: 'Parent'),
                  () => setState(() => _type = 'ADD_PARENT')),
              row('add-child', Icons.south, copy(ne: 'सन्तान', en: 'Child'),
                  () => setState(() => _type = 'ADD_CHILD')),
              row('add-spouse', Icons.favorite_border,
                  copy(ne: 'जीवनसाथी', en: 'Spouse'),
                  () => setState(() => _type = 'ADD_SPOUSE')),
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
