import 'package:flutter/widgets.dart';

import '../../localization/launch_copy.dart';
import '../../services/elder_answers.dart';
import '../../services/genealogy_api_service.dart';

/// One weekly prompt for "Ask an elder".
/// No questions are invented in the app; these come from the server.
class ElderQuestion {
  const ElderQuestion({
    required this.id,
    required this.questionEn,
    required this.questionNe,
    this.suggestedPersonId,
    this.suggestedPersonName,
    this.choices,
  });

  final String id;
  final String questionEn;
  final String questionNe;
  final String? suggestedPersonId;
  final String? suggestedPersonName;
  final ElderChoices? choices;

  String text(BuildContext context) =>
      context.launchText(ne: questionNe, en: questionEn);
}

/// Source contract for fetching this week's "Ask an elder" question.
abstract class ElderQuestionSource {
  Future<ElderQuestion?> fetchWeeklyQuestion();
}

/// This week's question from the family's list, which an admin keeps.
class ServerElderQuestionSource implements ElderQuestionSource {
  const ServerElderQuestionSource(this.api, {this.fetchThisWeek});
  final GenealogyApiService api;
  final Future<dynamic> Function()? fetchThisWeek;

  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async {
    const path = '/cultural/content/questions/this-week';
    var body = await (fetchThisWeek != null
        ? fetchThisWeek!()
        : api.requestJson(path));
    var question = body is Map ? body['question'] : null;
    if (question is! Map) return null;
    // Without an answer about who may be asked, nobody is suggested.
    ElderChoices? choices;
    try {
      choices = await fetchElderChoices(api);
    } catch (_) {}
    final answered = choices?.answeredQuestionIds ?? const <String>[];
    // Answered already: the next one not yet answered, if any is left.
    if (answered.contains(question['id'])) {
      body = await api.requestJson('$path?skip=${answered.take(100).join(',')}');
      question = body is Map ? body['question'] : null;
      if (question is! Map || answered.contains(question['id'])) return null;
    }
    final id = question['id'];
    final nepali = question['textNepali'];
    final english = question['textEnglish'];
    if (id is! String || nepali is! String || nepali.trim().isEmpty) {
      return null;
    }
    return ElderQuestion(
      id: id,
      choices: choices,
      questionNe: nepali,
      // English is optional: the Nepali question is better than none.
      questionEn:
          english is String && english.trim().isNotEmpty ? english : nepali,
    );
  }
}
