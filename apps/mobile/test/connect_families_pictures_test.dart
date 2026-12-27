import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/connect/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_ask_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_connections.dart';

import 'join_29_test.dart' show key;
import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server, press;
import 'support/pictures.dart';

const _code = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcde';

Server _makeServer({bool openPerson = false}) {
  final server = Server();
  server.on = (request) {
    final path = request.url.path;
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (path == '/capabilities') {
      return jsonResponse({
        'familyCodes': true,
        'relativeInvites': true,
        'familiesStart': true,
        'familiesConnect': true,
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'families': [
          family(
            ne: 'तामाङ परिवार',
            en: 'Tamang Family',
            place: 'Lamjung',
            members: 3,
            people: 12,
          ),
        ],
        'canStartFamily': false,
      });
    }
    if (path.startsWith('/families/')) {
      return jsonResponse(
        family(
          ne: 'तामाङ परिवार',
          en: 'Tamang Family',
          place: 'Lamjung',
          members: 3,
          people: 12,
        ),
      );
    }
    if (path == '/family-connections' && request.method == 'GET') {
      return jsonResponse({
        'connections': [
          {
            'connectionId': 'c-1',
            'state': 'WAITING_CONFIRMATION',
            'familyId': 'family-1',
            'otherFamilyNameNepali': null,
            'otherFamilyNameEnglish': null,
            'personId': 'me',
            'personNameNepali': 'लाक्पा तामाङ',
            'personNameEnglish': 'Lakpa Tamang',
            'spouseId': 'sp-1',
            'spouseNameNepali': 'पेमा गुरुङ',
            'spouseNameEnglish': 'Pema Gurung',
            'askedAt': '2026-12-20T06:00:00.000Z',
            'expiresAt': '2026-12-23T06:00:00.000Z',
            'answeredAt': '2026-12-21T06:00:00.000Z',
            'opensAt': null,
            'endedAt': null,
            'objectedByMySide': false,
            'objectedByOtherSide': false,
            'approvedByMySide': false,
            'approvedByOtherSide': false,
            'canConfirm': true,
            'otherSideSays': {
              'personNameNepali': 'पेमा गुरुङ',
              'personNameEnglish': 'Pema Gurung',
              'familyNameNepali': 'गुरुङ परिवार',
              'familyNameEnglish': 'Gurung Family',
            },
            'canObject': false,
            'canWithdrawObjection': false,
            'canApprove': false,
            'canUndo': true,
            'people': [],
          },
          {
            'connectionId': 'c-2',
            'state': 'OPEN',
            'familyId': 'family-1',
            'otherFamilyNameNepali': 'गुरुङ परिवार',
            'otherFamilyNameEnglish': 'Gurung Family',
            'personId': 'me',
            'personNameNepali': 'लाक्पा तामाङ',
            'personNameEnglish': 'Lakpa Tamang',
            'spouseId': 'sp-1',
            'spouseNameNepali': 'पेमा गुरुङ',
            'spouseNameEnglish': 'Pema Gurung',
            'askedAt': '2026-12-10T06:00:00.000Z',
            'expiresAt': '2026-12-13T06:00:00.000Z',
            'answeredAt': '2026-12-11T06:00:00.000Z',
            'opensAt': '2026-12-18T06:00:00.000Z',
            'endedAt': null,
            'objectedByMySide': false,
            'objectedByOtherSide': false,
            'approvedByMySide': false,
            'approvedByOtherSide': false,
            'canConfirm': false,
            'canObject': false,
            'canWithdrawObjection': false,
            'canApprove': false,
            'canUndo': true,
            'people': [],
          },
        ],
      });
    }
    if (path == '/family-connections' && request.method == 'POST') {
      return jsonResponse({
        'connectionId': 'c-new',
        'code': _code,
        'expiresAt': '2026-12-30T06:00:00.000Z',
      }, 201);
    }
    if (path == '/family-connections/look') {
      return jsonResponse({
        'familyNameNepali': 'गुरुङ परिवार',
        'familyNameEnglish': 'Gurung Family',
        'personNameNepali': 'पेमा गुरुङ',
        'personNameEnglish': 'Pema Gurung',
        'spouseNameNepali': 'लाक्पा तामाङ',
        'spouseNameEnglish': 'Lakpa Tamang',
        'expiresAt': '2026-12-30T06:00:00.000Z',
      });
    }
    if (openPerson && path == '/genealogy/people/p-parent') {
      return jsonResponse({
        'id': 'p-parent',
        'primaryNameNepali': 'दावा गुरुङ',
        'primaryNameEnglish': 'Dawa Gurung',
        'gender': 'MALE',
        'livingStatus': 'LIVING',
        'fromConnectedFamily': true,
        'names': [],
        'parents': [],
        'spouses': [],
        'children': [],
      });
    }
    if (body.isNotEmpty) return null;
    return null;
  };
  return server;
}

