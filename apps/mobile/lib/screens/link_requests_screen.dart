import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../services/relation_to_me.dart' show parentWord, parentWordNepali;
import '../services/waiting_additions.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/family_code.dart';
import '../widgets/invite_relative.dart';
import '../widgets/heritage.dart';
import '../widgets/look/look_parts.dart';
import 'link_request_create_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/connected_sheet.dart';
import '../widgets/own_profile_avatar.dart';
import '../widgets/person_avatar.dart';
import '../widgets/qr_joins_card.dart';
import 'qr_show_screen.dart' show trialWords;
import '../widgets/look/app_icon.dart';

/// Asks for spouse, brother and sister requests too; the server sends them only
/// to an app that knows them.
const linkRequestsPath = '/genealogy/link-requests?relations=all';

/// One link request as the server describes it to the viewer.
class LinkRequest {
  const LinkRequest({
    required this.id,
    this.kind = 'parent_child',
    this.commonParents = const [],
    required this.parentPersonId,
    required this.childPersonId,
    this.childName,
    this.parentNames = const {},
    required this.viewerSide,
    required this.parentRole,
    required this.status,
    required this.viewerAccepted,
    this.alreadyConnected = false,
  });

  factory LinkRequest.parse(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['parentPersonId'] is! String ||
        raw['childPersonId'] is! String? ||
        raw['childName'] is! String? ||
        (raw['viewerSide'] != 'parent' && raw['viewerSide'] != 'child') ||
        raw['parentRole'] is! String ||
        raw['status'] is! String ||
        raw['parentAcceptedAt'] is! String? ||
        raw['childAcceptedAt'] is! String?) {
      throw const FormatException('Malformed link request');
    }
    final side = raw['viewerSide'] as String;
    final rawChildName = raw['childName'] as String?;
    final childName = rawChildName?.trim();
    Map<String, String> bothNames(Object? names) => {
          if (names is Map)
            for (final language in const ['ne', 'en'])
              if (names[language] case final String name
                  when name.trim().isNotEmpty)
                language: name.trim(),
        };
    return LinkRequest(
      id: raw['id'] as String,
      kind: switch (raw['kind']) {
        final String kind => kind,
        _ => 'parent_child',
      },
      commonParents: [
        if (raw['commonParentNames'] case final List parents)
          for (final parent in parents) bothNames(parent),
      ],
      parentPersonId: raw['parentPersonId'] as String,
      // Once connected, a newcomer has a person of their own.
      childPersonId: raw['childPersonId'] as String? ??
          (raw['createdPersonId'] is String
              ? raw['createdPersonId'] as String
              : null),
      childName:
          (raw['childPersonId'] == null && childName != null && childName.isNotEmpty)
              ? childName
              : null,
      parentNames: bothNames(raw['parentNames']),
      viewerSide: side,
      parentRole: raw['parentRole'] as String,
      status: raw['status'] as String,
      viewerAccepted:
          raw[side == 'parent' ? 'parentAcceptedAt' : 'childAcceptedAt'] != null,
      alreadyConnected: raw['alreadyConnected'] == true,
    );
  }

  final String id;

  /// 'parent_child', or 'spouse' or 'sibling' when a newcomer asked a member as
  /// such: the member is then on the parent side.
  final String kind;

  /// For the member asked by a brother or sister: the parents they would share.
  final List<Map<String, String>> commonParents;
  final String parentPersonId;

  /// Null while a child who is not yet in the tree is asking to join it.
  final String? childPersonId;

  /// Self-reported full name for a newcomer when [childPersonId] is null.
  final String? childName;

  /// The asked parent's name, for a newcomer who cannot open their record yet.
  final Map<String, String> parentNames;
  final String viewerSide;
  final String parentRole;
  final String status;
  final bool viewerAccepted;

  /// Closed by the server: the tree already has the two as family.
  final bool alreadyConnected;

  String? get otherPersonId =>
      viewerSide == 'parent' ? childPersonId : parentPersonId;

  /// The server lets either side act only in these states.
  bool get actionable => status == 'proposed' || status == 'half_accepted';

  bool get open =>
      actionable || status == 'committing' || status == 'needs_review';
}

