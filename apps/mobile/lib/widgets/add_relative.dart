import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../screens/add_close_family_screen.dart';
import '../screens/change_request_screen.dart';
import '../screens/link_request_create_screen.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import 'app_dialog.dart';
import 'look/app_icon.dart';
import '../theme/app_theme.dart';

/// Guards one opener [BuildContext] while a sheet, lookup or dialog is active
/// so two quick taps cannot stack two flows.
final _activeAddRelative = Expando<bool>('showAddRelative');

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
  // The English relation already shown by the tree, such as "mother".
  String? relativeLabelEnglish,
  String? waitsForId,
  bool? usesApp,
  // 'MALE' or 'FEMALE' when the tree already says father or mother.
  String? relativeGender,
  bool isMe = false,
  // A name already typed in a search, put in the form's name field.
  String? newName,
}) async {
  if (_activeAddRelative[context] == true ||
      ModalRoute.of(context)?.isCurrent == false) {
    return;
  }
  _activeAddRelative[context] = true;
  try {
    final picked = await showModalBottomSheet<(String, bool)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _AddRelativeSheet(
          personName: personName,
          relativeLabelEnglish: relativeLabelEnglish,
          type: type,
          isMe: isMe,
          usesApp: waitsForId == null ? usesApp : false,
          showSibling: type == null && waitsForId == null,
          closeFamily: isMe && type == null && waitsForId == null && usesApp == null),
    );
    if (picked == null || !context.mounted) return;
    final (relative, onApp) = picked;
    if (relative == _closeFamily) {
      await openAddCloseFamily(context, api);
      return;
    }
    if (relative == _addSibling) {
      if (onApp) {
        await _showSiblingOnAppDialog(context, api);
      } else {
        await _openAddSibling(context,
            api: api,
            personId: personId,
            personName: personName,
            newName: newName);
      }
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
              parentGender: relative == 'ADD_PARENT' ? relativeGender : null,
              newName: newName,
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
      await _showNoticeDialog(
        context,
        title: context.launchText(
            ne: 'उहाँलाई अनुरोध पठाउन भन्नुहोस्',
            en: 'Ask them to send the request'),
        message: context.launchText(
            ne: 'उहाँले आफ्नो फोनमा “पारिवारिक सम्बन्ध” खोलेर आफ्ना आमाबुबालाई अनुरोध पठाउन सक्नुहुन्छ।',
            en: 'On their own phone they can open “Family connections” and send a request to their parent.'),
      );
    }
  } finally {
    _activeAddRelative[context] = null;
  }
}

/// The sheet's answer for the whole close family at once.
const _closeFamily = 'CLOSE_FAMILY';

/// The sheet's answer for a brother or sister (saved as `ADD_CHILD` on a parent).
const _addSibling = 'ADD_SIBLING';

String _parentLabel(BuildContext context, ParentRelation parent) {
  final name = parent.person?.displayName(context.usesNepali).trim() ?? '';
  if (name.isNotEmpty) return name;
  return context.launchText(ne: 'अज्ञात आमाबुबा', en: 'Unknown parent');
}

Future<void> _showNoticeDialog(
  BuildContext context, {
  Key? key,
  required String title,
  required String message,
}) {
  var closed = false;
  return showDialog<void>(
    context: context,
    builder: (dialog) => AppDialog(
      key: key,
      scrollable: true,
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(style: context.redWords, 
          onPressed: () {
            if (closed) return;
            closed = true;
            Navigator.pop(dialog);
          },
          child: Text(context.launchText(ne: 'ठीक छ', en: 'OK')),
        ),
      ],
    ),
  );
}

