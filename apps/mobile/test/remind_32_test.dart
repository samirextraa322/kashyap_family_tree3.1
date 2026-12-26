import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/services/waiting_additions.dart';
import 'package:kashyap_mobile/widgets/waiting_person.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

// Tests for per-relative reminders, remindAfter, saidNotRight, admins,
// targetIsYou, and older-server compatibility. Fictional data only.

const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';
const _hari = {
  'personId': 'p-hari',
  'name': {'ne': 'हरि काल्पनिक', 'en': 'Hari Fictional'},
};
const _sita = {
  'personId': 'p-sita',
  'name': {'ne': 'सीता काल्पनिक', 'en': 'Sita Fictional'},
};
const _adminOne = {
  'name': {'ne': 'गोपाल व्यवस्थापक', 'en': 'Gopal Admin'},
};
const _adminTwo = {
  'name': {'ne': 'मीरा व्यवस्थापक', 'en': 'Meera Admin'},
};

// Fixed reference clock: 2026-12-26 10:00 UTC (15:45 NPT).
final _now = DateTime.utc(2026, 12, 26, 10, 0);
const _futureIso = '2026-12-27T10:15:00.000Z'; // 27 Dec 2026, 4:00 PM NPT
const _pastIso = '2026-12-25T10:15:00.000Z';

GenealogyApiService _api(
  Future<http.Response> Function(http.Request request) handle,
) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient(handle),
  )..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Map<String, Object?> _changeRow({
  String id = 'w-1',
  String type = 'ADD_CHILD',
  String status = 'PENDING',
  String confirmation = 'RELATIVE',
  String ne = 'राम काल्पनिक',
  String en = 'Ram Fictional',
}) =>
    {
      'id': id,
      'requesterUserId': 'u-1',
      'type': type,
      'status': status,
      'confirmation': confirmation,
      'proposedChanges': {
        'primaryNameNepali': ne,
        'primaryNameEnglish': en,
        'gender': 'MALE',
        'livingStatus': 'LIVING',
      },
      'createdAt': '2026-12-26T08:00:00.000Z',
    };

Map<String, Object?> _waitingRow({
  String id = 'w-1',
  String type = 'ADD_CHILD',
  String waitingFor = 'RELATIVE',
  List<Map<String, Object?>> canConfirm = const [_hari, _sita],
  List<Map<String, Object?>>? canAsk,
  bool? saidNotRight,
  List<Map<String, Object?>>? admins,
}) =>
    {
      'id': id,
      'type': type,
      'personId': 'p-me',
      'name': {'ne': 'राम काल्पनिक', 'en': 'Ram Fictional'},
      'gender': 'MALE',
      'livingStatus': 'LIVING',
      'waitingFor': waitingFor,
      'canConfirm': canConfirm,
      if (canAsk != null) 'canAsk': canAsk,
      if (saidNotRight != null) 'saidNotRight': saidNotRight,
      if (admins != null) 'admins': admins,
    };

