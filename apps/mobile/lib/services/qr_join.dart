import 'genealogy_api_service.dart';

String _name(Object? raw, bool nepali) {
  String read(String key) => raw is Map && raw[key] is String
      ? (raw[key] as String).trim()
      : '';
  final ne = read('nameNe'), en = read('nameEn');
  return nepali ? (ne.isNotEmpty ? ne : en) : (en.isNotEmpty ? en : ne);
}

/// The secret in a relative's QR code, or null for any other code. Only the
/// app's own exact form is accepted: nothing else scanned is sent anywhere.
String? qrTokenIn(String? text) =>
    RegExp(r'^kashyapfamily://qr#([A-Za-z0-9_-]{43})$')
        .firstMatch(text ?? '')
        ?.group(1);

/// A code this phone is showing. [link] goes into the picture and nowhere else.
class QrCodeIssued {
  const QrCodeIssued(this.id, this.link, this.lasts);
  final String id, link;
  final Duration lasts;
}

/// How the shown code stands.
class QrCodeStanding {
  const QrCodeStanding(this.status,
      {this.matchNumber,
      this.account,
      this.contact,
      this.undoLeft = Duration.zero});

  factory QrCodeStanding.parse(Object? raw) {
    if (raw is! Map || raw['status'] is! String) {
      throw const FormatException('Malformed code state');
    }
    final waiting = raw['waiting'], joined = raw['joined'];
    final account = waiting is Map
        ? waiting['account']
        : joined is Map
            ? joined['account']
            : null;
    return QrCodeStanding(raw['status'] as String,
        matchNumber: waiting is Map ? waiting['matchNumber'] as String? : null,
        account: account is Map ? account['name'] as String? : null,
        contact: account is Map ? account['contact'] as String? : null,
        undoLeft: Duration(
            seconds: joined is Map && joined['undoSecondsLeft'] is int
                ? joined['undoSecondsLeft'] as int
                : 0));
  }

  /// OPEN, WAITING, MATCHED, EXPIRED, CLOSED, REFUSED, JOINED or UNDONE.
  final String status;

  /// While a phone waits: the number that must be on that phone too.
  final String? matchNumber;

  /// Who asks or joined, when it is an account that already had a name.
  final String? account, contact;
  final Duration undoLeft;
}

/// This phone asked to join. [secret] lets only this phone finish; it is kept
/// in memory and never shown.
class QrRequest {
  const QrRequest(this.secret, this.matchNumber, this.lasts);

  factory QrRequest.parse(Object? raw) {
    if (raw is! Map ||
        raw['requestToken'] is! String ||
        raw['matchNumber'] is! String ||
        raw['expiresInSeconds'] is! int) {
      throw const FormatException('Malformed request');
    }
    return QrRequest(raw['requestToken'] as String,
        raw['matchNumber'] as String,
        Duration(seconds: raw['expiresInSeconds'] as int));
  }

  final String secret, matchNumber;
  final Duration lasts;
}

/// What somebody who joined by a code should know about their own account.
class QrOwnAccount {
  const QrOwnAccount(
      {this.needsEmail = false,
      this.waitingEmailId,
      this.emailReady,
      this.deletionAt});

  /// Nothing to sign in again with yet.
  final bool needsEmail;
  final String? waitingEmailId;
  final DateTime? emailReady, deletionAt;
}

/// Somebody in the close family who joined by a code lately.
class QrRecentJoin {
  QrRecentJoin._(Map raw)
      : id = raw['id'] as String,
        personId = (raw['person'] as Map)['id'] as String,
        _person = raw['person'],
        _inviter = raw['inviter'],
        mine = raw['mine'] == true,
        canConfirm = raw['canConfirm'] == true,
        undoLeft = Duration(seconds: raw['undoSecondsLeft'] as int),
        emailId = raw['email'] is Map ? raw['email']['id'] as String : null,
        emailReady = raw['email'] is Map
            ? DateTime.tryParse('${raw['email']['waitingUntil']}')
            : null,
        deletionAt = DateTime.tryParse('${raw['deletionAt']}');

  final String id, personId;
  final Object? _person, _inviter;

  /// This member showed the code.
  final bool mine;
  final bool canConfirm;
  final Duration undoLeft;

