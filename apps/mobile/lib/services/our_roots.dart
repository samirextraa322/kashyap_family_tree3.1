import '../screens/home/home_feed_builder.dart' show parseCultureArticles;
import '../screens/home/home_feed_models.dart' show CultureArticle;
import 'elder_answers.dart';
import 'genealogy_api_service.dart';

/// What a family can write about itself, in the order of the page.
enum RootsTopic {
  kuldevta('KULDEVTA'),
  village('VILLAGE'),
  pravar('PRAVAR'),
  customs('CUSTOMS'),
  surname('SURNAME');

  const RootsTopic(this.code);
  final String code;

  static RootsTopic? of(Object? code) {
    for (final topic in values) {
      if (topic.code == code) return topic;
    }
    return null;
  }
}

String? _words(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

/// The chosen language first; the other one when that is all there is.
String? _either(String? nepali, String? english, {required bool usesNepali}) =>
    usesNepali ? nepali ?? english : english ?? nepali;

/// The viewer's own line, only as recorded and only as far as they may see it.
class Vansha {
  const Vansha({
    required this.personId,
    this.gotra,
    this.gotraConfirmed = false,
    this.gotraAsked = false,
    this.branchNepali,
    this.branchEnglish,
    this.forefatherNepali,
    this.forefatherEnglish,
    this.generationsBack,
    this.recordedGeneration,
    required this.people,
    required this.generations,
  });

  final String personId;
  final String? gotra, branchNepali, branchEnglish;
  final bool gotraConfirmed, gotraAsked;
  final String? forefatherNepali, forefatherEnglish;
  final int? generationsBack, recordedGeneration;
  final int people, generations;

  String? branch({required bool nepali}) =>
      _either(branchNepali, branchEnglish, usesNepali: nepali);
  String? forefather({required bool nepali}) =>
      _either(forefatherNepali, forefatherEnglish, usesNepali: nepali);

  static Vansha? tryParse(Object? raw) {
    if (raw is! Map || raw['personId'] is! String) return null;
    int? number(Object? value) => value is int && value > 0 ? value : null;
    final first = raw['forefather'];
    return Vansha(
      personId: raw['personId'] as String,
      gotra: _words(raw['gotra']),
      gotraConfirmed: raw['gotraConfirmed'] == true,
      gotraAsked: raw['gotraAsked'] == true,
      branchNepali: _words(raw['branchNepali']),
      branchEnglish: _words(raw['branchEnglish']),
      forefatherNepali: first is Map ? _words(first['nameNepali']) : null,
      forefatherEnglish: first is Map ? _words(first['nameEnglish']) : null,
      generationsBack: first is Map ? number(first['generationsBack']) : null,
      recordedGeneration: number(raw['recordedGeneration']),
      people: number(raw['people']) ?? 1,
      generations: number(raw['generations']) ?? 1,
    );
  }
}

/// A text the viewer's own branch or gotra may read.
class RootsText {
  const RootsText({
    required this.id,
    required this.text,
    this.toldBy,
    this.writerNepali,
    this.writerEnglish,
    this.writtenAt,
    this.forGotra = false,
    this.mine = false,
  });

  final String id, text;
  final String? toldBy, writerNepali, writerEnglish, writtenAt;
  final bool forGotra, mine;

  String? writer({required bool nepali}) =>
      _either(writerNepali, writerEnglish, usesNepali: nepali);

  static RootsText? tryParse(Object? raw) {
    if (raw is! Map || raw['id'] is! String) return null;
    final text = _words(raw['text']);
    if (text == null) return null;
    return RootsText(
      id: raw['id'] as String,
      text: text,
      toldBy: _words(raw['toldBy']),
      writerNepali: _words(raw['writerNepali']),
      writerEnglish: _words(raw['writerEnglish']),
      writtenAt: _words(raw['writtenAt']),
      forGotra: raw['scope'] == 'GOTRA',
      mine: raw['mine'] == true,
    );
  }
}

/// The viewer's own words that the family cannot read yet.
class WaitingText {
  const WaitingText(
      {required this.text, required this.sentBack, this.note});

  final RootsText text;
  final bool sentBack;
  final String? note;

  static WaitingText? tryParse(Object? raw) {
    final text = RootsText.tryParse(raw);
    if (text == null) return null;
    return WaitingText(
        text: text,
        sentBack: (raw as Map)['state'] == 'SENT_BACK',
        note: _words(raw['note']));
  }
}

class RootsTopicTexts {
  const RootsTopicTexts(
      {required this.topic, this.texts = const [], this.waiting = const []});

  final RootsTopic topic;
  final List<RootsText> texts;
  final List<WaitingText> waiting;

  /// One text at a time may wait; the server refuses a second one.
  bool get checking => waiting.any((entry) => !entry.sentBack);
}

class OurRoots {
  const OurRoots(
      {this.vansha,
      this.canWrite = false,
      this.canWriteArticles = false,
      this.topics = const []});

  /// Null for someone who is not in the family tree yet.
  final Vansha? vansha;
  final bool canWrite;

  /// Said by the server; the app never works it out from a role.
  final bool canWriteArticles;
  final List<RootsTopicTexts> topics;

  static OurRoots parse(Object? raw) {
    if (raw is! Map || raw['linked'] is! bool) {
      throw const FormatException('Unexpected answer');
    }
    List<T> list<T extends Object>(Object? items, T? Function(Object?) read) =>
        items is List ? items.map(read).whereType<T>().toList() : <T>[];
    return OurRoots(
      vansha: Vansha.tryParse(raw['vansha']),
      canWrite: raw['canWrite'] == true,
      canWriteArticles: raw['canWriteArticles'] == true,
      topics: list(raw['topics'], (entry) {
        final topic = entry is Map ? RootsTopic.of(entry['topic']) : null;
        return topic == null
            ? null
            : RootsTopicTexts(
                topic: topic,
                texts: list((entry as Map)['texts'], RootsText.tryParse),
                waiting: list(entry['waiting'], WaitingText.tryParse));
      }),
    );
  }
}

const ourRootsPath = '/our-roots';
const publishedArticlesPath = '/cultural/content/published';

/// The heritage basics first, then everything written later, newest first.
List<CultureArticle> learnArticles(Object? raw) {
  if (raw is! List) return const [];
  bool basic(Object? entry) =>
      entry is Map &&
      entry['category'] == 'HERITAGE' &&
      '${entry['slug']}'.startsWith('learn-');
  final later = parseCultureArticles(
      [for (final entry in raw) if (!basic(entry)) entry])
    ..sort((a, b) => (b.publishedAt ?? DateTime(0))
        .compareTo(a.publishedAt ?? DateTime(0)));
  return [
    ...parseCultureArticles([for (final entry in raw) if (basic(entry)) entry]),
    ...later,
  ];
}

/// Elders' kept answers, by the topic their question belongs to.
Future<Map<RootsTopic, List<ElderAnswer>>> fetchElderTopics(
    GenealogyApiService api) async {
  final raw = await api.requestJson('/elder-answers/topics');
  final found = <RootsTopic, List<ElderAnswer>>{};
  for (final entry in raw is Map && raw['items'] is List
      ? raw['items'] as List
      : const <Object?>[]) {
    final topic = entry is Map ? RootsTopic.of(entry['topic']) : null;
    final answer = ElderAnswer.tryParse(entry);
    if (topic != null && answer != null) {
      found.putIfAbsent(topic, () => []).add(answer);
    }
  }
  return found;
}

Future<void> writeRootsText(GenealogyApiService api, RootsTopic topic,
        {required String text, String? toldBy, required bool forGotra}) =>
    api.requestJson('$ourRootsPath/texts', method: 'POST', data: {
      'topic': topic.code,
      'text': text,
      if (toldBy != null) 'toldBy': toldBy,
      'scope': forGotra ? 'GOTRA' : 'BRANCH',
    });

Future<void> rewriteRootsText(GenealogyApiService api, String id,
        {required String text, String? toldBy}) =>
    api.requestJson('$ourRootsPath/texts/$id', method: 'POST', data: {
      'text': text,
      if (toldBy != null) 'toldBy': toldBy,
    });

Future<void> withdrawRootsText(GenealogyApiService api, String id) => api
    .requestJson('$ourRootsPath/texts/$id/withdraw', method: 'POST', data: {});
