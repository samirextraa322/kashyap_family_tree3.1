import 'genealogy_api_service.dart';

String _name(Map raw, bool nepali) {
  String read(String key) =>
      raw[key] is String ? (raw[key] as String).trim() : '';
  final ne = read('nameNe'), en = read('nameEn');
  return nepali ? (ne.isNotEmpty ? ne : en) : (en.isNotEmpty ? en : ne);
}

/// A close relative who has not joined and whom the member may invite.
class InvitableRelative {
  const InvitableRelative._(this._raw, this.personId, this.invitationId,
      this.invitedAt, this.waiting);

  factory InvitableRelative.parse(Object? raw) {
    if (raw is! Map || raw['personId'] is! String) {
      throw const FormatException('Malformed relative');
    }
    final open = raw['invitation'];
    return InvitableRelative._(
        raw,
        raw['personId'] as String,
        open is Map ? open['id'] as String? : null,
        open is Map ? DateTime.tryParse('${open['createdAt']}') : null,
        open is Map && open['status'] == 'WAITING');
  }

  final Map _raw;
  final String personId;

  /// Set while the member's own invitation is open.
  final String? invitationId;
  final DateTime? invitedAt;

  /// Someone opened the link and the member has to answer.
  final bool waiting;

  String name(bool nepali) => _name(_raw, nepali);
}

/// Someone opened the member's link and says they are this relative.
class JoinReply {
  const JoinReply._(this._raw, this.id, this.accountName, this.contact);

  factory JoinReply.parse(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['account'] is! Map) {
      throw const FormatException('Malformed reply');
    }
    final account = raw['account'] as Map;
    return JoinReply._(raw, raw['id'] as String, account['name'] as String?,
        account['contact'] as String?);
  }

  final Map _raw;
  final String id;
  final String? accountName;

  /// Already shortened by the server, like s…@g…com.
  final String? contact;

  String name(bool nepali) => _name(_raw, nepali);
}

class RelativeInvitations {
  const RelativeInvitations(this.relatives, this.replies);
  static const none = RelativeInvitations([], []);

  final List<InvitableRelative> relatives;
  final List<JoinReply> replies;

  InvitableRelative? of(String personId) =>
      relatives.where((relative) => relative.personId == personId).firstOrNull;
}

/// The two names a newcomer sees, or the answer they wait for.
class JoinProgress {
  const JoinProgress._(this.status, this._person, this._inviter);
  final String status;
  final Map? _person, _inviter;

  String person(bool nepali) => _name(_person ?? const {}, nepali);
  String inviter(bool nepali) => _name(_inviter ?? const {}, nepali);

  static JoinProgress? parse(Object? raw) =>
      raw is Map && raw['status'] is String
          ? JoinProgress._(raw['status'] as String, raw['person'] as Map?,
              raw['inviter'] as Map?)
          : null;
}

class JoinPreview {
  const JoinPreview._(this._person, this._inviter, this.photo);

  factory JoinPreview.parse(Object? raw) {
    if (raw is! Map || raw['person'] is! Map || raw['inviter'] is! Map) {
      throw const FormatException('Malformed invitation');
    }
    final inviter = raw['inviter'] as Map;
    return JoinPreview._(
        raw['person'] as Map, inviter, inviter['photo'] as String?);
  }

  final Map _person, _inviter;

  /// Base64 picture of the inviter.
  final String? photo;

  String person(bool nepali) => _name(_person, nepali);
  String inviter(bool nepali) => _name(_inviter, nepali);
}

/// The links travel in the request body only, never in an address.
extension RelativeInvitationsApi on GenealogyApiService {
  static const _path = '/relative-invitations';

  Future<bool> relativeInvitesOn() async =>
      authToken != null && (await capabilities()).relativeInvites;

  /// Empty while the server has invitations switched off.
  Future<RelativeInvitations> relativeInvitations() async {
    if (!await relativeInvitesOn()) return RelativeInvitations.none;
    final raw = await requestJson(_path);
    if (raw is! Map || raw['relatives'] is! List || raw['replies'] is! List) {
      throw const FormatException('Malformed invitations');
    }
    return RelativeInvitations(
        (raw['relatives'] as List).map(InvitableRelative.parse).toList(),
        (raw['replies'] as List).map(JoinReply.parse).toList());
  }

  /// A new link for one person. An older one stops working.
  Future<String> inviteRelative(String personId) async {
    final raw = await requestJson(_path,
        method: 'POST', data: {'personId': personId});
    if (raw is! Map || raw['link'] is! String) {
      throw const FormatException('Malformed invitation');
    }
    return raw['link'] as String;
  }

  Future<void> cancelRelativeInvitation(String id) =>
      requestJson('$_path/${Uri.encodeComponent(id)}/cancel', method: 'POST');

  Future<void> answerJoinReply(String id, {required bool isThem}) =>
      requestJson('$_path/${Uri.encodeComponent(id)}/confirm',
          method: 'POST', data: {'isThem': isThem});

  Future<JoinPreview> openInvitation(String token) async => JoinPreview.parse(
      await requestJson('$_path/open', method: 'POST', data: {'token': token}));

  Future<JoinProgress?> answerInvitation(String token,
          {required bool isMe}) async =>
      JoinProgress.parse(await requestJson('$_path/answer',
          method: 'POST', data: {'token': token, 'isMe': isMe}));

  Future<JoinProgress?> joinProgress() async {
    if (!await relativeInvitesOn()) return null;
    final raw = await requestJson('$_path/progress');
    return JoinProgress.parse(raw is Map ? raw['progress'] : null);
  }

  /// Whether an admin's invitation code waits for this account. An unanswered
  /// question is not a "no", so the way in is never hidden by a weak signal.
  Future<bool> adminCodeWaiting() async {
    try {
      final raw = await requestJson('/person-invitations/mine');
      return raw is! Map || raw['waiting'] != false;
    } catch (_) {
      return true;
    }
  }

  Future<void> withdrawJoin() =>
      requestJson('$_path/withdraw', method: 'POST');
}
