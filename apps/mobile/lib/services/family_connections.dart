import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Connecting two families through a marriage. See
/// packages/contracts/src/families.ts. Behind the `familiesConnect` capability.

const connectQrPrefix = 'kashyapfamily://connect#';
final _connectQrPattern = RegExp(r'^kashyapfamily://connect#([A-Za-z0-9_-]{43})$');
final _connectQrInTextPattern =
    RegExp(r'kashyapfamily://connect#([A-Za-z0-9_-]{43})(?![A-Za-z0-9_-])');
final _joinQrInTextPattern = RegExp(r'kashyapfamily://qr#[A-Za-z0-9_-]+');
final _connectTokenInTextPattern =
    RegExp(r'(?<![A-Za-z0-9_-])([A-Za-z0-9_-]{43})(?![A-Za-z0-9_-])');

/// The QR link carrying a one-time connection code. Uses its own prefix so a
/// join-code scanner can never confuse it with a family join QR code.
String connectQrLink(String code) => '$connectQrPrefix$code';

/// Extracts a connection code from a scanned QR string, or null for any other
/// code (including join QR codes or raw text).
String? connectCodeFromQr(String? text) =>
    _connectQrPattern.firstMatch(text ?? '')?.group(1);

/// Extracts a connection code from pasted text (a raw 43-character code, a
/// connection QR link, or a message containing exactly one candidate), or null
/// if none or more than one candidate is found. Join QR tokens are ignored.
String? connectCodeFromPaste(String? text) {
  final trimmed = (text ?? '').trim();
  if (trimmed.isEmpty) return null;
  // Typed from the other screen, where the code is shown in groups of four.
  final joined = trimmed.replaceAll(RegExp(r'\s+'), '');
  if (RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(joined)) return joined;
  final candidates = <String>{};
  for (final match in _connectQrInTextPattern.allMatches(trimmed)) {
    candidates.add(match.group(1)!);
  }
  final withoutQrLinks = trimmed
      .replaceAll(_joinQrInTextPattern, ' ')
      .replaceAll(_connectQrInTextPattern, ' ');
  for (final match in _connectTokenInTextPattern.allMatches(withoutQrLinks)) {
    candidates.add(match.group(1)!);
  }
  return candidates.length == 1 ? candidates.first : null;
}

/// Breaks a 43-character code into readable 4-character groups so it wraps
/// cleanly between groups instead of mid-token.
List<String> formatConnectCodeGroups(String code) {
  final groups = <String>[];
  for (var i = 0; i < code.length; i += 4) {
    final end = i + 4 < code.length ? i + 4 : code.length;
    groups.add(code.substring(i, end));
  }
  return groups;
}

enum FamilyConnectionState {
  waitingAnswer,
  expired,
  waitingConfirmation,
  waitingPeriod,
  objected,
  open,
  declined,
  withdrawn,
  undone,
  unknown;

  static FamilyConnectionState parse(Object? raw) => switch (raw) {
        'WAITING_ANSWER' => waitingAnswer,
        'EXPIRED' => expired,
        'WAITING_CONFIRMATION' => waitingConfirmation,
        'WAITING_PERIOD' => waitingPeriod,
        'OBJECTED' => objected,
        'OPEN' => open,
        'DECLINED' => declined,
        'WITHDRAWN' => withdrawn,
        'UNDONE' => undone,
        _ => unknown,
      };
}

enum ConnectedRelation {
  spouse,
  parent,
  sibling;

  static ConnectedRelation? parse(Object? raw) => switch (raw) {
        'SPOUSE' => spouse,
        'PARENT' => parent,
        'SIBLING' => sibling,
        _ => null,
      };
}

String _pickName(String? ne, String? en, {required bool nepali}) {
  final a = (nepali ? ne : en)?.trim() ?? '';
  final b = (nepali ? en : ne)?.trim() ?? '';
  return a.isNotEmpty ? a : b;
}

class ConnectedPerson {
  const ConnectedPerson({
    required this.personId,
    required this.nameNepali,
    required this.nameEnglish,
    required this.relation,
  });

  factory ConnectedPerson.fromJson(Map<dynamic, dynamic> json) =>
      ConnectedPerson(
        personId: '${json['personId']}',
        nameNepali: '${json['nameNepali'] ?? ''}',
        nameEnglish: '${json['nameEnglish'] ?? ''}',
        relation: ConnectedRelation.parse(json['relation']),
      );

  final String personId;
  final String nameNepali;
  final String nameEnglish;
  final ConnectedRelation? relation;

  String name(bool nepali) => _pickName(nameNepali, nameEnglish, nepali: nepali);
}

/// What the answering side wrote about itself, for the asker to check. Never
/// shown as verified fact.
class FamilyConnectionOtherSide {
  const FamilyConnectionOtherSide({
    this.personNameNepali,
    this.personNameEnglish,
    this.familyNameNepali,
    this.familyNameEnglish,
  });

