import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../screens/access_invite_screen.dart' show inviteShareChannel;
import '../services/genealogy_api_service.dart';
import '../services/newcomer.dart';
import '../theme/app_theme.dart';
import 'family_code.dart';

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

/// A newcomer's search found nothing and they have used no family code.
class NoFamilyYet extends StatelessWidget {
  const NoFamilyYet(
      {super.key,
      required this.api,
      required this.onCodeAccepted,
      required this.onAddMe});

  final GenealogyApiService api;
  final VoidCallback onCodeAccepted, onAddMe;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final button =
        OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48));
    return Column(
        key: const Key('no-family-yet'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
              liveRegion: true,
              child: Text(
                  copy(
                      ne: 'पारिवारिक कोड हालेपछि मात्र आफन्तहरू देखिन्छन्।',
                      en: 'Relatives show only after a family code.'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge)),
          FamilyCodeButton(
              api: api,
              label: copy(
                  ne: 'पारिवारिक कोड लेख्नुहोस्', en: 'Enter family code'),
              onRedeemed: onCodeAccepted),
          const SizedBox(height: 12),
          OutlinedButton.icon(
              key: const Key('ask-for-code'),
              style: button,
              onPressed: () => askRelativeForCode(context, api),
              icon: const Icon(Icons.share_outlined),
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
              icon: const Icon(Icons.person_add_alt),
              label: Text(
                  copy(
                      ne: 'म सूचीमा छैन, थपिदिनुहोस्',
                      en: 'I am not listed, add me'),
                  textAlign: TextAlign.center)),
        ]);
  }
}

/// A short message the newcomer can change before it goes to the phone's share
/// sheet. It carries nothing of theirs but their first name.
Future<void> askRelativeForCode(
    BuildContext context, GenealogyApiService api) async {
  var first = '';
  try {
    final personal = (await api.getMyProfile())['personalProfile'];
    if (personal is Map) {
      first = '${personal['fullName'] ?? ''}'.trim().split(RegExp(r'\s+')).first;
    }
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
  bool _copied = false;

  @override
  void dispose() {
    _text.dispose();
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
                  minLines: 3,
                  maxLines: null),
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
                  icon: const Icon(Icons.send_outlined),
                  label: Text(copy(ne: 'पठाउनुहोस्', en: 'Send'))),
            ])));
  }
}
