import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/add_relative.dart';

import 'native_session_test.dart' show jsonResponse;

// Fictional people only.
Map<String, dynamic> _personSummary(String id,
        {required String ne, required String en, String gender = 'MALE'}) =>
    {
      'id': id,
      'primaryNameNepali': ne,
      'primaryNameEnglish': en,
      'gender': gender,
      'livingStatus': 'LIVING',
    };

Map<String, dynamic> _parentLink(String id,
        {required String ne, required String en, String gender = 'MALE'}) =>
    {
      'id': 'link-$id',
      'personId': id,
      'parentType': 'BIOLOGICAL',
      'person': _personSummary(id, ne: ne, en: en, gender: gender),
    };

Map<String, dynamic> _personDetail(String id,
        {required String ne,
        required String en,
        List<Map<String, dynamic>> parents = const []}) =>
    {
      ..._personSummary(id, ne: ne, en: en, gender: 'FEMALE'),
      'parents': parents,
      'spouses': [],
      'children': [],
    };

GenealogyApiService _makeApi(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) handle,
) {
  final api = GenealogyApiService(client: MockClient(handle))
    ..setAuthToken('mock');
  addTearDown(api.dispose);
  return api;
}

Widget _app(
  Widget home, {
  String language = 'en',
  double? width,
  double? scale,
}) {
  return MaterialApp(
    theme: AppTheme.theme,
    darkTheme: AppTheme.dark,
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) {
      if (scale == null) return child!;
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: child!,
      );
    },
    home: home,
  );
}

