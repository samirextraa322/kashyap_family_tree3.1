import '../../services/genealogy_api_service.dart';

/// The family's remembrance day, exactly as the server sent it. The app never
/// works out, suggests or converts a shraddha date: it shows the one a relative
/// typed, in the calendar they used.
class ShraddhaDay {
  const ShraddhaDay({
    required this.id,
    required this.version,
    required this.calendar,
    required this.dateAd,
    required this.daysAway,
    this.dateBs,
    this.time,
    this.place,
    this.note,
    this.audience = 'RELATIVES',
    this.myReply,
    this.canReply = false,
    this.going = 0,
    this.maybe = 0,
    this.declined = 0,
    this.personId,
    this.nameNepali,
    this.nameEnglish,
  });

  final String id;
  final int version, daysAway, going, maybe, declined;
  final String calendar, dateAd, audience;
  final String? dateBs, time, place, note, myReply;
  final bool canReply;

  /// Set on the Home list only.
  final String? personId, nameNepali, nameEnglish;

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static ShraddhaDay? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = _text(json['id']);
    final dateAd = _text(json['dateAd']);
    if (id == null || dateAd == null || json['version'] is! int) return null;
    final replies = json['replies'];
    int count(String key) =>
        replies is Map && replies[key] is int ? replies[key] as int : 0;
    final name = _text(json['displayName']);
    return ShraddhaDay(
      id: id,
      version: json['version'] as int,
      calendar: json['calendar'] == 'BS' ? 'BS' : 'AD',
      dateAd: dateAd,
      dateBs: _text(json['dateBs']),
      daysAway: json['daysAway'] is int ? json['daysAway'] as int : 0,
      time: _text(json['time']),
      place: _text(json['place']),
      note: _text(json['note']),
      audience: _text(json['audience']) ?? 'RELATIVES',
      myReply: _text(json['myReply']),
      canReply: json['canReply'] == true,
      going: count('going'),
      maybe: count('maybe'),
      declined: count('declined'),
      personId: _text(json['personId']),
      nameNepali: _text(json['displayNameNepali']) ?? name,
      nameEnglish: _text(json['displayNameEnglish']) ?? name,
    );
  }
}

/// What one person's page may show.
class ShraddhaPage {
  const ShraddhaPage({
    this.available = false,
    this.remember = false,
    this.canManage = false,
    this.waiting = false,
    this.day,
  });

  final bool available, remember, canManage, waiting;
  final ShraddhaDay? day;

  factory ShraddhaPage.fromJson(Object? json) => json is Map
      ? ShraddhaPage(
          available: json['available'] == true,
          remember: json['remember'] == true,
          canManage: json['canManage'] == true,
          waiting: json['waiting'] == true,
          day: ShraddhaDay.fromJson(json['day']))
      : const ShraddhaPage();
}

/// The server calls. Each answers with the page as it now stands.
extension ShraddhaApi on GenealogyApiService {
  Future<Object?> _shraddha(String path,
          {String method = 'GET', Map<String, dynamic>? data}) async =>
      await requestJson('/life/shraddha/$path',
          method: method, data: data, boundAccountId: chatAccountId);

  Future<ShraddhaPage> shraddhaPage(String personId) async =>
      ShraddhaPage.fromJson(
          await _shraddha('people/${Uri.encodeComponent(personId)}'));

  Future<ShraddhaPage> shraddhaRemember(String personId, bool on) async =>
      ShraddhaPage.fromJson(await _shraddha(
          'people/${Uri.encodeComponent(personId)}/remember',
          method: 'PUT',
          data: {'remember': on}));

  Future<ShraddhaPage> shraddhaEnter(
          String personId, Map<String, dynamic> day) async =>
      ShraddhaPage.fromJson(await _shraddha(
          'people/${Uri.encodeComponent(personId)}/days',
          method: 'POST',
          data: day));

  Future<ShraddhaPage> shraddhaCorrect(
          String dayId, Map<String, dynamic> day) async =>
      ShraddhaPage.fromJson(await _shraddha(
          'days/${Uri.encodeComponent(dayId)}',
          method: 'PUT',
          data: day));

  Future<ShraddhaPage> shraddhaReply(String dayId, String response) async =>
      ShraddhaPage.fromJson(await _shraddha(
          'days/${Uri.encodeComponent(dayId)}/reply',
          method: 'POST',
          data: {'response': response}));

  /// The days of the coming week meant for this member. Nothing while the
  /// feature is off.
  Future<List<ShraddhaDay>> shraddhaUpcoming() async {
    if (!(await capabilities()).shraddhaReminders) return const [];
    final body = await _shraddha('upcoming');
    final items = body is Map ? body['items'] : null;
    return [
      if (items is List)
        for (final item in items)
          if (ShraddhaDay.fromJson(item) case final day?
              when day.personId != null)
            day,
    ];
  }
}
