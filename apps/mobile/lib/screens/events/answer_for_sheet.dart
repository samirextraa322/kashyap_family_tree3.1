import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/friendly_error.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/person_avatar.dart';
import 'event_summary.dart';

/// One invited relative without an active account whom the signed-in member
/// may answer for on an event.
class ProxyTarget {
  const ProxyTarget({
    required this.personId,
    required this.displayName,
    this.displayNameNepali,
    this.displayNameEnglish,
    this.photoVersion,
    required this.response,
    this.proxyBy,
    this.proxyByName,
    this.proxyByNameNepali,
    this.proxyByNameEnglish,
    this.answeredByMe = false,
    this.isCloseRelative = false,
  });

  final String personId;
  final String displayName;
  final String? displayNameNepali;
  final String? displayNameEnglish;
  final String? photoVersion;
  final String response;
  final String? proxyBy;
  final String? proxyByName;
  final String? proxyByNameNepali;
  final String? proxyByNameEnglish;
  final bool answeredByMe;
  final bool isCloseRelative;

  factory ProxyTarget.fromJson(Map<dynamic, dynamic> json) {
    String? clean(Object? value) {
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final rawResponse = clean(json['response']) ?? 'INVITED';
    return ProxyTarget(
      personId: clean(json['personId']) ?? '',
      displayName: clean(json['displayName']) ?? '',
      displayNameNepali: clean(json['displayNameNepali']),
      displayNameEnglish: clean(json['displayNameEnglish']),
      photoVersion: clean(json['photoVersion']),
      response: rawResponse,
      proxyBy: clean(json['proxyBy']),
      proxyByName: clean(json['proxyByName']),
      proxyByNameNepali: clean(json['proxyByNameNepali']),
      proxyByNameEnglish: clean(json['proxyByNameEnglish']),
      answeredByMe: json['answeredByMe'] == true,
      isCloseRelative: json['isCloseRelative'] == true,
    );
  }

  /// Display name in the reader's language, without inventing names.
  String nameFor(BuildContext context) {
    final preferred = context.usesNepali ? displayNameNepali : displayNameEnglish;
    final fallback = context.usesNepali ? displayNameEnglish : displayNameNepali;
    final chosen = (preferred ?? fallback ?? displayName).trim();
    if (chosen.isNotEmpty && chosen != 'Member') return chosen;
    return context.launchText(ne: 'सदस्य', en: 'Member');
  }

  /// Visible name of whoever gave the current proxy answer, or null if hidden.
  String? proxyActorNameFor(BuildContext context) {
    final preferred =
        context.usesNepali ? proxyByNameNepali : proxyByNameEnglish;
    final fallback =
        context.usesNepali ? proxyByNameEnglish : proxyByNameNepali;
    final chosen = (preferred ?? fallback ?? proxyByName ?? '').trim();
    if (chosen.isEmpty || chosen == 'Member') return null;
    return chosen;
  }

  /// Attribution line explaining the current reply state in plain words.
  String answeredByText(BuildContext context) {
    final copy = context.launchText;
    if (response == 'INVITED') {
      return copy(ne: 'जवाफ बाँकी', en: 'Not replied yet');
    }
    if (answeredByMe) {
      return copy(ne: 'तपाईंले जवाफ दिनुभएको', en: 'Answered by you');
    }
    final by = proxyActorNameFor(context);
    if (by != null) {
      return copy(ne: '$byले जवाफ दिनुभएको', en: 'Answered by $by');
    }
    if (proxyBy != null) {
      return copy(
        ne: 'अर्कै सदस्यले जवाफ दिनुभएको',
        en: 'Answered by another member',
      );
    }
    return '';
  }
}

/// Parses `answerFor` from an event detail payload.
List<ProxyTarget> parseProxyTargets(Map<dynamic, dynamic> event) {
  final raw = event['answerFor'];
  if (raw is! List) return const [];
  final out = <ProxyTarget>[];
  for (final item in raw) {
    if (item is Map) {
      final parsed = ProxyTarget.fromJson(item);
      if (parsed.personId.isNotEmpty) out.add(parsed);
    }
  }
  return out;
}

/// Parses `answerForTotal` (defaults to `targets.length`).
int parseProxyTargetsTotal(
  Map<dynamic, dynamic> event,
  List<ProxyTarget> targets,
) {
  final raw = event['answerForTotal'];
  if (raw is int && raw >= targets.length) return raw;
  return targets.length;
}

/// Plain word for a saved RSVP status (no codes).
String rsvpStatusWord(BuildContext context, Object? status) {
  final copy = context.launchText;
  return switch (status) {
    'GOING' => copy(ne: 'जानेछु', en: 'Going'),
    'MAYBE' => copy(ne: 'सायद', en: 'Maybe'),
    'DECLINED' => copy(ne: 'जान सक्दिन', en: 'Can’t go'),
    _ => copy(ne: 'जवाफ बाँकी', en: 'Not replied yet'),
  };
}

/// Quiet note shown under "Will you come?" when someone else answered the
/// signed-in member's own invitation (for example before they joined the app).
String? proxiedOwnReplyNote(
  BuildContext context,
  Map<dynamic, dynamic> event,
) {
  final proxyBy = event['myRsvpProxyBy'];
  if (proxyBy is! String || proxyBy.trim().isEmpty) return null;
  final copy = context.launchText;
  final preferred = context.usesNepali
      ? event['myRsvpProxyByNameNepali']
      : event['myRsvpProxyByNameEnglish'];
  final fallback = context.usesNepali
      ? event['myRsvpProxyByNameEnglish']
      : event['myRsvpProxyByNameNepali'];
  final rawName =
      (preferred is String && preferred.trim().isNotEmpty
          ? preferred
          : fallback is String && fallback.trim().isNotEmpty
              ? fallback
              : event['myRsvpProxyByName'] is String
                  ? event['myRsvpProxyByName'] as String
                  : '')
          .trim();
  final answer = rsvpStatusWord(context, event['myRsvp']);
  if (rawName.isNotEmpty && rawName != 'Member') {
    return copy(
      ne: '$rawNameले तपाईंको तर्फबाट $answer भन्नुभएको छ। बदल्न थिच्नुहोस्।',
      en: '$rawName answered $answer for you. Tap to change it.',
    );
  }
  return copy(
    ne: 'अर्कै सदस्यले तपाईंको तर्फबाट $answer भन्नुभएको छ। बदल्न थिच्नुहोस्।',
    en: 'Another member answered $answer for you. Tap to change it.',
  );
}

/// Plain-language explanation when a proxy RSVP fails or state changed.
String proxyRsvpErrorMessage(BuildContext context, Object error) {
  final copy = context.launchText;
  if (isConnectionProblem(error)) {
    return offlineMessage(nepali: context.usesNepali);
  }
  if (error is ApiRequestException) {
    final lower = error.message.toLowerCase();
    if (error.statusCode == 409 && lower.contains('uses the app')) {
      return copy(
        ne: 'उहाँले अब एप चलाउनुहुन्छ र आफैं जवाफ दिनुहुन्छ।',
        en: 'This person now uses the app and answers for themselves.',
      );
    }
    if (error.statusCode == 409 && lower.contains('cancelled')) {
      return copy(
        ne: 'यो कार्यक्रम रद्द भयो।',
        en: 'This event was cancelled.',
      );
    }
    if (error.errorCode == 'EVENT_OVER') {
      return copy(ne: 'यो कार्यक्रम सकियो।', en: 'This event is over.');
    }
    if (error.statusCode == 409) {
      return copy(
        ne: 'यो कार्यक्रम बदलियो। नयाँ विवरण देखाइएको छ।',
        en: 'This event changed. Showing the latest details.',
      );
    }
    if (error.statusCode == 403 || error.statusCode == 404) {
      return copy(
        ne: 'अब उहाँको तर्फबाट जवाफ दिन मिल्दैन। नयाँ सूची देखाइएको छ।',
        en: 'You can no longer answer for this person. Showing the latest list.',
      );
    }
  }
  return copy(
    ne: 'जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
    en: 'We could not save the reply. Please try again.',
  );
}

/// Quiet row shown on the event page right after "Will you come?" when this
/// member may answer for one or more invited people without the app.
class AnswerForRow extends StatelessWidget {
  const AnswerForRow({
    super.key,
    required this.targets,
    required this.total,
    required this.onTap,
  });

