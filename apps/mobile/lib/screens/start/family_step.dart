import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/add_relative.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/newcomer_question.dart';
import '../add_close_family_screen.dart';
import '../link_request_create_screen.dart';
import '../link_requests_screen.dart';
import 'ask_to_be_added_screen.dart';

/// Offered once, right after the first profile is saved. Somebody outside the
/// tree is asked whether the family invited them; a member in the tree may add
/// close family. Nothing here is required: [onDone] leaves for Home at any time.
class FamilyStep extends StatefulWidget {
  const FamilyStep(
      {super.key,
      required this.api,
      required this.canAddChild,
      required this.onDone,
      this.onFind,
      this.onBack});

  /// Back to "Where would you like to begin?", when they came from there and
  /// said the family invited them.
  final VoidCallback? onBack;

  /// Opens the family search, where a name already written in says "this is me".
  final VoidCallback? onFind;

  final GenealogyApiService api;

  /// The server only lets an account outside the tree ask for a parent.
  final bool canAddChild;
  final VoidCallback onDone;

  @override
  State<FamilyStep> createState() => _FamilyStepState();
}

class _FamilyStepState extends State<FamilyStep> {
  late final int _session;
  String? _sent;
  String? _error;
  bool _opening = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
  }

  /// Straight to the add form with the side already chosen.
  Future<void> _add(
      {bool child = false,
      bool spouse = false,
      bool codeAccepted = false}) async {
    if (!_current || _opening) return;
    setState(() {
      _opening = true;
      _sent = null;
      _error = null;
    });
    try {
      // Only an account already in the tree has a Person to add a child to.
      String? personId;
      if (widget.canAddChild) {
        final value = (await widget.api.getMyProfile())['personId'];
        if (value is! String) throw const FormatException('No linked person');
        personId = value;
      }
      if (!mounted || !_current) return;
      if (spouse && personId != null) {
        await showAddRelative(context,
            api: widget.api,
            personId: personId,
            personName: '',
            isMe: true,
            type: 'ADD_SPOUSE');
        return;
      }
      final status = await Navigator.push<String>(
          context,
          MaterialPageRoute<String>(
              builder: (_) => LinkRequestCreateScreen(
                  api: widget.api,
                  ownPersonId: personId,
                  childFirst: child,
                  spouseFirst: spouse,
                  codeAccepted: codeAccepted)));
      if (mounted && _current && status != null) {
        final sent = linkRequestSentMessage(context, status);
        if (widget.canAddChild) {
          setState(() => _sent = sent);
        } else {
          // Nothing more is asked here; Home says what waits.
          widget.api.lastSeen.put(newcomerLaterKey, true);
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(SnackBar(content: Text(sent)));
          widget.onDone();
        }
      }
    } catch (_) {
      if (mounted && _current) {
        setState(() => _error = context.launchText(
            ne: 'खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
            en: 'Could not open this. Try again.'));
      }
    } finally {
      if (_current) setState(() => _opening = false);
    }
  }

  Future<void> _addMe() async {
    final sent = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
            builder: (_) => AskToBeAddedScreen(api: widget.api)));
    if (sent != true || !_current) return;
    widget.api.lastSeen.put(newcomerLaterKey, true);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    const size = Size.fromHeight(52);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          (widget.onBack ?? widget.onDone)();
        }
      },
      child: Scaffold(
        appBar: widget.onBack == null
            ? null
            : AppBar(leading: BackButton(onPressed: widget.onBack)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: !widget.canAddChild
                ? InvitedQuestion(
                    api: widget.api,
                    centred: true,
                    alreadyInvited: widget.onBack != null,
                    onFind: widget.onFind,
                    onAddMe: _addMe,
                    onCodeAccepted: () => _add(codeAccepted: true),
                    onLater: widget.onDone)
                : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 32),
                Center(
                  child: Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      color: context.colors.softPeach,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    alignment: Alignment.center,
                    child: AppIcon(
                      AppGlyph.people,
                      size: 38,
                      color: context.colors.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  copy(ne: 'तपाईंको परिवार', en: 'Your family'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 10),
                Text(
                  copy(
                    ne: 'आफ्नो नजिकको परिवार थप्नुहोस्। अर्को व्यक्तिले पुष्टि गरेपछि मात्र सम्बन्ध जोडिन्छ।',
                    en: 'Add your close family. You are connected only after the other person confirms.',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: context.colors.muted,
                      ),
                ),
                const SizedBox(height: 28),
                // Already in the tree: everybody close can go on one page.
                FilledButton.icon(
                  key: const Key('family-step-close'),
                  style: FilledButton.styleFrom(minimumSize: size),
                  onPressed: _opening
                      ? null
                      : () => openAddCloseFamily(context, widget.api),
                  icon: const Icon(Icons.groups_outlined),
                  label: Text(
                      copy(
                          ne: 'मेरो नजिकको परिवार थप्नुहोस्',
                          en: 'Add my close family'),
                      textAlign: TextAlign.center),
                ),
                const SizedBox(height: 12),
                if (_sent != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_sent!, textAlign: TextAlign.center)),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error))),
                  ),
                FilledButton.icon(
                  key: const Key('family-step-parent'),
                  style: FilledButton.styleFrom(
                    backgroundColor: context.colors.stone,
                    foregroundColor: context.colors.text,
                    minimumSize: size,
                  ),
                  onPressed: _opening ? null : () => _add(),
                  icon: const Icon(Icons.person_add_alt),
                  label: Text(
                    copy(ne: 'आमाबुबा थप्नुहोस्', en: 'Add a parent'),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const Key('family-step-spouse'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.stone,
                    foregroundColor: context.colors.text,
                    side: BorderSide.none,
                    minimumSize: size,
                  ),
                  onPressed: _opening ? null : () => _add(spouse: true),
                  icon: const Icon(Icons.favorite_border),
                  label: Text(copy(ne: 'मेरो जीवनसाथी', en: 'My spouse')),
                ),
                const SizedBox(height: 6),
                const OwnFamilyStays(align: TextAlign.center),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const Key('family-step-child'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: context.colors.stone,
                    foregroundColor: context.colors.text,
                    side: BorderSide.none,
                    minimumSize: size,
                  ),
                  onPressed: _opening ? null : () => _add(child: true),
                  icon: const Icon(Icons.child_care),
                  label: Text(
                    copy(ne: 'सन्तान थप्नुहोस्', en: 'Add a child'),
                  ),
                ),
                const SizedBox(height: 16),
                TextButton.icon(
                  key: const Key('family-step-skip'),
                  style: TextButton.styleFrom(
                    foregroundColor: context.colors.muted,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: widget.onDone,
                  icon: const Icon(Icons.arrow_forward),
                  label: Text(
                    _sent == null
                        ? copy(ne: 'अहिले छोड्नुहोस्', en: 'Skip for now')
                        : copy(ne: 'अगाडि', en: 'Continue'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
