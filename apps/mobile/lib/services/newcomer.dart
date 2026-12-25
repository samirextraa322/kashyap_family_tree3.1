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
      this.motherName});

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

  bool get open => state == 'WAITING' || state == 'MORE_NEEDED';

  String? name(bool nepali) =>
      names[nepali ? 'ne' : 'en'] ?? names[nepali ? 'en' : 'ne'];

  static WaitingItem? parse(Object? row) {
    if (row is! Map) return null;
    final since = DateTime.tryParse('${row['since']}');
    final id = row['id'], kind = row['kind'], state = row['state'];
    if (since == null || id is! String || kind is! String || state is! String) {
      return null;
    }
    final asked = row['asked'] is Map ? row['asked'] as Map : const {};
    final name = row['name'] is Map ? row['name'] as Map : const {};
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
        motherName: asked['motherName'] as String?);
  }
}

extension NewcomerApi on GenealogyApiService {
  Future<List<WaitingItem>> waitingToJoin() async {
    final answer = await requestJson('/newcomers/waiting');
    final rows = answer is Map ? answer['items'] : null;
    if (rows is! List) throw const FormatException('Unavailable');
    return rows.map(WaitingItem.parse).nonNulls.toList();
  }

  Future<void> askToBeAdded(
          {String? relativePersonId,
          String? fatherName,
          String? motherName}) =>
      requestJson('/newcomers/ask', method: 'POST', data: {
        if (relativePersonId != null) 'relativePersonId': relativePersonId,
        if (fatherName != null && fatherName.isNotEmpty)
          'fatherName': fatherName,
        if (motherName != null && motherName.isNotEmpty)
          'motherName': motherName,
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
