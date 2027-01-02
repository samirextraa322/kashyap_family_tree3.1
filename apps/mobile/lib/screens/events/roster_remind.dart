import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/friendly_error.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../calendar_event_card.dart';
import '../../widgets/look/app_icon.dart';

/// The ready line for a chat opened from the guest list.
String rosterChatLine(BuildContext context, Map<String, dynamic> event,
    {required bool waiting}) {
  final title = event['title'] as String;
  final date = calendarEventDateLine(context, event);
  return waiting
      ? context.launchText(
          ne: '“$title” ($date) मा तपाईं आउन भ्याउनुहुन्छ?',
          en: 'Will you be able to come to “$title” ($date)?')
      : context.launchText(
          ne: '“$title” ($date) को बारेमा: ', en: 'About “$title” ($date): ');
}

/// "Remind those who have not replied", for the organizer. The server allows it
/// once a day and never at night in Nepal, and says which of the two it was.
class RosterRemindButton extends StatefulWidget {
  const RosterRemindButton(
      {super.key,
      required this.api,
      required this.eventId,
      required this.waiting, this.family});

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String eventId;

  /// How many with the app have not replied.
  final int waiting;

  @override
  State<RosterRemindButton> createState() => _RosterRemindButtonState();
}

class _RosterRemindButtonState extends State<RosterRemindButton> {
  bool _busy = false, _done = false;
  String? _message;

  Future<void> _send() async {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final session = widget.api.pushSessionGeneration;
    setState(() {
      _busy = true;
      _message = null;
    });
    String message;
    var done = true;
    try {
      final family = widget.family;
      final sent = family == null
          ? await widget.api.remindCalendarGuests(widget.eventId)
          : await family.run(() => widget.api.remindCalendarGuests(widget.eventId));
      final count = localDigits('$sent', nepali: nepali);
      message = sent == 0
          ? copy(
              ne: 'सम्झाउनुपर्ने कोही हुनुहुन्न।',
              en: 'There is nobody to remind.')
          : copy(
              ne: '$count जनालाई सम्झना पठाइयो।',
              en: sent == 1
                  ? 'Reminder sent to 1 person.'
                  : 'Reminder sent to $count people.');
    } catch (error) {
      final code = error is ApiRequestException ? error.errorCode : null;
      done = code == 'REMINDER_ALREADY_SENT';
      message = switch (code) {
        'REMINDER_QUIET_HOURS' => copy(
            ne: 'राति सम्झना पठाइँदैन। नेपाल समय बिहान ७ बजेपछि पठाउन सकिन्छ।',
            en: 'Reminders are not sent at night. You can send it after 7:00 AM Nepal time.'),
        'REMINDER_ALREADY_SENT' => copy(
            ne: 'आज सम्झना पठाइसकिएको छ। भोलि फेरि पठाउन सकिन्छ।',
            en: 'A reminder was already sent today. You can send another tomorrow.'),
        _ => friendlyError(error, nepali: nepali),
      };
    }
    if (!mounted || widget.api.pushSessionGeneration != session) return;
    setState(() {
      _busy = false;
      _done = done;
      _message = message;
    });
  }

  /// One stray tap must not call on everybody.
  Future<void> _ask() async {
    final copy = context.launchText;
    final count = localDigits('${widget.waiting}', nepali: context.usesNepali);
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        title: Text(copy(
            ne: '$count जनालाई सम्झाउने?',
            en: widget.waiting == 1
                ? 'Remind 1 person?'
                : 'Remind $count people?')),
        content: Text(copy(
            ne: 'जवाफ नदिनुभएका सबैलाई एउटा सूचना जानेछ। यो दिनमा एक पटक मात्र पठाउन सकिन्छ।',
            en: 'Everyone who has not replied gets a notice. You can send it once a day.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'पर्दैन', en: 'Not now'))),
          FilledButton(
              key: const ValueKey('roster-remind-yes'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'पठाउनुहोस्', en: 'Send'))),
        ],
      ),
    );
    if (yes == true && mounted && !_busy) await _send();
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      OutlinedButton.icon(
        key: const ValueKey('roster-remind'),
        onPressed: _busy || _done ? null : _ask,
        icon: const AppIcon(AppGlyph.bell),
        label: Text(context.launchText(
            ne: 'जवाफ नदिनेलाई सम्झाउनुहोस्',
            en: 'Remind those who have not replied')),
      ),
      if (_message != null)
        Semantics(
          liveRegion: true,
          child: Text(_message!,
              key: const ValueKey('roster-remind-message'),
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: context.colors.accent)),
        ),
    ]);
  }
}
