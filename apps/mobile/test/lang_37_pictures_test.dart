import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_ask_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_name_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_photo_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/first_people_screen.dart';
import 'package:kashyap_mobile/screens/new_family/new_family_draft.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/start/start_family_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_connections.dart';
import 'package:kashyap_mobile/services/family_sending.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'join_29_test.dart' show key;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts;

const _outDir = String.fromEnvironment('LANG37_DIR');
const _captureKey = Key('lang37-capture');
const _code = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abcde';
const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';

const _modes = [
  (name: 'ne-light-1.0', dark: false, scale: 1.0),
  (name: 'ne-dark-1.0', dark: true, scale: 1.0),
  (name: 'ne-light-1.6', dark: false, scale: 1.6),
];

Map<String, dynamic> _familyJson({
  String ne = 'तामाङ परिवार',
  String? en = 'Tamang Family',
  String? place = 'लमजुङ',
  int members = 3,
  int people = 12,
  bool canEdit = true,
  bool canManageAdmins = true,
  String role = 'OWNER',
}) =>
    {
      'familyId': 'family-1',
      'nameNepali': ne,
      'nameEnglish': en,
      'originPlace': place,
      'role': role,
      'isActive': true,
      'personId': 'me',
      'memberCount': members,
      'peopleCount': people,
      'canEdit': canEdit,
      'canManageAdmins': canManageAdmins,
      'additionsCountAtOnce': false,
      'admins': [
        {
          'personId': 'me',
          'nameNepali': 'लाक्पा तामाङ',
          'nameEnglish': 'Lakpa Tamang',
          'role': 'OWNER',
        },
        {
          'personId': 'b',
          'nameNepali': 'दावा तामाङ',
          'nameEnglish': 'Dawa Tamang',
          'role': 'ADMIN',
        },
      ],
    };

Map<String, dynamic> _personJson(
  String id,
  String ne,
  String en, {
  String gender = 'MALE',
  String living = 'LIVING',
  String? birthDateBs,
  String? birthDateAd,
  List<Map<String, dynamic>> parents = const [],
  List<Map<String, dynamic>> spouses = const [],
  List<Map<String, dynamic>> children = const [],
}) =>
    {
      'id': id,
      'primaryNameNepali': ne,
      'primaryNameEnglish': en,
      'gender': gender,
      'livingStatus': living,
      if (birthDateBs != null) 'birthDateBs': birthDateBs,
      if (birthDateAd != null) 'birthDateAd': birthDateAd,
      'names': [
        {'language': 'ne', 'fullName': ne, 'isPrimary': true}
      ],
      'parents': parents,
      'spouses': spouses,
      'children': children,
    };

Map<String, dynamic> _rel(Map<String, dynamic> p) => {
      'id': 'link-${p['id']}',
      'personId': p['id'],
      'targetPersonId': p['id'],
      'parentType': 'BIOLOGICAL',
      'confidence': 'VERIFIED',
      'status': 'CURRENT',
      'person': p,
    };

