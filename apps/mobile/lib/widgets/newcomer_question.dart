import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/family_code_join/enter_family_code_screen.dart';
import '../services/family_code_join.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'family_code.dart';
import 'look/app_icon.dart';

/// Where "Later" is remembered on this phone, so Home asks quietly after it.
const newcomerLaterKey = '/newcomer/later';

/// The first question to somebody with no place in the tree: did the family
/// invite them? One box takes a link or a family code; without one they can
/// look for their name or ask to be added. Used after sign-up and on Home.
class InvitedQuestion extends StatefulWidget {
  const InvitedQuestion(
      {super.key,
      required this.api,
      required this.onAddMe,
      required this.onCodeAccepted,
      required this.onLater,
      this.onFind,
      this.centred = false,
      this.alreadyInvited = false,
      this.showLater = true});

  final GenealogyApiService api;
  final VoidCallback onAddMe, onCodeAccepted, onLater;
  final VoidCallback? onFind;

  /// The heading of its own page, rather than of a card on Home.
  final bool centred;

  /// They have just said the family invited them, so it is not asked again.
  final bool alreadyInvited;

  /// False when the caller places "Later" lower down on the page.
  final bool showLater;

  @override
  State<InvitedQuestion> createState() => _InvitedQuestionState();
}

class _InvitedQuestionState extends State<InvitedQuestion> {
  /// Null while asking; heading and box appear together once answered.
  bool? _familyCodes;
  bool? _relativeInvites;
  bool _familyCodeJoin = false;

  bool? get _box => _familyCodes == null && _relativeInvites == null
      ? null
      : (_familyCodes! || _relativeInvites!);

  @override
  void initState() {
    super.initState();
    widget.api.capabilities().then((capabilities) {
      if (mounted) {
        setState(() {
          _familyCodes = capabilities.familyCodes;
          _relativeInvites = capabilities.relativeInvites;
          _familyCodeJoin = capabilities.familyCodeJoin;
        });
      }
    });
  }

  Future<void> _openFamilyCodeJoin() async {
    final submitted = await Navigator.push<FamilyCodeJoinRequest>(
      context,
      MaterialPageRoute<FamilyCodeJoinRequest>(
        builder: (_) => EnterFamilyCodeScreen(api: widget.api),
      ),
    );
    if (submitted != null && mounted) {
      familyCodeJoinStatusPulse.value++;
      widget.onLater();
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final ask = _box == true;
    final loading = _box == null;
    const size = Size.fromHeight(52);
    final quiet = OutlinedButton.styleFrom(
        backgroundColor: context.colors.stone,
        foregroundColor: context.colors.text,
        side: BorderSide.none,
        minimumSize: size);
    return Column(
        key: const Key('invited-question'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!loading) ...[
            Semantics(
                header: true,
                child: Text(
                    widget.alreadyInvited
                        ? copy(
                            ne: 'परिवारमा कसरी जोडिनुहुन्छ?',
                            en: 'How would you like to join?')
                        : ask
                        ? copy(
                            ne: 'परिवारमा कसैले तपाईंलाई बोलाउनुभएको हो?',
                            en: 'Did someone in your family invite you?')
                        : copy(ne: 'तपाईंको परिवार', en: 'Your family'),
                    textAlign: widget.centred ? TextAlign.center : null,
                    style: widget.centred
                        ? theme.textTheme.headlineSmall
                        : theme.textTheme.titleLarge)),
            const SizedBox(height: 16),
          ],
          if (_familyCodeJoin) ...[
            FilledButton.icon(
              key: const Key('family-step-have-code'),
              style: FilledButton.styleFrom(minimumSize: size),
              onPressed: _openFamilyCodeJoin,
              icon: const AppIcon(AppGlyph.key),
              label: Text(
                copy(
                  ne: 'मसँग पारिवारिक कोड छ',
                  en: 'I have a family code',
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (ask && !_familyCodeJoin) ...[
            FamilyCodeBox(
                api: widget.api,
                familyCodes: _familyCodes,
                relativeInvites: _relativeInvites,
                title: (links) => links
                    ? copy(
                        ne: 'हो भने: उहाँले पठाएको लिङ्क टाँस्नुहोस् वा पारिवारिक कोड लेख्नुहोस्।',
                        en: 'Yes: paste the link or type the family code they sent.')
                    : copy(
                        ne: 'हो भने: उहाँले पठाएको पारिवारिक कोड लेख्नुहोस्।',
                        en: 'Yes: type the family code they sent.'),
                onRedeemed: widget.onCodeAccepted),
            const SizedBox(height: 20),
            Text(copy(ne: 'होइन, वा थाहा छैन भने:', en: 'No, or not sure:'),
                style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
          ],
          // Most relatives were written in before they joined.
          if (widget.onFind != null) ...[
            OutlinedButton.icon(
                key: const Key('family-step-find'),
                style: quiet,
                onPressed: widget.onFind,
                icon: const AppIcon(AppGlyph.personSearch),
                label: Text(
                    copy(ne: 'मेरो नाम खोज्नुहोस्', en: 'Look for my name'),
                    textAlign: TextAlign.center)),
            const SizedBox(height: 10),
          ],
          OutlinedButton.icon(
              key: const Key('family-step-not-listed'),
              style: quiet,
              onPressed: widget.onAddMe,
              icon: const AppIcon(AppGlyph.addPerson),
              label: Text(copy(ne: 'मलाई थपिदिनुहोस्', en: 'Add me'),
                  textAlign: TextAlign.center)),
          if (widget.showLater) ...[
            const SizedBox(height: 8),
            TextButton(
                key: const Key('family-step-skip'),
                style: TextButton.styleFrom(
                    foregroundColor: context.colors.muted,
                    minimumSize: const Size.fromHeight(48)),
                onPressed: () {
                  widget.api.lastSeen.put(newcomerLaterKey, true);
                  widget.onLater();
                },
                child: Text(copy(ne: 'पछि', en: 'Later'))),
          ],
        ]);
  }
}