Widget _opener(
  GenealogyApiService api, {
  String personId = 'sita',
  String personName = 'Sita Test',
  String? type,
  String? waitsForId,
  bool? usesApp,
}) {
  return Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: TextButton(
          key: const ValueKey('open-add-relative'),
          onPressed: () => showAddRelative(
            context,
            api: api,
            personId: personId,
            personName: personName,
            type: type,
            waitsForId: waitsForId,
            usesApp: usesApp,
          ),
          child: const Text('Add relative'),
        ),
      ),
    ),
  );
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _setSmallPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('row is shown only when type == null and waitsForId == null',
      (tester) async {
    final api = _makeApi(tester, (_) async => jsonResponse({}, 200));

    // Shown when both are null, right after add-child.
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    expect(find.byKey(const ValueKey('add-sibling')), findsOneWidget);
    expect(find.text('Brother or sister'), findsOneWidget);
    final childY =
        tester.getTopLeft(find.byKey(const ValueKey('add-child'))).dy;
    final siblingY =
        tester.getTopLeft(find.byKey(const ValueKey('add-sibling'))).dy;
    final spouseY =
        tester.getTopLeft(find.byKey(const ValueKey('add-spouse'))).dy;
    expect(siblingY, greaterThan(childY));
    expect(siblingY, lessThan(spouseY));

    // Also shown when usesApp is pre-set, as long as type == null and waitsForId == null.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_opener(api, usesApp: false)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    expect(find.byKey(const ValueKey('add-sibling')), findsOneWidget);

    // Hidden when waitsForId != null.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_opener(api, waitsForId: 'wait-1')));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    expect(find.byKey(const ValueKey('add-sibling')), findsNothing);

    // Hidden when type != null.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_opener(api, type: 'ADD_PARENT')));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    expect(find.byKey(const ValueKey('add-sibling')), findsNothing);
  });

  testWidgets('no parent shows dialog; Cancel closes, Add parent opens ADD_PARENT',
      (tester) async {
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return jsonResponse(
            _personDetail('sita', ne: 'सीता परीक्षण', en: 'Sita Test'), 200);
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    expect(find.text('First add a parent'), findsOneWidget);
    expect(find.text('Brothers and sisters are joined through a parent.'),
        findsOneWidget);

    // Cancel closes the dialog without navigating.
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling-cancel')));
    expect(find.byType(ChangeRequestScreen), findsNothing);
    expect(find.text('First add a parent'), findsNothing);

    // Open again and tap Add parent -> opens ADD_PARENT for Sita.
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));
    await _tapVisible(
        tester, find.byKey(const ValueKey('add-sibling-add-parent')));

    final screen =
        tester.widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen));
    expect(screen.personId, 'sita');
    expect(screen.personName, 'Sita Test');
    expect(screen.initialType, 'ADD_PARENT');
    expect(screen.siblingOfName, isNull);
  });

  testWidgets('one parent skips picker and opens sibling form for that parent',
      (tester) async {
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return jsonResponse(
          _personDetail(
            'sita',
            ne: 'सीता परीक्षण',
            en: 'Sita Test',
            parents: [
              _parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test'),
            ],
          ),
          200,
        );
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    expect(find.text('Through which parent?'), findsNothing);
    final screen =
        tester.widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen));
    expect(screen.personId, 'ram');
    expect(screen.personName, 'Ram Test');
    expect(screen.initialType, 'ADD_CHILD');
    expect(screen.siblingOfName, 'Sita Test');
    expect(find.text('Add a brother or sister of Sita Test'), findsOneWidget);
    expect(find.text('Through Ram Test'), findsOneWidget);
    expect(find.textContaining('child', findRichText: true), findsNothing);
    expect(find.textContaining('Child', findRichText: true), findsNothing);
  });

  testWidgets('two parents asks which parent and says the other can be added later',
      (tester) async {
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return jsonResponse(
          _personDetail(
            'sita',
            ne: 'सीता परीक्षण',
            en: 'Sita Test',
            parents: [
              _parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test'),
              _parentLink('maya',
                  ne: 'माया परीक्षण', en: 'Maya Test', gender: 'FEMALE'),
            ],
          ),
          200,
        );
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    expect(find.text('Through which parent?'), findsOneWidget);
    expect(find.text('The other parent can be added later.'), findsOneWidget);
    expect(find.text('Ram Test'), findsOneWidget);
    expect(find.text('Maya Test'), findsOneWidget);

    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling-parent-maya')));
    final screen =
        tester.widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen));
    expect(screen.personId, 'maya');
    expect(screen.personName, 'Maya Test');
    expect(screen.initialType, 'ADD_CHILD');
    expect(screen.siblingOfName, 'Sita Test');
    expect(find.text('Through Maya Test'), findsOneWidget);
  });

  testWidgets('load failure shows friendly error without crashing',
      (tester) async {
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return jsonResponse({'message': 'INTERNAL_DB_ERROR'}, 500);
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    expect(find.byKey(const ValueKey('add-sibling-error-dialog')),
        findsOneWidget);
    expect(find.text('That did not work. Please try again.'), findsOneWidget);
    expect(find.textContaining('INTERNAL_DB_ERROR'), findsNothing);
    expect(find.byType(ChangeRequestScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('connection error shows offline friendly error', (tester) async {
    final api = _makeApi(tester, (_) async {
      throw http.ClientException('network down');
    });
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    expect(find.text('No connection. Check your internet and try again.'),
        findsOneWidget);
    expect(find.byType(ChangeRequestScreen), findsNothing);
  });

  testWidgets('sibling who uses the app is told only what really exists',
      (tester) async {
    var invitesOn = true;
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/capabilities')) {
        return jsonResponse({'relativeInvites': invitesOn}, 200);
      }
      return jsonResponse({}, 404);
    });

    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-uses-app')));
    expect(find.text('Ask them to send the request'), findsOneWidget);
    expect(find.textContaining('My brother or sister'), findsOneWidget);
    expect(find.textContaining('not in the family tree yet'), findsOneWidget);
    await _tapVisible(tester, find.text('OK'));

    // With relativeInvites off, "My brother or sister" is NOT offered in the app.
    invitesOn = false;
    final apiOff = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/capabilities')) {
        return jsonResponse({'relativeInvites': false}, 200);
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_opener(apiOff)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-uses-app')));
    expect(find.text('Ask them to send the request'), findsOneWidget);
    expect(find.textContaining('My brother or sister'), findsNothing);
    expect(find.textContaining('I am not listed, add me'), findsOneWidget);
  });

  testWidgets(
      'sends exact ADD_CHILD body with parent targetPersonId and validates living status',
      (tester) async {
    Map<String, dynamic>? sent;
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/change-requests') &&
          request.method == 'POST') {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse({'id': 'req-1', 'confirmation': 'RELATIVE'}, 201);
      }
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return jsonResponse(
          _personDetail(
            'sita',
            ne: 'सीता परीक्षण',
            en: 'Sita Test',
            parents: [_parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test')],
          ),
          200,
        );
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    // Missing fields error says brother or sister, not child.
    await _tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));
    expect(
        find.text(
            'Write the brother or sister’s name, then choose gender and whether they are living.'),
        findsOneWidget);
    expect(sent, isNull);

    await tester.enterText(
        find.byKey(const ValueKey('sibling-nepali-name')), 'लक्ष्मण परीक्षण');
    await tester.enterText(
        find.byKey(const ValueKey('sibling-english-name')), 'Laxman Test');
    await _tapVisible(tester, find.text('Male'));
    // Still blocked until living status is chosen.
    await _tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));
    expect(sent, isNull);
    expect(
        find.text(
            'Write the brother or sister’s name, then choose gender and whether they are living.'),
        findsOneWidget);

    await _tapVisible(tester, find.text('Living'));
    await _tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));

    expect(sent, isNotNull);
    expect(sent!['type'], 'ADD_CHILD');
    expect(sent!['targetPersonId'], 'ram');
    expect(sent!['proposedChanges'], {
      'primaryNameNepali': 'लक्ष्मण परीक्षण',
      'primaryNameEnglish': 'Laxman Test',
      'gender': 'MALE',
      'livingStatus': 'LIVING',
    });
  });

  testWidgets('submitting a deceased sibling sends livingStatus DECEASED',
      (tester) async {
    Map<String, dynamic>? sent;
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/change-requests') &&
          request.method == 'POST') {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse({'id': 'req-2', 'confirmation': 'ADMIN'}, 201);
      }
      return jsonResponse({}, 404);
    });
    await tester.pumpWidget(_app(ChangeRequestScreen(
      personId: 'parent-1',
      personName: 'Ram Test',
      initialType: 'ADD_CHILD',
      siblingOfName: 'Sita Test',
      apiService: api,
    )));
    await tester.enterText(
        find.byKey(const ValueKey('sibling-nepali-name')), 'गीता परीक्षण');
    await _tapVisible(tester, find.text('Female'));
    await _tapVisible(tester, find.text('Passed away'));
    await _tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));

    expect(sent, isNotNull);
    expect(sent!['type'], 'ADD_CHILD');
    expect(sent!['targetPersonId'], 'parent-1');
    expect(sent!['proposedChanges'], {
      'primaryNameNepali': 'गीता परीक्षण',
      'gender': 'FEMALE',
      'livingStatus': 'DECEASED',
    });
  });

  testWidgets('a child is asked about once, like a sibling: living or not (PEOPLE-65)',
      (tester) async {
    Map<String, dynamic>? sent;
    final api = _makeApi(tester, (request) async {
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return jsonResponse({'id': 'req-3', 'confirmation': 'RELATIVE'}, 201);
    });
    await tester.pumpWidget(_app(ChangeRequestScreen(
      personId: 'parent-1',
      personName: 'Ram Test',
      initialType: 'ADD_CHILD',
      apiService: api,
    )));
    expect(find.text('For Ram Test'), findsOneWidget);
    expect(find.byKey(const ValueKey('sibling-living-status')), findsNothing);
    expect(find.text('Are they living?'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('child-nepali-name')), 'नानी परीक्षण');
    await _tapVisible(tester, find.text('Female'));
    await _tapVisible(tester, find.text('Living'));
    await _tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));
    expect(sent!['proposedChanges'], {
      'primaryNameNepali': 'नानी परीक्षण',
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
    });
  });

  testWidgets('after adding a sibling, "Child of <sibling>" is not labelled sibling',
      (tester) async {
    final api = _makeApi(tester, (request) async {
      if (request.method == 'POST') {
        return jsonResponse({'id': 'sib-req', 'confirmation': 'RELATIVE'}, 201);
      }
      return jsonResponse([], 200);
    });
    await tester.pumpWidget(_app(ChangeRequestScreen(
      personId: 'ram',
      personName: 'Ram Test',
      initialType: 'ADD_CHILD',
      siblingOfName: 'Sita Test',
      apiService: api,
    )));
    await tester.enterText(
        find.byKey(const ValueKey('sibling-nepali-name')), 'लक्ष्मण');
    await _tapVisible(tester, find.text('Male'));
    await _tapVisible(tester, find.text('Living'));
    await _tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));
    expect(find.text('Another brother or sister of Sita Test'), findsOneWidget);
    await _tapVisible(tester, find.byKey(const ValueKey('next-child')));
    expect(find.text('For लक्ष्मण'), findsOneWidget);
    expect(find.textContaining('brother or sister'), findsNothing);
    expect(find.byKey(const ValueKey('child-nepali-name')), findsOneWidget);
  });

  testWidgets('two quick taps do not open two pages', (tester) async {
    final gate = Completer<http.Response>();
    var calls = 0;
    final api = _makeApi(tester, (request) {
      calls++;
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return gate.future;
      }
      return Future.value(jsonResponse({}, 404));
    });
    final observer = _PushCountObserver();
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [observer],
      home: _opener(api),
    ));

    // Double tap the opener button itself.
    final opener = find.byKey(const ValueKey('open-add-relative'));
    await tester.tap(opener);
    await tester.tap(opener, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-sibling')), findsOneWidget);

    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));
    // While getPerson is still in flight, tap the opener again.
    await tester.tap(opener, warnIfMissed: false);
    await tester.pump();
    expect(calls, 1);

    gate.complete(jsonResponse(
      _personDetail(
        'sita',
        ne: 'सीता परीक्षण',
        en: 'Sita Test',
        parents: [_parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test')],
      ),
      200,
    ));
    await tester.pumpAndSettle();
    expect(observer.changeRequestPushes, 1);
  });

  testWidgets('two quick taps on a parent row open only one page',
      (tester) async {
    final api = _makeApi(tester, (request) async {
      if (request.url.path.endsWith('/genealogy/people/sita')) {
        return jsonResponse(
          _personDetail(
            'sita',
            ne: 'सीता परीक्षण',
            en: 'Sita Test',
            parents: [
              _parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test'),
              _parentLink('maya',
                  ne: 'माया परीक्षण', en: 'Maya Test', gender: 'FEMALE'),
            ],
          ),
          200,
        );
      }
      return jsonResponse({}, 404);
    });
    final observer = _PushCountObserver();
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [observer],
      home: _opener(api),
    ));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));
    final ram = find.byKey(const ValueKey('add-sibling-parent-ram'));
    await tester.tap(ram);
    await tester.tap(ram, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(observer.changeRequestPushes, 1);
    expect(find.byType(ChangeRequestScreen), findsOneWidget);
  });

  testWidgets('unmounting while loading parents does not throw', (tester) async {
    final gate = Completer<http.Response>();
    final api = _makeApi(tester, (_) => gate.future);
    await tester.pumpWidget(_app(_opener(api)));
    await _tapVisible(tester, find.byKey(const ValueKey('open-add-relative')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
    await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));

    await tester.pumpWidget(const SizedBox());
    gate.complete(jsonResponse(
      _personDetail(
        'sita',
        ne: 'सीता परीक्षण',
        en: 'Sita Test',
        parents: [_parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test')],
      ),
      200,
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['en', 'ne']) {
    testWidgets('fits 320px at 2x text without overflow ($lang)',
        (tester) async {
      _setSmallPhone(tester);
      final apiTwo = _makeApi(tester, (request) async {
        if (request.url.path.endsWith('/genealogy/people/sita')) {
          return jsonResponse(
            _personDetail(
              'sita',
              ne: 'सीता परीक्षण',
              en: 'Sita Test',
              parents: [
                _parentLink('ram', ne: 'राम परीक्षण', en: 'Ram Test'),
                _parentLink('maya',
                    ne: 'माया परीक्षण', en: 'Maya Test', gender: 'FEMALE'),
              ],
            ),
            200,
          );
        }
        return jsonResponse({}, 404);
      });
      await tester.pumpWidget(
          _app(_opener(apiTwo), language: lang, width: 320, scale: 2));
      await _tapVisible(
          tester, find.byKey(const ValueKey('open-add-relative')));
      await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
      await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));
      expect(tester.takeException(), isNull);

      await _tapVisible(
          tester, find.byKey(const ValueKey('add-sibling-parent-ram')));
      expect(tester.takeException(), isNull);
      expect(
        find.text(lang == 'ne'
            ? 'Sita Testका दाजुभाइ वा दिदीबहिनी थप्नुहोस्'
            : 'Add a brother or sister of Sita Test'),
        findsOneWidget,
      );
      await _tapVisible(
          tester, find.byKey(const ValueKey('new-proposal-submit')));
      expect(tester.takeException(), isNull);

      // No-parent dialog at 320px 2x.
      final apiNone = _makeApi(tester, (request) async {
        if (request.url.path.endsWith('/genealogy/people/sita')) {
          return jsonResponse(
              _personDetail('sita', ne: 'सीता परीक्षण', en: 'Sita Test'), 200);
        }
        return jsonResponse({}, 404);
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
          _app(_opener(apiNone), language: lang, width: 320, scale: 2));
      await _tapVisible(
          tester, find.byKey(const ValueKey('open-add-relative')));
      await _tapVisible(tester, find.byKey(const ValueKey('add-sibling')));
      await _tapVisible(tester, find.byKey(const ValueKey('add-no-app')));
      expect(
        find.text(lang == 'ne'
            ? 'पहिले आमा वा बुबा थप्नुहोस्'
            : 'First add a parent'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

class _PushCountObserver extends NavigatorObserver {
  int changeRequestPushes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && route is MaterialPageRoute) {
      // Count pushed pages only (exclude initial home route and modal sheets/dialogs).
      changeRequestPushes++;
    }
  }
}
