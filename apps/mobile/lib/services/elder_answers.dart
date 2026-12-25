import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/launch_copy.dart';
import 'genealogy_api_service.dart';

const String elderAudiencePrivate = 'PRIVATE';
const String elderAudienceClose = 'IMMEDIATE_FAMILY';
const String elderAudienceRelatives = 'RELATIVES';

String elderAudienceTitle(BuildContext context, String audience) {
  final copy = context.launchText;
  return switch (audience) {
    elderAudienceClose => copy(ne: 'नजिकको परिवार', en: 'Close family'),
    elderAudienceRelatives => copy(ne: 'पूरा परिवार', en: 'Whole family'),
    _ => copy(ne: 'म र सोध्ने मात्र', en: 'Private chat only'),
  };
}

/// Same meanings as [FamilyVisibilityChoice] so audience words stay consistent everywhere.
String elderAudienceMeaning(BuildContext context, String audience) {
  final copy = context.launchText;
  return switch (audience) {
    elderAudienceClose => copy(
        ne: 'आमाबुबा, छोराछोरी, श्रीमान्/श्रीमती, दाजुभाइ, दिदीबहिनी, हजुरबुबा, हजुरआमा र नातिनातिना।',
        en: 'Parents, children, spouse, brothers, sisters, grandparents and grandchildren.',
      ),
    elderAudienceRelatives => copy(
        ne: 'नजिकको परिवार र अरू नातेदार।',
        en: 'Close family and your other relatives.',
      ),
    _ => copy(
        ne: 'यो यही कुराकानीमा मात्र रहनेछ।',
        en: 'This stays only in this chat.',
      ),
  };
}

class ElderAnswer {
  const ElderAnswer({
    required this.id,
    required this.questionId,
    required this.questionNepali,
    this.questionEnglish,
    required this.elderPersonId,
    this.elderName,
    this.elderNameNepali,
    this.elderNameEnglish,
    required this.kind,
    this.text,
    this.audioDurationSeconds,
    required this.audience,
    required this.keptAt,
    required this.isMine,
    required this.canManage,
  });

  final String id;
  final String questionId;
  final String questionNepali;
  final String? questionEnglish;
  final String elderPersonId;
  final String? elderName;
  final String? elderNameNepali;
  final String? elderNameEnglish;
  final String kind;
  final String? text;
  final int? audioDurationSeconds;
  final String audience;
  final String keptAt;
  final bool isMine;
  final bool canManage;

  bool get isVoice => kind == 'VOICE';

  String question(BuildContext context) {
    final en = questionEnglish?.trim() ?? '';
    return context.launchText(
      ne: questionNepali,
      en: en.isNotEmpty ? en : questionNepali,
    );
  }

  String displayName(BuildContext context) {
    final ne = elderNameNepali?.trim() ?? '';
    final en = elderNameEnglish?.trim() ?? '';
    final fallback = elderName?.trim() ?? '';
    if (context.usesNepali) {
      return ne.isNotEmpty ? ne : (en.isNotEmpty ? en : fallback);
    }
    return en.isNotEmpty ? en : (ne.isNotEmpty ? ne : fallback);
  }

  static ElderAnswer? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final questionId = raw['questionId'];
    final questionNe = raw['questionNepali'];
    final elderPersonId = raw['elderPersonId'];
    final audience = raw['audience'];
    final keptAt = raw['keptAt'];
    if (id is! String ||
        questionId is! String ||
        questionNe is! String ||
        elderPersonId is! String ||
        audience is! String ||
        keptAt is! String) {
      return null;
    }
    final audio = raw['audio'] is Map ? raw['audio'] as Map : null;
    return ElderAnswer(
      id: id,
      questionId: questionId,
      questionNepali: questionNe,
      questionEnglish: raw['questionEnglish'] is String
          ? raw['questionEnglish'] as String
          : null,
      elderPersonId: elderPersonId,
      elderName: raw['elderName'] is String ? raw['elderName'] as String : null,
      elderNameNepali: raw['elderNameNepali'] is String
          ? raw['elderNameNepali'] as String
          : null,
      elderNameEnglish: raw['elderNameEnglish'] is String
          ? raw['elderNameEnglish'] as String
          : null,
      kind: raw['kind'] == 'VOICE' ? 'VOICE' : 'TEXT',
      text: raw['text'] is String ? raw['text'] as String : null,
      audioDurationSeconds: audio?['durationSeconds'] is int
          ? audio!['durationSeconds'] as int
          : null,
      audience: audience,
      keptAt: keptAt,
      isMine: raw['isMine'] == true,
      canManage: raw['canManage'] == true,
    );
  }
}

class PersonElderAnswers {
  const PersonElderAnswers({required this.items, required this.canManage});
  final List<ElderAnswer> items;
  final bool canManage;
}

/// A relative a question or a story may go to.
class ElderChoice {
  const ElderChoice({required this.personId, this.nameNepali, this.nameEnglish});

  final String personId;
  final String? nameNepali, nameEnglish;

  /// The recorded name, never a kinship word the app made up.
  String name(BuildContext context) {
    final ne = nameNepali?.trim() ?? '';
    final en = nameEnglish?.trim() ?? '';
    final own = context.usesNepali ? ne : en;
    return own.isNotEmpty ? own : (ne.isNotEmpty ? ne : en);
  }