  factory FamilyConnectionOtherSide.fromJson(Map<dynamic, dynamic> json) =>
      FamilyConnectionOtherSide(
        personNameNepali: json['personNameNepali'] as String?,
        personNameEnglish: json['personNameEnglish'] as String?,
        familyNameNepali: json['familyNameNepali'] as String?,
        familyNameEnglish: json['familyNameEnglish'] as String?,
      );

  final String? personNameNepali;
  final String? personNameEnglish;
  final String? familyNameNepali;
  final String? familyNameEnglish;

  String? personName(bool nepali) {
    final s = _pickName(personNameNepali, personNameEnglish, nepali: nepali);
    return s.isEmpty ? null : s;
  }

  String? familyName(bool nepali) {
    final s = _pickName(familyNameNepali, familyNameEnglish, nepali: nepali);
    return s.isEmpty ? null : s;
  }
}

class FamilyConnectionCode {
  const FamilyConnectionCode({
    required this.connectionId,
    required this.code,
    required this.expiresAt,
  });

  factory FamilyConnectionCode.fromJson(Map<dynamic, dynamic> json) {
    final id = json['connectionId'];
    final code = json['code'];
    final expiresAt = json['expiresAt'];
    if (id is! String || code is! String || expiresAt is! String) {
      throw const FormatException('Unexpected connection code answer');
    }
    return FamilyConnectionCode(
      connectionId: id,
      code: code,
      expiresAt: expiresAt,
    );
  }

  final String connectionId;

  /// One-time secret: kept only in memory and never logged or stored.
  final String code;
  final String expiresAt;

  @override
  String toString() => 'FamilyConnectionCode($connectionId)';
}

class FamilyConnectionPreview {
  const FamilyConnectionPreview({
    this.familyNameNepali,
    this.familyNameEnglish,
    required this.personNameNepali,
    required this.personNameEnglish,
    required this.spouseNameNepali,
    required this.spouseNameEnglish,
    required this.expiresAt,
  });

  factory FamilyConnectionPreview.fromJson(Map<dynamic, dynamic> json) {
    if (json['personNameNepali'] is! String &&
        json['personNameEnglish'] is! String) {
      throw const FormatException('Unexpected connection preview');
    }
    return FamilyConnectionPreview(
      familyNameNepali: json['familyNameNepali'] as String?,
      familyNameEnglish: json['familyNameEnglish'] as String?,
      personNameNepali: '${json['personNameNepali'] ?? ''}',
      personNameEnglish: '${json['personNameEnglish'] ?? ''}',
      spouseNameNepali: '${json['spouseNameNepali'] ?? ''}',
      spouseNameEnglish: '${json['spouseNameEnglish'] ?? ''}',
      expiresAt: '${json['expiresAt'] ?? ''}',
    );
  }

  final String? familyNameNepali;
  final String? familyNameEnglish;
  final String personNameNepali;
  final String personNameEnglish;
  final String spouseNameNepali;
  final String spouseNameEnglish;
  final String expiresAt;

  String familyName(bool nepali) {
    final name = _pickName(familyNameNepali, familyNameEnglish, nepali: nepali);
    return name.isNotEmpty ? name : (nepali ? 'अर्को परिवार' : 'Other family');
  }

  String personName(bool nepali) =>
      _pickName(personNameNepali, personNameEnglish, nepali: nepali);

  String spouseName(bool nepali) =>
      _pickName(spouseNameNepali, spouseNameEnglish, nepali: nepali);
}

class FamilyConnection {
  FamilyConnection.fromJson(Map<dynamic, dynamic> json)
      : connectionId = '${json['connectionId']}',
        state = FamilyConnectionState.parse(json['state']),
        familyId = json['familyId'] as String?,
        otherFamilyNameNepali = json['otherFamilyNameNepali'] as String?,
        otherFamilyNameEnglish = json['otherFamilyNameEnglish'] as String?,
        personId = json['personId'] as String?,
        personNameNepali = json['personNameNepali'] as String?,
        personNameEnglish = json['personNameEnglish'] as String?,
        spouseId = json['spouseId'] as String?,
        spouseNameNepali = json['spouseNameNepali'] as String?,
        spouseNameEnglish = json['spouseNameEnglish'] as String?,
        askedAt = '${json['askedAt'] ?? ''}',
        expiresAt = '${json['expiresAt'] ?? ''}',
        answeredAt = json['answeredAt'] as String?,
        opensAt = json['opensAt'] as String?,
        endedAt = json['endedAt'] as String?,
        objectedByMySide = json['objectedByMySide'] == true,
        objectedByOtherSide = json['objectedByOtherSide'] == true,
        approvedByMySide = json['approvedByMySide'] == true,
        approvedByOtherSide = json['approvedByOtherSide'] == true,
        canConfirm = json['canConfirm'] == true,
        otherSideSays = json['otherSideSays'] is Map
            ? FamilyConnectionOtherSide.fromJson(
                json['otherSideSays'] as Map<dynamic, dynamic>)
            : null,
        canObject = json['canObject'] == true,
        canWithdrawObjection = json['canWithdrawObjection'] == true,
        canApprove = json['canApprove'] == true,
        canUndo = json['canUndo'] == true,
        people = [
          for (final row in (json['people'] as List?) ?? const [])
            if (row is Map) ConnectedPerson.fromJson(row),
        ];

