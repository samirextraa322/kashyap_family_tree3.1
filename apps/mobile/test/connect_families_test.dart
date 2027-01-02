import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/access_invite_screen.dart'
    show inviteShareChannel;
import 'package:kashyap_mobile/screens/connect/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_ask_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_shared.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_connections.dart';
import 'package:kashyap_mobile/services/qr_join.dart';

import 'join_29_test.dart' show key;
import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server, press, show;
import 'support/pictures.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

/// Fictional data only.
const _testCode = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcde'; // 43 chars

Map<String, dynamic> _connectionJson({
  String id = 'conn-1',
  String state = 'WAITING_ANSWER',
  String? otherFamilyNe = 'गुरुङ परिवार',
  String? otherFamilyEn = 'Gurung Family',
  String? personId = 'me',
  String? personNe = 'लाक्पा तामाङ',
  String? personEn = 'Lakpa Tamang',
  String? spouseId = 'sp-1',
  String? spouseNe = 'पेमा गुरुङ',
  String? spouseEn = 'Pema Gurung',
  String askedAt = '2026-12-20T06:00:00.000Z',
  String expiresAt = '2026-12-23T06:00:00.000Z',
  String? answeredAt,
  String? opensAt,
  String? endedAt,
  bool objectedByMySide = false,
  bool objectedByOtherSide = false,
  bool approvedByMySide = false,
  bool approvedByOtherSide = false,
  bool canConfirm = false,
  Map<String, dynamic>? otherSideSays,
  bool canObject = false,
  bool canWithdrawObjection = false,
  bool canApprove = false,
  bool canUndo = false,
  List<Map<String, dynamic>> people = const [],
}) =>
    {
      'connectionId': id,
      'state': state,
      'familyId': 'family-1',
      'otherFamilyNameNepali': otherFamilyNe,
      'otherFamilyNameEnglish': otherFamilyEn,
      if (personId != null) ...{
        'personId': personId,
        'personNameNepali': personNe,
        'personNameEnglish': personEn,
        'spouseId': spouseId,
        'spouseNameNepali': spouseNe,
        'spouseNameEnglish': spouseEn,
      },
      'askedAt': askedAt,
      'expiresAt': expiresAt,
      'answeredAt': answeredAt,
      'opensAt': opensAt,
      'endedAt': endedAt,
      'objectedByMySide': objectedByMySide,
      'objectedByOtherSide': objectedByOtherSide,
      'approvedByMySide': approvedByMySide,
      'approvedByOtherSide': approvedByOtherSide,
      'canConfirm': canConfirm,
      if (otherSideSays != null) 'otherSideSays': otherSideSays,
      'canObject': canObject,
      'canWithdrawObjection': canWithdrawObjection,
      'canApprove': canApprove,
      'canUndo': canUndo,
      'people': people,
    };

Map<String, dynamic> _previewJson() => {
      'familyNameNepali': 'तामाङ परिवार',
      'familyNameEnglish': 'Tamang Family',
      'personNameNepali': 'लाक्पा तामाङ',
      'personNameEnglish': 'Lakpa Tamang',
      'spouseNameNepali': 'पेमा गुरुङ',
      'spouseNameEnglish': 'Pema Gurung',
      'expiresAt': '2026-12-23T06:00:00.000Z',
    };

class _ConnectServer {
  _ConnectServer({
    this.connectOn = true,
    this.capabilitiesStatus = 200,
    List<Map<String, dynamic>>? connections,
  }) : connections = connections ?? [];

  bool connectOn;
  int capabilitiesStatus;
  List<Map<String, dynamic>> connections;
  List<Map<String, dynamic>> families = [family()];
  final requests = <(String, String, Map<String, dynamic>)>[];
  http.Response? Function(http.Request)? onRequest;
  final server = Server();

  late final api = () {
    server.on = _answer;
    return server.api();
  }();

  http.Response? _answer(http.Request request) {
    final path = request.url.path;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    requests.add((request.method, path, body));
    final custom = onRequest?.call(request);
    if (custom != null) return custom;
    if (path == '/capabilities') {
      if (capabilitiesStatus != 200) {
        return jsonResponse({'message': 'down'}, capabilitiesStatus);
      }
      return jsonResponse({
        'familyCodes': true,
        'relativeInvites': true,
        'familiesStart': true,
        'familiesConnect': connectOn,
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'families': families,
        'canStartFamily': false,
        'cannotStartReason': 'ALREADY_IN_A_FAMILY',
      });
    }
    if (path.startsWith('/families/')) {
      return jsonResponse(families.first);
    }
    if (path == '/family-connections' && request.method == 'GET') {
      return jsonResponse({'connections': connections});
    }
    if (path == '/family-connections' && request.method == 'POST') {
      return jsonResponse({
        'connectionId': 'conn-new',
        'code': _testCode,
        'expiresAt': '2026-12-30T06:00:00.000Z',
      }, 201);
    }
    if (path == '/family-connections/look' && request.method == 'POST') {
      return jsonResponse(_previewJson());
    }
    if (path == '/family-connections/answer' && request.method == 'POST') {
      final accept = body['accept'] == true;
      return jsonResponse({
        'connection': accept
            ? _connectionJson(
                id: 'conn-ans',
                state: 'WAITING_CONFIRMATION',
                canConfirm: false,
                canUndo: true,
              )
            : null,
      });
    }
    if (path.startsWith('/family-connections/') && request.method == 'POST') {
      final action = path.split('/').last;
      return jsonResponse(switch (action) {
        'confirm' => body['same'] == true
            ? _connectionJson(
                state: 'WAITING_PERIOD',
                opensAt: '2027-01-03T06:00:00.000Z',
                canObject: true,
                canApprove: true,
                canUndo: true,
              )
            : _connectionJson(state: 'DECLINED'),
        'object' => _connectionJson(
            state: 'OBJECTED',
            objectedByMySide: true,
            canWithdrawObjection: true,
            canUndo: true,
          ),
        'withdraw-objection' => _connectionJson(
            state: 'WAITING_PERIOD',
            opensAt: '2027-01-03T06:00:00.000Z',
            canObject: true,
            canApprove: true,
            canUndo: true,
          ),
        'approve' => _connectionJson(
            state: 'WAITING_PERIOD',
            opensAt: '2027-01-03T06:00:00.000Z',
            approvedByMySide: true,
            canObject: true,
            canUndo: true,
          ),
        'undo' => _connectionJson(state: 'UNDONE'),
        _ => _connectionJson(),
      });
    }
    if (path == '/profile/me') {
      return jsonResponse({
        'personId': 'me',
        'person': {
          'primaryNameEnglish': 'Lakpa Tamang',
          'primaryNameNepali': 'लाक्पा तामाङ',
        },
        'personalProfile': {'fullName': 'Lakpa Tamang'},
      });
    }
    if (path == '/genealogy/people/me') {
      return jsonResponse({
        'id': 'me',
        'primaryNameEnglish': 'Lakpa Tamang',
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'names': [],
        'parents': [],
        'spouses': [],
        'children': [],
      });
    }
    if (path == '/change-requests/my-waiting') {
      return jsonResponse({'items': []});
    }
    return null;
  }
}

