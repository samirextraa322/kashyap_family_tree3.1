import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/events/event_roster.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/call_person_button.dart';
import 'package:kashyap_mobile/widgets/event_party_size.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/relation_line.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

Widget _app(
  Widget child, {
  String code = 'en',
  Brightness brightness = Brightness.light,
  double scale = 1,
}) =>
    MaterialApp(
      locale: Locale(code),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(brightness: brightness, useMaterial3: true),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: inner!,
      ),
      home: child,
    );

void main() {
  group('RELATED #1: relation line', () {
    test('formats neutral wording in English and Nepali without guessing terms', () {
      expect(
        formatRelationLabel(const RelationSummary.self(), nepali: false),
        'You',
      );
      expect(
        formatRelationLabel(const RelationSummary.self(), nepali: true),
        'तपाईं',
      );
      expect(
        formatRelationLabel(const RelationSummary.relative(), nepali: false),
        'A relative',
      );
      expect(
        formatRelationLabel(const RelationSummary.relative(), nepali: true),
        'एक नातेदार',
      );
      expect(
        formatRelationLabel(
          const RelationSummary.steps(['parent', 'parent']),
          nepali: false,
        ),
        'Your parent’s parent',
      );
      expect(
        formatRelationLabel(
          const RelationSummary.steps(['spouse', 'parent', 'child']),
          nepali: false,
        ),
        'Your spouse’s parent’s child',
      );
      expect(
        formatRelationLabel(
          const RelationSummary.steps(['parent', 'parent']),
          nepali: true,
        ),
        'तपाईंको अभिभावकको अभिभावक',
      );
      expect(RelationSummary.parse({'kind': 'steps', 'steps': ['kaka']}), isNull);
      expect(RelationSummary.parse({'kind': 'steps', 'steps': []}), isNull);
    });

    test('fetches a whole page of search results in ONE batch request', () async {
      var relationCalls = 0;
      List<dynamic>? sentIds;
      final api = GenealogyApiService(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/genealogy/relations')) {
            relationCalls++;
            sentIds = (jsonDecode(req.body) as Map)['personIds'] as List;
            return _json({
              'relations': {
                'p-1': {'kind': 'self'},
                'p-2': {'kind': 'steps', 'steps': ['parent', 'parent']},
                'p-3': {'kind': 'relative'},
              },
            });
          }
          return _json({});
        }),
      )..setAuthToken('mock');
      addTearDown(api.dispose);

      final result = await fetchRelationSummaries(api, ['p-1', 'p-2', 'p-2', 'p-3']);
      expect(relationCalls, 1);
      expect(sentIds, ['p-1', 'p-2', 'p-3']);
      expect(result['p-1']?.kind, 'self');
      expect(result['p-2']?.steps, ['parent', 'parent']);
      expect(result['p-3']?.kind, 'relative');
    });

    testWidgets('search screen requests relations once and renders each line',
        (tester) async {
      var relationCalls = 0;
      final api = GenealogyApiService(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/genealogy/search')) {
            return _json({
              'items': [
                {
                  'id': 'p-1',
                  'primaryNameNepali': 'राम काल्पनिक',
                  'primaryNameEnglish': 'Ram Fictional',
                  'gender': 'MALE',
                  'livingStatus': 'LIVING',
                  'generation': 2,
                  'branchId': 'b-1',
                  'branchName': 'Branch',
                  'isClaimed': false,
                  'version': 1,
                },
                {
                  'id': 'p-2',
                  'primaryNameNepali': 'सीता काल्पनिक',
                  'primaryNameEnglish': 'Sita Fictional',
                  'gender': 'FEMALE',
                  'livingStatus': 'LIVING',
                  'generation': 2,
                  'branchId': 'b-1',
                  'branchName': 'Branch',
                  'isClaimed': false,
                  'version': 1,
                },
              ],
              'total': 2,
              'page': 1,
              'limit': 20,
              'hasMore': false,
            });
          }
          if (req.url.path.endsWith('/genealogy/relations')) {
            relationCalls++;
            return _json({
              'relations': {
                'p-1': {'kind': 'steps', 'steps': ['parent', 'parent']},
                'p-2': {'kind': 'relative'},
              },
            });
          }
          return _json({});
        }),
      )..setAuthToken('mock');
      addTearDown(api.dispose);

      await tester.pumpWidget(
        _app(
          PersonSearchScreen(
            apiService: api,
            findFamilyOnOpen: false,
            tabs: const [
              AppTabConfig(
                tab: AppTab.tree,
                labelEn: 'Tree',
                labelNe: 'वंशवृक्ष',
                glyph: AppGlyph.tree,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(relationCalls, 1);
      expect(find.text('Your parent’s parent'), findsOneWidget);
      expect(find.text('A relative'), findsOneWidget);
    });
  });

  group('RELATED #2: call button', () {
    test('sanitizes valid numbers and rejects unsafe input', () {
      expect(sanitizeDialNumber('+977 980-000-0001'), '+9779800000001');
      expect(sanitizeDialNumber('9800000001'), '9800000001');
      expect(sanitizeDialNumber('12'), isNull);
      expect(sanitizeDialNumber('tel:12345;ext=1'), isNull);
      expect(sanitizeDialNumber(null), isNull);
    });

    testWidgets('hides Call button with no hint when phone is null',
        (tester) async {
      await tester.pumpWidget(_app(const Scaffold(body: CallPersonButton(phone: null))));
      expect(find.byKey(const Key('person-action-call')), findsNothing);
      expect(find.text('Call'), findsNothing);
    });

    testWidgets('invokes kashyap/dialer channel with sanitized number',
        (tester) async {
      const channel = MethodChannel('kashyap/dialer');
      String? dialed;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'dial');
        dialed = (call.arguments as Map)['number'] as String?;
        return true;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        _app(const Scaffold(body: CallPersonButton(phone: '+977 980-000-0001'))),
      );
      await tester.tap(find.byKey(const Key('person-action-call')));
      await tester.pumpAndSettle();
      expect(dialed, '+9779800000001');
    });

    testWidgets('person page shows Call only for living adult with contactPhone',
        (tester) async {
      Future<void> pumpPerson(Map<String, dynamic> person) async {
        final api = GenealogyApiService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/genealogy/relations')) {
              return _json({
                'relations': {
                  person['id']: {'kind': 'steps', 'steps': ['spouse']},
                },
              });
            }
            return _json(person);
          }),
        )..setAuthToken('mock');
        addTearDown(api.dispose);
        await tester.pumpWidget(
          _app(PersonDetailScreen(personId: person['id'] as String, apiService: api)),
        );
        await tester.pumpAndSettle();
      }

      await pumpPerson({
        'id': 'p-live',
        'primaryNameNepali': 'हरि काल्पनिक',
        'primaryNameEnglish': 'Hari Fictional',
        'gender': 'MALE',
        'livingStatus': 'LIVING',
        'isMinorProtected': false,
        'contactPhone': '+9779800000002',
        'parents': [],
        'spouses': [],
        'children': [],
      });
      expect(find.byKey(const Key('person-action-call')), findsOneWidget);
      expect(find.text('Your spouse'), findsOneWidget);

      await pumpPerson({
        'id': 'p-minor',
        'primaryNameNepali': 'बाल काल्पनिक',
        'primaryNameEnglish': 'Child Fictional',
        'gender': 'MALE',
        'livingStatus': 'LIVING',
        'isMinorProtected': true,
        'contactPhone': '+9779800000003',
        'parents': [],
        'spouses': [],
        'children': [],
      });
      expect(find.byKey(const Key('person-action-call')), findsNothing);
    });
  });

  group('RELATED #3: event household headcount', () {
    testWidgets('picker steps 1..20 and clears', (tester) async {
      int? current = 1;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: EventPartySizePicker(
                value: current,
                enabled: true,
                onChanged: (next) => setState(() => current = next),
              ),
            ),
          ),
        ),
      );
      expect(find.text('1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('party-size-inc')));
      await tester.pumpAndSettle();
      expect(current, 2);
      await tester.tap(find.byKey(const ValueKey('party-size-clear')));
      await tester.pumpAndSettle();
      expect(current, isNull);
    });

    testWidgets(
        'roster screen shows People coming total, per-row numbers, and double-count warning at 320px 2x dark',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final api = GenealogyApiService(
        client: MockClient((req) async => _json({
              'eventId': 'ev-1',
              'askPartySize': true,
              'counts': {
                'going': 2,
                'maybe': 0,
                'declined': 0,
                'notGoing': 0,
                'awaiting': 0,
                'total': 2,
                'peopleComing': 34,
                'partyReplies': 12,
                'possibleDoubleCount': true,
              },
              'people': [
                {
                  'personId': 'p-1',
                  'displayName': 'Fictional Asha',
                  'response': 'GOING',
                  'hasApp': true,
                  'partySize': 4,
                },
                {
                  'personId': 'p-2',
                  'displayName': 'Fictional Bina',
                  'response': 'GOING',
                  'hasApp': false,
                  'proxyByName': 'Fictional Asha',
                  'partySize': 2,
                },
              ],
            })),
      )..setAuthToken('mock');
      addTearDown(api.dispose);

      await tester.pumpWidget(
        _app(
          EventRosterScreen(
            api: api,
            event: const {
              'id': 'ev-1',
              'title': 'Fictional Puja',
              'startsAt': '2999-11-10T04:15:00Z',
              'lifecycleState': 'ACTIVE',
            },
          ),
          brightness: Brightness.dark,
          scale: 2.0,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('People coming: 34 (from 12 replies)'), findsOneWidget);
      expect(
        find.text('Two people from one house answered. This total may count someone twice.'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('4'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('4'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('2'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rosterShareText includes counts only when headcount is enabled',
        (tester) async {
      late BuildContext captured;
      await tester.pumpWidget(_app(Builder(builder: (c) {
        captured = c;
        return const SizedBox.shrink();
      })));

      final plain = EventRoster.fromJson({
        'eventId': 'e1',
        'people': [
          {'displayName': 'Asha Fictional', 'response': 'GOING', 'hasApp': true},
        ],
      });
      final plainText = rosterShareText(
        captured,
        plain,
        title: 'Puja',
        dateLine: 'Today',
        over: false,
      );
      expect(plainText.contains('People coming:'), isFalse);

      final counted = EventRoster.fromJson({
        'eventId': 'e1',
        'askPartySize': true,
        'counts': {'peopleComing': 4, 'partyReplies': 1},
        'people': [
          {
            'displayName': 'Asha Fictional',
            'response': 'GOING',
            'hasApp': true,
            'partySize': 4,
          },
        ],
      });
      final countedText = rosterShareText(
        captured,
        counted,
        title: 'Puja',
        dateLine: 'Today',
        over: false,
      );
      expect(countedText.contains('People coming: 4 (from 1 reply)'), isTrue);
      expect(countedText.contains('Asha Fictional (4)'), isTrue);
    });
  });
}
