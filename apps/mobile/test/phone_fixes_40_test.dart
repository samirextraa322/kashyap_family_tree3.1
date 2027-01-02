import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/screens/connect/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_ask_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_page_parts.dart';
import 'package:kashyap_mobile/services/family_connections.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;

String _token(String sub) =>
    'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': sub})))}.x';

Map<String, dynamic> _connJson({
  String id = 'c-1',
  String state = 'WAITING_ANSWER',
  String? otherNe = 'गुरुङ परिवार',
  String? otherEn = 'Gurung Family',
  String? personNe = 'माया नमुना',
  String? personEn = 'Maya Example',
  String? spouseNe = 'अर्जुन नमुना',
  String? spouseEn = 'Arjun Example',
  bool canConfirm = false,
  bool canApprove = false,
  bool canObject = false,
  bool canUndo = true,
  String? opensAt,
  String? endedAt,
  List<Map<String, dynamic>> people = const [],
}) =>
    {
      'connectionId': id,
      'state': state,
      'familyId': 'family-1',
      'otherFamilyNameNepali': otherNe,
      'otherFamilyNameEnglish': otherEn,
      'personId': 'me',
      'personNameNepali': personNe,
      'personNameEnglish': personEn,
      'spouseId': 'sp-1',
      'spouseNameNepali': spouseNe,
      'spouseNameEnglish': spouseEn,
      'askedAt': '2026-12-20T06:00:00.000Z',
      'expiresAt': '2026-12-23T06:00:00.000Z',
      'answeredAt': canConfirm ? '2026-12-21T06:00:00.000Z' : null,
      'opensAt': opensAt,
      'endedAt': endedAt,
      'objectedByMySide': false,
      'objectedByOtherSide': false,
      'approvedByMySide': false,
      'approvedByOtherSide': false,
      'canConfirm': canConfirm,
      'otherSideSays': canConfirm
          ? {
              'personNameNepali': spouseNe,
              'personNameEnglish': spouseEn,
              'familyNameNepali': otherNe,
              'familyNameEnglish': otherEn,
            }
          : null,
      'canObject': canObject,
      'canWithdrawObjection': false,
      'canApprove': canApprove,
      'canUndo': canUndo,
      'people': people,
    };

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