/// Friendly text for a failed link request call. Server text is never shown.
String linkRequestFailure(BuildContext context, Object error) {
  final code = error is ApiRequestException ? error.errorCode : null;
  final status = error is ApiRequestException ? error.statusCode : null;
  final copy = context.launchText;
  return switch (code) {
    'ACCOUNT_INACTIVE' => copy(
        ne: 'यो खाता सक्रिय छैन।', en: 'This account is not active.'),
    'ACCOUNT_NOT_VERIFIED' => copy(
        ne: 'पहिले आफ्नो इमेल वा फोन प्रमाणित गर्नुहोस्।',
        en: 'Verify your email or phone first.'),
    'MINOR_NOT_ALLOWED' => copy(
        ne: 'यो काम १८ वर्षदेखि मात्र गर्न सकिन्छ।',
        en: 'This is available from age 18.'),
    'QR_TRIAL' => trialWords(context),
    'DOB_REQUIRED' => copy(
        ne: 'दुवै जनाको जन्म मिति चाहिन्छ। आफ्नो प्रोफाइल जाँच्नुहोस्।',
        en: 'A date of birth is needed for both people. Check your profile.'),
    'COUNTERPART_INELIGIBLE' => copy(
        ne: 'ती व्यक्तिसँग अहिले यसरी जोडिन मिल्दैन। संशोधन अनुरोध प्रयोग गर्नुहोस्।',
        en: 'That person cannot be connected this way. Use a change request.'),
    'PARENT_NOT_LINKED' => copy(
        ne: 'आमाबुबाको खाता वंशावलीसँग जोडिएको हुनुपर्छ। संशोधन अनुरोध प्रयोग गर्नुहोस्।',
        en: 'The parent needs an account linked to the family tree. Use a change request.'),
    'COMMON_PARENT_MISSING' => copy(
        ne: 'तपाईंहरूका साझा आमाबुबा अझै वंशवृक्षमा छैनन्। पहिले उहाँलाई थप्न आफ्नो आफन्तलाई भन्नुहोस्।',
        en: 'Your common parent is not in the family tree yet. Ask your relative to add them first.'),
    'ALREADY_IN_FAMILY' => copy(
        ne: 'तपाईं पहिल्यै वंशवृक्षमा हुनुहुन्छ।',
        en: 'You are already in the family tree.'),
    'UNCLAIMED_PERSON_OUT_OF_SCOPE' => copy(
        ne: 'ती व्यक्तिको खाता छैन। संशोधन अनुरोध प्रयोग गर्नुहोस्।',
        en: 'That person has no account. Use a change request.'),
    'GEN_3001' => copy(
        ne: 'त्यो व्यक्ति भेटिएन वा तपाईंले हेर्न मिल्दैन।',
        en: 'That person was not found or is not visible to you.'),
    'GEN_3002' => copy(
        ne: 'आफैंसँग सम्बन्ध जोड्न मिल्दैन।',
        en: 'You cannot connect to yourself.'),
    'GEN_3004' => copy(
        ne: 'यो सम्बन्ध वंशावलीमा पहिल्यै छ।',
        en: 'This relationship is already in the family tree.'),
    'LINK_REQUEST_ALREADY_OPEN' => copy(
        ne: 'यो सम्बन्धको अनुरोध पहिल्यै खुला छ।',
        en: 'A request for this relationship is already open.'),
    'LINK_REQUEST_NOT_FOUND' => copy(
        ne: 'यो अनुरोध अब उपलब्ध छैन।',
        en: 'This request is no longer available.'),
    'INVALID_LINK_REQUEST_STATE' => copy(
        ne: 'यो अनुरोधको स्थिति बदलिसकेको छ।',
        en: 'This request has already changed.'),
    'LINK_REQUEST_EXPIRED' => copy(
        ne: 'यो अनुरोधको म्याद सकियो।', en: 'This request has expired.'),
    'ALREADY_ACCEPTED' => copy(
        ne: 'तपाईंले पहिल्यै पुष्टि गरिसक्नुभएको छ।',
        en: 'You have already confirmed this.'),
    'ONLY_PROPOSER_CAN_WITHDRAW' => copy(
        ne: 'अनुरोध पठाउनेले मात्र फिर्ता लिन सक्छन्।',
        en: 'Only the person who sent it can withdraw it.'),
    'IDEMPOTENCY_KEY_REUSED' => copy(
        ne: 'यो अनुरोध दोहोरियो। पृष्ठ बन्द गरेर फेरि खोल्नुहोस्।',
        en: 'This request was repeated. Close the page and open it again.'),
    'SYS_9003' => copy(
        ne: 'धेरै अनुरोध पठाइयो। पछि फेरि प्रयास गर्नुहोस्।',
        en: 'Too many requests. Try again later.'),
    _ => status == 503
        ? copy(
            ne: 'सर्भर व्यस्त छ। केही क्षणपछि फेरि प्रयास गर्नुहोस्।',
            en: 'The server is busy. Try again in a moment.')
        : copy(
            ne: 'अहिले काम पूरा भएन। केही समयपछि फेरि प्रयास गर्नुहोस्।',
            en: 'That did not go through. Wait a moment and try again.'),
  };
}

/// What to say after [LinkRequestCreateScreen] closes with [status].
String linkRequestSentMessage(BuildContext context, String status) {
  final copy = context.launchText;
  return switch (status) {
    'needs_review' => copy(
        ne: 'पठाइयो। अब परिवारको व्यवस्थापकले हेर्नेछन्।',
        en: 'Sent. A family admin will check it.'),
    'unconfirmed' => copy(
        ne: 'अनुरोध पठाइयो, तर तपाईंको पुष्टि बाँकी छ। तल पुष्टि गर्नुहोस्।',
        en: 'Sent, but your own confirmation is still needed. Confirm it below.'),
    _ => copy(
        ne: 'अनुरोध पठाइयो। अर्को व्यक्तिले पुष्टि गर्नुपर्छ।',
        en: 'Request sent. The other person must confirm it.'),
  };
}

/// Relatives confirm their own parent-child relationship here.
class LinkRequestsScreen extends StatefulWidget {
  const LinkRequestsScreen({super.key, required this.api});
  final GenealogyApiService api;
  @override
  State<LinkRequestsScreen> createState() => _LinkRequestsScreenState();
}

class _LinkRequestsScreenState extends State<LinkRequestsScreen> {
  late final int _session;
  List<LinkRequest> _incoming = [];
  List<LinkRequest> _outgoing = [];
  List<Map<String, dynamic>> _toConfirm = [];