GenealogyApiService _makeApi({
  bool noMarriage = false,
  bool duplicateOnSend = false,
  bool startRefused = false,
  bool startCreated = false,
}) {
  final drafts = MemoryFamilyDraftStore();
  final father = _personJson('f-1', 'कर्ण तामाङ', 'Karna Tamang',
      gender: 'MALE', living: 'LIVING');
  final mother = _personJson('m-1', 'माया तामाङ', 'Maya Tamang',
      gender: 'FEMALE', living: 'LIVING');
  final spouse = _personJson('sp-1', 'पेमा गुरुङ', 'Pema Gurung',
      gender: 'FEMALE', living: 'LIVING');
  final child = _personJson('c-1', 'किरण तामाङ', 'Kiran Tamang',
      gender: 'MALE', living: 'LIVING');

  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    familyDraftStore: drafts,
    client: MockClient((request) async {
      final path = request.url.path;
      final method = request.method;
      if (path == '/capabilities') {
        return jsonResponse({
          'familyCodes': true,
          'relativeInvites': true,
          'familiesStart': true,
          'familiesConnect': true,
        });
      }
      if (path == '/families/mine') {
        if (startRefused) {
          return jsonResponse({
            'families': [],
            'canStartFamily': false,
            'cannotStartReason': 'ADULT_AGE_NOT_KNOWN',
          });
        }
        return jsonResponse({
          'families': [_familyJson()],
          'canStartFamily': !startCreated,
        });
      }
      if (path == '/families' && method == 'POST') {
        return jsonResponse(_familyJson(), 201);
      }
      if (path.startsWith('/families/')) {
        return jsonResponse(_familyJson());
      }
      if (path == '/profile/me') {
        return jsonResponse({
          'id': 'u-1',
          'personId': 'me',
          'phoneNumber': '+9779800000001',
          'person': {
            ..._personJson('me', 'लाक्पा तामाङ', 'Lakpa Tamang',
                gender: 'MALE', birthDateBs: '2045-03-12'),
            'currentAddress': 'लमजुङ, नेपाल',
            'occupation': 'शिक्षक',
          },
          'personalProfile': {
            'fullName': 'लाक्पा तामाङ',
          },
        });
      }
      if (path == '/our-roots') {
        return jsonResponse({
          'vansha': {
            'personId': 'me',
            'gotra': 'कश्यप',
            'gotraConfirmed': true,
            'branchNameNepali': 'उत्तर शाखा',
            'branchNameEnglish': 'North Branch',
          },
        });
      }
      if (path == '/genealogy/people/me') {
        return jsonResponse(_personJson(
          'me',
          'लाक्पा तामाङ',
          'Lakpa Tamang',
          parents: [_rel(father), _rel(mother)],
          spouses: [_rel(spouse)],
          children: [_rel(child)],
        ));
      }
      if (path == '/genealogy/people/f-1') return jsonResponse(father);
      if (path == '/genealogy/people/m-1') return jsonResponse(mother);
      if (path == '/genealogy/people/sp-1') return jsonResponse(spouse);
      if (path == '/genealogy/people/c-1') return jsonResponse(child);
      if (path == '/change-requests/my-waiting') return jsonResponse([]);
      if (path == '/change-requests/waiting') return jsonResponse({'items': []});
      if (path == '/change-requests') return jsonResponse([]);
      if (path == '/change-requests/family-sending' && method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final people = body['people'] as List;
        return jsonResponse({
          'sendingId': body['sendingId'],
          'people': [
            for (var i = 0; i < people.length; i++)
              if (duplicateOnSend && i == 0)
                {
                  'key': people[i]['key'],
                  'status': 'DUPLICATE',
                  'candidates': [
                    {
                      'personId': 'dup-1',
                      'name': {'ne': 'हरि तामाङ', 'en': 'Hari Tamang'},
                      'birthYearBs': 2015,
                    }
                  ],
                }
              else
                {
                  'key': people[i]['key'],
                  'status': 'SENT',
                  'requestId': 'r-$i',
                  'confirmation': 'RELATIVE',
                }
          ],
        });
      }
      if (path == '/family-connections' && method == 'GET') {
        return jsonResponse({
          'connections': [
            _connJson('WAITING_CONFIRMATION', canConfirm: true),
            _connJson('OPEN'),
          ],
        });
      }
      if (path == '/family-connections' && method == 'POST') {
        if (noMarriage) {
          return jsonResponse({'errorCode': 'CONNECT_NO_MARRIAGE'}, 400);
        }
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
      if (path == '/family-connections/answer') {
        return jsonResponse({'connection': null});
      }
      return jsonResponse({'items': []});
    }),
  )..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Map<String, dynamic> _connJson(
  String state, {
  bool canConfirm = false,
  bool objectedByMySide = false,
  bool objectedByOtherSide = false,
  bool canApprove = false,
  bool canObject = false,
  bool canWithdraw = false,
  bool canUndo = true,
  bool approvedByOther = false,
}) =>
    {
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
      'endedAt': '2026-12-25T06:00:00.000Z',
      'objectedByMySide': objectedByMySide,
      'objectedByOtherSide': objectedByOtherSide,
      'approvedByMySide': false,
      'approvedByOtherSide': approvedByOther,
      'canConfirm': canConfirm,
      if (canConfirm)
        'otherSideSays': {
          'personNameNepali': 'पेमा गुरुङ',
          'personNameEnglish': 'Pema Gurung',
          'familyNameNepali': 'गुरुङ परिवार',
          'familyNameEnglish': 'Gurung Family',
        },
      'canObject': canObject,
      'canWithdrawObjection': canWithdraw,
      'canApprove': canApprove,
      'canUndo': canUndo,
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
    };

FamilyConnection _conn(
  String state, {
  bool canConfirm = false,
  bool objectedByMySide = false,
  bool objectedByOtherSide = false,
  bool canApprove = false,
  bool canObject = false,
  bool canWithdraw = false,
  bool canUndo = true,
  bool approvedByOther = false,
}) =>
    FamilyConnection.fromJson(_connJson(
      state,
      canConfirm: canConfirm,
      objectedByMySide: objectedByMySide,
      objectedByOtherSide: objectedByOtherSide,
      canApprove: canApprove,
      canObject: canObject,
      canWithdraw: canWithdraw,
      canUndo: canUndo,
      approvedByOther: approvedByOther,
    ));

Future<void> _pumpNe(
  WidgetTester tester,
  Widget home, {
  required bool dark,
  required double scale,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 740);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: const Locale('ne'),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: ReadingScope(child: child!),
        ),
        home: home,
      ),
    ),
  );
}

