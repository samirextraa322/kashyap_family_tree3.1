import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/arch_frame.dart';
import '../../widgets/person_avatar.dart';
import 'shraddha_data.dart';

/// Takes the colour out of a photo, so a remembrance stays quiet.
const _grey = ColorFilter.matrix(<double>[
  .2126, .7152, .0722, 0, 0, //
  .2126, .7152, .0722, 0, 0,
  .2126, .7152, .0722, 0, 0,
  0, 0, 0, 1, 0,
]);

/// The day in the calendar the relative used, in the reader's language. A date
/// is never shown in the other calendar.
String shraddhaDateText(BuildContext context, ShraddhaDay day) {
  final bs = day.dateBs;
  if (day.calendar == 'BS' && bs != null) return context.bsText(bs);
  return friendlyDateOnly(day.dateAd,
          nepali: context.usesNepali, includeYear: true) ??
      day.dateAd;
}

String? shraddhaTimeText(BuildContext context, String? time) {
  final parts = time?.split(':');
  if (parts == null || parts.length != 2) return null;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  return friendlyClock(DateTime.utc(2000, 1, 1, hour, minute),
      nepali: context.usesNepali);
}

/// One remembrance day: the photo in the arch in grey, a small oil lamp, the
/// day and place, and Going, Maybe or Can't go.
class ShraddhaCard extends StatelessWidget {
  const ShraddhaCard({
    super.key,
    required this.api,
    required this.personId,
    required this.name,
    required this.day,
    this.photoVersion,
    this.onOpen,
    this.onReply,
    this.onCorrect,
    this.busy = false,
    this.portrait = true,
  });

  /// Left out on the person's own page, where their portrait is already above.
  final bool portrait;

  final GenealogyApiService api;
  final String personId, name;
  final String? photoVersion;
  final ShraddhaDay day;
  final VoidCallback? onOpen, onCorrect;
  final ValueChanged<String>? onReply;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final muted = context.colors.muted;
    final time = shraddhaTimeText(context, day.time);
    final when = [
      if (day.daysAway == 0) copy(ne: 'आज', en: 'Today'),
      if (day.daysAway == 1) copy(ne: 'भोलि', en: 'Tomorrow'),
      shraddhaDateText(context, day),
      if (time != null) time,
    ].join(' · ');
    final counts = [
      if (day.going > 0)
        copy(
            ne: '${context.bsNumber(day.going)} जना आउने',
            en: '${day.going} going'),
      if (day.maybe > 0)
        copy(
            ne: '${context.bsNumber(day.maybe)} जना सम्भवतः',
            en: '${day.maybe} maybe'),
    ].join(' · ');

    Widget line(String value, {TextStyle? style}) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(value, textAlign: TextAlign.center, style: style));

    return Material(
      color: context.colors.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: context.colors.outline)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (portrait) ...[
              Center(
                child: ArchFrame(
                width: 84,
                height: 104,
                lineColor: muted,
                child: ColorFiltered(
                  colorFilter: _grey,
                  child: PersonAvatar(
                      api: api,
                      personId: personId,
                      photoVersion: photoVersion,
                      name: name,
                      size: 84,
                      arch: true,
                      deceased: true),
                ),
              ),
            ),
              const SizedBox(height: 10),
            ],
            Center(child: AppIcon(AppGlyph.diyo, size: 26, color: muted)),
            line(copy(ne: '$nameको सम्झनामा', en: 'In memory of $name'),
                style: text.titleMedium),
            line(when, style: text.bodyLarge),
            if (day.place != null)
              line(day.place!,
                  style: text.bodyMedium?.copyWith(color: muted)),
            if (day.note != null)
              line(day.note!, style: text.bodyMedium?.copyWith(color: muted)),
            if (day.canReply && onReply != null) ...[
              const SizedBox(height: 14),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, label) in [
                    ('GOING', copy(ne: 'जानेछु', en: 'Going')),
                    ('MAYBE', copy(ne: 'सम्भवतः', en: 'Maybe')),
                    ('DECLINED', copy(ne: 'जान सक्दिन', en: 'Can’t go')),
                  ])
                    _reply(context, value, label),
                ],
              ),
            ],
            if (counts.isNotEmpty) line(counts, style: text.bodySmall),
            if (onCorrect != null)
              Center(
                child: TextButton(
                  key: const Key('shraddha-correct'),
                  style: TextButton.styleFrom(
                      foregroundColor: context.colors.text,
                      minimumSize: const Size(48, 48)),
                  onPressed: busy ? null : onCorrect,
                  child: Text(copy(ne: 'विवरण सच्याउनुहोस्', en: 'Correct the day')),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _reply(BuildContext context, String value, String label) {
    final chosen = day.myReply == value;
    return Semantics(
      selected: chosen,
      child: OutlinedButton.icon(
        key: ValueKey('shraddha-reply-$value'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: context.colors.text,
          backgroundColor: chosen ? context.colors.stone : null,
          side: BorderSide(
              color: chosen ? context.colors.text : context.colors.fieldOutline,
              width: chosen ? 1.5 : 1),
        ),
        onPressed: busy ? null : () => onReply!(value),
        icon: chosen ? const AppIcon(AppGlyph.check, size: 18) : null,
        label: Text(label),
      ),
    );
  }
}
