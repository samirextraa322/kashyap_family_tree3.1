import 'genealogy_api_service.dart';

/// One thing a person who is not yet in the tree has asked for.
class WaitingItem {
  const WaitingItem(
      {required this.id,
      required this.kind,
      required this.state,
      required this.since,
      required this.admin,
      this.adminToo = false,
      this.names = const {},
      this.relativePersonId,
      this.fatherName,
      this.motherName,
      this.usedBefore = false,
      this.remindLeft,
      this.remindAfter,
      this.adminAfterDays});

  /// ADD_ME, LINK, CLAIM or INVITE.
  final String kind;

  /// WAITING, MORE_NEEDED, REFUSED or EXPIRED.
  final String state;
  final String id;
  final DateTime since;

  /// The family admin answers, not a relative.
  final bool admin;

  /// A relative was asked, and an admin has been told too.
  final bool adminToo;
  final Map<String, String> names;
  final String? relativePersonId, fatherName, motherName;

  /// They said they used the app before, with another number or e-mail.
  final bool usedBefore;

  /// How many reminders are left, or null when nobody can be reminded here.
  final int? remindLeft;

  /// From when the next one may go.
  final DateTime? remindAfter;

  /// After how many days a family admin is told; null on an older server.
  final int? adminAfterDays;

  bool get open => state == 'WAITING' || state == 'MORE_NEEDED';

  String? name(bool nepali) =>
      names[nepali ? 'ne' : 'en'] ?? names[nepali ? 'en' : 'ne'];

  static WaitingItem? parse(Object? row, {Object? adminAfterDays}) {
    if (row is! Map) return null;
    final since = DateTime.tryParse('${row['since']}');
    final id = row['id'], kind = row['kind'], state = row['state'];
    if (since == null || id is! String || kind is! String || state is! String) {
      return null;
    }
    final asked = row['asked'] is Map ? row['asked'] as Map : const {};
    final name = row['name'] is Map ? row['name'] as Map : const {};
    final remind = row['remind'] is Map ? row['remind'] as Map : const {};
    return WaitingItem(
        id: id,
        kind: kind,
        state: state,
        since: since,
        admin: row['who'] == 'ADMIN',
        adminToo: row['adminToo'] == true,
        names: {
          for (final entry in name.entries)
            if (entry.value is String) '${entry.key}': entry.value as String
        },
        relativePersonId: asked['relativePersonId'] as String?,
        fatherName: asked['fatherName'] as String?,
        motherName: asked['motherName'] as String?,
        usedBefore: asked['usedBefore'] == true,
        remindLeft: remind['left'] is int ? remind['left'] as int : null,
        remindAfter: DateTime.tryParse('${remind['after']}'),
        adminAfterDays:
            adminAfterDays is int ? adminAfterDays : null);
  }
}

extension NewcomerApi on GenealogyApiService {
  Future<List<WaitingItem>> waitingToJoin() async =>
      (await joinState()).items;

  /// What waits, and when an admin moved this account's place in the tree to
  /// another account, if that happened lately.
  /// [seesFamily] is null on a server that does not say.
  Future<({List<WaitingItem> items, DateTime? movedAt, bool? seesFamily})>
      joinState() async {
    final answer = await requestJson('/newcomers/waiting');
    final rows = answer is Map ? answer['items'] : null;
    if (rows is! List) throw const FormatException('Unavailable');
    return (
      items: rows
          .map((row) => WaitingItem.parse(row,
              adminAfterDays: answer['adminAfterDays']))
          .nonNulls
          .toList(),
      movedAt: DateTime.tryParse('${answer['movedAt']}'),
      seesFamily:
          answer['seesFamily'] is bool ? answer['seesFamily'] as bool : null
    );
  }

  Future<void> remindAbout(WaitingItem item) =>
      requestJson('/newcomers/remind',
          method: 'POST', data: {'kind': item.kind, 'id': item.id});

  Future<void> askToBeAdded(
          {String? relativePersonId,
          String? fatherName,
          String? motherName,
          bool usedBefore = false}) =>
      requestJson('/newcomers/ask', method: 'POST', data: {
        if (relativePersonId != null) 'relativePersonId': relativePersonId,
        if (fatherName != null && fatherName.isNotEmpty)
          'fatherName': fatherName,
        if (motherName != null && motherName.isNotEmpty)
          'motherName': motherName,
        if (usedBefore) 'usedBefore': true,
      });

  Future<void> takeBack(WaitingItem item) {
    final id = Uri.encodeComponent(item.id);
    return requestJson(
        switch (item.kind) {
          'ADD_ME' => '/change-requests/$id/withdraw',
          'LINK' => '/genealogy/link-requests/$id/withdraw',
          'CLAIM' => '/claims/$id/withdraw',
          _ => '/relative-invitations/withdraw',
        },
        method: 'POST',
        data: {});
  }
}
