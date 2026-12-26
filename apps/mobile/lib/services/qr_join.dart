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
      {this.account, this.contact, this.undoLeft = Duration.zero});

  /// OPEN, EXPIRED, CLOSED, JOINED or UNDONE.
  final String status;

  /// Who joined, when it was an account that already had a name.
  final String? account, contact;
  final Duration undoLeft;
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

  Future<QrCodeStanding> qrCodeStanding(String id) async {
    final raw = await requestJson('$_path/codes/${Uri.encodeComponent(id)}');
    if (raw is! Map || raw['status'] is! String) {
      throw const FormatException('Malformed code state');
    }
    final joined = raw['joined'];
    final account = joined is Map ? joined['account'] : null;
    return QrCodeStanding(raw['status'] as String,
        account: account is Map ? account['name'] as String? : null,
        contact: account is Map ? account['contact'] as String? : null,
        undoLeft: Duration(
            seconds: joined is Map && joined['undoSecondsLeft'] is int
                ? joined['undoSecondsLeft'] as int
                : 0));
  }

  Future<void> cancelQrCode(String id) => requestJson(
      '$_path/codes/${Uri.encodeComponent(id)}/cancel',
      method: 'POST');

  Future<void> undoQrJoin(String id) =>
      requestJson('$_path/codes/${Uri.encodeComponent(id)}/undo',
          method: 'POST');

  /// True only for an account made by a code, which has no way to sign in again.
  Future<bool> needsEmail() async {
    if (authToken == null || !(await capabilities()).qrJoin) return false;
    final raw = await requestJson('$_path/me');
    return raw is Map && raw['needsEmail'] == true;
  }
}
