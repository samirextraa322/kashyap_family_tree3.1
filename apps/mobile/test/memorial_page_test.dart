import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_form.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_page.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/arch_frame.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

const _personId = '11111111-1111-4111-8111-111111111111';
const _shortNameEn = 'Hari Adhikari (Test)';
const _longNameEn =
    'Ramakanta Prasad Sharma Adhikari Fictional Long Name For Wrapping Test';
const _longNameNe =
    'रमाकान्त प्रसाद शर्मा अधिकारी काल्पनिक लामो नाम परीक्षणको लागि';
const _tithiTextNe = 'पौष शुक्ल पूर्णिमा (असली पाठ)';
const _tithiTextEn = 'Poush Shukla Purnima - family note verbatim';
const _biographySample =
    'Lived quietly in the hills and taught grandchildren about farming and kindness.';

Map<String, dynamic> _memorialJson({
  String? deathDateAd = '2021-11-04',
  String? biography = _biographySample,
  Map<String, dynamic>? deathTithi,
}) =>
    <String, dynamic>{
      'personId': _personId,
      'livingStatus': 'DECEASED',
      'deathDateAd': deathDateAd,
      'biography': biography,
      'deathTithi': deathTithi,
      'createdAt': '2025-01-10T00:00:00.000Z',
    };

GenealogyApiService _makeApi(
  Future<http.Response> Function(http.Request request) handler, {
  String? token = 'fictional-session',
}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient(handler),
  );
  if (token != null) {
    api.setAuthToken(token);
  }
  addTearDown(api.dispose);
  return api;
}