  final List<ProxyTarget> targets;
  final int total;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (targets.isEmpty) return const SizedBox.shrink();
    final copy = context.launchText;
    final theme = Theme.of(context);
    final first = targets.first.nameFor(context);
    final rest = total - 1;
    final subtitle = rest > 0
        ? copy(
            ne: localDigits('$first र $rest जना अन्य', nepali: true),
            en: '$first and $rest more',
          )
        : first;
    return Card(
      key: const ValueKey('detail-answer-for-row'),
      margin: EdgeInsets.zero,
      color: context.colors.stone,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                AppIcon(
                  AppGlyph.people,
                  size: 22,
                  color: context.colors.accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy(
                          ne: 'कसैको तर्फबाट जवाफ दिनुहोस्',
                          en: 'Answer for someone',
                        ),
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: context.colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                AppIcon(AppGlyph.next, color: context.colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Modal sheet where a member answers Going / Maybe / Can't go for invited
/// people who do not use the app. Saves immediately on tap.
class AnswerForSheet extends StatefulWidget {
  const AnswerForSheet({
    super.key,
    required this.api,
    this.family,
    required this.targets,
    required this.total,
    required this.onAnswer,
    this.focusPersonId,
    this.onOpenRoster,
    this.over = false,
    this.cancelled = false,
    this.subject,
  });

  /// What is being answered, read again after every answer.
  final String Function()? subject;

  final GenealogyApiService api;
  final FamilyOperation? family;
  final List<ProxyTarget> targets;
  final int total;
  final Future<({
    List<ProxyTarget> targets,
    int total,
    bool over,
    bool cancelled,
    String? notice,
    bool isError,
  })> Function(String personId, String response) onAnswer;
  final String? focusPersonId;
  final VoidCallback? onOpenRoster;
  final bool over;
  final bool cancelled;

  @override
  State<AnswerForSheet> createState() => _AnswerForSheetState();
}

class _AnswerForSheetState extends State<AnswerForSheet> {
  late List<ProxyTarget> _targets = widget.targets;
  late int _total = widget.total;
  late bool _over = widget.over;
  late bool _cancelled = widget.cancelled;
  final Set<String> _savingIds = <String>{};
  String? _notice;
  bool _noticeIsError = false;

  @override
  void initState() {
    super.initState();
    _prioritizeFocused();
  }

  void _prioritizeFocused() {
    final focus = widget.focusPersonId;
    if (focus == null || focus.isEmpty) return;
    final idx = _targets.indexWhere((t) => t.personId == focus);
    if (idx > 0) {
      final copy = List<ProxyTarget>.from(_targets);
      final chosen = copy.removeAt(idx);
      copy.insert(0, chosen);
      _targets = copy;
    }
  }

  Future<void> _select(String personId, String response) async {
    if (_savingIds.contains(personId) || _over || _cancelled) return;
    setState(() {
      _savingIds.add(personId);
      _notice = null;
      _noticeIsError = false;
    });
    try {
      final outcome = await widget.onAnswer(personId, response);
      if (!mounted) return;
      setState(() {
        _targets = outcome.targets;
        _total = outcome.total;
        _over = outcome.over;
        _cancelled = outcome.cancelled;
        _notice = outcome.notice;
        _noticeIsError = outcome.isError;
      });
      _prioritizeFocused();
    } finally {
      if (mounted) {
        setState(() => _savingIds.remove(personId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final blocked = _over || _cancelled;
    final hasMore = _total > _targets.length && widget.onOpenRoster != null;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      copy(
                        ne: 'कसैको तर्फबाट जवाफ दिनुहोस्',
                        en: 'Answer for someone',
                      ),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: copy(ne: 'बन्द गर्नुहोस्', en: 'Close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const AppIcon(AppGlyph.close),
                  ),
                ],
              ),
              if (widget.subject case final subject?)
                Text(subject(),
                    key: const ValueKey('answer-for-subject'),
                    style: theme.textTheme.titleMedium),
              if (_cancelled)
                _NoticeBanner(
                  key: const ValueKey('answer-for-cancelled'),
                  message: copy(
                    ne: 'यो कार्यक्रम रद्द भयो।',
                    en: 'This event was cancelled.',
                  ),
                  isError: true,
                )
              else if (_over)
                _NoticeBanner(
                  key: const ValueKey('answer-for-over'),
                  message: copy(
                    ne: 'यो कार्यक्रम सकियो।',
                    en: 'This event is over.',
                  ),
                  isError: false,
                )
              else if (_notice != null)
                _NoticeBanner(
                  key: const ValueKey('answer-for-notice'),
                  message: _notice!,
                  isError: _noticeIsError,
                ),
              const SizedBox(height: 8),
              if (_targets.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    copy(
                      ne: 'अहिले कसैको तर्फबाट जवाफ दिन बाँकी छैन।',
                      en: 'There is nobody left to answer for right now.',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _targets.length + (hasMore ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      if (index == _targets.length) {
                        return Card(
                          margin: EdgeInsets.zero,
                          color: context.colors.stone,
                          elevation: 0,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  copy(
                                    ne: localDigits(
                                      '${context.bsNumber(_targets.length)} जना देखाइएका छन्। सबै खोज्न पाहुना सूची खोल्नुहोस्।',
                                      nepali: true,
                                    ),
                                    en: _targets.length == 1
                                        ? 'Showing 1 person. Open the guest list to search everyone.'
                                        : 'Showing ${_targets.length} people. Open the guest list to search everyone.',
                                  ),
                                  style: theme.textTheme.bodySmall,
                                ),
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  key: const ValueKey('answer-for-open-roster'),
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    widget.onOpenRoster?.call();
                                  },
                                  icon: const AppIcon(AppGlyph.search),
                                  label: Text(
                                    copy(
                                      ne: 'पाहुना सूची खोल्नुहोस्',
                                      en: 'Open guest list',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final person = _targets[index];
                      final name = person.nameFor(context);
                      final saving = _savingIds.contains(person.personId);
                      final attribution = person.answeredByText(context);
                      return Card(
                        key: ValueKey('answer-for-item-${person.personId}'),
                        margin: EdgeInsets.zero,
                        color: context.colors.stone,
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  ExcludeSemantics(
                                    child: person.photoVersion != null
                                        ? PersonAvatar(
                                            family: widget.family,
                                            api: widget.api,
                                            personId: person.personId,
                                            name: name,
                                            photoVersion: person.photoVersion,
                                            size: 42,
                                          )
                                        : HeritageAvatar(name: name, size: 42),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          name,
                                          style: theme.textTheme.titleMedium,
                                        ),
                                        if (attribution.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Row(
                                            children: [
                                              if (saving) ...[
                                                const SizedBox(
                                                  width: 14,
                                                  height: 14,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                              ],
                                              Expanded(
                                                child: Text(
                                                  saving
                                                      ? copy(
                                                          ne: 'सुरक्षित हुँदैछ…',
                                                          en: 'Saving…',
                                                        )
                                                      : attribution,
                                                  key: ValueKey(
                                                    'answer-for-status-${person.personId}',
                                                  ),
                                                  style: theme
                                                      .textTheme.bodySmall
                                                      ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color: person.response ==
                                                            'INVITED'
                                                        ? context.colors.muted
                                                        : context.colors.accent,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                copy(
                                  ne: '$nameले एप चलाउनुहुन्न। तपाईंले $nameको तर्फबाट जवाफ दिन सक्नुहुन्छ।',
                                  en: '$name does not use the app. You can answer for $name.',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: context.colors.muted,
                                ),
                              ),
                              const SizedBox(height: 10),
                              EventReplyButtons(
                                keyPrefix: 'answer-for-${person.personId}-rsvp',
                                compact: true,
                                selected: person.response == 'INVITED'
                                    ? null
                                    : person.response,
                                onSelected: (saving || blocked)
                                    ? null
                                    : (choice) =>
                                        _select(person.personId, choice),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({
    super.key,
    required this.message,
    required this.isError,
  });

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError ? context.colors.accent : context.colors.marigoldInk;
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.colors.softPeach,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
