import 'package:flutter/widgets.dart';

import '../localization/launch_copy.dart';
import 'genealogy_api_service.dart';

String? _pick(Object? names, bool nepali) {
  String? read(String key) {
    final value = names is Map ? names[key] : null;
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  return nepali ? read('ne') ?? read('en') : read('en') ?? read('ne');
}

/// A relative who can confirm an addition.
class CanConfirm {
  const CanConfirm(this.personId, this._names, [this.remindAfter]);
  final String personId;
  final Object? _names;

  /// ISO time returned by the server from when this person may be reminded again.
  final DateTime? remindAfter;

  String? name(bool nepali) => _pick(_names, nepali);

  static CanConfirm? _parse(Object? person) {
    if (person is! Map || person['personId'] is! String) return null;
    final rawAfter = person['remindAfter'];
    return CanConfirm(
      person['personId'] as String,
      person['name'],
      rawAfter is String ? DateTime.tryParse(rawAfter) : null,
    );
  }
}

/// One person this member added who is not in the family tree yet. The server
/// sends these to the member who asked and to nobody else.
class WaitingAddition {
  const WaitingAddition._(
      this.id,
      this.type,
      this.personId,
      this.waitsForId,
      this._names,
      this.deceased,
      this.waitingFor,
      this.canConfirm,
      this.gender,
      this.canAsk,
      this.saidNotRight,
      this._admins);

  static WaitingAddition? parse(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['type'] is! String) {
      return null;
    }
    return WaitingAddition._(
        raw['id'] as String,
        raw['type'] as String,
        raw['personId'] as String?,
        raw['waitsForRequestId'] as String?,
        raw['name'],
        raw['livingStatus'] == 'DECEASED',
        '${raw['waitingFor']}',
        [
          if (raw['canConfirm'] case final List people)
            for (final person in people)
              if (CanConfirm._parse(person) case final parsed?) parsed,
        ],
        '${raw['gender']}',
        [
          if (raw['canAsk'] case final List people)
            for (final person in people)
              if (CanConfirm._parse(person) case final parsed?) parsed,
        ],
        raw['saidNotRight'] == true,
        [
          if (raw['admins'] case final List admins)
            for (final admin in admins)
              if (admin is Map) admin['name'],
        ]);
  }

  final String id;

  /// `ADD_PARENT`, `ADD_CHILD` or `ADD_SPOUSE` of the one they are added to.
  final String type;

  /// Whom they are added to: a person in the tree, or another waiting one.
  final String? personId, waitsForId;
  final Object? _names;
  final bool deceased;

  /// `MALE`, `FEMALE` or neither, as it was said.
  final String gender;

  /// `RELATIVE`, `ADMIN`, or `FIRST` while the one below them still waits.
  final String waitingFor;
  final List<CanConfirm> canConfirm;

  /// For one with an admin: relatives who could say yes once asked.
  final List<CanConfirm> canAsk;

  /// A relative said something is not right; who said so is never sent.
  final bool saidNotRight;
  final List<Object?> _admins;

  /// Names of family admins who can decide this addition, when the server sent them.
  List<String> adminNames(bool nepali) => [
        for (final name in _admins)
          if (_pick(name, nepali) case final found?) found,
      ];

  String? maybeName(bool nepali) => _pick(_names, nepali);

  String name(BuildContext context) =>
      _pick(_names, context.usesNepali) ??
      context.launchText(ne: 'नाम छैन', en: 'No name');
}

/// Everything this member has waiting, and what hangs on what.
class WaitingAdditions {
  const WaitingAdditions(this.all);
  static const none = WaitingAdditions([]);

  final List<WaitingAddition> all;

  /// Added to this person in the tree.
  List<WaitingAddition> on(String personId) => [
        for (final item in all)
          if (item.personId == personId) item,
      ];

  /// Added to this waiting person.
  List<WaitingAddition> onWaiting(String id) => [
        for (final item in all)
          if (item.waitsForId == id) item,
      ];

  WaitingAddition? byId(String? id) =>
      all.where((item) => item.id == id).firstOrNull;

  /// The one that has to be confirmed before anything above it is asked.
  WaitingAddition rootOf(WaitingAddition item) {
    var root = item;
    for (var i = 0; i < all.length; i++) {
      final below = byId(root.waitsForId);
      if (below == null) break;
      root = below;
    }
    return root;
  }

  /// How many go too when [item] is taken back.
  int hangingOn(WaitingAddition item) => onWaiting(item.id)
      .fold(0, (count, next) => count + 1 + hangingOn(next));
}