Future<void> _settle(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _snap(WidgetTester tester, String name) async {
  if (_outDir.isEmpty) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_outDir).create(recursive: true);
    await File('$_outDir/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await _settle(tester, ticks: 3);
  await tester.tap(finder);
  await _settle(tester);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
  });

  final screens = <String, (Widget Function(), Future<void> Function(WidgetTester)?)>{
    '01-start-choice': (
      () => StartChoiceScreen(
            onInvited: () {},
            onStartNew: () {},
            onLater: () {},
            onChangeLanguage: () {},
          ),
      null,
    ),
    '02-start-step1': (
      () => FamilyNameScreen(
            onContinue: (_) {},
            onSkip: () {},
            onBack: () {},
          ),
      null,
    ),
    '02b-start-step1-bottom': (
      () => FamilyNameScreen(
            initialName: 'तामाङ परिवार',
            onContinue: (_) {},
            onSkip: () {},
            onBack: () {},
          ),
      (t) async {
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -500));
      },
    ),
    '03-start-step2': (
      () => FamilyPhotoPlaceScreen(
            askPhoto: false,
            onContinue: (_, __) {},
            onSkip: () {},
            onBack: () {},
          ),
      null,
    ),
    '04-start-step3-empty': (
      () => FirstPeopleScreen(
            familyName: 'तामाङ परिवार',
            selfName: 'लाक्पा तामाङ',
            onSlot: (_) {},
            onFinish: (_) {},
            onBack: () {},
          ),
      null,
    ),
    '04b-start-step3-filled': (
      () => FirstPeopleScreen(
            familyName: 'तामाङ परिवार',
            selfName: 'लाक्पा तामाङ',
            initialPeople: const [
              DraftPerson(relation: DraftRelation.father, name: 'कर्ण तामाङ'),
              DraftPerson(relation: DraftRelation.mother, name: 'माया तामाङ'),
              DraftPerson(relation: DraftRelation.spouse, name: 'पेमा गुरुङ'),
              DraftPerson(relation: DraftRelation.child, name: 'किरण तामाङ'),
            ],
            onSlot: (_) {},
            onFinish: (_) {},
            onBack: () {},
          ),
      (t) async {
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -500));
      },
    ),
    '04c-start-refused': (
      () => StartFamilyScreen(api: _makeApi(startRefused: true)),
      null,
    ),
    '05a-close-family-form': (
      () => AddCloseFamilyScreen(api: _makeApi()),
      null,
    ),
    '05b-close-family-row-open': (
      () {
        final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          signInDraftStore: MemorySignInDraftStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          familyDraftStore: MemoryFamilyDraftStore(),
          client: MockClient((request) async {
            final path = request.url.path;
            if (path == '/capabilities') {
              return jsonResponse({'familiesStart': true});
            }
            if (path == '/profile/me') return jsonResponse({'personId': 'me'});
            if (path == '/genealogy/people/me') {
              return jsonResponse(_personJson('me', 'लाक्पा तामाङ', 'Lakpa Tamang'));
            }
            if (path == '/change-requests/my-waiting') return jsonResponse([]);
            if (path == '/families/mine') {
              return jsonResponse({'families': [_familyJson()], 'canStartFamily': false});
            }
            if (path.startsWith('/families/')) return jsonResponse(_familyJson());
            return jsonResponse({'items': []});
          }),
        )..setAuthToken(_token);
        addTearDown(api.dispose);
        return AddCloseFamilyScreen(api: api);
      },
      (t) async {
        await t.enterText(key('family-name-f'), 'कर्ण तामाङ');
        await _settle(t, ticks: 4);
        await _tap(t, key('family-more-f'));
        await _tap(t, key('family-living-f-LIVING'));
        await t.ensureVisible(key('family-born-f'));
      },
    ),
    '05c-close-family-check': (
      () {
        final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          signInDraftStore: MemorySignInDraftStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          familyDraftStore: MemoryFamilyDraftStore(),
          client: MockClient((request) async {
            final path = request.url.path;
            if (path == '/capabilities') {
              return jsonResponse({'familiesStart': true});
            }
            if (path == '/profile/me') return jsonResponse({'personId': 'me'});
            if (path == '/genealogy/people/me') {
              return jsonResponse(_personJson('me', 'लाक्पा तामाङ', 'Lakpa Tamang'));
            }
            if (path == '/change-requests/my-waiting') return jsonResponse([]);
            if (path == '/families/mine') {
              return jsonResponse({'families': [_familyJson()], 'canStartFamily': false});
            }
            if (path.startsWith('/families/')) return jsonResponse(_familyJson());
            if (path == '/change-requests/family-sending') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final people = body['people'] as List;
              return jsonResponse({
                'sendingId': body['sendingId'],
                'people': [
                  {
                    'key': people[0]['key'],
                    'status': 'SENT',
                    'requestId': 'r-1',
                    'confirmation': 'RELATIVE',
                  }
                ],
              });
            }
            return jsonResponse({'items': []});
          }),
        )..setAuthToken(_token);
        addTearDown(api.dispose);
        return AddCloseFamilyScreen(api: api);
      },
      (t) async {
        await t.enterText(key('family-name-f'), 'कर्ण तामाङ');
        await _settle(t, ticks: 3);
        await _tap(t, key('family-living-f-LIVING'));
        await _tap(t, key('family-check'));
      },
    ),
    '05d-close-family-done': (
      () {
        final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          signInDraftStore: MemorySignInDraftStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          familyDraftStore: MemoryFamilyDraftStore(),
          client: MockClient((request) async {
            final path = request.url.path;
            if (path == '/capabilities') {
              return jsonResponse({'familiesStart': true});
            }
            if (path == '/profile/me') return jsonResponse({'personId': 'me'});
            if (path == '/genealogy/people/me') {
              return jsonResponse(_personJson('me', 'लाक्पा तामाङ', 'Lakpa Tamang'));
            }
            if (path == '/change-requests/my-waiting') return jsonResponse([]);
            if (path == '/families/mine') {
              return jsonResponse({'families': [_familyJson()], 'canStartFamily': false});
            }
            if (path.startsWith('/families/')) return jsonResponse(_familyJson());
            if (path == '/change-requests/family-sending') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final people = body['people'] as List;
              return jsonResponse({
                'sendingId': body['sendingId'],
                'people': [
                  {
                    'key': people[0]['key'],
                    'status': 'SENT',
                    'requestId': 'r-1',
                    'confirmation': 'RELATIVE',
                  }
                ],
              });
            }
            return jsonResponse({'items': []});
          }),
        )..setAuthToken(_token);
        addTearDown(api.dispose);
        return AddCloseFamilyScreen(api: api);
      },
      (t) async {
        await t.enterText(key('family-name-f'), 'कर्ण तामाङ');
        await _settle(t, ticks: 3);
        await _tap(t, key('family-living-f-LIVING'));
        await _tap(t, key('family-check'));
        await _tap(t, key('family-send'));
      },
    ),
    '05e-close-family-duplicate': (
      () {
        final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          signInDraftStore: MemorySignInDraftStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          familyDraftStore: MemoryFamilyDraftStore(),
          client: MockClient((request) async {
            final path = request.url.path;
            if (path == '/capabilities') {
              return jsonResponse({'familiesStart': true});
            }
            if (path == '/profile/me') return jsonResponse({'personId': 'me'});
            if (path == '/genealogy/people/me') {
              return jsonResponse(_personJson('me', 'लाक्पा तामाङ', 'Lakpa Tamang'));
            }
            if (path == '/change-requests/my-waiting') return jsonResponse([]);
            if (path == '/families/mine') {
              return jsonResponse({'families': [_familyJson()], 'canStartFamily': false});
            }
            if (path.startsWith('/families/')) return jsonResponse(_familyJson());
            if (path == '/change-requests/family-sending') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final people = body['people'] as List;
              return jsonResponse({
                'sendingId': body['sendingId'],
                'people': [
                  {
                    'key': people[0]['key'],
                    'status': 'DUPLICATE',
                    'candidates': [
                      {
                        'personId': 'dup-1',
                        'name': {'ne': 'हरि तामाङ', 'en': 'Hari Tamang'},
                        'birthYearBs': 2015,
                      }
                    ],
                  }
                ],
              });
            }
            return jsonResponse({'items': []});
          }),
        )..setAuthToken(_token);
        addTearDown(api.dispose);
        return AddCloseFamilyScreen(api: api);
      },
      (t) async {
        await t.enterText(key('family-name-f'), 'हरि तामाङ');
        await _settle(t, ticks: 3);
        await _tap(t, key('family-living-f-LIVING'));
        await _tap(t, key('family-check'));
        await _tap(t, key('family-send'));
      },
    ),
    '06a-connect-ask-with-spouse': (
      () => ConnectAskScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '06b-connect-ask-bottom': (
      () => ConnectAskScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -800));
      },
    ),
    '06c-connect-ask-no-spouse': (
      () => ConnectAskScreen(
            api: _makeApi(noMarriage: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await _tap(t, key('connect-make-code'));
        await t.ensureVisible(key('connect-no-marriage'));
      },
    ),
    '06d-connect-ask-code': (
      () => ConnectAskScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await _tap(t, key('connect-make-code'));
      },
    ),
    '06e-connect-ask-code-bottom': (
      () => ConnectAskScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await _tap(t, key('connect-make-code'));
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -600));
      },
    ),
    '07a-connect-answer-entry': (
      () => ConnectAnswerFlowScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '07b-connect-answer-look': (
      () => ConnectAnswerFlowScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.enterText(key('connect-code-input'), _code);
        await _tap(t, key('connect-code-look'));
      },
    ),
    '07c-connect-answer-yesno': (
      () => ConnectAnswerFlowScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.enterText(key('connect-code-input'), _code);
        await _tap(t, key('connect-code-look'));
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -900));
      },
    ),
    '07d-connect-answer-declined': (
      () => ConnectAnswerFlowScreen(
            api: _makeApi(),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.enterText(key('connect-code-input'), _code);
        await _tap(t, key('connect-code-look'));
        await _tap(t, key('connect-answer-no'));
      },
    ),
    '08a-detail-waiting-answer': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('WAITING_ANSWER'),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '08b-detail-needs-confirm': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('WAITING_CONFIRMATION', canConfirm: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '08c-detail-needs-confirm-btns': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('WAITING_CONFIRMATION', canConfirm: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -600));
      },
    ),
    '08d-detail-objection': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('OBJECTED',
                objectedByMySide: true, canWithdraw: true, canUndo: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '08e-detail-approve': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('WAITING_PERIOD',
                canApprove: true, canObject: true, approvedByOther: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '08f-detail-approve-bottom': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('WAITING_PERIOD',
                canApprove: true, canObject: true, approvedByOther: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -600));
      },
    ),
    '08g-detail-open': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('OPEN', canUndo: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '08h-detail-open-bottom': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('OPEN', canUndo: true),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      (t) async {
        await t.drag(find.byType(SingleChildScrollView), const Offset(0, -600));
      },
    ),
    '08i-detail-undone': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('UNDONE', canUndo: false),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '08j-detail-declined': (
      () => ConnectDetailScreen(
            api: _makeApi(),
            initial: _conn('DECLINED', canUndo: false),
            activeFamily: Family.fromJson(_familyJson()),
          ),
      null,
    ),
    '09a-my-family-group': (
      () => FamilyGroupScreen(api: _makeApi()),
      null,
    ),
    '09b-my-family-group-bottom': (
      () => FamilyGroupScreen(api: _makeApi()),
      (t) async {
        await t.drag(find.byType(ListView), const Offset(0, -1400));
      },
    ),
    '10-my-relatives': (
      () => MyFamilyScreen(api: _makeApi()),
      null,
    ),
    '11a-profile-top': (
      () => MemberAccountScreen(api: _makeApi()),
      null,
    ),
    '11b-profile-bottom': (
      () => MemberAccountScreen(api: _makeApi()),
      (t) async {
        await t.drag(find.byType(ListView), const Offset(0, -1200));
      },
    ),
    '12a-slow-start-4s': (
      () => StartPage(onRetry: () {}),
      (t) async {
        await t.pump(const Duration(seconds: 4));
      },
    ),
    '12b-slow-start-12s': (
      () => StartPage(onRetry: () {}),
      (t) async {
        await t.pump(const Duration(seconds: 12));
      },
    ),
  };

  for (final mode in _modes) {
    for (final entry in screens.entries) {
      testWidgets('${entry.key} ${mode.name}', (tester) async {
        await _pumpNe(
          tester,
          entry.value.$1(),
          dark: mode.dark,
          scale: mode.scale,
        );
        await _settle(tester);
        await entry.value.$2?.call(tester);
        await _settle(tester);
        final err = tester.takeException();
        if (err != null) {
          // ignore: avoid_print
          print('EXCEPTION ${entry.key} ${mode.name}: $err');
        }
        await _snap(tester, '${entry.key}-${mode.name}');
      });
    }
  }
}