GenealogyApiService _makeApi(
  Future<http.Response> Function(http.Request) handler, {
  String sub = 'account-1',
}) {
  final api = GenealogyApiService(client: MockClient(handler))
    ..setAuthToken(_token(sub));
  addTearDown(api.dispose);
  return api;
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  group('Step 1: stale connection pages', () {
    testWidgets('ConnectDetailScreen reloads quietly on open, resume, and pull',
        (tester) async {
      var listState = 'WAITING_ANSWER';
      var listCalls = 0;
      final api = _makeApi((req) async {
        if (req.url.path == '/family-connections' && req.method == 'GET') {
          listCalls++;
          return jsonResponse({
            'connections': [_connJson(state: listState)],
          });
        }
        return jsonResponse({}, 404);
      });

      listState = 'WAITING_CONFIRMATION';
      await tester.pumpWidget(_app(ConnectDetailScreen(
        api: api,
        initial: FamilyConnection.fromJson(_connJson(state: 'WAITING_ANSWER')),
      )));
      await tester.pumpAndSettle();

      // Reloaded once on open.
      expect(listCalls, 1);
      expect(find.text('Waiting for Gurung Family to check who answered.'),
          findsOneWidget);

      // Reloads on app resumed.
      listState = 'OPEN';
      await _resume(tester);
      expect(listCalls, 2);
      expect(find.text('Connected'), findsOneWidget);

      // Pull-to-refresh works even on a short page.
      listState = 'UNDONE';
      await tester.fling(
        find.byType(SingleChildScrollView),
        const Offset(0, 320),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(listCalls, 3);
      expect(find.text('Undone'), findsOneWidget);
    });

    testWidgets(
        'ConnectDetailScreen keeps shown state when missing or network fails',
        (tester) async {
      var mode = 'empty';
      final api = _makeApi((req) async {
        if (req.url.path == '/family-connections' && req.method == 'GET') {
          if (mode == 'error') throw http.ClientException('offline');
          return jsonResponse({
            'connections': [_connJson(id: 'other', state: 'OPEN')],
          });
        }
        return jsonResponse({}, 404);
      });

      await tester.pumpWidget(_app(ConnectDetailScreen(
        api: api,
        initial: FamilyConnection.fromJson(_connJson(state: 'WAITING_ANSWER')),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Waiting'), findsOneWidget);

      mode = 'error';
      await _resume(tester);
      expect(find.text('Waiting'), findsOneWidget);
      expect(find.byKey(const Key('connect-detail-error')), findsNothing);
    });

    testWidgets(
        'ConnectDetailScreen stale quiet reload cannot overwrite a later action',
        (tester) async {
      final staleReload = Completer<http.Response>();
      var call = 0;
      final api = _makeApi((req) async {
        if (req.url.path == '/family-connections' && req.method == 'GET') {
          call++;
          if (call == 1) {
            return jsonResponse({
              'connections': [
                _connJson(state: 'WAITING_CONFIRMATION', canConfirm: true),
              ],
            });
          }
          return staleReload.future;
        }
        if (req.url.path == '/family-connections/c-1/confirm' &&
            req.method == 'POST') {
          return jsonResponse(_connJson(
            state: 'WAITING_PERIOD',
            opensAt: '2026-12-30T06:00:00.000Z',
          ));
        }
        return jsonResponse({}, 404);
      });

      await tester.pumpWidget(_app(ConnectDetailScreen(
        api: api,
        initial: FamilyConnection.fromJson(
          _connJson(state: 'WAITING_CONFIRMATION', canConfirm: true),
        ),
      )));
      await tester.pumpAndSettle();

      // Start a quiet reload (stays in flight).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(call, 2);

      // Start and finish an action while the reload is in flight.
      await tester.tap(find.byKey(const Key('connect-confirm-yes')));
      await tester.pumpAndSettle();
      expect(find.text('Opening soon'), findsOneWidget);

      // Now the stale reload arrives with the old state.
      staleReload.complete(jsonResponse({
        'connections': [
          _connJson(state: 'WAITING_CONFIRMATION', canConfirm: true),
        ],
      }));
      await tester.pumpAndSettle();
      expect(find.text('Opening soon'), findsOneWidget);
      expect(find.byKey(const Key('connect-confirm-yes')), findsNothing);
    });

    testWidgets(
        'ConnectDetailScreen quiet reload keeps lost-answer retry state and skips open dialog',
        (tester) async {
      var listCalls = 0;
      final api = _makeApi((req) async {
        if (req.url.path == '/family-connections' && req.method == 'GET') {
          listCalls++;
          return jsonResponse({
            'connections': [
              _connJson(
                state: 'WAITING_PERIOD',
                canObject: true,
                opensAt: '2026-12-30T06:00:00.000Z',
              ),
            ],
          });
        }
        if (req.url.path == '/family-connections/c-1/object' &&
            req.method == 'POST') {
          throw http.ClientException('Connection closed');
        }
        return jsonResponse({}, 404);
      });

      await tester.pumpWidget(_app(ConnectDetailScreen(
        api: api,
        initial: FamilyConnection.fromJson(_connJson(
          state: 'WAITING_PERIOD',
          canObject: true,
          opensAt: '2026-12-30T06:00:00.000Z',
        )),
      )));
      await tester.pumpAndSettle();
      expect(listCalls, 1);

      // Open confirm dialog; resuming must not reload or close the dialog.
      await tester.ensureVisible(find.byKey(const Key('connect-object')));
      await tester.tap(find.byKey(const Key('connect-object')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await _resume(tester);
      expect(listCalls, 1);
      expect(find.byType(AlertDialog), findsOneWidget);

      // Confirm object -> network error -> lost-answer retry state.
      await tester.tap(find.byKey(const Key('connect-dialog-yes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('connect-detail-retry')), findsOneWidget);

      // Resuming must not clear retry state or reload over it.
      await _resume(tester);
      expect(listCalls, 1);
      expect(find.byKey(const Key('connect-detail-retry')), findsOneWidget);
    });

    testWidgets(
        'ConnectDetailScreen quiet reload ignores data after session change',
        (tester) async {
      final reload = Completer<http.Response>();
      final api = _makeApi((req) async {
        if (req.url.path == '/family-connections' && req.method == 'GET') {
          return reload.future;
        }
        return jsonResponse({}, 404);
      });

      await tester.pumpWidget(_app(ConnectDetailScreen(
        api: api,
        initial: FamilyConnection.fromJson(_connJson(state: 'WAITING_ANSWER')),
      )));
      await tester.pump();

      api.setAuthToken(_token('account-2'));
      await tester.pump();
      reload.complete(jsonResponse({
        'connections': [_connJson(state: 'OPEN')],
      }));
      await tester.pumpAndSettle();
      expect(find.text('Your sign-in changed.'), findsOneWidget);
      expect(find.text('Connected'), findsNothing);
    });

    testWidgets(
        'FamilyGroupScreen reloads quietly on resume, pull-to-refresh, and return from detail',
        (tester) async {
      var state = 'WAITING_ANSWER';
      var listCalls = 0;
      var failList = false;
      final api = _makeApi((req) async {
        final path = req.url.path;
        if (path == '/capabilities') {
          return jsonResponse({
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
                members: 2,
                people: 5,
              ),
            ],
          });
        }
        if (path.startsWith('/families/')) {
          return jsonResponse(family(
            ne: 'तामाङ परिवार',
            en: 'Tamang Family',
            place: 'Lamjung',
            members: 2,
            people: 5,
          ));
        }
        if (path == '/family-connections' && req.method == 'GET') {
          listCalls++;
          if (failList) throw http.ClientException('offline');
          return jsonResponse({
            'connections': [_connJson(state: state)],
          });
        }
        return jsonResponse({'items': []});
      });

      await tester.pumpWidget(_app(FamilyGroupScreen(api: api)));
      await tester.pumpAndSettle();
      expect(listCalls, 1);
      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connection-c-1')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting'), findsOneWidget);

      // Resume reloads quietly.
      state = 'OPEN';
      await _resume(tester);
      expect(listCalls, 2);
      expect(find.text('Connected'), findsOneWidget);

      // Network failure during quiet reload keeps what is shown.
      failList = true;
      await _resume(tester);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.byKey(const Key('family-connect-problem')), findsNothing);

      // Scroll back to top and pull-to-refresh reloads quietly.
      failList = false;
      state = 'WAITING_CONFIRMATION';
      final listScroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      listScroll.position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.fling(
        find.byType(ListView),
        const Offset(0, 320),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connection-c-1')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for Gurung Family to check who answered.'),
          findsOneWidget);

      // Open detail, state changes on server, come back -> My family shows new state.
      await tester.ensureVisible(find.byKey(const Key('family-connection-c-1')));
      await tester.tap(find.byKey(const Key('family-connection-c-1')));
      await tester.pumpAndSettle();
      state = 'OPEN';
      await tester.tap(find.byKey(const Key('connect-detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
    });
  });

  group('Step 2: Earlier requests section', () {
    GenealogyApiService listApi(List<Map<String, dynamic>> connections) =>
        _makeApi((req) async {
          final path = req.url.path;
          if (path == '/capabilities') {
            return jsonResponse({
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
                  members: 2,
                  people: 5,
                ),
              ],
            });
          }
          if (path.startsWith('/families/')) {
            return jsonResponse(family(
              ne: 'तामाङ परिवार',
              en: 'Tamang Family',
              place: 'Lamjung',
              members: 2,
              people: 5,
            ));
          }
          if (path == '/family-connections' && req.method == 'GET') {
            return jsonResponse({'connections': connections});
          }
          return jsonResponse({'items': []});
        });

    testWidgets('ended connections sit behind Earlier requests (closed default)',
        (tester) async {
      final api = listApi([
        _connJson(id: 'live-1', state: 'OPEN', otherEn: 'Live Family'),
        _connJson(id: 'end-1', state: 'DECLINED', otherEn: 'Old One'),
        _connJson(id: 'end-2', state: 'UNDONE', otherEn: 'Old Two'),
        _connJson(id: 'end-3', state: 'WITHDRAWN', otherEn: 'Old Three'),
        _connJson(id: 'end-4', state: 'EXPIRED', otherEn: 'Old Four'),
      ]);

      await tester.pumpWidget(_app(FamilyGroupScreen(api: api)));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connect-earlier-toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('family-connection-live-1')), findsOneWidget);
      expect(find.text('Earlier requests (4)'), findsOneWidget);
      expect(find.byKey(const Key('family-connection-end-1')), findsNothing);
      expect(find.byKey(const Key('family-connection-end-2')), findsNothing);
      expect(find.byKey(const Key('family-connection-end-3')), findsNothing);
      expect(find.byKey(const Key('family-connection-end-4')), findsNothing);

      // Open in place.
      await tester.tap(find.byKey(const Key('family-connect-earlier-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('family-connection-end-1')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connection-end-4')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('family-connection-end-4')), findsOneWidget);

      // Row still opens its detail page.
      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connection-end-1')),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('family-connection-end-1')));
      await tester.tap(find.byKey(const Key('family-connection-end-1')));
      await tester.pumpAndSettle();
      expect(find.byType(ConnectDetailScreen), findsOneWidget);
      await tester.tap(find.byKey(const Key('connect-detail-back')));
      await tester.pumpAndSettle();

      // Close again.
      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connect-earlier-toggle')),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('family-connect-earlier-toggle')),
      );
      await tester.tap(find.byKey(const Key('family-connect-earlier-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('family-connection-end-1')), findsNothing);
    });

    testWidgets('Nepali label and 320px at 2x text work cleanly', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.reset);

      final api = listApi([
        _connJson(id: 'end-1', state: 'DECLINED'),
        _connJson(id: 'end-2', state: 'UNDONE'),
        _connJson(id: 'end-3', state: 'EXPIRED'),
      ]);

      await tester.pumpWidget(_app(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 700),
            textScaler: TextScaler.linear(2.0),
          ),
          child: FamilyGroupScreen(api: api),
        ),
        locale: 'ne',
      ));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connect-earlier-toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('पुराना अनुरोध (३)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Step 3: no doubled state words on connection rows', () {
    GenealogyApiService listApi(List<Map<String, dynamic>> connections) =>
        _makeApi((req) async {
          final path = req.url.path;
          if (path == '/capabilities') {
            return jsonResponse({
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
                  members: 2,
                  people: 5,
                ),
              ],
            });
          }
          if (path.startsWith('/families/')) {
            return jsonResponse(family(
              ne: 'तामाङ परिवार',
              en: 'Tamang Family',
              place: 'Lamjung',
              members: 2,
              people: 5,
            ));
          }
          if (path == '/family-connections' && req.method == 'GET') {
            return jsonResponse({'connections': connections});
          }
          return jsonResponse({'items': []});
        });

    testWidgets('connected row shows pill once and couple line instead',
        (tester) async {
      final api = listApi([
        _connJson(id: 'open-1', state: 'OPEN', otherEn: 'Gurung Family'),
        _connJson(
          id: 'open-2',
          state: 'OPEN',
          otherEn: 'Rai Family',
          personEn: null,
          personNe: null,
          spouseEn: null,
          spouseNe: null,
        ),
        _connJson(
          id: 'end-1',
          state: 'WITHDRAWN',
          otherEn: 'Lama Family',
          endedAt: '2026-12-22T06:00:00.000Z',
        ),
        _connJson(
          id: 'end-2',
          state: 'UNDONE',
          otherEn: 'Sherpa Family',
          endedAt: null,
        ),
      ]);

      await tester.pumpWidget(_app(FamilyGroupScreen(api: api)));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connection-open-1')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Connected.'), findsNothing);
      expect(find.text('Connected'), findsNWidgets(2));
      expect(
        find.text('Through Maya Example and Arjun Example'),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connect-earlier-toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('family-connect-earlier-toggle')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('family-connection-end-2')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('This request was cancelled.'), findsNothing);
      expect(find.text('This connection was undone.'), findsNothing);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Undone'), findsOneWidget);
    });
  });

  group('Step 4: connect pages reuse plain HeaderBack', () {
    testWidgets('connect ask, answer, and detail use HeaderBack without circle',
        (tester) async {
      final api = _makeApi((req) async {
        if (req.url.path == '/family-connections' && req.method == 'GET') {
          return jsonResponse({'connections': [_connJson()]});
        }
        return jsonResponse({}, 404);
      });

      for (final screen in [
        ConnectAskScreen(api: api),
        ConnectAnswerFlowScreen(api: api),
        ConnectDetailScreen(
          api: api,
          initial: FamilyConnection.fromJson(_connJson()),
        ),
      ]) {
        await tester.pumpWidget(_app(screen));
        await tester.pumpAndSettle();
        expect(find.byType(HeaderBack), findsOneWidget);
        expect(find.byType(FamilyPageTopBar), findsNothing);
      }
    });
  });

  group('Step 5: Family book row icon weight', () {
    testWidgets('wears the slim book icon',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 2000);
      addTearDown(tester.view.reset);

      final api = _makeApi((req) async {
        if (req.url.path == '/profile/me') {
          return jsonResponse({
            'personId': 'p-1',
            'phoneNumber': '',
            'person': {'primaryNameEnglish': 'Maya Example'},
          });
        }
        return jsonResponse({'items': []});
      });

      try {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        await tester.pumpWidget(_app(MemberAccountScreen(api: api)));
        await tester.pumpAndSettle();

        final row = find.byKey(const ValueKey('profile-family-book'));
        expect(row, findsOneWidget);
        final icon = tester.widget<AppIcon>(
          find.descendant(of: row, matching: find.byType(AppIcon)).first,
        );
        expect(icon.glyph, AppGlyph.book);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