  final String connectionId;
  final FamilyConnectionState state;
  final String? familyId;
  final String? otherFamilyNameNepali;
  final String? otherFamilyNameEnglish;
  final String? personId;
  final String? personNameNepali;
  final String? personNameEnglish;
  final String? spouseId;
  final String? spouseNameNepali;
  final String? spouseNameEnglish;
  final String askedAt;
  final String expiresAt;
  final String? answeredAt;
  final String? opensAt;
  final String? endedAt;
  final bool objectedByMySide;
  final bool objectedByOtherSide;
  final bool approvedByMySide;
  final bool approvedByOtherSide;
  final bool canConfirm;
  final FamilyConnectionOtherSide? otherSideSays;
  final bool canObject;
  final bool canWithdrawObjection;
  final bool canApprove;
  final bool canUndo;
  final List<ConnectedPerson> people;

  String? otherFamilyName(bool nepali) {
    final s = _pickName(otherFamilyNameNepali, otherFamilyNameEnglish,
        nepali: nepali);
    return s.isEmpty ? null : s;
  }

  String? personName(bool nepali) {
    final s = _pickName(personNameNepali, personNameEnglish, nepali: nepali);
    return s.isEmpty ? null : s;
  }

  String? spouseName(bool nepali) {
    final s = _pickName(spouseNameNepali, spouseNameEnglish, nepali: nepali);
    return s.isEmpty ? null : s;
  }
}

Future<List<FamilyConnection>> loadFamilyConnections(
    GenealogyApiService api) async {
  final answer = await api.requestJson('/family-connections',
      boundAccountId: api.chatAccountId);
  if (answer is! Map || answer['connections'] is! List) {
    throw const FormatException('Unexpected family connections answer');
  }
  return [
    for (final row in answer['connections'] as List)
      if (row is Map) FamilyConnection.fromJson(row),
  ];
}

Future<FamilyConnectionCode> askFamilyConnection(
  GenealogyApiService api, {
  String? familyId,
  String? personId,
  String? spouseId,
}) async {
  final answer = await api.requestJson(
    '/family-connections',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      if (familyId != null) 'familyId': familyId,
      if (personId != null) 'personId': personId,
      if (spouseId != null) 'spouseId': spouseId,
    },
  );
  if (answer is! Map) {
    throw const FormatException('Unexpected connection code answer');
  }
  return FamilyConnectionCode.fromJson(answer);
}

Future<FamilyConnectionPreview> lookFamilyConnection(
  GenealogyApiService api,
  String code,
) async {
  final answer = await api.requestJson(
    '/family-connections/look',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {'code': code},
  );
  if (answer is! Map) {
    throw const FormatException('Unexpected connection preview');
  }
  return FamilyConnectionPreview.fromJson(answer);
}

Future<FamilyConnection?> answerFamilyConnection(
  GenealogyApiService api, {
  required String code,
  required bool accept,
  String? familyId,
  String? personId,
  String? spouseId,
}) async {
  final answer = await api.requestJson(
    '/family-connections/answer',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: {
      'code': code,
      'accept': accept,
      if (familyId != null) 'familyId': familyId,
      if (personId != null) 'personId': personId,
      if (spouseId != null) 'spouseId': spouseId,
    },
  );
  if (answer is! Map) {
    throw const FormatException('Unexpected connection answer');
  }
  final raw = answer['connection'];
  return raw is Map ? FamilyConnection.fromJson(raw) : null;
}

Future<FamilyConnection> _connectionAction(
  GenealogyApiService api,
  String connectionId,
  String action, {
  Map<String, dynamic>? data,
}) async {
  final answer = await api.requestJson(
    '/family-connections/${Uri.encodeComponent(connectionId)}/$action',
    method: 'POST',
    boundAccountId: api.chatAccountId,
    data: data,
  );
  if (answer is! Map || answer['connectionId'] is! String) {
    throw const FormatException('Unexpected connection answer');
  }
  return FamilyConnection.fromJson(answer);
}

Future<FamilyConnection> confirmFamilyConnection(
  GenealogyApiService api,
  String connectionId, {
  required bool same,
}) =>
    _connectionAction(api, connectionId, 'confirm', data: {'same': same});