  static List<ElderChoice> list(Object? raw) => [
        if (raw is List)
          for (final entry in raw)
            if (entry is Map && entry['personId'] is String)
              ElderChoice(
                personId: entry['personId'] as String,
                nameNepali: entry['nameNepali'] is String
                    ? entry['nameNepali'] as String
                    : null,
                nameEnglish: entry['nameEnglish'] is String
                    ? entry['nameEnglish'] as String
                    : null,
              ),
      ];
}

/// Who the server says "Ask an elder" may go to.
class ElderChoices {
  const ElderChoices(
      {this.eldest = false,
      this.elders = const [],
      this.others = const [],
      this.answeredQuestionIds = const {}});

  /// Questions the viewer asked and got an answer to, or told a story on.
  final Set<String> answeredQuestionIds;

  /// Nobody living in the family circle is older than the viewer.
  final bool eldest;

  /// Grandparents first, then parents, then other older relatives.
  final List<ElderChoice> elders;

  /// The rest of the family a message can reach.
  final List<ElderChoice> others;
}

Future<ElderChoices> fetchElderChoices(GenealogyApiService api) async {
  final raw = await api.requestJson('/elder-answers/elders');
  if (raw is! Map) return const ElderChoices();
  return ElderChoices(
    eldest: raw['eldest'] == true,
    elders: ElderChoice.list(raw['elders']),
    others: ElderChoice.list(raw['others']),
    answeredQuestionIds: {
      if (raw['answeredQuestionIds'] case final List ids)
        ...ids.whereType<String>(),
    },
  );
}

Future<Map<String, dynamic>> decideElderAnswer(
  GenealogyApiService api,
  String answerMessageId,
  String audience, {
  String? boundAccountId,
  String? storyQuestionId,
}) async {
  final raw = await api.requestJson(
    '/elder-answers/$answerMessageId/decide',
    method: 'POST',
    data: {
      'audience': audience,
      if (storyQuestionId != null) 'questionId': storyQuestionId,
    },
    boundAccountId: boundAccountId ?? api.chatAccountId,
  );
  return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
}

Future<void> updateElderAnswerAudience(
  GenealogyApiService api,
  String answerId,
  String audience, {
  String? boundAccountId,
}) async {
  await api.requestJson(
    '/elder-answers/$answerId/audience',
    method: 'PATCH',
    data: {'audience': audience},
    boundAccountId: boundAccountId ?? api.chatAccountId,
  );
}

Future<void> withdrawElderAnswer(
  GenealogyApiService api,
  String answerId, {
  String? boundAccountId,
}) async {
  await api.requestJson(
    '/elder-answers/$answerId/withdraw',
    method: 'POST',
    boundAccountId: boundAccountId ?? api.chatAccountId,
  );
}

Future<PersonElderAnswers> fetchPersonElderAnswers(
  GenealogyApiService api,
  String personId,
) async {
  final raw = await api.requestJson('/elder-answers/person/$personId');
  if (raw is! Map) {
    return const PersonElderAnswers(items: [], canManage: false);
  }
  final list = raw['items'];
  final items = <ElderAnswer>[];
  if (list is List) {
    for (final entry in list) {
      final parsed = ElderAnswer.tryParse(entry);
      if (parsed != null) items.add(parsed);
    }
  }
  return PersonElderAnswers(
    items: items,
    canManage: raw['canManage'] == true,
  );
}

Future<ElderAnswer?> fetchHomeElderAnswer(GenealogyApiService api) async {
  final raw = await api.requestJson('/elder-answers/home');
  if (raw is! Map) return null;
  return ElderAnswer.tryParse(raw['answer']);
}

Future<void> reportElderAnswer(
  GenealogyApiService api,
  String answerId,
  String reason,
) async {
  await api.requestJson(
    '/elder-answers/$answerId/report',
    method: 'POST',
    data: {'reason': reason.trim()},
    boundAccountId: api.chatAccountId,
  );
}

/// Checks if the server refused keeping because of the minor/uncertain-age rule.
bool isMinorAnswerRefusal(Object error) =>
    error is ApiRequestException &&
    (error.statusCode == 403 && error.errorCode == 'MINOR_NOT_ALLOWED');

/// Local memory of keep-prompts already shown or closed on this phone so the
/// elder is asked only once and silence never shares anything.
const _seenPromptsKey = 'elder_voice_seen_prompts_v1';

Future<Set<String>> readSeenElderPrompts() async {
  try {
    final raw = await SharedPreferencesAsync().getString(_seenPromptsKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded.whereType<String>().toSet();
    }
  } catch (_) {
    // Best effort only.
  }
  return {};
}

Future<void> markElderPromptSeen(String answerMessageId) async {
  try {
    final prefs = SharedPreferencesAsync();
    final existing = await readSeenElderPrompts();
    existing.add(answerMessageId);
    final trimmed = existing.length > 200
        ? existing.toList().sublist(existing.length - 200)
        : existing.toList();
    await prefs.setString(_seenPromptsKey, jsonEncode(trimmed));
  } catch (_) {
    // Best effort only.
  }
}

Future<http.Response> downloadStoryAudioWithFreshUrl(
  GenealogyApiService api,
  String answerId,
  String owner,
) =>
    api.downloadElderAnswerAudio(answerId, owner);