/// A tall page, 320 wide, so that every row is built.
Future<void> _settle(WidgetTester tester, {int ticks = 8}) async {
  final view = tester.view;
  view.physicalSize = Size(view.physicalSize.width, 3200 * view.devicePixelRatio);
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
  });

  setUp(() {
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
  });

  tearDown(resetPhoneOffset);

  // ---------------------------------------------------------------------------
  // 1. Sending {personId} for one named relative vs no personId for everyone.
  // ---------------------------------------------------------------------------
  test('askRelatives sends {personId} for one person and no body for everyone',
      () async {
    final calls = <(String, String)>[];
    final api = _api((request) async {
      calls.add((request.url.path, request.body));
      return jsonResponse({'status': 'ASKED', 'sent': true, 'after': _futureIso});
    });

    final one = await api.askRelatives('w-1', personId: 'p-hari');
    expect(one.sent, isTrue);
    expect(one.after, DateTime.parse(_futureIso));

    final all = await api.askRelatives('w-1');
    expect(all.sent, isTrue);
    expect(all.after, DateTime.parse(_futureIso));

    expect(calls[0].$1, '/change-requests/w-1/ask-relatives');
    expect(jsonDecode(calls[0].$2), {'personId': 'p-hari'});
    expect(calls[1].$1, '/change-requests/w-1/ask-relatives');
    expect(calls[1].$2, isEmpty);
  });

  testWidgets('1. MyChangeRequestsScreen reminds only the tapped relative',
      (tester) async {
    final bodies = <Object?>[];
    var reloaded = false;
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1/ask-relatives') {
        bodies.add(request.body.isEmpty ? null : jsonDecode(request.body));
        reloaded = true;
        return jsonResponse(
            {'status': 'ASKED', 'sent': true, 'after': _futureIso});
      }
      if (request.url.path == '/change-requests/w-1') {
        return jsonResponse(_changeRow());
      }
      if (request.url.path == '/change-requests/my-waiting') {
        return jsonResponse([
          _waitingRow(canConfirm: [
            {..._hari, if (reloaded) 'remindAfter': _futureIso},
            _sita,
          ]),
        ]);
      }
      return jsonResponse({});
    });

    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => _now),
      language: 'en',
      dark: false,
    );
    await _settle(tester);

    final hariBtn = find.byKey(const ValueKey('request-remind-p-hari'));
    final sitaBtn = find.byKey(const ValueKey('request-remind-p-sita'));
    await tester.ensureVisible(hariBtn);
    expect(tester.getSize(hariBtn).height, greaterThanOrEqualTo(48));
    await tester.tap(hariBtn);
    await _settle(tester);

    expect(bodies, [
      {'personId': 'p-hari'}
    ]);
    expect(tester.widget<OutlinedButton>(hariBtn).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(sitaBtn).onPressed, isNotNull);
    expect(
      find.byKey(const ValueKey('request-remind-after-p-hari')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('request-remind-after-p-sita')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------------------
  // 2. Per-person remindAfter in canConfirm and canAsk (EN and NE, Nepali
  // digits, fits 320px at 2x text, re-enabled after time passes on reload).
  // ---------------------------------------------------------------------------
  for (final (lang, expectedAfter, remindLabel) in [
    (
      'en',
      'Can remind again after 27 Dec 2026, 4:00\u00A0PM.',
      'Remind Sita Fictional',
    ),
    (
      'ne',
      '२७ डिसेम्बर २०२६, साँझ\u00A0४:०० पछि फेरि सम्झाउन सकिन्छ।',
      'सीता काल्पनिकलाई सम्झाउनुहोस्',
    ),
  ]) {
    testWidgets('2. remindAfter disables only that person ($lang, 320px, 2x)',
        (tester) async {
      final api = _api((request) async {
        if (request.url.path == '/change-requests/w-1') {
          return jsonResponse(_changeRow());
        }
        if (request.url.path == '/change-requests/my-waiting') {
          return jsonResponse([
            _waitingRow(canConfirm: [
              {..._hari, 'remindAfter': _futureIso},
              {..._sita, 'remindAfter': _pastIso},
            ]),
          ]);
        }
        return jsonResponse({});
      });

      await pumpSmall(
        tester,
        MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => _now),
        language: lang,
        dark: false,
      );
      await _settle(tester);

      final hariBtn = find.byKey(const ValueKey('request-remind-p-hari'));
      final sitaBtn = find.byKey(const ValueKey('request-remind-p-sita'));
      expect(tester.widget<OutlinedButton>(hariBtn).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(sitaBtn).onPressed, isNotNull);
      expect(find.text(expectedAfter), findsOneWidget);
      expect(find.text(remindLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('2. canAsk respects remindAfter and re-enables once time passes',
      (tester) async {
    var clock = _now;
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1') {
        return jsonResponse(_changeRow(confirmation: 'ADMIN'));
      }
      if (request.url.path == '/change-requests/my-waiting') {
        return jsonResponse([
          _waitingRow(
            waitingFor: 'ADMIN',
            canConfirm: const [],
            canAsk: [
              {..._hari, 'remindAfter': _futureIso},
            ],
          ),
        ]);
      }
      return jsonResponse({});
    });

    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => clock),
      language: 'en',
      dark: false,
    );
    await _settle(tester);

    final btn = find.byKey(const ValueKey('request-remind-p-hari'));
    expect(tester.widget<OutlinedButton>(btn).onPressed, isNull);
    expect(
      find.text('Can remind again after 27 Dec 2026, 4:00\u00A0PM.'),
      findsOneWidget,
    );

    // Advance past remindAfter and load the screen again.
    clock = DateTime.utc(2026, 12, 27, 10, 16);
    await tester.pumpWidget(const SizedBox());
    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => clock),
      language: 'en',
      dark: false,
    );
    await _settle(tester);
    expect(tester.widget<OutlinedButton>(btn).onPressed, isNotNull);
    expect(find.byKey(const ValueKey('request-remind-after-p-hari')),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------------------
  // 3. Reload after success / 409 REMIND_TOO_SOON, 404 NOTHING_TO_REMIND,
  // and answers without `after`.
  // ---------------------------------------------------------------------------
  testWidgets(
      '3. waiting sheet sends {personId}, reloads on 409 REMIND_TOO_SOON with after',
      (tester) async {
    var waitingLoads = 0;
    final bodies = <Object?>[];
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1/ask-relatives') {
        bodies.add(request.body.isEmpty ? null : jsonDecode(request.body));
        return jsonResponse({
          'errorCode': 'REMIND_TOO_SOON',
          'message': 'You can remind them once a day',
          'after': _futureIso,
        }, 409);
      }
      if (request.url.path == '/change-requests/my-waiting') {
        waitingLoads++;
        return jsonResponse([
          _waitingRow(canConfirm: [
            {..._hari, 'remindAfter': _futureIso},
            _sita,
          ]),
        ]);
      }
      return jsonResponse({});
    });

    final item = WaitingAddition.parse(_waitingRow())!;
    final all = WaitingAdditions([item]);
    await pumpSmall(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showWaitingPerson(
              context,
              api: api,
              item: item,
              all: all,
              now: () => _now,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
      language: 'en',
      dark: false,
    );
    await tester.tap(find.text('Open'));
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('waiting-remind-p-hari')));
    await _settle(tester);

    expect(bodies, [
      {'personId': 'p-hari'}
    ]);
    expect(waitingLoads, 1);
    expect(
      find.text(
          'You already reminded them today. You can remind them again after 27 Dec 2026, 4:00\u00A0PM.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('waiting-remind-p-hari')))
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('waiting-remind-p-sita')))
          .onTap,
      isNotNull,
    );
    expect(
      find.byKey(const ValueKey('waiting-remind-after-p-hari')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final (lang, expected) in [
    ('en', 'This request is no longer waiting.'),
    ('ne', 'यो अनुरोध अब पर्खाइमा छैन।'),
  ]) {
    testWidgets('3. 404 NOTHING_TO_REMIND shows kind plain message ($lang)',
        (tester) async {
      final api = _api((request) async {
        if (request.url.path == '/change-requests/w-1/ask-relatives') {
          return jsonResponse({
            'errorCode': 'NOTHING_TO_REMIND',
            'message': 'This request is no longer waiting',
          }, 404);
        }
        if (request.url.path == '/change-requests/w-1') {
          return jsonResponse(_changeRow());
        }
        if (request.url.path == '/change-requests/my-waiting') {
          return jsonResponse([_waitingRow()]);
        }
        return jsonResponse({});
      });

      await pumpSmall(
        tester,
        MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => _now),
        language: lang,
        dark: false,
      );
      await _settle(tester);

      final btn = find.byKey(const ValueKey('request-remind-p-hari'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await _settle(tester);

      expect(find.text(expected), findsOneWidget);
      expect(find.text('Could not send it. Try again.'), findsNothing);
      expect(find.text('पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('3. 409 REMIND_TOO_SOON without `after` still reads well',
      (tester) async {
    var waitingLoads = 0;
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1/ask-relatives') {
        return jsonResponse({
          'errorCode': 'REMIND_TOO_SOON',
          'message': 'You can remind them once a day',
        }, 409);
      }
      if (request.url.path == '/change-requests/w-1') {
        return jsonResponse(_changeRow());
      }
      if (request.url.path == '/change-requests/my-waiting') {
        waitingLoads++;
        return jsonResponse([_waitingRow()]);
      }
      return jsonResponse({});
    });

    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => _now),
      language: 'en',
      dark: false,
    );
    await _settle(tester);

    final btn = find.byKey(const ValueKey('request-remind-p-hari'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await _settle(tester);

    expect(waitingLoads, 2);
    expect(
      find.text(
          'You already reminded them today. You can remind them again tomorrow.'),
      findsOneWidget,
    );
    expect(tester.widget<OutlinedButton>(btn).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. sent:false without `after` tells the truth', (tester) async {
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1/ask-relatives') {
        return jsonResponse({'status': 'ASKED', 'sent': false});
      }
      if (request.url.path == '/change-requests/w-1') {
        return jsonResponse(_changeRow());
      }
      if (request.url.path == '/change-requests/my-waiting') {
        return jsonResponse([_waitingRow()]);
      }
      return jsonResponse({});
    });

    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => _now),
      language: 'en',
      dark: false,
    );
    await _settle(tester);

    final btn = find.byKey(const ValueKey('request-remind-p-hari'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await _settle(tester);

    expect(
      find.text(
          'Your request is in their list, but no new reminder was sent just now.'),
      findsOneWidget,
    );
    expect(find.textContaining('Reminder sent to'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------------------
  // 4. saidNotRight and admins (never says or hints who objected).
  // ---------------------------------------------------------------------------
  for (final (lang, withAdmins, withoutAdmins) in [
    (
      'en',
      'A relative said something is not right. A family admin will look: Gopal Admin or Meera Admin.',
      'A relative said something is not right. A family admin will look.',
    ),
    (
      'ne',
      'एक आफन्तलाई केही मिलेको छैन जस्तो लाग्यो। अब परिवारको व्यवस्थापकले हेर्नुहुनेछ: गोपाल व्यवस्थापक वा मीरा व्यवस्थापक।',
      'एक आफन्तलाई केही मिलेको छैन जस्तो लाग्यो। अब परिवारको व्यवस्थापकले हेर्नुहुनेछ।',
    ),
  ]) {
    testWidgets('4. saidNotRight shows quiet line with admins ($lang)',
        (tester) async {
      final api = _api((request) async {
        return switch (request.url.path) {
          '/newcomers/waiting' => jsonResponse({'items': []}),
          '/change-requests' => jsonResponse([
              _changeRow(id: 'w-1', confirmation: 'ADMIN'),
              _changeRow(id: 'w-2', confirmation: 'ADMIN'),
            ]),
          '/change-requests/my-waiting' => jsonResponse([
              _waitingRow(
                id: 'w-1',
                waitingFor: 'ADMIN',
                canConfirm: const [],
                saidNotRight: true,
                admins: const [_adminOne, _adminTwo],
              ),
              _waitingRow(
                id: 'w-2',
                waitingFor: 'ADMIN',
                canConfirm: const [],
                saidNotRight: true,
                admins: const [],
              ),
            ]),
          '/genealogy/link-requests' =>
            jsonResponse({'incoming': [], 'outgoing': []}),
          '/claims/mine' => jsonResponse([]),
          _ => jsonResponse({}),
        };
      });

      await pumpSmall(tester, WaitingScreen(api: api),
          language: lang, dark: false);
      await _settle(tester);

      expect(find.textContaining(withAdmins), findsOneWidget);
      expect(find.textContaining(withoutAdmins), findsOneWidget);
      expect(find.textContaining('Hari'), findsNothing);
      expect(find.textContaining('Sita'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('4. waiting sheet and MyChangeRequestsScreen show saidNotRight',
      (tester) async {
    final row = _waitingRow(
      id: 'w-1',
      waitingFor: 'ADMIN',
      canConfirm: const [],
      saidNotRight: true,
      admins: const [_adminOne],
    );
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1') {
        return jsonResponse(_changeRow(confirmation: 'ADMIN'));
      }
      if (request.url.path == '/change-requests/my-waiting') {
        return jsonResponse([row]);
      }
      return jsonResponse({});
    });

    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1'),
      language: 'en',
      dark: false,
    );
    await _settle(tester);
    expect(
      find.text(
          'A relative said something is not right. A family admin will look: Gopal Admin.'),
      findsOneWidget,
    );

    final item = WaitingAddition.parse(row)!;
    final all = WaitingAdditions([item]);
    await tester.pumpWidget(const SizedBox());
    await pumpSmall(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showWaitingPerson(context, api: api, item: item, all: all),
            child: const Text('Open'),
          ),
        ),
      ),
      language: 'en',
      dark: false,
    );
    await tester.tap(find.text('Open'));
    await _settle(tester);
    expect(find.byKey(const Key('waiting-said-not-right')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // ---------------------------------------------------------------------------
  // 5. targetIsYou on /change-requests/to-confirm (without inventing kinship).
  // ---------------------------------------------------------------------------
  for (final (lang, expectedSingle, expectedGroupPlace) in [
    (
      'en',
      'Maya Fictional wants to add Sarita Fictional as your parent.',
      'Your parent',
    ),
    (
      'ne',
      'माया काल्पनिक ले सरिता काल्पनिक लाई तपाईंको आमाबुबा का रूपमा थप्न चाहनुहुन्छ।',
      'तपाईंका आमाबुबा',
    ),
  ]) {
    testWidgets('5. targetIsYou says you/your instead of own name ($lang)',
        (tester) async {
      final api = _api((request) async {
        return switch (request.url.path) {
          '/profile/me' => jsonResponse({'personId': 'p-me'}),
          '/genealogy/link-requests' =>
            jsonResponse({'incoming': [], 'outgoing': []}),
          '/change-requests/to-confirm' => jsonResponse([
              {
                'id': 'tc-1',
                'group': 1,
                'type': 'ADD_PARENT',
                'requesterName': {'ne': 'माया काल्पनिक', 'en': 'Maya Fictional'},
                'personName': {'ne': 'सरिता काल्पनिक', 'en': 'Sarita Fictional'},
                'targetName': {'ne': 'मेरो नाम', 'en': 'My Own Name'},
                'targetIsYou': true,
                'livingStatus': 'LIVING',
              },
            ]),
          _ => jsonResponse({}),
        };
      });

      await pumpSmall(tester, LinkRequestsScreen(api: api),
          language: lang, dark: false);
      await _settle(tester);

      expect(find.text(expectedSingle), findsOneWidget);
      expect(find.textContaining('My Own Name'), findsNothing);
      expect(find.textContaining('मेरो नाम'), findsNothing);
      expect(find.textContaining('mother'), findsNothing);
      expect(find.textContaining('father'), findsNothing);
      expect(find.textContaining('आमा '), findsNothing);
      expect(tester.takeException(), isNull);

      // Grouped card uses "Your parent" / "तपाईंका आमाबुबा" as well.
      await tester.pumpWidget(const SizedBox());
      final groupedApi = _api((request) async {
        return switch (request.url.path) {
          '/profile/me' => jsonResponse({'personId': 'p-me'}),
          '/genealogy/link-requests' =>
            jsonResponse({'incoming': [], 'outgoing': []}),
          '/change-requests/to-confirm' => jsonResponse([
              {
                'id': 'tc-1',
                'group': 1,
                'type': 'ADD_PARENT',
                'requesterName': {'ne': 'माया काल्पनिक', 'en': 'Maya Fictional'},
                'personName': {'ne': 'सरिता काल्पनिक', 'en': 'Sarita Fictional'},
                'targetName': {'ne': 'मेरो नाम', 'en': 'My Own Name'},
                'targetIsYou': true,
                'livingStatus': 'LIVING',
              },
              {
                'id': 'tc-2',
                'group': 1,
                'type': 'ADD_CHILD',
                'requesterName': {'ne': 'माया काल्पनिक', 'en': 'Maya Fictional'},
                'personName': {'ne': 'किरण काल्पनिक', 'en': 'Kiran Fictional'},
                'targetName': {'ne': 'मेरो नाम', 'en': 'My Own Name'},
                'targetIsYou': true,
                'livingStatus': 'LIVING',
              },
            ]),
          _ => jsonResponse({}),
        };
      });
      await pumpSmall(tester, LinkRequestsScreen(api: groupedApi),
          language: lang, dark: false);
      await _settle(tester);
      expect(find.textContaining(expectedGroupPlace), findsOneWidget);
      expect(find.textContaining('My Own Name'), findsNothing);
      expect(find.textContaining('मेरो नाम'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (lang, expectedPlace, ownName) in [
    ('en', 'Your spouse', 'My Own Name'),
    ('ne', 'तपाईंका जीवनसाथी', 'मेरो नाम'),
  ]) {
    testWidgets('5. HomeDashboard uses your relation for targetIsYou ($lang)',
        (tester) async {
      final api = _api((request) async {
        return switch (request.url.path) {
          '/profile/me' => jsonResponse({
              'personId': 'p-me',
              'person': {
                'primaryNameNepali': 'मेरो नाम',
                'primaryNameEnglish': 'My Own Name',
              },
            }),
          '/change-requests/to-confirm' => jsonResponse([
              {
                'id': 'tc-1',
                'group': 1,
                'type': 'ADD_SPOUSE',
                'requesterName': {
                  'ne': 'माया काल्पनिक',
                  'en': 'Maya Fictional',
                },
                'personName': {'ne': 'हरि काल्पनिक', 'en': 'Hari Fictional'},
                'targetName': {'ne': 'मेरो नाम', 'en': 'My Own Name'},
                'targetIsYou': true,
                'livingStatus': 'LIVING',
              },
            ]),
          '/genealogy/link-requests' =>
            jsonResponse({'incoming': [], 'outgoing': []}),
          _ => jsonResponse({}),
        };
      });

      await pumpSmall(
        tester,
        Scaffold(
          body: HomeDashboard(
            api: api,
            directory: const [],
            useSliverList: true,
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
          ),
        ),
        language: lang,
        dark: false,
        height: 1200,
      );
      await _settle(tester);

      expect(find.textContaining(expectedPlace), findsOneWidget);
      expect(find.textContaining('Spouse of $ownName'), findsNothing);
      expect(find.textContaining('$ownNameको जीवनसाथी'), findsNothing);
      expect(find.textContaining(ownName), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  // ---------------------------------------------------------------------------
  // 6. Older server without any of the new fields behaves exactly as today.
  // ---------------------------------------------------------------------------
  testWidgets('6. older server without new fields looks and works as before',
      (tester) async {
    final api = _api((request) async {
      if (request.url.path == '/change-requests/w-1/ask-relatives') {
        return jsonResponse({'status': 'ASKED'});
      }
      if (request.url.path == '/change-requests/w-1') {
        return jsonResponse(_changeRow());
      }
      if (request.url.path == '/change-requests/my-waiting') {
        return jsonResponse([
          {
            'id': 'w-1',
            'type': 'ADD_CHILD',
            'personId': 'p-me',
            'name': {'en': 'Ram Fictional'},
            'gender': 'MALE',
            'livingStatus': 'LIVING',
            'waitingFor': 'RELATIVE',
            'canConfirm': [_hari],
          }
        ]);
      }
      if (request.url.path == '/profile/me') {
        return jsonResponse({'personId': 'p-me'});
      }
      if (request.url.path == '/genealogy/link-requests') {
        return jsonResponse({'incoming': [], 'outgoing': []});
      }
      if (request.url.path == '/change-requests/to-confirm') {
        return jsonResponse([
          {
            'id': 'tc-1',
            'type': 'ADD_CHILD',
            'requesterName': {'en': 'Sita Fictional'},
            'personName': {'en': 'Ram Fictional'},
            'targetName': {'en': 'Hari Fictional'},
            'livingStatus': 'LIVING',
          }
        ]);
      }
      return jsonResponse({});
    });

    await pumpSmall(
      tester,
      MyChangeRequestsScreen(api: api, initialId: 'w-1', now: () => _now),
      language: 'en',
      dark: false,
    );
    await _settle(tester);

    expect(find.byKey(const ValueKey('request-said-not-right')), findsNothing);
    expect(find.byKey(const ValueKey('request-remind-after-p-hari')),
        findsNothing);
    final btn = find.byKey(const ValueKey('request-remind-p-hari'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await _settle(tester);
    expect(find.text('Reminder sent to Hari Fictional.'), findsOneWidget);
    expect(find.text('Reminded'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(btn).onPressed, isNull);
    expect(find.byKey(const ValueKey('request-remind-after-p-hari')),
        findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pumpSmall(tester, LinkRequestsScreen(api: api),
        language: 'en', dark: false);
    await _settle(tester);
    expect(
      find.text(
          'Sita Fictional wants to add Ram Fictional as the child of Hari Fictional.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