FamilyConnection _sampleConn(String state, {bool canConfirm = false}) =>
    FamilyConnection.fromJson({
      'connectionId': 'c-$state',
      'state': state,
      'familyId': 'family-1',
      'otherFamilyNameNepali': canConfirm ? null : 'गुरुङ परिवार',
      'otherFamilyNameEnglish': canConfirm ? null : 'Gurung Family',
      'personId': 'me',
      'personNameNepali': 'लाक्पा तामाङ',
      'personNameEnglish': 'Lakpa Tamang',
      'spouseId': 'sp-1',
      'spouseNameNepali': 'पेमा गुरुङ',
      'spouseNameEnglish': 'Pema Gurung',
      'askedAt': '2026-12-20T06:00:00.000Z',
      'expiresAt': '2026-12-23T06:00:00.000Z',
      'answeredAt': '2026-12-21T06:00:00.000Z',
      'opensAt': '2027-01-03T06:00:00.000Z',
      'endedAt': null,
      'objectedByMySide': state == 'OBJECTED',
      'objectedByOtherSide': false,
      'approvedByMySide': false,
      'approvedByOtherSide': false,
      'canConfirm': canConfirm,
      if (canConfirm)
        'otherSideSays': {
          'personNameNepali': 'पेमा गुरुङ',
          'personNameEnglish': 'Pema Gurung',
          'familyNameNepali': 'गुरुङ परिवार',
          'familyNameEnglish': 'Gurung Family',
        },
      'canObject': state == 'WAITING_PERIOD',
      'canWithdrawObjection': state == 'OBJECTED',
      'canApprove': state == 'WAITING_PERIOD',
      'canUndo': state == 'WAITING_PERIOD' || state == 'OPEN' || canConfirm,
      'people': state == 'OPEN'
          ? [
              {
                'personId': 'p-spouse',
                'nameNepali': 'पेमा गुरुङ',
                'nameEnglish': 'Pema Gurung',
                'relation': 'SPOUSE',
              },
              {
                'personId': 'p-parent',
                'nameNepali': 'दावा गुरुङ',
                'nameEnglish': 'Dawa Gurung',
                'relation': 'PARENT',
              },
              {
                'personId': 'p-sib',
                'nameNepali': 'मिङ्मा गुरुङ',
                'nameEnglish': 'Mingma Gurung',
                'relation': 'SIBLING',
              },
            ]
          : [],
    });

void main() {
  setUpAll(loadFonts);

  final sizes = [
    (name: '', width: 390.0, height: 844.0, scale: 1.0),
    (name: '-small', width: 320.0, height: 640.0, scale: 2.0),
  ];

  final pages = <String,
      (Widget Function(), Future<void> Function(WidgetTester)?)>{
    'group-needs-answer': (
      () => FamilyGroupScreen(api: _makeServer().api()),
      (tester) async {
        await tester.drag(find.byType(ListView), const Offset(0, -180));
      }
    ),
    'group-connect': (
      () => FamilyGroupScreen(api: _makeServer().api()),
      (tester) async {
        await tester.drag(find.byType(ListView), const Offset(0, -1200));
      }
    ),
    'ask': (
      () => ConnectAskScreen(
            api: _makeServer().api(),
            activeFamily: Family.fromJson(family()),
          ),
      (tester) async {
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -600),
        );
      }
    ),
    'code': (
      () => ConnectAskScreen(
            api: _makeServer().api(),
            activeFamily: Family.fromJson(family()),
          ),
      (tester) async {
        await press(tester, key('connect-make-code'));
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -280),
        );
      }
    ),
    'answer-enter': (
      () => ConnectAnswerFlowScreen(
            api: _makeServer().api(),
            activeFamily: Family.fromJson(family()),
          ),
      null
    ),
    'answer-preview': (
      () => ConnectAnswerFlowScreen(
            api: _makeServer().api(),
            activeFamily: Family.fromJson(family()),
          ),
      (tester) async {
        await tester.enterText(key('connect-code-input'), _code);
        await press(tester, key('connect-code-look'));
      }
    ),
    'confirm': (
      () => ConnectDetailScreen(
            api: _makeServer().api(),
            initial: _sampleConn('WAITING_CONFIRMATION', canConfirm: true),
          ),
      (tester) async {
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -240),
        );
      }
    ),
    'waiting': (
      () => ConnectDetailScreen(
            api: _makeServer().api(),
            initial: _sampleConn('WAITING_PERIOD'),
          ),
      (tester) async {
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -320),
        );
      }
    ),
    'waiting-answer': (
      () => ConnectDetailScreen(
            api: _makeServer().api(),
            initial: _sampleConn('WAITING_ANSWER'),
          ),
      (tester) async {
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -200),
        );
      }
    ),
    'open': (
      () => ConnectDetailScreen(
            api: _makeServer().api(),
            initial: _sampleConn('OPEN'),
          ),
      (tester) async {
        await tester.drag(
          find.byType(SingleChildScrollView),
          const Offset(0, -600),
        );
      }
    ),
    'no-family': (
      () {
        final server = _makeServer();
        final baseOn = server.on;
        server.on = (req) {
          if (req.url.path == '/families/mine') {
            return jsonResponse({'families': [], 'canStartFamily': true});
          }
          return baseOn?.call(req);
        };
        return FamilyGroupScreen(api: server.api());
      },
      null
    ),
    'person-connected': (
      () => PersonDetailScreen(
            personId: 'p-parent',
            apiService: _makeServer(openPerson: true).api(),
          ),
      null
    ),
  };

  for (final look in looks) {
    for (final size in sizes) {
      for (final MapEntry(key: name, value: page) in pages.entries) {
        testWidgets('$name ${look.name}${size.name}', (tester) async {
          await pumpSmall(
            tester,
            page.$1(),
            language: look.language,
            dark: look.dark,
            width: size.width,
            height: size.height,
            scale: size.scale,
          );
          await tester.pumpAndSettle();
          await page.$2?.call(tester);
          await tester.pumpAndSettle();
          await picture(tester, '$name-${look.name}${size.name}');
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