Future<void> _showSiblingOnAppDialog(
    BuildContext context, GenealogyApiService api) async {
  final moreRelations = (await api.capabilities()).relativeInvites;
  if (!context.mounted) return;
  final copy = context.launchText;
  await _showNoticeDialog(
    context,
    key: const ValueKey('add-sibling-on-app-dialog'),
    title: copy(
        ne: 'उहाँलाई अनुरोध पठाउन भन्नुहोस्',
        en: 'Ask them to send the request'),
    message: moreRelations
        ? copy(
            ne: 'उहाँ अझै वंशवृक्षमा हुनुहुन्न भने, आफ्नो फोनमा “पारिवारिक सम्बन्ध” खोलेर “मेरो दाजुभाइ वा दिदीबहिनी” छानेर अनुरोध पठाउन सक्नुहुन्छ। वंशवृक्षमा पहिले नै हुनुहुन्छ भने, त्यहीँबाट आफ्ना आमाबुबा छान्नुहोस्।',
            en: 'If they are not in the family tree yet, on their own phone they can open “Family connections”, choose “My brother or sister”, and send a request. If they are already in the tree, they can choose their parent there.')
        : copy(
            ne: 'उहाँले आफ्नो फोनमा “पारिवारिक सम्बन्ध” खोलेर आफ्ना आमाबुबालाई अनुरोध पठाउन सक्नुहुन्छ। वंशवृक्षमा अझै हुनुहुन्न र नाम नभेटिए, “म सूचीमा छैन, थपिदिनुहोस्” थिच्न सक्नुहुन्छ।',
            en: 'On their own phone they can open “Family connections” and send a request to their parent. If they are not in the tree yet and find nobody, they can tap “I am not listed, add me”.'),
  );
}

Future<void> _openAddSibling(
  BuildContext context, {
  required GenealogyApiService api,
  required String personId,
  required String personName,
  String? newName,
}) async {
  final PersonDetail person;
  try {
    person = await api.getPerson(personId);
  } catch (error) {
    if (!context.mounted) return;
    final copy = context.launchText;
    await _showNoticeDialog(
      context,
      key: const ValueKey('add-sibling-error-dialog'),
      title: copy(ne: 'खोल्न सकिएन', en: 'Could not open'),
      message: friendlyError(error, nepali: context.usesNepali),
    );
    return;
  }
  if (!context.mounted) return;
  final seen = <String>{};
  final parents = <ParentRelation>[
    for (final parent in person.parents)
      if (parent.targetPersonId.isNotEmpty && seen.add(parent.targetPersonId))
        parent,
  ];
  final copy = context.launchText;
  if (parents.isEmpty) {
    var answered = false;
    final addParent = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        key: const ValueKey('add-sibling-no-parent-dialog'),
        scrollable: true,
        title: Text(copy(
            ne: 'पहिले आमा वा बुबा थप्नुहोस्', en: 'First add a parent')),
        content: Text(copy(
            ne: 'दाजुभाइ वा दिदीबहिनी आमा वा बुबामार्फत जोडिन्छन्।',
            en: 'Brothers and sisters are joined through a parent.')),
        actions: [
          TextButton(
            key: const ValueKey('add-sibling-cancel'),
            onPressed: () {
              if (answered) return;
              answered = true;
              Navigator.pop(dialog, false);
            },
            child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('add-sibling-add-parent'),
            onPressed: () {
              if (answered) return;
              answered = true;
              Navigator.pop(dialog, true);
            },
            child: Text(copy(ne: 'आमाबुबा थप्नुहोस्', en: 'Add parent')),
          ),
        ],
      ),
    );
    if (addParent != true || !context.mounted) return;
    await _open(
        context,
        ChangeRequestScreen(
            personId: personId,
            personName: personName,
            initialType: 'ADD_PARENT',
            apiService: api));
    return;
  }
  ParentRelation? chosen;
  if (parents.length == 1) {
    chosen = parents.single;
  } else {
    var answered = false;
    chosen = await showDialog<ParentRelation>(
      context: context,
      builder: (dialog) => AppDialog(
        key: const ValueKey('add-sibling-choose-parent-dialog'),
        scrollable: true,
        title: Text(copy(
            ne: 'कुन आमाबुबातर्फबाट?', en: 'Through which parent?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(copy(
                ne: 'अर्का आमा वा बुबालाई पछि थप्न सकिन्छ।',
                en: 'The other parent can be added later.')),
            const SizedBox(height: 8),
            for (final parent in parents)
              ListTile(
                key: ValueKey('add-sibling-parent-${parent.targetPersonId}'),
                contentPadding: EdgeInsets.zero,
                leading: const AppIcon(AppGlyph.user),
                title: Text(_parentLabel(dialog, parent)),
                onTap: () {
                  if (answered) return;
                  answered = true;
                  Navigator.pop(dialog, parent);
                },
              ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('add-sibling-cancel'),
            onPressed: () {
              if (answered) return;
              answered = true;
              Navigator.pop(dialog);
            },
            child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
          ),
        ],
      ),
    );
  }
  if (chosen == null || !context.mounted) return;
  await _open(
      context,
      ChangeRequestScreen(
          personId: chosen.targetPersonId,
          personName: _parentLabel(context, chosen),
          initialType: 'ADD_CHILD',
          siblingOfName: personName,
          newName: newName,
          apiService: api));
}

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
      {required this.personName,
      this.relativeLabelEnglish,
      this.isMe = false,
      this.type,
      this.usesApp,
      this.showSibling = false,
      this.closeFamily = false});
  final String personName;
  final String? relativeLabelEnglish;
  final bool isMe;
  final String? type;
  final bool? usesApp;

  /// Offers "Brother or sister", joined through a parent.
  final bool showSibling;

  /// Offers the one page for the whole close family first.
  final bool closeFamily;
  @override
  State<_AddRelativeSheet> createState() => _AddRelativeSheetState();
}

