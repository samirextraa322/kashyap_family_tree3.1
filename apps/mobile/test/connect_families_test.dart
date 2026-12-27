import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/connect/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_ask_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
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
  setUpAll(loadFonts);

  tearDown(() {
    ConnectAnswerFlowScreen.testCamera = null;
  });

  group('QR prefix separation', () {
    test('connect QR and join QR are strictly isolated', () {
      final connectLink = connectQrLink(_testCode);
      expect(connectLink, 'kashyapfamily://connect#$_testCode');
      expect(qrTokenIn(connectLink), isNull);
      expect(connectCodeFromQr(connectLink), _testCode);
      expect(connectCodeFromQr('kashyapfamily://qr#$_testCode'), isNull);
      expect(connectCodeFromQr(_testCode), isNull);
      expect(connectCodeFromPaste('kashyapfamily://qr#$_testCode'), isNull);
      expect(connectCodeFromPaste('  $_testCode  '), _testCode);
      expect(connectCodeFromPaste(connectLink), _testCode);
      expect(connectCodeFromPaste('short'), isNull);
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
      expect(find.text('Connected.'), findsOneWidget);

      await tester.scrollUntilVisible(
        key('family-connection-c-open'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await press(tester, key('family-connection-c-open'));
      expect(find.byType(ConnectDetailScreen), findsOneWidget);
    });
  });

  group('Ask & Code pages', () {
    testWidgets('explains scope with no family list, creates code, hides from screen reader and never stores',
        (tester) async {
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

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

      // Screen reader must not read the 43 characters out.
      final semantics = tester.getSemantics(key('connect-code-text'));
      expect(semantics.label, isNot(contains(_testCode)));
      expect(semantics.label, contains('One-time code'));

      await press(tester, key('connect-copy-code'));
      expect(copied, _testCode);

      // Code is never saved in lastSeen.
      expect(await s.api.lastSeen.get('/family-connections'), isNull);
      semHandle.dispose();

      // Leaves the screen immediately when session changes.
      final other = base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-2'})));
      s.api.setAuthToken('x.$other.y');
      await tester.pumpAndSettle();
      expect(find.text(_testCode), findsNothing);
      expect(key('connect-qr-picture'), findsNothing);
      expect(find.text('Your sign-in changed.'), findsOneWidget);
    });

    testWidgets('CONNECT_NO_MARRIAGE explains and opens Add Spouse sheet',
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
        ConnectAskScreen(api: s.api, activeFamily: Family.fromJson(family())),
      );
      await press(tester, key('connect-make-code'));
      expect(key('connect-no-marriage'), findsOneWidget);
      expect(find.textContaining('Raw server'), findsNothing);
      await tester.ensureVisible(key('connect-add-spouse'));
      await press(tester, key('connect-add-spouse'));
      // showAddRelative sheet locked to ADD_SPOUSE opens directly asking if on app.
      expect(find.byType(BottomSheet), findsOneWidget);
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
        canConfirm: true,
        otherSideSays: {
          'personNameEnglish': 'Pema Test',
          'familyNameEnglish': 'Gurung Test',
        },
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      expect(find.text('Is this your spouse?'), findsOneWidget);
      expect(find.text('Pema Test'), findsOneWidget);
      expect(find.text('Gurung Test'), findsOneWidget);
      expect(
        find.text(
          'This is what the other side wrote. If you are not sure, call them first.',
        ),
        findsOneWidget,
      );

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

    testWidgets('WAITING_PERIOD shows date, admin Approve (no dialog) and Object (asks once)',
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
        find.text('An admin of either family can object until then.'),
        findsOneWidget,
      );

      // Object asks once more before sending.
      await press(tester, key('connect-object'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await press(tester, find.text('Cancel'));
      expect(s.requests.where((r) => r.$2.endsWith('/object')), isEmpty);

      await press(tester, key('connect-object'));
      await press(tester, key('connect-dialog-yes'));
      expect(s.requests.where((r) => r.$2.endsWith('/object')), hasLength(1));
      expect(find.text('Your family objected.'), findsWidgets);

      // Withdraw objection returns to WAITING_PERIOD, then Approve acts immediately.
      await press(tester, key('connect-withdraw-objection'));
      expect(
        s.requests.where((r) => r.$2.endsWith('/withdraw-objection')),
        hasLength(1),
      );
      await press(tester, key('connect-approve'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(s.requests.where((r) => r.$2.endsWith('/approve')), hasLength(1));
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
          'Someone missing? Anyone under 18 stays hidden, and a brother or sister may stay hidden until their own family adds a birth year.',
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
          'Someone missing? Anyone under 18 stays hidden, and a brother or sister may stay hidden until their own family adds a birth year.',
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
              'Nobody sees anything yet. Both families stay as they are.'),
          findsOneWidget);
      expect(find.textContaining('stop seeing'), findsNothing);
    });

    testWidgets('Undo asks once with required warning', (tester) async {
      final s = _ConnectServer();
      final conn = FamilyConnection.fromJson(_connectionJson(
        state: 'OPEN',
        canUndo: true,
      ));
      await show(tester, ConnectDetailScreen(api: s.api, initial: conn));
      await press(tester, key('connect-undo'));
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
        } else {
          expect(find.text('Opens on 3 Jan 2027'), findsOneWidget);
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
              ? 'कोही नदेखिनुभएको हो? १८ वर्षभन्दा कम उमेरका कोही पनि देखिँदैनन्, र दाजुभाइ वा दिदीबहिनीको आफ्नै परिवारले जन्म वर्ष नथप्दासम्म उहाँ नदेखिन सक्नुहुन्छ।'
              : 'Someone missing? Anyone under 18 stays hidden, and a brother or sister may stay hidden until their own family adds a birth year.';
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
  });
}
