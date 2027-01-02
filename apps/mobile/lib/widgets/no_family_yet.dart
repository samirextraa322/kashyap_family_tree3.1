import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../screens/access_invite_screen.dart' show inviteShareChannel;
import '../services/genealogy_api_service.dart';
import '../services/newcomer.dart';
import '../theme/app_theme.dart';
import 'family_code.dart';
import 'look/app_icon.dart';

/// True when this account may not yet look in any family, and a family code
/// would change that. False when the server does not say, so an older server
/// keeps the old words. It depends on the account only, never on what was
/// searched, so nothing shows whether somebody hidden exists.
Future<bool> needsFamilyCode(GenealogyApiService api) async {
  try {
    if (!(await api.capabilities()).familyCodes) return false;
    return (await api.joinState()).seesFamily == false;
  } catch (_) {
    return false;
  }
}

/// For a newcomer who has used no family code, above the search: the code
/// first, then the other two ways on.
class NoFamilyYet extends StatelessWidget {
  const NoFamilyYet(
      {super.key,
      required this.api,
      required this.onCodeAccepted,
      required this.onAddMe});

  final GenealogyApiService api;
  final VoidCallback onCodeAccepted, onAddMe;

  /// Said at the top of a search that cannot show a relative yet.
  static String why(BuildContext context) => context.launchText(
      ne: 'पारिवारिक कोड हालेपछि मात्र आफन्तहरू देखिन्छन्। पहिले कोड हाल्नुहोस्, अनि खोज्नुहोस्।',
      en: 'Relatives show only after a family code. Put it in first, then search.');

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final button =
        OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48));
    return Column(
        key: const Key('no-family-yet'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FamilyCodeBox(api: api, onRedeemed: onCodeAccepted),
          const SizedBox(height: 12),
          OutlinedButton.icon(
              key: const Key('ask-for-code'),
              style: button,
              onPressed: () => askRelativeForCode(context, api),
              icon: const AppIcon(AppGlyph.share),
              label: Text(
                  copy(
                      ne: 'आफन्तसँग कोड माग्नुहोस्',
                      en: 'Ask a relative for it'),
                  textAlign: TextAlign.center)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
              key: const Key('family-search-ask'),
              style: button,
              onPressed: onAddMe,
              icon: const AppIcon(AppGlyph.addPerson),
              label: Text(
                  copy(
                      ne: 'म सूचीमा छैन, थपिदिनुहोस्',
                      en: 'I am not listed, add me'),
                  textAlign: TextAlign.center)),
        ]);
  }
}

/// The name written down in the app's language, or the one signed up with.
/// Nothing is ever turned from one script into the other.
String recordedName(Map<String, dynamic> profile, {required bool nepali}) {
  final person = profile['person'];
  final written = person is Map
      ? '${person[nepali ? 'primaryNameNepali' : 'primaryNameEnglish'] ?? ''}'
          .trim()
      : '';
  // What the server says for a name it does not have.
  if (written.isNotEmpty && written != 'अज्ञात' && written != 'Unknown') {
    return written;
  }
  final personal = profile['personalProfile'];
  return personal is Map ? '${personal['fullName'] ?? ''}'.trim() : '';
}

/// A short message the newcomer can change before it goes to the phone's share
/// sheet. It carries nothing of theirs but their first name.
Future<void> askRelativeForCode(
    BuildContext context, GenealogyApiService api) async {
  var first = '';
  final nepali = context.usesNepali;
  try {
    first = recordedName(await api.getMyProfile(), nepali: nepali)
        .split(RegExp(r'\s+'))
        .first;
  } catch (_) {
    // The message reads well without a name.
  }
  if (!context.mounted) return;
  final copy = context.launchText;
  final text = copy(
      ne: 'नमस्ते!${first.isEmpty ? '' : ' म $first हुँ।'} हाम्रो परिवारको वंशावली एपमा आफन्तहरू हेर्न मलाई पारिवारिक कोड चाहियो। पठाइदिनुहुन्छ?',
      en: 'Hello!${first.isEmpty ? '' : ' This is $first.'} I need a family code to see our relatives in the family tree app. Could you send me one?');
  await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _AskSheet(text: text));
}

class _AskSheet extends StatefulWidget {
  const _AskSheet({required this.text});
  final String text;

  @override
  State<_AskSheet> createState() => _AskSheetState();
}

class _AskSheetState extends State<_AskSheet> {
  late final _text = TextEditingController(text: widget.text);
  final _focus = FocusNode();
  bool _copied = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    final copy = context.launchText;
    try {
      await inviteShareChannel.invokeMethod<Object?>('shareText', {
        'text': _text.text,
        'chooserTitle':
            copy(ne: 'आफन्तलाई पठाउनुहोस्', en: 'Send to a relative'),
      });
      if (mounted) Navigator.pop(context);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: _text.text));
      if (mounted) setState(() => _copied = true);
    }
  }

  static final _soft = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none);

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Padding(
        padding: EdgeInsets.fromLTRB(
            16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
              Text(
                  copy(
                      ne: 'पठाउनुअघि सन्देश बदल्न सकिन्छ।',
                      en: 'You can change the message before sending it.'),
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: context.colors.muted)),
              const SizedBox(height: 12),
              TextField(
                  key: const Key('ask-code-text'),
                  controller: _text,
                  focusNode: _focus,
                  minLines: 3,
                  maxLines: null,
                  decoration: InputDecoration(
                      filled: true,
                      fillColor: context.colors.field,
                      border: _soft,
                      enabledBorder: _soft,
                      focusedBorder: _soft,
                      suffixIcon: IconButton(
                          key: const Key('ask-code-edit'),
                          tooltip: copy(
                              ne: 'सन्देश बदल्नुहोस्', en: 'Change the message'),
                          onPressed: _focus.requestFocus,
                          icon: const AppIcon(AppGlyph.edit)))),
              if (_copied)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(copy(
                            ne: 'सन्देश कपी भयो। आफन्तलाई टाँसेर पठाउनुहोस्।',
                            en: 'Message copied. Paste it and send it to your relative.')))),
              const SizedBox(height: 12),
              FilledButton.icon(
                  key: const Key('ask-code-share'),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: _share,
                  icon: const AppIcon(AppGlyph.send),
                  label: Text(
                      copy(
                          ne: 'एप छानेर पठाउनुहोस्',
                          en: 'Choose an app and send'),
                      textAlign: TextAlign.center)),
            ])));
  }
}