Future<FamilyConnection> objectFamilyConnection(
  GenealogyApiService api,
  String connectionId,
) =>
    _connectionAction(api, connectionId, 'object');

Future<FamilyConnection> withdrawObjectionFamilyConnection(
  GenealogyApiService api,
  String connectionId,
) =>
    _connectionAction(api, connectionId, 'withdraw-objection');

Future<FamilyConnection> approveFamilyConnection(
  GenealogyApiService api,
  String connectionId,
) =>
    _connectionAction(api, connectionId, 'approve');

Future<FamilyConnection> undoFamilyConnection(
  GenealogyApiService api,
  String connectionId,
) =>
    _connectionAction(api, connectionId, 'undo');

/// Plain words for a refusal about connecting two families; never raw server
/// messages or error codes.
String familyConnectionError(Object error, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  return switch (error is ApiRequestException ? error.errorCode : null) {
    'MINOR_NOT_ALLOWED' => say(
        'यो काम १८ वर्ष पुगेपछि मात्र गर्न सकिन्छ।',
        'This can be done from age 18.',
      ),
    'ADULT_AGE_NOT_KNOWN' => say(
        'यसका लागि तपाईंको जन्म मिति चाहिन्छ।',
        'Your birth date is needed for this.',
      ),
    'CONNECT_ACCOUNT_CLOSING' => say(
        'यो खाता हटाइँदै छ।',
        'This account is being deleted.',
      ),
    'CONNECT_CODE_UNAVAILABLE' => say(
        'यो कोड चल्दैन। नयाँ कोड माग्नुहोस्।',
        'This code does not work. Ask for a new one.',
      ),
    'CONNECT_NO_MARRIAGE' => say(
        'पहिले तपाईंको जीवनसाथीलाई यो परिवारको वंशवृक्षमा जीवनसाथीका रूपमा थप्नुपर्छ।',
        'Your spouse must first be in this family’s tree as your spouse.',
      ),
    'CONNECT_ADMIN_REQUIRED' => say(
        'अरूका लागि यो काम परिवारका व्यवस्थापकले मात्र गर्न सक्नुहुन्छ।',
        'Only a family admin can do this for someone else.',
      ),
    'CONNECT_THEY_MUST_ANSWER' => say(
        'यो व्यक्तिको आफ्नै खाता छ। उहाँले आफैँ सहमति दिनुपर्छ।',
        'This person has their own account and must say yes themselves.',
      ),
    'CONNECT_CHOOSE_FAMILY' => say(
        'यो तपाईंको कुन परिवारका लागि हो, छान्नुहोस्।',
        'Choose which of your families this is for.',
      ),
    'CONNECT_SAME_FAMILY' => say(
        'यो त उही परिवार हो।',
        'This is the same family.',
      ),
    'CONNECT_ALREADY' => say(
        'यी परिवार पहिले नै जोडिएका छन् वा जोडिन पर्खिरहेका छन्।',
        'These families are already connected, or waiting to be.',
      ),
    'CONNECT_RECORDS_DO_NOT_MATCH' => say(
        'दुई विवरण एउटै व्यक्तिका जस्ता देखिएनन्।',
        'The two records do not look like the same people.',
      ),
    'CONNECT_TOO_MANY' => say(
        'आज धेरै पटक अनुरोध भयो। भोलि फेरि प्रयास गर्नुहोस्।',
        'Too many tries today. Try again tomorrow.',
      ),
    'CONNECTION_NOT_FOUND' => say(
        'यो सम्बन्ध फेला परेन।',
        'This connection was not found.',
      ),
    'CONNECT_ALREADY_OPEN' => say(
        'यो खुलिसकेको छ। तपाईं यसलाई हटाउन सक्नुहुन्छ।',
        'It is already open. You can undo it.',
      ),
    'CONNECT_WITHDRAW_FIRST' => say(
        'तपाईंको परिवारले आपत्ति जनाएको छ। पहिले आपत्ति फिर्ता लिनुहोस्।',
        'Your family has objected. Withdraw the objection first.',
      ),
    'CONNECT_NOT_WAITING' => say(
        'यो सम्बन्ध अब पर्खाइमा छैन।',
        'This connection is not waiting any more.',
      ),
    'CONNECT_NOT_CONFIRMED' => say(
        'अनुरोध गर्नेले जवाफ अझै पक्का गर्नुभएको छैन।',
        'The person who asked has not confirmed the answer yet.',
      ),
    'CONNECT_CHANGED' => say(
        'जवाफपछि केही बदलिएको छ। होइन भन्नुहोस् र फेरि अनुरोध गर्नुहोस्।',
        'Something changed since the answer. Say no and ask again.',
      ),
    _ => friendlyError(error, nepali: nepali),
  };
}
