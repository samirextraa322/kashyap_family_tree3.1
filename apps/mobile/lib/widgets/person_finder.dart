import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import 'label_above.dart';
import 'person_avatar.dart';
import 'look/quiet_loading.dart';
import 'look/app_icon.dart';

/// Finds a relative by name as the member types, showing each face.
class PersonFinder extends StatefulWidget {
  const PersonFinder({
    super.key,
    required this.api,
    required this.label,
    required this.onTap,
    required this.trailing,
    this.enabled = true,
    this.note,
    this.clearOnTap = false,
    this.labelAbove = false,
    this.hint,
    this.family,
  });

  final GenealogyApiService api;

  /// The family searched; the open one when null.
  final FamilyOperation? family;
  final String label;
  final ValueChanged<PersonSummary> onTap;
  final Widget Function(PersonSummary person) trailing;
  final bool enabled;

  /// Why this person cannot be chosen, in the app's language; null when they can.
  final String? Function(PersonSummary person)? note;

  /// Empties the box after a choice, ready for the next name.
  final bool clearOnTap;

  /// Puts [label] on its own line above the box, with [hint] inside it.
  final bool labelAbove;
  final String? hint;

  @override
  State<PersonFinder> createState() => _PersonFinderState();
}

class _PersonFinderState extends State<PersonFinder> {
  final _query = TextEditingController();
  Timer? _wait;
  int _serial = 0;
  bool _searching = false;
  bool _searched = false;
  Object? _error;
  List<PersonSummary> _people = [];

  @override
  void dispose() {
    _wait?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 350), _search);
  }

  Future<void> _search() async {
    _wait?.cancel();
    final serial = ++_serial;
    final text = _query.text.trim();
    if (text.length < 2) {
      setState(() {
        _people = [];
        _error = null;
        _searching = _searched = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      Future<List<PersonSummary>> search() =>
          widget.api.searchPersons(query: text);
      final family = widget.family;
      final people =
          await (family == null ? search() : family.run(search));
      if (!mounted || serial != _serial) return;
      setState(() {
        _people = people;
        _searched = true;
      });
    } catch (error) {
      if (!mounted || serial != _serial) return;
      setState(() {
        _people = [];
        _searched = false;
        _error = error;
      });
    } finally {
      if (mounted && serial == _serial) setState(() => _searching = false);
    }
  }

  void _choose(PersonSummary person) {
    widget.onTap(person);
    if (!widget.clearOnTap) return;
    _query.clear();
    _search();
  }

  Widget _box(bool above) => TextField(
        key: const Key('person-finder'),
        controller: _query,
        enabled: widget.enabled,
        textInputAction: TextInputAction.search,
        onChanged: _changed,
        onSubmitted: (_) => _search(),
        decoration: InputDecoration(
          labelText: above ? null : widget.label,
          hintText: widget.hint,
          hintMaxLines: widget.hint == null ? null : 3,
          prefixIcon: const AppIcon(AppGlyph.search),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final error = _error;
    // A label inside the box is one line; large letters put it above.
    final above =
        widget.labelAbove || MediaQuery.textScalerOf(context).scale(10) > 13;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (above)
          LabelAbove(label: widget.label, field: _box(above))
        else
          _box(above),
        if (_searching)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: LoadingRows(count: 2),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
                liveRegion: true,
                child: Text(friendlyError(error, nepali: nepali))),
          )
        else if (_searched && !_searching && _people.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(copy(
                ne: 'यो नामको कोही भेटिएन। अर्को हिज्जेले खोज्नुहोस्।',
                en: 'No one found with this name. Try another spelling.')),
          ),
        for (final person in _people)
          ListTile(
            key: Key('person-finder-${person.id}'),
            contentPadding: EdgeInsets.zero,
            leading: PersonAvatar(
              api: widget.api,
              family: widget.family,
              personId: person.id,
              name: person.displayName(nepali),
              photoVersion: person.photoVersion,
              size: 44,
              deceased: person.livingStatus == LivingStatus.deceased,
            ),
            title: Text(person.displayName(nepali)),
            subtitle: widget.note?.call(person) == null
                ? null
                : Text(widget.note!(person)!),
            trailing: widget.note?.call(person) == null
                ? widget.trailing(person)
                : null,
            onTap: widget.enabled && widget.note?.call(person) == null
                ? () => _choose(person)
                : null,
          ),
      ],
    );
  }
}