Widget _wrap(
  Widget home, {
  String locale = 'en',
  double textScale = 1.0,
  bool disableAnimations = false,
}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
        ),
        child: home,
      ),
    );

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('MemorialPage states', () {
    testWidgets('shows loading state before the API responds', (tester) async {
      final gate = Completer<http.Response>();
      final api = _makeApi((request) {
        expect(request.method, 'GET');
        expect(request.url.path, '/genealogy/people/$_personId/memorial');
        return gate.future;
      });

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _shortNameEn),
      ));
      await tester.pump();

      expect(find.byType(LoadingPerson), findsOneWidget);

      gate.complete(jsonResponse(_memorialJson()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('memorial-name')), findsOneWidget);
    });

    testWidgets(
      'shows verified Tithi word for word with source, note, dates, and story',
      (tester) async {
        final api = _makeApi((_) async {
          return jsonResponse(_memorialJson(
            deathTithi: <String, dynamic>{
              'text': _tithiTextNe,
              'source': 'PRIEST_RECORD',
              'note': 'Recorded in the family notebook',
              'verified': true,
              'verifiedAt': '2025-02-01T00:00:00.000Z',
            },
          ));
        });

        await tester.pumpWidget(_wrap(
          MemorialPage(
            api: api,
            personId: _personId,
            name: _shortNameEn,
            birthDateLabel: '1940-02-12',
          ),
        ));
        await tester.pumpAndSettle();

        expect(find.byType(RoundFrame), findsOneWidget);
        expect(find.text(_shortNameEn), findsOneWidget);
        expect(find.text('In memory'), findsOneWidget);
        expect(find.text('1940-02-12 — Thu, 4 Nov 2021'), findsOneWidget);
        expect(find.text(_tithiTextNe), findsOneWidget);
        expect(find.text('Verified'), findsOneWidget);
        expect(find.text('Source: Priest or guide’s record'), findsOneWidget);
        expect(find.text('Recorded in the family notebook'), findsOneWidget);
        expect(find.text(_biographySample), findsOneWidget);
      },
    );

    testWidgets(
      'shows unverified Tithi word for word with Not yet verified pill',
      (tester) async {
        final api = _makeApi((_) async {
          return jsonResponse(_memorialJson(
            deathDateAd: null,
            biography: null,
            deathTithi: <String, dynamic>{
              'text': _tithiTextEn,
              'source': 'FAMILY_KNOWLEDGE',
              'note': null,
              'verified': false,
              'verifiedAt': null,
            },
          ));
        });

        await tester.pumpWidget(_wrap(
          MemorialPage(api: api, personId: _personId, name: _shortNameEn),
        ));
        await tester.pumpAndSettle();

        expect(find.text(_tithiTextEn), findsOneWidget);
        expect(find.text('Not yet verified'), findsOneWidget);
        expect(find.text('Source: Family knowledge'), findsOneWidget);
        expect(find.byKey(const Key('memorial-dates')), findsNothing);
        expect(find.byKey(const Key('memorial-biography')), findsNothing);
      },
    );

    testWidgets(
      'shows empty state with propose button for signed-in member on MEMORIAL_NOT_FOUND',
      (tester) async {
        final api = _makeApi((_) async {
          return jsonResponse(
            <String, dynamic>{
              'errorCode': 'MEMORIAL_NOT_FOUND',
              'message': 'Memorial not found',
            },
            404,
          );
        });

        await tester.pumpWidget(_wrap(
          MemorialPage(api: api, personId: _personId, name: _shortNameEn),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('memorial-empty-message')), findsOneWidget);
        expect(find.byKey(const Key('memorial-propose-button')), findsOneWidget);
        expect(find.text('Add a memorial page'), findsOneWidget);
      },
    );

    testWidgets('hides propose button when canPropose is false', (tester) async {
      final api = _makeApi((_) async {
        return jsonResponse(
          <String, dynamic>{
            'errorCode': 'MEMORIAL_NOT_FOUND',
            'message': 'Memorial not found',
          },
          404,
        );
      });

      await tester.pumpWidget(_wrap(
        MemorialPage(
          api: api,
          personId: _personId,
          name: _shortNameEn,
          canPropose: false,
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('memorial-empty-message')), findsOneWidget);
      expect(find.byKey(const Key('memorial-propose-button')), findsNothing);
    });

    testWidgets('shows not-allowed state on 403 without propose button',
        (tester) async {
      final api = _makeApi((_) async {
        return jsonResponse(
          <String, dynamic>{'errorCode': 'FORBIDDEN', 'message': 'Denied'},
          403,
        );
      });

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _shortNameEn),
      ));
      await tester.pumpAndSettle();

      expect(
        find.text('You do not have permission to view this memorial.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('memorial-propose-button')), findsNothing);
    });

    testWidgets('shows unavailable state on PERSON_NOT_FOUND without propose',
        (tester) async {
      final api = _makeApi((_) async {
        return jsonResponse(
          <String, dynamic>{
            'errorCode': 'PERSON_NOT_FOUND',
            'message': 'Not found',
          },
          404,
        );
      });

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _shortNameEn),
      ));
      await tester.pumpAndSettle();

      expect(find.text('This person is not available.'), findsOneWidget);
      expect(find.byKey(const Key('memorial-propose-button')), findsNothing);
    });

    testWidgets('shows forbidden state when signed out', (tester) async {
      var requests = 0;
      final api = _makeApi((_) async {
        requests++;
        return jsonResponse(_memorialJson());
      }, token: null);

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _shortNameEn),
      ));
      await tester.pumpAndSettle();

      expect(requests, 0);
      expect(
        find.text('You do not have permission to view this memorial.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('memorial-propose-button')), findsNothing);
    });

    testWidgets('shows offline state and retries successfully', (tester) async {
      var attempt = 0;
      final api = _makeApi((request) async {
        // The page also asks which features are on; that is not the memorial.
        if (request.url.path == '/capabilities') return jsonResponse({});
        attempt++;
        if (attempt == 1) {
          throw Exception('Network down');
        }
        return jsonResponse(_memorialJson());
      });

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _shortNameEn),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('memorial-retry-button')), findsOneWidget);
      await _tapVisible(tester, find.byKey(const Key('memorial-retry-button')));

      expect(attempt, 2);
      expect(find.byKey(const Key('memorial-name')), findsOneWidget);
      expect(find.text(_biographySample), findsOneWidget);
    });

    testWidgets('clears loaded memorial when the session changes',
        (tester) async {
      final api = _makeApi((_) async => jsonResponse(_memorialJson()));

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _shortNameEn),
      ));
      await tester.pumpAndSettle();
      expect(find.text(_biographySample), findsOneWidget);

      api.setAuthToken('different-account');
      await tester.pumpAndSettle();

      expect(find.text(_biographySample), findsNothing);
      expect(
        find.text('Your sign-in changed. Reopen this memorial page.'),
        findsOneWidget,
      );
    });
  });

  group('MemorialForm submission and errors', () {
    Future<void> fillValidDraft(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const Key('memorial-birth-date-ad')),
        '2002-04-02',
      );
      await tester.enterText(
        find.byKey(const Key('memorial-death-date-ad')),
        '2077-05-30',
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));

      await tester.enterText(
        find.byKey(const Key('memorial-tithi-input')),
        _tithiTextNe,
      );
      await _tapVisible(
        tester,
        find.byKey(const Key('memorial-tithi-source-DOCUMENT')),
      );
      await tester.enterText(
        find.byKey(const Key('memorial-tithi-note-input')),
        'From old diary',
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));

      await tester.enterText(
        find.byKey(const Key('memorial-biography-input')),
        _biographySample,
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));

      expect(find.byKey(const Key('memorial-review-notice')), findsOneWidget);
      expect(
        find.text('Family reviewers will check this before it appears.'),
        findsOneWidget,
      );
      expect(find.text(_tithiTextNe), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('memorial-reason-input')),
        'Confirmed by family elders',
      );
    }

    testWidgets('sends exact MEMORIAL body once even on double tap',
        (tester) async {
      final sent = <http.Request>[];
      final gate = Completer<http.Response>();
      final api = _makeApi((request) {
        sent.add(request);
        return gate.future;
      });

      bool? poppedResult;
      await tester.pumpWidget(_wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  poppedResult = await Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(
                      builder: (_) => MemorialForm(
                        api: api,
                        personId: _personId,
                        personName: _shortNameEn,
                        today: '2026-12-24',
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await _tapVisible(tester, find.text('Open'));
      await fillValidDraft(tester);

      final submit = find.byKey(const Key('memorial-form-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pump();
      await tester.tap(submit, warnIfMissed: false);
      await tester.pump();

      expect(sent.length, 1);
      final req = sent.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/change-requests');
      expect(req.headers['Idempotency-Key'], isNotEmpty);
      expect(jsonDecode(req.body), <String, dynamic>{
        'targetPersonId': _personId,
        'type': 'MEMORIAL',
        'proposedChanges': <String, dynamic>{
          'birthDateBs': '2002-04-02',
          'deathDateBs': '2077-05-30',
          'deathTithi': <String, dynamic>{
            'text': _tithiTextNe,
            'source': 'DOCUMENT',
            'note': 'From old diary',
          },
          'biography': _biographySample,
        },
        'reason': 'Confirmed by family elders',
      });

      gate.complete(jsonResponse(<String, dynamic>{'id': 'req-1'}, 201));
      await tester.pumpAndSettle();
      expect(poppedResult, isTrue);
    });

    testWidgets(
      'MEMORIAL_ALREADY_PENDING keeps entered text and reuses Idempotency-Key on retry',
      (tester) async {
        final keys = <String?>[];
        final api = _makeApi((request) async {
          keys.add(request.headers['Idempotency-Key']);
          return jsonResponse(
            <String, dynamic>{
              'errorCode': 'MEMORIAL_ALREADY_PENDING',
              'message': 'Already pending',
            },
            409,
          );
        });

        await tester.pumpWidget(_wrap(
          MemorialForm(
            api: api,
            personId: _personId,
            personName: _shortNameEn,
            today: '2026-12-24',
          ),
        ));
        await fillValidDraft(tester);

        await _tapVisible(tester, find.byKey(const Key('memorial-form-submit')));
        expect(
          find.text(
            'A memorial proposal for this person is already waiting for review.',
          ),
          findsOneWidget,
        );
        expect(find.text('Confirmed by family elders'), findsOneWidget);
        expect(find.text(_tithiTextNe), findsOneWidget);
        expect(find.text(_biographySample), findsOneWidget);

        await _tapVisible(tester, find.byKey(const Key('memorial-form-submit')));
        expect(keys.length, 2);
        expect(keys[0], isNotNull);
        expect(keys[0], keys[1]);
      },
    );

    testWidgets('server validation error keeps entered text', (tester) async {
      final api = _makeApi((_) async {
        return jsonResponse(
          <String, dynamic>{
            'errorCode': 'DEATH_BEFORE_BIRTH',
            'message': 'Death before birth',
          },
          400,
        );
      });

      await tester.pumpWidget(_wrap(
        MemorialForm(
          api: api,
          personId: _personId,
          personName: _shortNameEn,
          today: '2026-12-24',
        ),
      ));
      await fillValidDraft(tester);

      await _tapVisible(tester, find.byKey(const Key('memorial-form-submit')));
      expect(
        find.text('The death date cannot be before the birth date.'),
        findsOneWidget,
      );
      expect(find.text('Confirmed by family elders'), findsOneWidget);
      expect(find.text(_biographySample), findsOneWidget);
    });

    testWidgets('client validation catches missing Tithi source and bad dates',
        (tester) async {
      var requests = 0;
      final api = _makeApi((_) async {
        requests++;
        return jsonResponse(<String, dynamic>{'id': 'req-1'}, 201);
      });

      await tester.pumpWidget(_wrap(
        MemorialForm(
          api: api,
          personId: _personId,
          personName: _shortNameEn,
          today: '2026-12-24',
        ),
      ));

      await tester.enterText(
        find.byKey(const Key('memorial-death-date-ad')),
        '2077-13-01',
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
      expect(
        find.text('Death date must be a real BS date: year, month and day.'),
        findsOneWidget,
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-calendar-ad')));
      await tester.enterText(
        find.byKey(const Key('memorial-death-date-ad')),
        '2020-02-30',
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
      expect(find.byKey(const Key('memorial-step-error')), findsOneWidget);
      expect(
        find.text('Death date must be a real AD date: year, month and day.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('memorial-death-date-ad')),
        '2020-02-28',
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));

      await tester.enterText(
        find.byKey(const Key('memorial-tithi-input')),
        _tithiTextEn,
      );
      await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
      expect(
        find.text('Select where this Tithi came from.'),
        findsOneWidget,
      );
      expect(requests, 0);
    });

    testWidgets('does not offer adding a new person', (tester) async {
      final api = _makeApi((_) async => jsonResponse(<String, dynamic>{}));

      await tester.pumpWidget(_wrap(
        MemorialForm(
          api: api,
          personId: _personId,
          personName: _shortNameEn,
          today: '2026-12-24',
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('new person'), findsNothing);
      expect(find.textContaining('Add a person'), findsNothing);
    });

    testWidgets('clears form when session changes', (tester) async {
      final api = _makeApi((_) async => jsonResponse(<String, dynamic>{}));

      await tester.pumpWidget(_wrap(
        MemorialForm(
          api: api,
          personId: _personId,
          personName: _shortNameEn,
          today: '2026-12-24',
        ),
      ));
      await tester.enterText(
        find.byKey(const Key('memorial-birth-date-ad')),
        '1945-04-02',
      );

      api.setAuthToken('other-account');
      await tester.pumpAndSettle();

      expect(
        find.text('Your sign-in changed. Reopen this form.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('memorial-birth-date-ad')), findsNothing);
    });
  });

  group('360 wide, text scale 1.5, long names (en and ne)', () {
    for (final locale in ['en', 'ne']) {
      final name = locale == 'ne' ? _longNameNe : _longNameEn;

      testWidgets('MemorialPage loaded has no overflow in $locale',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = _makeApi((_) async {
          return jsonResponse(_memorialJson(
            deathTithi: <String, dynamic>{
              'text': locale == 'ne' ? _tithiTextNe : _tithiTextEn,
              'source': 'PRIEST_RECORD',
              'note': locale == 'ne'
                  ? 'पुरोहितको पुरानो टिपोट अनुसार राखिएको'
                  : 'Recorded from an old family notebook',
              'verified': false,
              'verifiedAt': null,
            },
          ));
        });

        await tester.pumpWidget(_wrap(
          MemorialPage(
            api: api,
            personId: _personId,
            name: name,
            birthDateLabel: '1938-01-12',
          ),
          locale: locale,
          textScale: 1.5,
          disableAnimations: true,
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text(name), findsOneWidget);
      });

      testWidgets('MemorialPage empty state has no overflow in $locale',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = _makeApi((_) async {
          return jsonResponse(
            <String, dynamic>{
              'errorCode': 'MEMORIAL_NOT_FOUND',
              'message': 'Memorial not found',
            },
            404,
          );
        });

        await tester.pumpWidget(_wrap(
          MemorialPage(api: api, personId: _personId, name: name),
          locale: locale,
          textScale: 1.5,
          disableAnimations: true,
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('memorial-propose-button')), findsOneWidget);
      });

      testWidgets('MemorialForm all steps have no overflow in $locale',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = _makeApi((_) async => jsonResponse(<String, dynamic>{}));

        await tester.pumpWidget(_wrap(
          MemorialForm(
            api: api,
            personId: _personId,
            personName: name,
            today: '2026-12-24',
          ),
          locale: locale,
          textScale: 1.5,
          disableAnimations: true,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const Key('memorial-tithi-input')),
          locale == 'ne' ? _tithiTextNe : _tithiTextEn,
        );
        await _tapVisible(
          tester,
          find.byKey(const Key('memorial-tithi-source-FAMILY_KNOWLEDGE')),
        );
        expect(tester.takeException(), isNull);

        await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const Key('memorial-biography-input')),
          _biographySample,
        );
        await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('memorial-review-notice')), findsOneWidget);
      });
    }

    testWidgets('Nepali memorial page omits shraddha wording under add-day button',
        (tester) async {
      final api = _makeApi((request) async {
        if (request.url.path == '/capabilities') return jsonResponse({});
        return jsonResponse(_memorialJson());
      });

      await tester.pumpWidget(_wrap(
        MemorialPage(api: api, personId: _personId, name: _longNameNe),
        locale: 'ne',
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('memorial-add-day')), findsOneWidget);
      expect(find.text('सम्झनाको मिति परिवारले नै छान्छ।'), findsOneWidget);
      expect(find.textContaining('श्राद्ध'), findsNothing);
    });
  });
}