  /// Additions the member ticked to confirm. Nobody starts ticked.
  final Set<String> _ticked = {};

  /// What came of the last yes to several people, one line for each.
  List<(String, String)> _outcomes = [];
  Map<String, Map<String, String>> _names = {};
  Set<String> _confirmed = const {};
  final _genders = <String, Gender>{};
  String? _personId;
  String? _myPhoto;
  String _myName = '';
  final Map<String?, String> _photos = {};
  String? _error;
  String? _sent;
  final _resultKey = GlobalKey();

  /// The buttons are in cards far below, so what happened is brought into view.
  void _showResult() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final result = _resultKey.currentContext;
        if (mounted && result != null && (_error != null || _sent != null || _outcomes.isNotEmpty)) {
          Scrollable.ensureVisible(result, alignment: 0.1);
        }
      });
  bool _loading = true;
  bool _loadFailed = false;
  bool _loaded = false;
  bool _busy = false;
  int _loadSerial = 0;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _incoming = [];
        _outgoing = [];
        _toConfirm = [];
        _ticked.clear();
        _outcomes = [];
        _names = {};
        _confirmed = const {};
        _genders.clear();
        _personId = null;
        _error = null;
        _sent = null;
      });
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    final serial = ++_loadSerial;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      // Asked together; none of them needs another's answer.
      final mine = widget.api.getMyProfile();
      final linked = widget.api.requestJson(linkRequestsPath)..ignore();
      final waiting = widget.api.requestJson('/change-requests/to-confirm')
        ..ignore();
      final profile = await mine;
      if (!_current || serial != _loadSerial) return;
      final result = await linked;
      if (!_current || serial != _loadSerial) return;
      final personId = profile['personId'];
      if (personId is! String? ||
          result is! Map ||
          result['incoming'] is! List ||
          result['outgoing'] is! List) {
        throw const FormatException('Malformed link request list');
      }
      final incoming =
          (result['incoming'] as List).map(LinkRequest.parse).toList();
      final outgoing =
          (result['outgoing'] as List).map(LinkRequest.parse).toList();
      // Its own request: an older server or a failure must not hide the links.
      var toConfirm = <Map<String, dynamic>>[];
      try {
        final rows = await waiting;
        if (rows is List) {
          toConfirm = [
            for (final row in rows)
              if (row is Map && row['id'] is String)
                Map<String, dynamic>.from(row),
          ];
        }
      } catch (_) {}
      if (!_current || serial != _loadSerial) return;
      final own = profile['person'], about = profile['personalProfile'];
      _myPhoto = profile['avatarAssetId'] as String?;
      _myName = (mounted && own is Map
                  ? own[context.usesNepali
                          ? 'primaryNameNepali'
                          : 'primaryNameEnglish'] ??
                      own['primaryNameNepali']
                  : null)
              ?.toString() ??
          (about is Map ? about['fullName']?.toString() : null) ??
          '';
      final ids = <String>{
        for (final request in [...incoming, ...outgoing])
          if (request.otherPersonId != null) request.otherPersonId!,
      };
      final names = <String, Map<String, String>>{};
      var confirmed = const <String>{};
      await Future.wait([
        ...ids.map((id) async {
          final name = await _personName(id);
          if (name.isNotEmpty) names[id] = name;
        }),
        if (personId is String &&
            [...incoming, ...outgoing].any((request) => request.open))
          _closeFamily(personId).then((found) => confirmed = found),
      ]);
      for (final request in [...incoming, ...outgoing]) {
        if (request.viewerSide == 'child' && request.parentNames.isNotEmpty) {
          names.putIfAbsent(request.parentPersonId, () => request.parentNames);
        }
      }
      if (!_current || serial != _loadSerial) return;
      setState(() {
        _personId = personId;
        _incoming = incoming;
        _outgoing = outgoing;
        _toConfirm = toConfirm;
        _ticked.retainAll({for (final row in toConfirm) row['id'] as String});
        _names = names;
        _confirmed = confirmed;
        _loading = false;
        _loaded = true;
      });
    } catch (_) {
      if (_current && serial == _loadSerial) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  /// Whom the tree has as my parents, children and spouses. Without an answer
  /// every request simply stands as it is.
  Future<Set<String>> _closeFamily(String personId) async {
    try {
      final me = await widget.api.getPerson(personId);
      return {
        for (final parent in me.parents) parent.targetPersonId,
        for (final child in me.children) child.targetPersonId,
        for (final spouse in me.spouses)
          if (spouse.status == 'CURRENT') spouse.targetPersonId,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Empty when this account may not see the person or has no usable name.
  Future<Map<String, String>> _personName(String id) async {
    try {
      final result = await widget.api
          .requestJson('/genealogy/people/${Uri.encodeComponent(id)}');
      if (result is! Map) return const {};
      if (result['photoVersion'] case final String version) _photos[id] = version;
      if (result['gender'] case final String gender) {
        _genders[id] = parseGender(gender);
      }
      final ne = result['primaryNameNepali'];
      final en = result['primaryNameEnglish'];
      return {
        if (ne is String && ne.trim().isNotEmpty && ne != 'अज्ञात') 'ne': ne,
        if (en is String && en.trim().isNotEmpty && en != 'Unknown') 'en': en,
      };
    } catch (_) {
      return const {};
    }
  }

  bool _usesSelfReportedName(LinkRequest request) =>
      request.viewerSide == 'parent' &&
      request.childPersonId == null &&
      request.childName != null;

  String _selfReportedNote() => context.launchText(
        ne: 'यो व्यक्ति अझै वंशावलीमा छैनन् र यो नाम आफैंले दिएका हुन्। चिन्नुहुन्छ भने मात्र पुष्टि गर्नुहोस्।',
        en: 'This person is not in the family tree yet and gave this name themselves. Confirm only if you know them.',
      );

  /// Whom a brother or sister would be placed under, for the member who confirms.
  String? _commonParentNote(LinkRequest request) {
    final nepali = context.usesNepali;
    final names = [
      for (final parent in request.commonParents)
        (nepali ? parent['ne'] ?? parent['en'] : parent['en'] ?? parent['ne']) ??
            '',
    ].where((name) => name.isNotEmpty).toList();
    if (request.kind != 'sibling' || names.isEmpty) return null;
    return context.launchText(
        ne: 'उहाँ ${names.join(' र ')}को सन्तानको रूपमा थपिनुहुन्छ। यो ठीक छैन भने पुष्टि नगर्नुहोस्।',
        en: 'They will be added as a child of ${names.join(' and ')}. Do not confirm if that is not right.');
  }

  String? _name(LinkRequest request) {
    if (_usesSelfReportedName(request)) return request.childName;
    final name = _names[request.otherPersonId];
    if (name == null) return null;
    return context.usesNepali
        ? name['ne'] ?? name['en']
        : name['en'] ?? name['ne'];
  }

  /// Someone recorded already as my parent, child or spouse: a second request
  /// is left over, whatever it asks for.
  bool _alreadyFamily(LinkRequest request) =>
      request.alreadyConnected ||
      (request.open && _confirmed.contains(request.otherPersonId));

  String _relationship(LinkRequest request) {
    final copy = context.launchText;
    final name = _name(request) ??
        copy(ne: 'नाम उपलब्ध नभएको व्यक्ति', en: 'A person with no name shown');
    if (request.kind == 'spouse') {
      return copy(ne: '$name तपाईंको जीवनसाथी', en: '$name is your spouse');
    }
    if (request.kind == 'sibling') {
      return copy(
          ne: '$name तपाईंको दाजुभाइ वा दिदीबहिनी',
          en: '$name is your brother or sister');
    }
    // In Nepali only what is out of the ordinary is said, as when asking.
    final role = switch (request.parentRole) {
      'BIOLOGICAL' => copy(ne: '', en: ' (biological)'),
      'ADOPTIVE' => copy(ne: ' (दत्तक)', en: ' (adoptive)'),
      _ => copy(ne: ' (प्रकार थाहा छैन)', en: ' (type not known)'),
    };
    return request.viewerSide == 'child'
        ? copy(
            ne: '$name तपाईंको ${parentWordNepali(_genders[request.otherPersonId])}$role',
            en: '$name is your ${parentWord(_genders[request.otherPersonId], nepali: false)?.toLowerCase() ?? 'parent'}$role')
        : copy(
            ne: '$name तपाईंको सन्तान$role',
            en: '$name is your child$role');
  }

  String _statusLabel(LinkRequest request) {
    final copy = context.launchText;
    return switch (request.status) {
      'proposed' || 'half_accepted' => request.viewerAccepted
          ? copy(
              ne: 'अर्को पक्षको पुष्टि बाँकी',
              en: 'Waiting for the other person')
          : copy(ne: 'तपाईंको पुष्टि बाँकी', en: 'Waiting for you to confirm'),
      'committing' => copy(ne: 'प्रक्रियामा', en: 'Being completed'),
      'needs_review' => copy(
          ne: 'परिवारको व्यवस्थापकले हेर्न बाँकी',
          en: 'Waiting for a family admin'),
      'committed' => copy(ne: 'जोडियो', en: 'Connected'),
      'declined' => copy(ne: 'अस्वीकार गरियो', en: 'Declined'),
      'withdrawn' => copy(ne: 'फिर्ता लिइयो', en: 'Withdrawn'),
      'expired' => copy(ne: 'म्याद सकियो', en: 'Expired'),
      'reverted' => copy(ne: 'सम्बन्ध हटाइयो', en: 'Reversed after review'),
      _ => copy(ne: 'स्थिति उपलब्ध छैन', en: 'Status unavailable'),
    };
  }

  /// Marigold asks something of you, soft red is done, grey is waiting.
  Widget _statusPill(LinkRequest request) {
    final yourTurn = request.actionable && !request.viewerAccepted;
    final (background, foreground) = yourTurn
        ? (context.colors.marigoldSoft, context.colors.marigoldInk)
        : request.status == 'committed'
            ? (context.colors.green.withValues(alpha: .12), context.colors.green)
            : (context.colors.stone, context.colors.text);
    return SoftPill(_statusLabel(request),
        background: background, foreground: foreground);
  }

  Future<void> _act(LinkRequest request, String action) async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    final relationship = _relationship(request);
    final (title, yes) = switch (action) {
      'accept' => (
          copy(ne: 'यो सम्बन्ध पुष्टि गर्ने?', en: 'Confirm this relationship?'),
          copy(ne: 'पुष्टि गर्नुहोस्', en: 'Confirm')
        ),
      'decline' => (
          copy(ne: 'यो अनुरोध अस्वीकार गर्ने?', en: 'Decline this request?'),
          copy(ne: 'अस्वीकार गर्नुहोस्', en: 'Decline')
        ),
      _ => (
          copy(ne: 'यो अनुरोध फिर्ता लिने?', en: 'Withdraw this request?'),
          copy(ne: 'फिर्ता लिनुहोस्', en: 'Withdraw')
        ),
    };
    setState(() {
      _busy = true;
      _error = null;
      _sent = null;
    });
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(title),
        content: _usesSelfReportedName(request)
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(relationship),
                  const SizedBox(height: 8),
                  Text(_selfReportedNote(),
                      style: Theme.of(context).textTheme.bodySmall),
                  if (_commonParentNote(request) case final note?
                      when action == 'accept') ...[
                    const SizedBox(height: 8),
                    Text(note),
                  ],
                ],
              )
            : Text(relationship),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'पछाडि', en: 'Back'))),
          FilledButton(
              key: const Key('link-dialog-yes'),
              style: action == 'decline' ? context.refusal : null,
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(yes)),
        ],
      ),
    );
    if (!_current) return;
    if (confirmed != true) {
      setState(() => _busy = false);
      return;
    }
    var connected = false;
    try {
      final result = await widget.api.requestJson(
          '/genealogy/link-requests/${Uri.encodeComponent(request.id)}/$action',
          method: 'POST');
      connected = action == 'accept' &&
          result is Map &&
          result['status'] == 'committed';
    } catch (error) {
      if (mounted && _current) {
        setState(() => _error = linkRequestFailure(context, error));
      }
    }
    if (!_current) return;
    setState(() => _busy = false);
    final loaded = _load();
    final name = _name(request);
    if (connected && mounted && name != null) {
      await showConnected(context,
          name: name,
          me: OwnProfileAvatar(
              api: widget.api,
              assetId: _myPhoto,
              name: _myName,
              size: 80),
          other: PersonAvatar(
              api: widget.api,
              personId: request.otherPersonId ?? request.id,
              photoVersion: _photos[request.otherPersonId],
              name: name,
              size: 80));
    }
    await loaded;
    _showResult();
  }

  String? _pick(Object? names) {
    if (names is! Map) return null;
    final ne = names['ne'] as String?, en = names['en'] as String?;
    return context.usesNepali ? ne ?? en : en ?? ne;
  }

  String _proposal(Map<String, dynamic> item) {
    final copy = context.launchText;
    final who = _pick(item['requesterName']) ??
        copy(ne: 'एक नातेदार', en: 'A relative');
    final person = _pick(item['personName']) ?? '';
    if (item['targetIsYou'] == true) {
      final ownAs = switch (item['type']) {
        'ADD_PARENT' => copy(ne: 'आमाबुबा', en: 'parent'),
        'ADD_CHILD' => copy(ne: 'सन्तान', en: 'child'),
        _ => copy(ne: 'जीवनसाथी', en: 'spouse'),
      };
      return copy(
          ne: '$who ले $person लाई तपाईंको $ownAs का रूपमा थप्न चाहनुहुन्छ।',
          en: '$who wants to add $person as your $ownAs.');
    }
    final target = _pick(item['targetName']) ??
        copy(ne: 'परिवारका एक सदस्य', en: 'a family member');
    final as = switch (item['type']) {
      'ADD_PARENT' => copy(ne: 'आमाबुबा मध्ये एक', en: 'parent'),
      'ADD_CHILD' => copy(ne: 'सन्तान', en: 'child'),
      _ => copy(ne: 'जीवनसाथी', en: 'spouse'),
    };
    return copy(
        ne: '$who ले $person लाई $target को $as का रूपमा थप्न चाहनुहुन्छ।',
        en: '$who wants to add $person as the $as of $target.');
  }

  String _proposalFacts(Map<String, dynamic> item) {
    final copy = context.launchText;
    final year = item['birthYearBs'];
    return [
      if (year is int)
        copy(
            ne: 'जन्म वि.सं. ${localDigits('$year', nepali: true)}',
            en: 'Born $year BS'),
      switch (item['livingStatus']) {
        'DECEASED' => copy(ne: 'दिवंगत', en: 'Has died'),
        'LIVING' => copy(ne: 'जीवित', en: 'Living'),
        _ => copy(ne: 'जीवित छन् कि थाहा छैन', en: 'Not known if living'),
      },
    ].join(' · ');
  }

  /// Additions by one person, in the order they came. An older server does not
  /// say who belongs together, so each then stands alone.
  List<List<Map<String, dynamic>>> get _groups {
    final groups = <Object, List<Map<String, dynamic>>>{};
    for (final item in _toConfirm) {
      groups.putIfAbsent(item['group'] ?? item['id'] as Object, () => []).add(item);
    }
    return groups.values.toList();
  }

  /// "Parent of Hari", or "Your parent" when `targetIsYou` is true.
  String _place(Map<String, dynamic> item) {
    final copy = context.launchText;
    if (item['targetIsYou'] == true) {
      return switch (item['type']) {
        'ADD_PARENT' => copy(ne: 'तपाईंका आमाबुबा', en: 'Your parent'),
        'ADD_CHILD' => copy(ne: 'तपाईंका सन्तान', en: 'Your child'),
        _ => copy(ne: 'तपाईंका जीवनसाथी', en: 'Your spouse'),
      };
    }
    final target = _pick(item['targetName']) ??
        copy(ne: 'परिवारका एक सदस्य', en: 'a family member');
    return switch (item['type']) {
      'ADD_PARENT' => copy(ne: '$targetका आमाबुबा', en: 'Parent of $target'),
      'ADD_CHILD' => copy(ne: '$targetको सन्तान', en: 'Child of $target'),
      _ => copy(ne: '$targetको जीवनसाथी', en: 'Spouse of $target'),
    };
  }

  String _outcome(String? status) {
    final copy = context.launchText;
    return switch (status) {
      'CONFIRMED' => copy(ne: 'वंशवृक्षमा थपियो।', en: 'Added to the family tree.'),
      'ALREADY_DONE' => copy(
          ne: 'पहिल्यै थपिइसकेको छ।', en: 'Was already added.'),
      'NEEDS_ADMIN' => copy(
          ne: 'थपिएन। पहिले परिवारको व्यवस्थापकले जाँच्नुपर्छ।',
          en: 'Not added yet. A family admin has to check this one first.'),
      'NOT_WAITING' => copy(
          ne: 'थपिएन। यो अब पुष्टि गर्न बाँकी छैन।',
          en: 'Not added. This is no longer waiting for you.'),
      _ => copy(
          ne: 'थपिएन। केही बिग्रियो, फेरि प्रयास गर्नुहोस्।',
          en: 'Not added. Something went wrong, please try again.'),
    };
  }

  Future<void> _confirmSeveral(List<Map<String, dynamic>> items) async {
    if (!_current || _busy || items.isEmpty) return;
    final copy = context.launchText;
    setState(() {
      _busy = true;
      _error = null;
      _sent = null;
      _outcomes = [];
    });
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(copy(ne: 'यी सबै सही हुन्?', en: 'Are these all right?')),
        content: Text([
          for (final item in items)
            '${_pick(item['personName']) ?? ''} · ${_place(item)}',
          '',
          copy(
              ne: 'पुष्टि गरेपछि वंशवृक्षमा थपिन्छन्।',
              en: 'Confirming adds them to the family tree.'),
        ].join('\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'पछाडि', en: 'Back'))),
          FilledButton(
              key: const Key('add-many-yes'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'पुष्टि गर्नुहोस्', en: 'Confirm'))),
        ],
      ),
    );
    if (!_current) return;
    if (yes != true) {
      setState(() => _busy = false);
      return;
    }
    try {
      final answers = await widget.api
          .confirmAdditions([for (final item in items) item['id'] as String]);
      if (!_current) return;
      setState(() => _outcomes = [
            for (final item in items)
              (_pick(item['personName']) ?? '', _outcome(answers[item['id']])),
          ]);
    } catch (error) {
      if (mounted && _current) {
        setState(() => _error = linkRequestFailure(context, error));
      }
    }
    if (!_current) return;
    setState(() => _busy = false);
    await _load();
    _showResult();
  }

  /// Everybody one relative added, with one yes for all or for some.
  Widget _groupCard(List<Map<String, dynamic>> items) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final who = _pick(items.first['requesterName']) ??
        copy(ne: 'एक नातेदार', en: 'A relative');
    final number = localDigits('${items.length}', nepali: context.usesNepali);
    final chosen = [
      for (final item in items)
        if (_ticked.contains(item['id'])) item,
    ];
    final count = localDigits('${chosen.length}', nepali: context.usesNepali);
    return Card(
      key: Key('add-group-${items.first['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                copy(
                    ne: '$who $number जनालाई थप्न चाहनुहुन्छ',
                    en: '$who wants to add $number people'),
                style: theme.titleMedium),
            const SizedBox(height: 4),
            Text(
                copy(
                    ne: 'जसलाई चिन्नुहुन्छ, उहाँलाई छान्नुहोस्।',
                    en: 'Tick only the people you know are right.'),
                style: theme.bodyMedium),
            for (final item in items) ...[
              const Divider(height: 20),
              CheckboxListTile(
                key: Key('add-tick-${item['id']}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _ticked.contains(item['id']),
                onChanged: _busy
                    ? null
                    : (on) => setState(() => on == true
                        ? _ticked.add(item['id'] as String)
                        : _ticked.remove(item['id'])),
                title: Text(_pick(item['personName']) ?? '',
                    style: theme.titleMedium),
                subtitle: Text('${_place(item)}\n${_proposalFacts(item)}'),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(style: context.refusal, 
                    key: Key('add-object-${item['id']}'),
                    onPressed: _busy ? null : () => _answer(item, false),
                    child: Text(copy(ne: 'सही होइन', en: 'Not right'))),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton(
              key: Key('add-many-${items.first['id']}'),
              onPressed:
                  _busy || chosen.isEmpty ? null : () => _confirmSeveral(chosen),
              child: Text(
                  chosen.isEmpty
                      ? copy(
                          ne: 'पहिले छान्नुहोस्',
                          en: 'Choose people first')
                      : chosen.length == items.length
                          ? copy(
                              ne: 'सबै $count जना सही छन्',
                              en: 'All $count are right')
                          : copy(
                              ne: chosen.length == 1
                                  ? '$count जना सही हुनुहुन्छ'
                                  : '$count जना सही छन्',
                              en: chosen.length == 1
                                  ? '1 is right'
                                  : '$count right'),
                  textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
  }

  Widget _outcomeCard() => Card(
        key: const Key('add-outcomes'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, (name, text)) in _outcomes.indexed) ...[
                  if (index > 0) const SizedBox(height: 12),
                  Text(name, style: Theme.of(context).textTheme.titleMedium),
                  Text(text),
                ],
              ],
            ),
          ),
        ),
      );

  Future<void> _answer(Map<String, dynamic> item, bool confirm) async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    setState(() {
      _busy = true;
      _error = null;
      _sent = null;
      _outcomes = [];
    });
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(confirm
            ? copy(ne: 'यो सही हो?', en: 'Is this right?')
            : copy(ne: 'यो सही होइन?', en: 'This is not right?')),
        content: Text(confirm
            ? '${_proposal(item)}\n\n${copy(ne: 'पुष्टि गरेपछि वंशवृक्षमा थपिन्छ।', en: 'Confirming adds it to the family tree.')}'
            : copy(
                ne: 'व्यवस्थापकले जाँच्नेछन्। तपाईंको नाम पठाउनेलाई देखाइँदैन।',
                en: 'An admin will check it. The sender is not told it was you.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'पछाडि', en: 'Back'))),
          FilledButton(
              key: const Key('add-dialog-yes'),
              style: confirm ? null : context.refusal,
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(confirm
                  ? copy(ne: 'पुष्टि गर्नुहोस्', en: 'Confirm')
                  : copy(ne: 'सही होइन', en: 'Not right'))),
        ],
      ),
    );
    if (!_current) return;
    if (yes != true) {
      setState(() => _busy = false);
      return;
    }
    try {
      final result = await widget.api.requestJson(
          '/change-requests/${Uri.encodeComponent(item['id'] as String)}/${confirm ? 'confirm' : 'object'}',
          method: 'POST');
      if (!_current) return;
      final status = result is Map ? result['status'] : null;
      setState(() => _sent = switch (status) {
            'CONFIRMED' => copy(ne: 'वंशवृक्षमा थपियो।', en: 'Added to the family tree.'),
            'ALREADY_DONE' => copy(ne: 'यो पहिल्यै पुष्टि भइसकेको छ।', en: 'This was already done.'),
            _ => copy(ne: 'यो व्यवस्थापकले जाँच्नेछन्।', en: 'An admin will check this.'),
          });
    } catch (error) {
      if (mounted && _current) {
        setState(() => _error = error is ApiRequestException && error.statusCode == 404
            ? context.launchText(
                ne: 'यो अब पुष्टि गर्न बाँकी छैन।',
                en: 'This is no longer waiting for you.')
            : linkRequestFailure(context, error));
      }
    }
    if (!_current) return;
    setState(() => _busy = false);
    await _load();
    _showResult();
  }

  Widget _proposalCard(Map<String, dynamic> item) {
    final copy = context.launchText;
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_proposal(item)),
              const SizedBox(height: 4),
              Text(_proposalFacts(item),
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                FilledButton(
                    key: Key('add-confirm-${item['id']}'),
                    onPressed: _busy ? null : () => _answer(item, true),
                    child: Text(copy(ne: 'पुष्टि गर्नुहोस्', en: 'Confirm'))),
                TextButton(style: context.refusal, 
                    key: Key('add-object-${item['id']}'),
                    onPressed: _busy ? null : () => _answer(item, false),
                    child: Text(copy(ne: 'सही होइन', en: 'Not right'))),
              ]),
            ])));
  }

  Future<void> _add({bool codeAccepted = false}) async {
    if (!_current || _busy) return;
    final status = await Navigator.push<String>(
        context,
        MaterialPageRoute<String>(
            builder: (_) => LinkRequestCreateScreen(
                api: widget.api,
                ownPersonId: _personId,
                codeAccepted: codeAccepted)));
    if (!mounted || !_current || status == null) return;
    setState(() {
      _error = null;
      _sent = linkRequestSentMessage(context, status);
    });
    await _load();
    _showResult();
  }

  Widget _card(LinkRequest request, {required bool incoming}) {
    final copy = context.launchText;
    final already = _alreadyFamily(request);
    final canConfirm =
        request.actionable && !request.viewerAccepted && !already;
    final selfReported = _usesSelfReportedName(request);
    // Nobody is asked to confirm a relative the app cannot name.
    final unnamed = incoming && _name(request) == null;
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (already)
                Text(copy(
                    ne: '${_name(request) ?? 'उहाँ'} पहिल्यै तपाईंको परिवारमा जोडिनुभएको छ। तपाईंले केही गर्नुपर्दैन।',
                    en: '${_name(request) ?? 'This person'} is already connected with you. You do not need to do anything.'))
              else
                Text(_relationship(request)),
              // Advice for whoever is about to confirm, not for a finished one.
              if (selfReported && canConfirm)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_selfReportedNote(),
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              if (_commonParentNote(request) case final note? when canConfirm)
                Padding(
                    padding: const EdgeInsets.only(top: 4), child: Text(note)),
              const SizedBox(height: 8),
              if (!already) _statusPill(request),
              const SizedBox(height: 8),
              if (canConfirm && unnamed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(copy(
                      ne: 'नाम देखिन नसकेकाले यहाँबाट पुष्टि गर्न मिल्दैन।',
                      en: 'This cannot be confirmed here because the name is not available.')),
                ),
              if (!incoming && request.status == 'needs_review')
                TextButton(
                    key: Key('link-withdraw-${request.id}'),
                    onPressed: _busy ? null : () => _act(request, 'withdraw'),
                    child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Withdraw'))),
              if (request.actionable && !already)
                Wrap(spacing: 8, children: [
                  if (canConfirm)
                    FilledButton(
                        key: Key('link-confirm-${request.id}'),
                        onPressed: _busy || unnamed
                            ? null
                            : () => _act(request, 'accept'),
                        child:
                            Text(copy(ne: 'पुष्टि गर्नुहोस्', en: 'Confirm'))),
                  if (incoming)
                    TextButton(style: context.refusal, 
                        key: Key('link-decline-${request.id}'),
                        onPressed:
                            _busy ? null : () => _act(request, 'decline'),
                        child: Text(
                            copy(ne: 'अस्वीकार गर्नुहोस्', en: 'Decline')))
                  else
                    TextButton(
                        key: Key('link-withdraw-${request.id}'),
                        onPressed:
                            _busy ? null : () => _act(request, 'withdraw'),
                        child:
                            Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Withdraw'))),
                ]),
            ])));
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (!_current) {
      return Scaffold(
          body: Center(
              child:
                  Text(copy(ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.'))));
    }
    bool waits(LinkRequest r) => r.open && !_alreadyFamily(r);
    final incoming = _incoming.where(waits).toList();
    final outgoing = _outgoing.where(waits).toList();
    // Several left-over requests about one relative are said once. The one
    // that can still be taken back speaks for them.
    final said = <String>{};
    bool first(LinkRequest r) =>
        !_alreadyFamily(r) || said.add(r.otherPersonId!);
    final finishedOutgoing =
        _outgoing.where((r) => !waits(r)).where(first).toList();
    final finishedIncoming =
        _incoming.where((r) => !waits(r)).where(first).toList();
    return Scaffold(
        appBar: AppBar(
            title:
                Text(copy(ne: 'पारिवारिक सम्बन्ध', en: 'Family connections'))),
        body: SafeArea(
            child: ListView(
                    padding: pageInsets(context, const EdgeInsets.fromLTRB(24, 12, 24, 24)),
                    // One column, so what happened is built and can be scrolled to.
                    children: [Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_loaded && _personId != null) JoinReplies(api: widget.api),
              if (_loaded && _personId != null) QrJoinsCard(api: widget.api),
              if (_loaded && _personId == null)
                Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FamilyCodeBox(
                        key: const ValueKey('link-family-code'),
                        api: widget.api,
                        onRedeemed: () => _add(codeAccepted: true))),
              FilledButton.icon(
                  key: const Key('link-add'),
                  onPressed: _loaded && !_busy ? () => _add() : null,
                  icon: const AppIcon(AppGlyph.addPerson),
                  label: Text(copy(ne: 'नातेदार थप्नुहोस्', en: 'Add a relative'))),
              if (_loaded && _personId != null)
                FamilyCodeButton(
                    api: widget.api,
                    onRedeemed: () => _add(codeAccepted: true)),
              SizedBox.shrink(key: _resultKey),
              if (_sent != null)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(liveRegion: true, child: Text(_sent!))),
              if (_error != null)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)))),
              if (_outcomes.isNotEmpty) ...[
                const SizedBox(height: 12),
                _outcomeCard(),
              ],
              if (_toConfirm.isNotEmpty) ...[
                HeritageHeading(copy(
                    ne: 'तपाईंको पुष्टि पर्खिरहेका', en: 'Waiting for you to confirm')),
                for (final group in _groups)
                  if (group.length > 1)
                    _groupCard(group)
                  else
                    _proposalCard(group.single),
              ],
              if (incoming.isNotEmpty) ...[
                HeritageHeading(
                    copy(ne: 'तपाईंलाई आएका', en: 'Sent to you')),
                for (final request in incoming)
                  _card(request, incoming: true),
              ],
              if (outgoing.isNotEmpty) ...[
                HeritageHeading(copy(ne: 'तपाईंले पठाएका', en: 'Sent by you')),
                for (final request in outgoing)
                  _card(request, incoming: false),
              ],
              if (finishedIncoming.isNotEmpty ||
                  finishedOutgoing.isNotEmpty) ...[
                HeritageHeading(copy(ne: 'सकिएका', en: 'Finished')),
                for (final request in finishedIncoming)
                  _card(request, incoming: true),
                for (final request in finishedOutgoing)
                  _card(request, incoming: false),
              ],
              if (_loading)
                const Padding(
                    padding: EdgeInsets.all(16),
                    child: LoadingRows(count: 2))
              else if (_loadFailed) ...[
                Text(copy(
                    ne: 'अनुरोधहरू देखाउन सकिएन।',
                    en: 'Could not show your requests.')),
                TextButton(style: context.redWords, 
                    key: const Key('link-retry'),
                    onPressed: _load,
                    child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
              ] else if (_incoming.isEmpty &&
                  _outgoing.isEmpty &&
                  _toConfirm.isEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(copy(
                        ne: 'अहिलेसम्म कुनै अनुरोध छैन।',
                        en: 'No requests yet.'))),
            ])])));
  }
}