void main() {
  test('a code typed in the groups it is shown in is accepted', () {
    const code = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcde';
    expect(connectCodeFromPaste(formatConnectCodeGroups(code).join(' ')), code);
    expect(connectCodeFromPaste(formatConnectCodeGroups(code).join('\n')), code);
    expect(connectCodeFromPaste('${code.substring(0, 42)} '), isNull);
  });

  setUpAll(loadFonts);

  tearDown(() {
    ConnectAnswerFlowScreen.testCamera = null;
  });

  group('QR prefix separation and WhatsApp paste parsing', () {
    test('connect QR and join QR are strictly isolated and single candidate extracted', () {
      const otherCode = 'ZyXwVuTsRqPoNmLkJiHgFeDcBa9876543210_-zyxwv';
      final connectLink = connectQrLink(_testCode);
      expect(connectLink, 'kashyapfamily://connect#$_testCode');
      expect(qrTokenIn(connectLink), isNull);
      expect(connectCodeFromQr(connectLink), _testCode);
      expect(connectCodeFromQr('kashyapfamily://qr#$_testCode'), isNull);
      expect(connectCodeFromQr(_testCode), isNull);
      expect(connectCodeFromPaste('kashyapfamily://qr#$_testCode'), isNull);
      expect(connectCodeFromPaste('  $_testCode  '), _testCode);
      expect(connectCodeFromPaste(connectLink), _testCode);
      expect(
        connectCodeFromPaste(
          'Namaste! Use this code in the app:\n$_testCode\nOnly for you.',
        ),
        _testCode,
      );
      expect(
        connectCodeFromPaste('Open $connectLink when you have a minute.'),
        _testCode,
      );
      // Join QR token alongside a valid connect code does not cause ambiguity.
      expect(
        connectCodeFromPaste(
          'Old join kashyapfamily://qr#$otherCode new $_testCode',
        ),
        _testCode,
      );
      // Two distinct candidates are rejected.
      expect(connectCodeFromPaste('$_testCode or $otherCode'), isNull);
      // 44-character token is rejected.
      expect(connectCodeFromPaste('${_testCode}X'), isNull);
      expect(connectCodeFromPaste('short'), isNull);
      expect(
        formatConnectCodeGroups(_testCode).join(),
        _testCode,
      );
      expect(
        formatConnectCodeGroups(_testCode).length,
        11,
      );
      expect(const FamilyConnectionCode(
        connectionId: 'c1',
        code: _testCode,
        expiresAt: '2026-12-30T06:00:00.000Z',
      ).toString(), isNot(contains(_testCode)));
    });
  });

  group('switch off or unreadable changes nothing', () {
    for (final (label, on, status) in [
      ('off', false, 200),
      ('unreadable', true, 503),
    ]) {
      testWidgets('My family shows nothing new when $label', (tester) async {
        final s = _ConnectServer(connectOn: on, capabilitiesStatus: status);
        await show(tester, FamilyGroupScreen(api: s.api));
        expect(key('family-connect-ask'), findsNothing);
        expect(key('family-connect-have-code'), findsNothing);
        expect(
          s.requests.where((r) => r.$2.startsWith('/family-connections')),
          isEmpty,
        );
      });
    }
  });

  group('My family entry & list', () {
    testWidgets('shows connect actions and connection list when on',
        (tester) async {
      final s = _ConnectServer(connections: [
        _connectionJson(
          id: 'c-wait',
          state: 'WAITING_ANSWER',
          otherFamilyEn: null,
        ),
        _connectionJson(
          id: 'c-open',
          state: 'OPEN',
          otherFamilyEn: 'Gurung Family',
        ),
      ]);
      await show(tester, FamilyGroupScreen(api: s.api));
      expect(find.text("Connect with my spouse's family"), findsOneWidget);
      expect(find.text('I have a code from my spouse'), findsOneWidget);
      expect(
        find.text('Waiting for your spouse to open the code and answer.'),
        findsOneWidget,
      );
      expect(find.text('Gurung Family'), findsOneWidget);
      expect(find.text('Connected.'), findsNothing);
      expect(find.text('Through Lakpa Tamang and Pema Gurung'), findsOneWidget);
      // Badges appear on rows (point 12).
      expect(find.text('Waiting'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      // No action-needed connections here so the card is hidden.
      expect(key('family-connect-needs-answer'), findsNothing);

      await tester.scrollUntilVisible(
        key('family-connection-c-open'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await press(tester, key('family-connection-c-open'));
      expect(find.byType(ConnectDetailScreen), findsOneWidget);
    });

    testWidgets(
        'connected families stand above the two connect actions on My family',
        (tester) async {
      final s = _ConnectServer(connections: [
        _connectionJson(
          id: 'c-open',
          state: 'OPEN',
          otherFamilyEn: 'Gurung Family',
        ),
        _connectionJson(
          id: 'c-wait',
          state: 'WAITING_ANSWER',
          otherFamilyEn: null,
        ),
        _connectionJson(
          id: 'c-old',
          state: 'WITHDRAWN',
          otherFamilyEn: 'Old Family',
        ),
      ]);
      // Tall enough for the whole page, so every row can be measured at once.
      tester.view.physicalSize = const Size(400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, FamilyGroupScreen(api: s.api));
      final positions = {
        for (final id in [
          'family-connection-c-open',
          'family-connection-c-wait',
          'family-connect-earlier-toggle',
          'family-connect-ask',
          'family-connect-have-code',
        ])
          id: tester.getTopLeft(key(id)).dy,
      };
      expect(
        positions['family-connection-c-open']!,
        lessThan(positions['family-connect-earlier-toggle']!),
      );
      expect(
        positions['family-connection-c-wait']!,
        lessThan(positions['family-connect-earlier-toggle']!),
      );
      expect(
        positions['family-connect-earlier-toggle']!,
        lessThan(positions['family-connect-ask']!),
      );
      expect(
        positions['family-connect-ask']!,
        lessThan(positions['family-connect-have-code']!),
      );
    });

    testWidgets('connections needing this person stand above admins (points 3 & 6)',
        (tester) async {
      final s = _ConnectServer(connections: [
        _connectionJson(
          id: 'c-confirm',
          state: 'WAITING_CONFIRMATION',
          otherFamilyEn: null,
          canConfirm: true,
        ),
        _connectionJson(
          id: 'c-object-wait',
          state: 'WAITING_PERIOD',
          otherFamilyEn: 'Shrestha Family',
          opensAt: '2027-01-03T06:00:00.000Z',
          canObject: true,
        ),
        _connectionJson(
          id: 'c-obj',
          state: 'OBJECTED',
          otherFamilyEn: 'Rai Family',
          objectedByOtherSide: true,
        ),
        _connectionJson(
          id: 'c-open',
          state: 'OPEN',
          otherFamilyEn: 'Gurung Family',
        ),
      ]);
      await show(tester, FamilyGroupScreen(api: s.api));
      expect(key('family-connect-needs-answer'), findsOneWidget);
      expect(find.text('Needs your answer'), findsOneWidget);
      expect(find.text('Your check'), findsOneWidget);
      expect(find.text('Opening soon'), findsOneWidget);
      expect(find.text('Objected'), findsOneWidget);

      final needsTop = tester.getTopLeft(key('family-connect-needs-answer')).dy;
      final adminsTop = tester.getTopLeft(find.text('Admins')).dy;
      expect(needsTop, lessThan(adminsTop));

      for (final id in ['c-confirm', 'c-object-wait', 'c-obj']) {
        expect(
          find.descendant(
            of: key('family-connect-needs-answer'),
            matching: key('family-connection-$id'),
          ),
          findsOneWidget,
        );
      }
      // OPEN connection stays below Admins, not in Needs your answer.
      expect(
        find.descendant(
          of: key('family-connect-needs-answer'),
          matching: key('family-connection-c-open'),
        ),
        findsNothing,
      );
    });

    testWidgets('profile row uses new plain name and subtitle (point 6)', (tester) async {
      final s = _ConnectServer();
      await show(tester, MemberAccountScreen(api: s.api));
      expect(find.text('My family'), findsOneWidget);
      expect(find.text('Name, admins, connected families'), findsOneWidget);
      expect(find.text('Family name and admins'), findsNothing);
    });

    testWidgets('no family offers start page instead of add spouse (point 1)',
        (tester) async {
      final s = _ConnectServer()..families = [];
      s.onRequest = (req) {
        if (req.url.path == '/families/mine') {
          return jsonResponse({'families': [], 'canStartFamily': true});
        }
        return null;
      };
      await show(tester, FamilyGroupScreen(api: s.api));
      expect(key('connect-no-family'), findsOneWidget);
      expect(
        find.text(
          'Before using this code, join your family or start a new family first.',
        ),
        findsOneWidget,
      );
      expect(key('connect-add-spouse'), findsNothing);
      await press(tester, key('connect-go-start'));
      expect(find.byType(StartChoiceScreen), findsOneWidget);
    });
  });

  group('Ask & Code pages', () {
    testWidgets('explains scope with no family list, creates code, shares/copies, hides from screen reader and never stores',
        (tester) async {
      String? copied;
      Map<dynamic, dynamic>? shared;
      final messenger = TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(inviteShareChannel, (call) async {
        if (call.method == 'shareText') {
          shared = call.arguments as Map<dynamic, dynamic>;
          return true;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(inviteShareChannel, null);
      });

      final s = _ConnectServer();
      final semHandle = tester.ensureSemantics();
      await show(
        tester,
        ConnectAskScreen(api: s.api, activeFamily: Family.fromJson(family())),
      );
      expect(find.text('The spouse'), findsOneWidget);
      expect(find.text("The spouse's parents"), findsOneWidget);
      expect(find.text("The spouse's brothers and sisters"), findsOneWidget);
      expect(find.text('Anyone under 18 stays hidden.'), findsOneWidget);
      expect(
        find.text('Posts, events, chats, and other relatives are never shared.'),
        findsOneWidget,
      );
      // Point 1 + 8 joined precondition line.
      expect(key('connect-ask-precondition'), findsOneWidget);
      expect(
        find.text(
          "Your spouse must already be in this family's tree as your spouse, and they need the app and a family of their own to answer.",
        ),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);

      await press(tester, key('connect-make-code'));
      expect(key('connect-qr-picture'), findsOneWidget);
      expect(
        find.text('Give it only to your spouse. It works once, for 3 days.'),
        findsOneWidget,
      );
      expect(
        find.text('This code is shown only now. It is not saved anywhere.'),
        findsOneWidget,
      );

      // Share is the main button, Copy is secondary (point 2).
      expect(
        tester.widget(key('connect-share-code')),
        isA<FilledButton>(),
      );
      final shareTop = tester.getTopLeft(key('connect-share-code')).dy;
      final copyTop = tester.getTopLeft(key('connect-copy-code')).dy;
      expect(shareTop, lessThan(copyTop));
      expect(
        find.descendant(
          of: key('connect-copy-code'),
          matching: find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.copy),
        ),
        findsOneWidget,
      );
      // Grouped code text instead of one long unbroken 43-char string.
      expect(find.text(_testCode), findsNothing);
      expect(find.text('AbCd'), findsOneWidget);

      // Screen reader must not read the 43 characters out.
      final semantics = tester.getSemantics(key('connect-code-text'));
      expect(semantics.label, isNot(contains(_testCode)));
      expect(semantics.label, contains('One-time code'));

      // Leaving before copying or sharing asks first (point 2).
      await tester.ensureVisible(key('connect-code-done'));
      await press(tester, key('connect-code-done'));
      expect(find.text('Did you copy or share the code?'), findsOneWidget);
      await press(tester, find.text('Stay here'));
      expect(key('connect-qr-picture'), findsOneWidget);

      // Share sends warning + code through inviteShareChannel.
      await tester.ensureVisible(key('connect-share-code'));
      await press(tester, key('connect-share-code'));
      expect(shared?['text'], contains('Only for you; do not pass it on.'));
      expect(shared?['text'], contains(_testCode));

      await tester.ensureVisible(key('connect-copy-code'));
      await press(tester, key('connect-copy-code'));
      expect(copied, _testCode);

      // Code is never saved in lastSeen.
      expect(await s.api.lastSeen.get('/family-connections'), isNull);
      semHandle.dispose();

      // Leaves the screen immediately when session changes.
      final other = base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-2'})));
      s.api.setAuthToken('x.$other.y');
      await tester.pumpAndSettle();
      expect(find.text('AbCd'), findsNothing);
      expect(key('connect-qr-picture'), findsNothing);
      expect(find.text('Your sign-in changed.'), findsOneWidget);
    });

    testWidgets('after sharing, leaving code page does not ask again; failed share still asks (point 2)',
        (tester) async {
      var failShare = true;
      final messenger = TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(inviteShareChannel, (call) async {
        if (failShare) throw PlatformException(code: 'FAILED');
        return true;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(inviteShareChannel, null));

      final s = _ConnectServer();
      await show(
        tester,
        Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute<void>(
                    builder: (_) => ConnectAskScreen(
                      api: s.api,
                      activeFamily: Family.fromJson(family()),
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await press(tester, find.text('Open'));
      await press(tester, key('connect-make-code'));
      await tester.ensureVisible(key('connect-share-code'));
      await press(tester, key('connect-share-code'));
      await tester.ensureVisible(key('connect-code-done'));
      await press(tester, key('connect-code-done'));
      expect(find.text('Did you copy or share the code?'), findsOneWidget);
      await press(tester, find.text('Stay here'));

      failShare = false;
      await tester.ensureVisible(key('connect-share-code'));
      await press(tester, key('connect-share-code'));
      await tester.ensureVisible(key('connect-code-done'));
      await press(tester, key('connect-code-done'));
      expect(find.text('Did you copy or share the code?'), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('lost answer on make code shows Check My family and locks main button (point 13)',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) => req.url.path == '/family-connections' &&
              req.method == 'POST'
          ? throw http.ClientException('lost')
          : null;
      await show(
        tester,
        ConnectAskScreen(api: s.api, activeFamily: Family.fromJson(family())),
      );
      await press(tester, key('connect-make-code'));
      expect(key('connect-check-my-family'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(key('connect-make-code')).onPressed,
        isNull,
      );
    });

    testWidgets('CONNECT_NO_MARRIAGE explains, passes personName, clears stale error on return (point 8)',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) => req.url.path == '/family-connections' &&
              req.method == 'POST'
          ? jsonResponse(
              {'errorCode': 'CONNECT_NO_MARRIAGE', 'message': 'Raw server'},
              409,
            )
          : null;
      await show(
        tester,
        ConnectAskScreen(
          api: s.api,
          activeFamily: Family.fromJson(family(admins: const [])),
        ),
      );
      await press(tester, key('connect-make-code'));
      expect(key('connect-no-marriage'), findsOneWidget);
      expect(find.textContaining('Raw server'), findsNothing);
      await tester.ensureVisible(key('connect-add-spouse'));
      await press(tester, key('connect-add-spouse'));
      // Profile was fetched so personName can be passed even when personId is set.
      expect(
        s.requests.where((r) => r.$2 == '/profile/me'),
        isNotEmpty,
      );
      // showAddRelative sheet locked to ADD_SPOUSE opens directly asking if on app.
      expect(find.byType(BottomSheet), findsOneWidget);
      // Dismiss bottom sheet: stale error clears and neutral note appears.
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(key('connect-no-marriage'), findsNothing);
      expect(key('connect-returned-add-spouse'), findsOneWidget);
    });

    testWidgets('CONNECT_CHOOSE_FAMILY lets caller pick one of their own families',
        (tester) async {
      final s = _ConnectServer();
      s.families = [
        family(en: 'First Family'),
        {...family(en: 'Second Family'), 'familyId': 'family-2', 'isActive': false},
      ];
      var attempt = 0;
      s.onRequest = (req) {
        if (req.url.path == '/family-connections' && req.method == 'POST') {
          attempt++;
          if (attempt == 1) {
            return jsonResponse(
              {'errorCode': 'CONNECT_CHOOSE_FAMILY', 'message': 'Raw'},
              400,
            );
          }
        }
        return null;
      };
      await show(tester, ConnectAskScreen(api: s.api));
      await press(tester, key('connect-make-code'));
      expect(key('connect-family-choice-family-2'), findsOneWidget);
      await tester.ensureVisible(key('connect-family-choice-family-2'));
      await press(tester, key('connect-family-choice-family-2'));
      await tester.ensureVisible(key('connect-make-code'));
      await press(tester, key('connect-make-code'));
      expect(
        s.requests
            .where((r) => r.$1 == 'POST' && r.$2 == '/family-connections')
            .last
            .$3['familyId'],
        'family-2',
      );
      expect(key('connect-qr-picture'), findsOneWidget);
    });

    testWidgets('other refusals show plain sentences and no raw code',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) => req.url.path == '/family-connections' &&
              req.method == 'POST'
          ? jsonResponse(
              {'errorCode': 'CONNECT_TOO_MANY', 'message': 'Raw rate limit'},
              429,
            )
          : null;
      await show(tester, ConnectAskScreen(api: s.api));
      await press(tester, key('connect-make-code'));
      expect(
        find.text('Too many tries today. Try again tomorrow.'),
        findsOneWidget,
      );
      expect(find.textContaining('CONNECT_TOO_MANY'), findsNothing);
      expect(find.textContaining('Raw rate limit'), findsNothing);
    });
  });

  group('Answer page', () {
    testWidgets('rejects join QR code without calling server, accepts pasted connect code',
        (tester) async {
      final s = _ConnectServer();
      await show(
        tester,
        ConnectAnswerFlowScreen(
          api: s.api,
          activeFamily: Family.fromJson(family()),
        ),
      );
      await tester.enterText(
        key('connect-code-input'),
        'kashyapfamily://qr#$_testCode',
      );
      await press(tester, key('connect-code-look'));
      expect(key('connect-enter-error'), findsOneWidget);
      expect(
        s.requests.where((r) => r.$2 == '/family-connections/look'),
        isEmpty,
      );

      await tester.enterText(key('connect-code-input'), _testCode);
      await press(tester, key('connect-code-look'));
      expect(find.text('Tamang Family'), findsOneWidget);
      expect(
        find.text('Through the marriage of Lakpa Tamang and Pema Gurung'),
        findsOneWidget,
      );
      expect(find.text('Anyone under 18 stays hidden.'), findsOneWidget);
      // Never shows "has agreed" or "has an account" of the other partner.
      expect(find.textContaining('Agreed'), findsNothing);
      expect(find.textContaining('account'), findsNothing);
    });

    testWidgets('scanner rejects join QR and accepts connection QR',
        (tester) async {
      final s = _ConnectServer();
      ValueChanged<String>? emit;
      ConnectAnswerFlowScreen.testCamera = (onText, _) {
        emit = onText;
        return const ColoredBox(color: Colors.black);
      };
      await show(tester, ConnectAnswerFlowScreen(api: s.api));
      await press(tester, key('connect-code-scan'));
      emit!('kashyapfamily://qr#$_testCode');
      await tester.pumpAndSettle();
      expect(find.textContaining('not a family connection code'), findsOneWidget);
      expect(
        s.requests.where((r) => r.$2 == '/family-connections/look'),
        isEmpty,
      );

      await press(tester, key('connect-code-scan'));
      emit!(connectQrLink(_testCode));
      await tester.pumpAndSettle();
      expect(key('connect-preview-family'), findsOneWidget);
    });

    testWidgets('lost answer retries same Yes/No choice and double tap sends once',
        (tester) async {
      final s = _ConnectServer();
      var attempts = 0;
      s.onRequest = (req) {
        if (req.url.path == '/family-connections/answer') {
          attempts++;
          if (attempts == 1) throw http.ClientException('lost');
        }
        return null;
      };
      await show(tester, ConnectAnswerFlowScreen(api: s.api));
      await tester.enterText(key('connect-code-input'), _testCode);
      await press(tester, key('connect-code-look'));

      await tester.ensureVisible(key('connect-answer-no'));
      await tester.tap(key('connect-answer-no'));
      await tester.pump();
      // Opposite button is locked after a lost answer so Yes/No cannot flip.
      await tester.tap(key('connect-answer-yes'));
      await tester.pumpAndSettle();
      expect(key('connect-answer-retry'), findsOneWidget);
      await tester.ensureVisible(key('connect-answer-retry'));
      await press(tester, key('connect-answer-retry'));

      final answers = s.requests
          .where((r) => r.$2 == '/family-connections/answer')
          .toList();
      expect(answers, hasLength(2));
      expect(answers[0].$3['accept'], isFalse);
      expect(answers[1].$3['accept'], isFalse);
      expect(find.text('You said no.'), findsOneWidget);
    });

    testWidgets('Paste button reads clipboard only when pressed and extracts single code (point 9)',
        (tester) async {
      var clipboardReads = 0;
      String clipboardText = 'Here is my code: $_testCode\nOnly for you.';
      final messenger = TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          clipboardReads++;
          return {'text': clipboardText};
        }
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));

      final s = _ConnectServer();
      await show(
        tester,
        ConnectAnswerFlowScreen(
          api: s.api,
          activeFamily: Family.fromJson(family()),
        ),
      );
      // Never reads clipboard by itself on open.
      expect(clipboardReads, 0);

      // Two candidates -> friendly error, no server call.
      clipboardText =
          '$_testCode ZyXwVuTsRqPoNmLkJiHgFeDcBa9876543210_-zyxwv';
      await press(tester, key('connect-code-paste'));
      expect(clipboardReads, 1);
      expect(key('connect-enter-error'), findsOneWidget);
      expect(
        s.requests.where((r) => r.$2 == '/family-connections/look'),
        isEmpty,
      );

      // Single valid candidate inside WhatsApp text fills the input cleanly.
      clipboardText = 'Here is my code: $_testCode\nOnly for you.';
      await press(tester, key('connect-code-paste'));
      expect(clipboardReads, 2);
      expect(key('connect-enter-error'), findsNothing);
      final field = tester.widget<TextField>(key('connect-code-input'));
      expect(field.controller?.text, _testCode);

      await press(tester, key('connect-code-look'));
      expect(key('connect-preview-family'), findsOneWidget);
      // Preview back returns to enter step instead of popping (point 14).
      await press(tester, key('connect-answer-back'));
      expect(key('connect-code-input'), findsOneWidget);
      expect(field.controller?.text, _testCode);
    });

    testWidgets('CONNECT_NO_MARRIAGE on answer with no family leads to start page and keeps code in memory (point 1)',
        (tester) async {
      final s = _ConnectServer()..families = [];
      s.onRequest = (req) {
        if (req.url.path == '/families/mine') {
          return jsonResponse({'families': [], 'canStartFamily': true});
        }
        if (req.url.path == '/family-connections/answer') {
          return jsonResponse({'errorCode': 'CONNECT_NO_MARRIAGE'}, 409);
        }
        return null;
      };
      await show(tester, ConnectAnswerFlowScreen(api: s.api));
      await tester.enterText(key('connect-code-input'), _testCode);
      await press(tester, key('connect-code-look'));
      await tester.ensureVisible(key('connect-answer-yes'));
      await press(tester, key('connect-answer-yes'));
      expect(key('connect-no-family'), findsOneWidget);
      expect(key('connect-add-spouse'), findsNothing);
      await tester.ensureVisible(key('connect-go-start'));
      await press(tester, key('connect-go-start'));
      expect(find.byType(StartChoiceScreen), findsOneWidget);
      await press(tester, key('start-choice-later'));
      // Still on preview with code only in memory (not in lastSeen).
      expect(key('connect-preview-family'), findsOneWidget);
      expect(await s.api.lastSeen.get('/family-connections'), isNull);
    });

    testWidgets('CONNECT_NO_MARRIAGE on answer shows add spouse help',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) => req.url.path == '/family-connections/answer'
          ? jsonResponse({'errorCode': 'CONNECT_NO_MARRIAGE'}, 409)
          : null;
      await show(
        tester,
        ConnectAnswerFlowScreen(
          api: s.api,
          activeFamily: Family.fromJson(family()),
        ),
      );
      await tester.enterText(key('connect-code-input'), _testCode);
      await press(tester, key('connect-code-look'));
      await tester.ensureVisible(key('connect-answer-yes'));
      await press(tester, key('connect-answer-yes'));
      expect(key('connect-no-marriage'), findsOneWidget);
      expect(key('connect-add-spouse'), findsOneWidget);
    });
  });

  group('Detail states', () {
    testWidgets('WAITING_CONFIRMATION with canConfirm shows warning, equal buttons, double-tap guard',
        (tester) async {
      final s = _ConnectServer();
      final completer = Completer<http.Response?>();
      final seenBodies = <Map<String, dynamic>>[];
      s.onRequest = (req) {
        if (req.url.path.endsWith('/confirm')) {
          seenBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          if (completer.isCompleted) return null;
          throw http.ClientException('lost');
        }
        return null;
      };
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'WAITING_CONFIRMATION',
        otherFamilyEn: null,
        otherFamilyNe: null,
        answeredAt: '2026-12-21T06:00:00.000Z',
        expiresAt: '2026-12-24T06:00:00.000Z',
        canConfirm: true,
        otherSideSays: {
          'personNameEnglish': 'Pema Test',
          'familyNameEnglish': 'Gurung Test',
        },
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      // Duplicate header sentence is suppressed when asking "Is this your spouse?" (point 10).
      expect(key('connect-detail-sentence'), findsNothing);
      expect(find.text('Is this your spouse?'), findsOneWidget);
      expect(find.text('Pema Test'), findsOneWidget);
      expect(find.text('Gurung Test'), findsOneWidget);
      expect(find.text('Answered on 21 Dec 2026'), findsOneWidget);
      expect(find.text('Confirm by 24 Dec 2026'), findsOneWidget);
      expect(
        find.text(
          'This is what the other side wrote. If you are not sure, call them first.',
        ),
        findsOneWidget,
      );
      // Before OPEN, undo button says Cancel request (point 11).
      expect(find.text('Cancel request'), findsOneWidget);
      expect(find.text('Undo connection'), findsNothing);

      // Equal weight: both buttons have the same height and style class.
      final yesSize = tester.getSize(key('connect-confirm-yes'));
      final noSize = tester.getSize(key('connect-confirm-no'));
      expect(yesSize.height, noSize.height);

      // Lost answer locks opposite button and retries the same choice.
      await tester.tap(key('connect-confirm-yes'));
      await tester.pump();
      await tester.tap(key('connect-confirm-no'));
      await tester.pumpAndSettle();
      expect(seenBodies, hasLength(1));
      expect(seenBodies.single['same'], isTrue);
      completer.complete(null);
      await press(tester, key('connect-detail-retry'));
      expect(seenBodies, hasLength(2));
      expect(seenBodies.last['same'], isTrue);
      expect(find.textContaining('Opens on'), findsWidgets);
    });

    testWidgets('WAITING_CONFIRMATION without canConfirm waits for asker side',
        (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'WAITING_CONFIRMATION',
        otherFamilyEn: 'Tamang Family',
        canConfirm: false,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(key('connect-confirm-card'), findsNothing);
      expect(
        find.text('Waiting for Tamang Family to check who answered.'),
        findsWidgets,
      );
    });

    testWidgets('WAITING_ANSWER shows sent date and Make a new code dialog (point 14)',
        (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'WAITING_ANSWER',
        askedAt: '2026-12-20T06:00:00.000Z',
        expiresAt: '2026-12-23T06:00:00.000Z',
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(find.text('Sent on 20 Dec 2026'), findsOneWidget);
      await press(tester, key('connect-make-new-code'));
      expect(find.text('Make a new code?'), findsOneWidget);
      expect(
        find.text('If you make a new code, the old code will stop working.'),
        findsOneWidget,
      );
      await press(tester, find.text('Cancel'));
      expect(find.byType(ConnectAskScreen), findsNothing);
      await press(tester, key('connect-make-new-code'));
      await press(tester, key('connect-dialog-yes'));
      expect(find.byType(ConnectAskScreen), findsOneWidget);
    });

    testWidgets('WAITING_PERIOD shows scope reminder, auto-open line, equal Approve (asks first) and Object (points 4, 5, 11)',
        (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'WAITING_PERIOD',
        opensAt: '2027-01-03T06:00:00.000Z',
        canApprove: true,
        canObject: true,
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(find.text('Opens on 3 Jan 2027'), findsOneWidget);
      expect(
        find.text('It opens by itself after this date.'),
        findsOneWidget,
      );
      expect(
        find.text('An admin of either family can object until then.'),
        findsOneWidget,
      );
      // Reminder of who will be seen (point 4).
      expect(find.byType(ConnectScopeCard), findsOneWidget);
      expect(find.text('Only these people will be seen'), findsOneWidget);
      // Equal weight for Approve early and Object (same secondary style and height).
      final approveBtn = tester.widget<FilledButton>(key('connect-approve'));
      final objectBtn = tester.widget<FilledButton>(key('connect-object'));
      expect(
        approveBtn.style?.backgroundColor?.resolve({}),
        objectBtn.style?.backgroundColor?.resolve({}),
      );
      expect(
        tester.getSize(key('connect-approve')).height,
        tester.getSize(key('connect-object')).height,
      );
      // Before OPEN, cancel button says Cancel request (point 11).
      expect(find.text('Cancel request'), findsOneWidget);

      // Object asks once more before sending.
      await tester.ensureVisible(key('connect-object'));
      await press(tester, key('connect-object'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await press(tester, find.text('Cancel'));
      expect(s.requests.where((r) => r.$2.endsWith('/object')), isEmpty);

      await tester.ensureVisible(key('connect-object'));
      await press(tester, key('connect-object'));
      await press(tester, key('connect-dialog-yes'));
      expect(s.requests.where((r) => r.$2.endsWith('/object')), hasLength(1));
      expect(find.text('Your family objected.'), findsWidgets);

      // Withdraw objection returns to WAITING_PERIOD, then Approve asks first.
      await tester.ensureVisible(key('connect-withdraw-objection'));
      await press(tester, key('connect-withdraw-objection'));
      expect(
        s.requests.where((r) => r.$2.endsWith('/withdraw-objection')),
        hasLength(1),
      );
      await tester.ensureVisible(key('connect-approve'));
      await press(tester, key('connect-approve'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Open early before 7 days?'), findsOneWidget);
      await press(tester, find.text('Cancel'));
      expect(s.requests.where((r) => r.$2.endsWith('/approve')), isEmpty);

      await tester.ensureVisible(key('connect-approve'));
      await press(tester, key('connect-approve'));
      await press(tester, key('connect-dialog-yes'));
      expect(s.requests.where((r) => r.$2.endsWith('/approve')), hasLength(1));
    });

    testWidgets('lost answer on WAITING_PERIOD locks Approve, Object, and Cancel request (point 13)',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) {
        if (req.url.path.endsWith('/approve')) {
          throw http.ClientException('lost');
        }
        return null;
      };
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'WAITING_PERIOD',
        opensAt: '2027-01-03T06:00:00.000Z',
        canApprove: true,
        canObject: true,
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      await tester.ensureVisible(key('connect-approve'));
      await press(tester, key('connect-approve'));
      await press(tester, key('connect-dialog-yes'));
      expect(key('connect-detail-retry'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(key('connect-approve')).onPressed,
        isNull,
      );
      expect(
        tester.widget<FilledButton>(key('connect-object')).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(key('connect-undo')).onPressed,
        isNull,
      );
    });

    testWidgets('lost answer on OBJECTED locks Withdraw, Object, and Cancel request (point 13)',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) {
        if (req.url.path.endsWith('/withdraw-objection')) {
          throw http.ClientException('lost');
        }
        return null;
      };
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'OBJECTED',
        objectedByMySide: true,
        canWithdrawObjection: true,
        canObject: true,
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      await tester.ensureVisible(key('connect-withdraw-objection'));
      await press(tester, key('connect-withdraw-objection'));
      expect(key('connect-detail-retry'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(key('connect-withdraw-objection')).onPressed,
        isNull,
      );
      expect(
        tester.widget<FilledButton>(key('connect-object')).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(key('connect-undo')).onPressed,
        isNull,
      );
    });

    testWidgets('OBJECTED shows which side objected', (tester) async {
      final s = _ConnectServer();
      final other = FamilyConnection.fromJson(_connectionJson(
        state: 'OBJECTED',
        objectedByOtherSide: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: other));
      expect(find.text('The other family objected.'), findsWidgets);
    });

    testWidgets('OPEN lists neutral relation labels and opens PersonDetailScreen',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) => req.url.path == '/genealogy/people/p-parent'
          ? jsonResponse({
              'id': 'p-parent',
              'primaryNameEnglish': 'Dawa Parent',
              'gender': 'MALE',
              'livingStatus': 'LIVING',
              'fromConnectedFamily': true,
              'names': [],
              'parents': [],
              'spouses': [],
              'children': [],
            })
          : null;
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'OPEN',
        canUndo: true,
        people: [
          {
            'personId': 'p-spouse',
            'nameNepali': 'पेमा गुरुङ',
            'nameEnglish': 'Pema Gurung',
            'relation': 'SPOUSE',
          },
          {
            'personId': 'p-parent',
            'nameNepali': 'दावा गुरुङ',
            'nameEnglish': 'Dawa Parent',
            'relation': 'PARENT',
          },
          {
            'personId': 'p-sib',
            'nameNepali': 'मिङ्मा गुरुङ',
            'nameEnglish': 'Mingma Gurung',
            'relation': 'SIBLING',
          },
        ],
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(find.text('Spouse'), findsOneWidget);
      expect(find.text('Parent'), findsOneWidget);
      expect(find.text('Brother or sister'), findsOneWidget);
      expect(
        find.text(
          'Someone missing? Anyone under 18 or kept private stays hidden. So may a brother or sister whose birth year is not recorded.',
        ),
        findsOneWidget,
      );

      await press(tester, key('connect-person-p-parent'));
      expect(find.byType(PersonDetailScreen), findsOneWidget);
      expect(find.text('From a connected family'), findsOneWidget);
      expect(find.text('No family added yet.'), findsNothing);
      expect(key('person-add-relative'), findsNothing);
      expect(key('person-action-message'), findsNothing);
      expect(key('person-action-invite'), findsNothing);
      expect(key('person-action-relationship'), findsNothing);
      expect(key('person-action-memorial'), findsNothing);
      expect(key('person-action-tree'), findsOneWidget);
    });

    testWidgets('OPEN with empty list shows plain sentence and hidden-people note',
        (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'OPEN',
        people: const [],
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(find.text('No people are shown here right now.'), findsOneWidget);
      expect(
        find.text(
          'Someone missing? Anyone under 18 or kept private stays hidden. So may a brother or sister whose birth year is not recorded.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('cancelling before it opened does not say anybody was seen',
        (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(
          _connectionJson(state: 'WAITING_ANSWER', canUndo: true));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      await press(tester, key('connect-undo'));
      expect(
          find.text(
              'Nothing has been seen yet. Both families stay as they are.'),
          findsOneWidget);
      expect(find.textContaining('stop seeing'), findsNothing);
    });

    testWidgets('Disconnect families on OPEN asks once with required warning (point 11)',
        (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'OPEN',
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(find.text('Disconnect families'), findsOneWidget);
      await press(tester, key('connect-undo'));
      expect(find.text('Disconnect these families?'), findsOneWidget);
      expect(
        find.text(
          'Both sides will stop seeing each other at once. Both families stay as they are.',
        ),
        findsOneWidget,
      );
      await press(tester, find.text('Cancel'));
      expect(s.requests.where((r) => r.$2.endsWith('/undo')), isEmpty);
      await press(tester, key('connect-undo'));
      await press(tester, key('connect-dialog-yes'));
      expect(s.requests.where((r) => r.$2.endsWith('/undo')), hasLength(1));
      expect(find.text('This connection was undone.'), findsOneWidget);
    });

    for (final (state, sentence) in [
      ('EXPIRED', 'This request ran out of time.'),
      ('DECLINED', 'This request was turned down.'),
      ('WITHDRAWN', 'This request was cancelled.'),
      ('UNDONE', 'This connection was undone.'),
    ]) {
      testWidgets('$state shows plain sentence and Ask again', (tester) async {
        final s = _ConnectServer();
        final conn = FamilyConnection.fromJson(_connectionJson(state: state));
        await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
        expect(find.text(sentence), findsOneWidget);
        expect(key('connect-ask-again'), findsOneWidget);
        await press(tester, key('connect-ask-again'));
        expect(find.byType(ConnectAskScreen), findsOneWidget);
      });
    }
  });

  group('fromConnectedFamily on search results', () {
    testWidgets('search shows quiet label and hides claim/relation UI',
        (tester) async {
      final s = _ConnectServer();
      s.onRequest = (req) {
        if (req.url.path == '/genealogy/search') {
          return jsonResponse({
            'items': [
              {
                'id': 'conn-p1',
                'primaryNameNepali': 'पेमा गुरुङ',
                'primaryNameEnglish': 'Pema Gurung',
                'gender': 'FEMALE',
                'livingStatus': 'LIVING',
                'isClaimed': false,
                'fromConnectedFamily': true,
              }
            ],
            'total': 1,
            'page': 1,
            'limit': 20,
            'hasMore': false,
          });
        }
        return null;
      };
      await show(
        tester,
        PersonSearchScreen(
          apiService: s.api,
          findFamilyOnOpen: true,
          canFindFamily: true,
        ),
      );
      await tester.enterText(key('family-search-query'), 'Pema');
      await tester.pumpAndSettle();
      expect(key('search-connected-conn-p1'), findsOneWidget);
      expect(find.text('From a connected family'), findsOneWidget);
      expect(key('search-relation-conn-p1'), findsNothing);
      expect(find.text('This is my record'), findsNothing);
    });
  });

  group('320px / 2x text in both languages', () {
    for (final lang in ['en', 'ne']) {
      testWidgets('confirm and waiting period pages fit cleanly ($lang)',
          (tester) async {
        final s = _ConnectServer();
        final confirm = FamilyConnection.fromJson(_connectionJson(
          state: 'WAITING_CONFIRMATION',
          answeredAt: '2026-12-21T06:00:00.000Z',
          expiresAt: '2026-12-23T06:00:00.000Z',
          canConfirm: true,
          otherSideSays: {
            'personNameEnglish': 'Pema Gurung',
            'personNameNepali': 'पेमा गुरुङ',
            'familyNameEnglish': 'Gurung Family',
            'familyNameNepali': 'गुरुङ परिवार',
          },
          canUndo: true,
        ));
        await pumpSmall(
          tester,
          ConnectDetailScreen(api: s.api, initial: confirm),
          language: lang,
          dark: false,
          width: 320,
          height: 640,
          scale: 2,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (lang == 'ne') {
          expect(find.textContaining('जवाफ आएको:'), findsOneWidget);
          expect(find.textContaining('पक्का गर्ने अन्तिम मिति:'), findsOneWidget);
        } else {
          expect(find.text('Answered on 21 Dec 2026'), findsOneWidget);
          expect(find.text('Confirm by 23 Dec 2026'), findsOneWidget);
        }

        final waiting = FamilyConnection.fromJson(_connectionJson(
          id: 'conn-waiting',
          state: 'WAITING_PERIOD',
          opensAt: '2027-01-03T06:00:00.000Z',
          canApprove: true,
          canObject: true,
          canUndo: true,
        ));
        await pumpSmall(
          tester,
          ConnectDetailScreen(api: s.api, initial: waiting),
          language: lang,
          dark: true,
          width: 320,
          height: 640,
          scale: 2,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (lang == 'ne') {
          expect(find.textContaining('मा खुल्छ'), findsWidgets);
          expect(find.text('यो मितिपछि आफैँ खुल्छ।'), findsOneWidget);
        } else {
          expect(find.text('Opens on 3 Jan 2027'), findsOneWidget);
          expect(
            find.text('It opens by itself after this date.'),
            findsOneWidget,
          );
        }
      });

      for (final dark in [false, true]) {
        testWidgets(
            'ask, answer preview, and open fit cleanly ($lang, ${dark ? "dark" : "light"})',
            (tester) async {
          final s = _ConnectServer();
          final ageNote = lang == 'ne'
              ? '१८ वर्षभन्दा कम उमेरका कोही पनि देखिँदैनन्।'
              : 'Anyone under 18 stays hidden.';
          final openNote = lang == 'ne'
              ? 'कोही नदेखिनुभएको हो? १८ वर्षभन्दा कम उमेरका वा गोप्य राखिएका व्यक्ति देखिँदैनन्। जन्म वर्ष नलेखिएका दाजुभाइ वा दिदीबहिनी पनि नदेखिन सक्नुहुन्छ।'
              : 'Someone missing? Anyone under 18 or kept private stays hidden. So may a brother or sister whose birth year is not recorded.';
          final emptyText = lang == 'ne'
              ? 'अहिले यहाँ देखाउने कोही छैन।'
              : 'No people are shown here right now.';

          await pumpSmall(
            tester,
            ConnectAskScreen(
              api: s.api,
              activeFamily: Family.fromJson(family()),
            ),
            language: lang,
            dark: dark,
            width: 320,
            height: 640,
            scale: 2,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text(ageNote), findsOneWidget);

          await pumpSmall(
            tester,
            ConnectAnswerFlowScreen(
              api: s.api,
              activeFamily: Family.fromJson(family()),
            ),
            language: lang,
            dark: dark,
            width: 320,
            height: 640,
            scale: 2,
          );
          await tester.pumpAndSettle();
          await tester.enterText(key('connect-code-input'), _testCode);
          await press(tester, key('connect-code-look'));
          expect(tester.takeException(), isNull);
          expect(find.text(ageNote), findsOneWidget);

          final openEmpty = FamilyConnection.fromJson(_connectionJson(
            id: 'conn-open-empty',
            state: 'OPEN',
            people: const [],
          ));
          await pumpSmall(
            tester,
            ConnectDetailScreen(api: s.api, initial: openEmpty),
            language: lang,
            dark: dark,
            width: 320,
            height: 640,
            scale: 2,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text(emptyText), findsOneWidget);
          expect(find.text(openNote), findsOneWidget);
          expect(find.text(lang == 'ne' ? 'जोडिएको' : 'Connected'), findsOneWidget);
        });
      }
    }

    testWidgets('Nepali share text, Needs your answer, and profile row wording match decisions',
        (tester) async {
      Map<dynamic, dynamic>? shared;
      final messenger = TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(inviteShareChannel, (call) async {
        if (call.method == 'shareText') {
          shared = call.arguments as Map<dynamic, dynamic>;
          return true;
        }
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(inviteShareChannel, null));

      final s = _ConnectServer(connections: [
        _connectionJson(
          id: 'c-ne',
          state: 'WAITING_CONFIRMATION',
          canConfirm: true,
        ),
      ]);
      await pumpSmall(
        tester,
        MemberAccountScreen(api: s.api),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('मेरो परिवार'), findsOneWidget);
      expect(find.text('नाम, व्यवस्थापक, जोडिएका परिवार'), findsOneWidget);

      await pumpSmall(
        tester,
        FamilyGroupScreen(api: s.api),
        language: 'ne',
        dark: false,
        width: 320,
        height: 640,
        scale: 2,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('तपाईंको जवाफ चाहिएको'), findsOneWidget);

      await pumpSmall(
        tester,
        ConnectAskScreen(api: s.api, activeFamily: Family.fromJson(family())),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      await press(tester, key('connect-make-code'));
      await tester.ensureVisible(key('connect-share-code'));
      await press(tester, key('connect-share-code'));
      expect(shared?['text'], contains('तपाईंको लागि मात्र; अरूलाई नपठाउनुहोला।'));
      expect(shared?['text'], contains(_testCode));

      await pumpSmall(
        tester,
        ConnectDetailScreen(
          api: s.api,
          initial: FamilyConnection.fromJson(_connectionJson(
            state: 'OPEN',
            canUndo: true,
          )),
        ),
        language: 'ne',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('परिवारको सम्बन्ध हटाउनुहोस्'), findsOneWidget);
    });
  });
}