class _AddRelativeSheetState extends State<_AddRelativeSheet> {
  late String? _type = widget.type;
  bool _popped = false;

  void _pop(String type, bool onApp) {
    if (_popped) return;
    _popped = true;
    Navigator.pop(context, (type, onApp));
  }

  /// The second question is left out when its answer is known.
  void _choose(String type) => widget.usesApp == null
      ? setState(() => _type = type)
      : _pop(type, widget.usesApp!);

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final title = Theme.of(context).textTheme.titleMedium;
    final relationEnglish = widget.relativeLabelEnglish ?? switch (_type) {
      'ADD_PARENT' => 'parent',
      'ADD_CHILD' => 'child',
      'ADD_SPOUSE' => 'spouse',
      'ADD_SIBLING' => 'brother or sister',
      _ => 'relative',
    };
    // The app's neutral possessive: do not infer gender or a kinship form.
    final relationNepali = switch (_type) {
      'ADD_PARENT' => 'आमाबुबा',
      'ADD_CHILD' => 'सन्तान',
      'ADD_SPOUSE' => 'जीवनसाथी',
      'ADD_SIBLING' => 'दाजुभाइ वा दिदीबहिनी',
      _ => 'नातेदार',
    };
    Widget row(String key, AppGlyph icon, String label, VoidCallback onTap) =>
        ListTile(
          key: ValueKey(key),
          leading: AppIcon(icon),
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
                      ? widget.isMe
                          ? copy(ne: 'आफ्नो नातेदार थप्नुहोस्', en: 'Add your relative')
                          : copy(ne: '${widget.personName}को नातेदार थप्नुहोस्', en: 'Add a relative of ${widget.personName}')
                      : copy(
                          ne: '${widget.isMe ? 'तपाईं' : widget.personName}को $relationNepali · उहाँ एप चलाउनुहुन्छ?',
                          en: "Does ${widget.isMe ? 'your' : "${widget.personName}'s"} $relationEnglish use the app?"),
                  style: title),
            ),
            if (_type == null) ...[
              if (widget.closeFamily)
                row(
                    'add-close-family',
                    AppGlyph.people,
                    copy(
                        ne: 'मेरो नजिकको परिवार थप्नुहोस्',
                        en: 'Add my close family'),
                    () => _pop(_closeFamily, false)),
              row('add-parent', AppGlyph.up, copy(ne: 'आमाबुबा', en: 'Parent'),
                  () => _choose('ADD_PARENT')),
              row('add-child', AppGlyph.down, copy(ne: 'सन्तान', en: 'Child'),
                  () => _choose('ADD_CHILD')),
              if (widget.showSibling)
                row(
                    'add-sibling',
                    AppGlyph.people,
                    copy(
                        ne: 'दाजुभाइ वा दिदीबहिनी', en: 'Brother or sister'),
                    () => _choose(_addSibling)),
              row('add-spouse', AppGlyph.heart,
                  copy(ne: 'जीवनसाथी', en: 'Spouse'),
                  () => _choose('ADD_SPOUSE')),
            ] else ...[
              row(
                  'add-uses-app',
                  AppGlyph.mobile,
                  copy(
                      ne: 'उहाँ एप चलाउनुहुन्छ (सोध्नुहोस्)',
                      en: 'They use the app (ask them)'),
                  () => _pop(_type!, true)),
              row(
                  'add-no-app',
                  AppGlyph.edit,
                  copy(
                      ne: 'उहाँसँग एप छैन, वा दिवंगत हुनुहुन्छ',
                      en: 'They do not have the app, or have died'),
                  () => _pop(_type!, false)),
            ],
          ],
        ),
      ),
    );
  }
}