  /// A first email the family can still stop; [emailReady] while it waits.
  final String? emailId;
  final DateTime? emailReady, deletionAt;

  String person(bool nepali) => _name(_person, nepali);
  String inviter(bool nepali) => _name(_inviter, nepali);
}

/// Whose place a scanned code is for, and who is showing it.
class QrPreview {
  const QrPreview._(this._person, this._inviter, this.minimumAge);

  factory QrPreview.parse(Object? raw) {
    if (raw is! Map || raw['person'] is! Map || raw['inviter'] is! Map) {
      throw const FormatException('Malformed code');
    }
    return QrPreview._(
        raw['person'], raw['inviter'], raw['minimumAge'] as int?);
  }

  final Object? _person, _inviter;

  /// Set while the newcomer has to say they are at least this old.
  final int? minimumAge;

  String person(bool nepali) => _name(_person, nepali);
  String inviter(bool nepali) => _name(_inviter, nepali);
}

/// The secret travels in request bodies only, never in an address.
extension QrJoinApi on GenealogyApiService {
  static const _path = '/qr-join';

  Future<bool> qrJoinShowable() async =>
      authToken != null && (await capabilities()).qrJoin;

  Future<QrCodeIssued> showQrCode(String personId) async {
    final raw = await requestJson('$_path/codes',
        method: 'POST', data: {'personId': personId});
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['link'] is! String ||
        raw['expiresInSeconds'] is! int) {
      throw const FormatException('Malformed code');
    }
    return QrCodeIssued(raw['id'] as String, raw['link'] as String,
        Duration(seconds: raw['expiresInSeconds'] as int));
  }

  Future<QrCodeStanding> qrCodeStanding(String id) async => QrCodeStanding.parse(
      await requestJson('$_path/codes/${Uri.encodeComponent(id)}'));

  /// "Yes, it matches", or no. Nothing joins without a yes.
  Future<QrCodeStanding> answerQrCode(String id, String number,
          {required bool matches}) async =>
      QrCodeStanding.parse(await requestJson(
          '$_path/codes/${Uri.encodeComponent(id)}/answer',
          method: 'POST',
          data: {'matches': matches, 'matchNumber': number}));

  /// Says how it really stands: somebody may just have joined.
  Future<QrCodeStanding> cancelQrCode(String id) async =>
      QrCodeStanding.parse(await requestJson(
          '$_path/codes/${Uri.encodeComponent(id)}/cancel',
          method: 'POST'));

  Future<void> undoQrJoin(String id) =>
      requestJson('$_path/codes/${Uri.encodeComponent(id)}/undo',
          method: 'POST');

  /// The member's own account, as far as joining by a code goes. Asked also
  /// while joining by a code is switched off: the account is still there.
  Future<QrOwnAccount> qrOwnAccount() async {
    if (authToken == null) return const QrOwnAccount();
    final raw = await requestJson('$_path/me');
    if (raw is! Map) return const QrOwnAccount();
    final waiting = raw['emailWaiting'];
    return QrOwnAccount(
        needsEmail: raw['needsEmail'] == true,
        waitingEmailId: waiting is Map ? waiting['id'] as String? : null,
        emailReady:
            waiting is Map ? DateTime.tryParse('${waiting['until']}') : null,
        deletionAt: DateTime.tryParse('${raw['deletionAt']}'));
  }

  /// Close family who joined by a code lately.
  Future<List<QrRecentJoin>> recentQrJoins() async {
    final raw = await requestJson('$_path/joins');
    if (raw is! Map || raw['joins'] is! List) return const [];
    return [
      for (final join in raw['joins'] as List)
        if (join is Map) QrRecentJoin._(join)
    ];
  }

  Future<void> confirmQrJoin(String id) =>
      requestJson('$_path/joins/${Uri.encodeComponent(id)}/confirm',
          method: 'POST');

  Future<void> stopQrEmail(String id) =>
      requestJson('$_path/emails/${Uri.encodeComponent(id)}/stop',
          method: 'POST');

  /// Takes back asking for this account to be deleted.
  Future<void> keepAccount() => requestJson('/me/delete/keep', method: 'POST');
}