extension WaitingAdditionsApi on GenealogyApiService {
  /// Empty from an older server.
  Future<WaitingAdditions> myWaitingAdditions() async {
    final raw = await requestJson('/change-requests/my-waiting');
    return WaitingAdditions([
      if (raw is List)
        for (final row in raw)
          if (WaitingAddition.parse(row) case final item?) item,
    ]);
  }

  /// Asks or reminds relatives about an addition of the member's own.
  /// When [personId] is given, only that relative is told; omitting it keeps
  /// asking everyone who can say yes.
  Future<({bool sent, DateTime? after})> askRelatives(
    String id, {
    String? personId,
  }) async {
    final raw = await requestJson(
      '/change-requests/${Uri.encodeComponent(id)}/ask-relatives',
      method: 'POST',
      data: personId == null ? null : {'personId': personId},
    );
    final rawAfter = raw is Map ? raw['after'] : null;
    return (
      sent: raw is Map ? raw['sent'] != false : true,
      after: rawAfter is String ? DateTime.tryParse(rawAfter) : null,
    );
  }

  Future<void> takeBackAddition(String id) =>
      requestJson('/change-requests/${Uri.encodeComponent(id)}/withdraw',
          method: 'POST');

  /// One yes for several people. What came of each, by its number.
  Future<Map<String, String>> confirmAdditions(List<String> ids) async {
    final raw = await requestJson('/change-requests/confirm-many',
        method: 'POST', data: {'ids': ids});
    if (raw is! Map || raw['results'] is! List) {
      throw const FormatException('Malformed answer');
    }
    return {
      for (final row in raw['results'] as List)
        if (row is Map) '${row['id']}': '${row['status']}',
    };
  }
}

/// "Waiting for Hari", in one short line. [everyone] names all who can say yes.
String waitingLine(
    BuildContext context, WaitingAddition item, WaitingAdditions all,
    {bool everyone = false}) {
  final copy = context.launchText;
  switch (item.waitingFor) {
    case 'FIRST':
      final first = all.byId(item.waitsForId)?.name(context);
      return first == null
          ? copy(ne: 'पर्खँदै', en: 'Waiting')
          : copy(ne: '$first थपिएपछि', en: 'After $first is added');
    case 'RELATIVE':
      final names = [
        for (final person in item.canConfirm)
          if (person.name(context.usesNepali) case final name?) name,
      ];
      final name = names.isEmpty
          ? null
          : everyone
              ? namesOr(context, names)
              : names.first;
      return name == null
          ? copy(ne: 'नातेदारको पुष्टि बाँकी', en: 'Waiting for a relative')
          : copy(ne: '$nameको पुष्टि बाँकी', en: 'Waiting for $name');
    default:
      final names = [
        for (final person in item.canAsk)
          if (person.name(context.usesNepali) case final name?) name,
      ];
      // The tree's small cards keep the short line.
      if (names.isEmpty || !everyone) {
        return copy(
            ne: 'परिवारको व्यवस्थापकले हेर्न बाँकी',
            en: 'Waiting for a family admin');
      }
      final who = namesOr(context, names);
      return copy(
          ne: 'व्यवस्थापकको पर्खाइमा · $whoले पनि पुष्टि गर्न सक्नुहुन्छ',
          en: 'Waiting for a family admin · $who can also say yes');
  }
}

/// One quiet line after a relative said something is not right. Never says or
/// hints who.
String? saidNotRightLine(BuildContext context, WaitingAddition item) {
  if (!item.saidNotRight) return null;
  final copy = context.launchText;
  final admins = item.adminNames(context.usesNepali);
  if (admins.isEmpty) {
    return copy(
        ne: 'एक आफन्तलाई केही मिलेको छैन जस्तो लाग्यो। अब परिवारको व्यवस्थापकले हेर्नुहुनेछ।',
        en: 'A relative said something is not right. A family admin will look.');
  }
  final who = namesOr(context, admins);
  return copy(
      ne: 'एक आफन्तलाई केही मिलेको छैन जस्तो लाग्यो। अब परिवारको व्यवस्थापकले हेर्नुहुनेछ: $who।',
      en: 'A relative said something is not right. A family admin will look: $who.');
}

/// "Hari, Sita or Gita".
String namesOr(BuildContext context, List<String> names) {
  if (names.length < 2) return names.join();
  final or = context.launchText(ne: ' वा ', en: ' or ');
  return names.sublist(0, names.length - 1).join(', ') + or + names.last;
}

/// What a waiting person is to the one they were added to.
String additionRelation(BuildContext context, String type) {
  final copy = context.launchText;
  return switch (type) {
    'ADD_PARENT' => copy(ne: 'आमाबुबा', en: 'Parent'),
    'ADD_CHILD' => copy(ne: 'सन्तान', en: 'Child'),
    _ => copy(ne: 'जीवनसाथी', en: 'Spouse'),
  };
}
