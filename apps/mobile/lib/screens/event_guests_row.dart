import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'calendar_audience_picker.dart';
import 'events/event_roster.dart';
import '../widgets/look/app_icon.dart';

/// "Guests" on Edit event: the same people picker, opened with today's guests.
/// Saved on its own, so replies already given stay as they are.
class EventGuestsRow extends StatefulWidget {
  const EventGuestsRow(
      {super.key, required this.api, required this.eventId, this.enabled = true});

  final GenealogyApiService api;
  final String eventId;
  final bool enabled;

  @override
  State<EventGuestsRow> createState() => _EventGuestsRowState();
}

class _EventGuestsRowState extends State<EventGuestsRow> {
  bool _busy = false, _saved = false;
  String? _error;

  Future<void> _open() async {
    final api = widget.api;
    final session = api.pushSessionGeneration;
    bool current() => mounted && api.pushSessionGeneration == session;
    final copy = context.launchText;
    final nepali = context.usesNepali;
    setState(() {
      _busy = true;
      _saved = false;
      _error = null;
    });
    try {
      final roster =
          EventRoster.fromJson(await api.getCalendarEventRoster(widget.eventId));
      if (!mounted || !current()) return;
      final guests = [
        for (final guest in roster.people)
          if (guest.personId != null)
            PersonSummary(
              id: guest.personId!,
              primaryNameNepali:
                  guest.nameNepali ?? guest.name ?? copy(ne: 'सदस्य', en: 'Member'),
              primaryNameEnglish:
                  guest.nameEnglish ?? guest.name ?? copy(ne: 'सदस्य', en: 'Member'),
              gender: Gender.other,
              livingStatus: LivingStatus.living,
            ),
      ];
      final chosen = await Navigator.push<Map<String, dynamic>>(
          context,
          MaterialPageRoute(
              builder: (_) => CalendarAudiencePicker(
                  api: api,
                  editingGuests: true,
                  initial: AudienceChoice(type: 'PEOPLE', people: guests))));
      if (chosen == null || !current()) return;
      final now = (chosen['personIds'] as List).cast<String>().toSet();
      final before = {for (final guest in guests) guest.id};
      final added = now.difference(before).toList();
      final removed = before.difference(now).toList();
      if (added.isEmpty && removed.isEmpty) return;
      Map<String, dynamic>? add;
      if (added.isNotEmpty) {
        final preview = Map<String, dynamic>.from(await api.requestJson(
            '/calendar/events/preview',
            method: 'POST',
            data: {
              'audienceScope': 'INVITED_ONLY',
              'audienceSelection': {'type': 'PEOPLE', 'personIds': added},
            }) as Map);
        if (!current()) return;
        add = {
          'audienceSelection': preview['selection'],
          'audiencePreviewId': preview['previewId'],
        };
      }
      await api.changeCalendarGuests(widget.eventId,
          add: add, removePersonIds: removed);
      if (current()) setState(() => _saved = true);
    } catch (failure) {
      if (!current()) return;
      setState(() => _error = failureStatus(failure) == 403
          ? copy(
              ne: 'छानिएकामध्ये कसैलाई बोलाउन मिल्दैन। उहाँको विवरण निजी हुन सक्छ।',
              en: 'Someone you chose cannot be invited. Their details may be private.')
          : friendlyError(failure, nepali: nepali));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('calendar-edit-guests'),
        onPressed: widget.enabled && !_busy ? _open : null,
        icon: const AppIcon(AppGlyph.addPerson),
        label: Text(copy(ne: 'पाहुनाहरू', en: 'Guests')),
      ),
      Text(
          copy(
              ne: 'पाहुना छुट्टै पृष्ठमा छानिन्छन्, र त्यहीँ सुरक्षित गरिन्छ।',
              en: 'You choose guests on their own page, and save them there.'),
          style: theme.textTheme.bodySmall),
      if (_saved)
        Semantics(
            liveRegion: true,
            child: Text(
                copy(ne: 'पाहुनाको सूची राखियो।', en: 'Guests saved.'),
                style: theme.textTheme.titleSmall)),
      if (_error != null)
        Text(_error!,
            key: const ValueKey('calendar-guests-error'),
            style: TextStyle(color: context.colors.accent)),
    ]);
  }
}
