import 'package:flutter/widgets.dart';

import '../../localization/launch_copy.dart';

/// One weekly prompt for "Ask an elder".
/// No questions are invented in the app; these come from the server endpoint
/// once it exists.
class ElderQuestion {
  const ElderQuestion({
    required this.id,
    required this.questionEn,
    required this.questionNe,
    this.suggestedPersonId,
    this.suggestedPersonName,
  });

  final String id;
  final String questionEn;
  final String questionNe;
  final String? suggestedPersonId;
  final String? suggestedPersonName;

  String text(BuildContext context) =>
      context.launchText(ne: questionNe, en: questionEn);
}

/// Source contract for fetching this week's "Ask an elder" question.
/// Connect the real API implementation here when the server endpoint lands.
abstract class ElderQuestionSource {
  Future<ElderQuestion?> fetchWeeklyQuestion();
}

/// Default source while the server list of questions does not exist yet.
/// Always returns null so nothing is shown or invented.
class UnavailableElderQuestionSource implements ElderQuestionSource {
  const UnavailableElderQuestionSource();

  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async => null;
}
