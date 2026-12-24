import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/close_family.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/chat_parts.dart';
import '../widgets/person_avatar.dart';
import '../widgets/person_finder.dart';
import '../widgets/look/app_icon.dart';

/// Choose who to write to: close family at once, anyone else by name.
/// Pops with the chosen [PersonSummary]; the server decides who may be reached.
class NewMessageScreen extends StatefulWidget {
  const NewMessageScreen({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<NewMessageScreen> createState() => _NewMessageScreenState();
}

class _NewMessageScreenState extends State<NewMessageScreen> {
  late final int _session;
  List<PersonSummary> _family = [];

  bool get _current =>
      mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    _loadFamily();
  }

  /// A new sign-in must never write from the old account's list.
  void _sessionChanged() {
    if (mounted && !_current) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _loadFamily() async {
    try {
      final id = (await widget.api.getMyProfile())['personId'];
      if (!_current || id is! String || id.isEmpty) return;
      final family = await loadCloseFamily(widget.api, id);
      if (!_current) return;
      setState(() => _family = [
            for (final p in family)
              if (p.livingStatus != LivingStatus.deceased) p
          ]);
    } catch (_) {
      // The list is a shortcut; searching by name still works without it.
    }
  }

  void _choose(PersonSummary person) => Navigator.of(context).pop(person);

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    const go = AppIcon(AppGlyph.next);
    return Scaffold(
      appBar: AppBar(
          leading: chatBackButton(context),
          title: Text(copy(ne: 'नयाँ सन्देश', en: 'New message'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: [
          PersonFinder(
            api: widget.api,
            label: copy(ne: 'आफन्तको नाम खोज्नुहोस्', en: 'Find a relative by name'),
            onTap: _choose,
            trailing: (_) => go,
          ),
          if (_family.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(copy(ne: 'मेरो परिवार', en: 'My family'),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            for (final person in _family)
              ListTile(
                key: Key('message-family-${person.id}'),
                contentPadding: EdgeInsets.zero,
                leading: PersonAvatar(
                  api: widget.api,
                  personId: person.id,
                  name: person.displayName(nepali),
                  photoVersion: person.photoVersion,
                  size: 44,
                ),
                title: Text(person.displayName(nepali)),
                trailing: go,
                onTap: () => _choose(person),
              ),
          ],
        ],
      ),
    );
  }
}
