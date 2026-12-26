import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/claim_profile_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'heritage_ui_test.dart' show capture, loadHeritageFonts, snapshots;
import 'native_session_test.dart' show jsonResponse;

const incomplete = <String, dynamic>{
  'id': 'fictional-member',
  'onboarding': {
    'required': true,
    'completed': false,
    'familyStatus': 'UNLINKED'
  },
};

void main() {
  if (snapshots.isNotEmpty) setUpAll(loadHeritageFonts);
  Future<void> render(WidgetTester tester, GenealogyApiService api) async {
    await tester.pumpWidget(MaterialApp(
        home: PersonalProfileGate(
            api: api,
            onSignOut: () async {},
            content: (findFamily, _) => Scaffold(
                body: Text(findFamily
                    ? 'Find my family destination'
                    : 'Home destination')))));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String key) async {
    final button = find.byKey(Key(key));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// Answers both steps and stops with Save in view.
  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(
        find.byKey(const Key('onboarding-name')), 'Fictional Member');
    await press(tester, 'onboarding-next');
    await tester.enterText(
        find.byKey(const Key('onboarding-birth')), '२०००-०२-२९');
    await tester.ensureVisible(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
  }

  testWidgets('a refused change of an under-18 date says who can correct it', (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'GET') return jsonResponse(incomplete);
      return jsonResponse({'errorCode': 'MINOR_BIRTH_DATE_LOCKED', 'message': 'Locked'}, 403);
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await render(tester, api);
    await fill(tester);
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('branch admin'), findsWidgets);
    expect(find.textContaining('Profile was not saved'), findsNothing);
  });

  testWidgets(
      'required self profile gates family UI and submits original date before continuing',
      (tester) async {
    Map<String, dynamic>? submitted;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'GET') {
        return jsonResponse(incomplete);
      }
      expect(request.url.path, '/profile/onboarding');
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      return jsonResponse({
        'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
      });
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await render(tester, api);
    expect(find.text('Home destination'), findsNothing);
    await fill(tester);
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    expect(submitted, {
      'fullName': 'Fictional Member',
      'nameLanguage': 'en',
      'birthDate': {'calendar': 'AD', 'value': '2000-02-29'}
    });
    // The family step comes first, once, and Skip goes Home.
    expect(find.text('Your family'), findsOneWidget);
    expect(find.text('Home destination'), findsNothing);
    await press(tester, 'family-step-skip');
    expect(find.text('Home destination'), findsOneWidget);
    expect(find.text('Your family'), findsNothing);
  });

  for (final (name, language) in [
    ('Fictional Member', 'en'),
    ('काल्पनिक सदस्य', 'ne'),
    ('Fictional सदस्य', 'ne'),
  ]) {
    testWidgets('the name language is read from the letters of "$name"',
        (tester) async {
      Map<String, dynamic>? submitted;
      final api = GenealogyApiService(client: MockClient((request) async {
        if (request.method == 'GET') return jsonResponse(incomplete);
        submitted = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse({
          'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
        });
      }))
        ..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await render(tester, api);
      expect(find.text('Name language'), findsNothing);
      await tester.enterText(find.byKey(const Key('onboarding-name')), name);
      await press(tester, 'onboarding-next');
      await tester.enterText(
          find.byKey(const Key('onboarding-birth')), '2000-02-29');
      // Read from the letters, so there is nothing to check or show.
      expect(find.text('Name language'), findsNothing);
      await press(tester, 'onboarding-save');
      expect(submitted!['nameLanguage'], language);
    });
  }

  testWidgets('missing required name and complete DOB send no mutation',
      (tester) async {
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method != 'GET') {
        writes++;
      }
      return jsonResponse(incomplete);
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await render(tester, api);
    expect(find.text('1 of 2'), findsOneWidget);
    await press(tester, 'onboarding-next');
    expect(writes, 0);
    expect(find.textContaining('Full name is required'), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('onboarding-name')), 'Fictional Member');
    await press(tester, 'onboarding-next');
    await press(tester, 'onboarding-save');
    expect(writes, 0);
    expect(
        find.textContaining('Enter your complete birth date'), findsOneWidget);
    expect(find.text('2 of 2'), findsOneWidget);
  });

  testWidgets('invalid Gregorian leap date is kept on the form and never sent',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      expect(request.method, 'GET');
      return jsonResponse(incomplete);
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await render(tester, api);
    final birthField = find.byKey(const Key('onboarding-birth'));
    await tester.enterText(
        find.byKey(const Key('onboarding-name')), 'Fictional Member');
    await press(tester, 'onboarding-next');
    await tester.enterText(birthField, '2001-02-29');
    await press(tester, 'onboarding-save');
    expect(find.text('This date does not exist. Please check it.'), findsOneWidget);
    expect(tester.widget<TextFormField>(birthField).controller!.text,
        '2001-02-29');
  });

  testWidgets(
      'save requires confirmed completion and retains entered details on failure',
      (tester) async {
    final api = GenealogyApiService(
        client: MockClient((request) async => jsonResponse(
            request.method == 'GET' ? incomplete : {'status': 'UNKNOWN'})))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await render(tester, api);
    await fill(tester);
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    expect(find.text('Home destination'), findsNothing);
    expect(find.text('Your family'), findsNothing);
    expect(find.textContaining('Profile was not saved'), findsOneWidget);
    // Back never loses an answer.
    expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('onboarding-birth')))
            .controller!
            .text,
        '2000-02-29');
    await press(tester, 'onboarding-back');
    expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('onboarding-name')))
            .controller!
            .text,
        'Fictional Member');
  });

  testWidgets(
      'duplicate tap commits once and replacement session cannot receive late save',
      (tester) async {
    var writes = 0;
    final response = Completer<void>();
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'GET') {
        return jsonResponse(incomplete);
      }
      writes++;
      await response.future;
      return jsonResponse({
        'onboarding': {'completed': true}
      });
    }))
      ..setAuthToken('original-session');
    addTearDown(api.dispose);
    await render(tester, api);
    await fill(tester);
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pump();
    expect(writes, 1);
    api.setAuthToken('replacement-session');
    await tester.pump();
    expect(find.byKey(const Key('onboarding-name')), findsNothing);
    expect(find.byKey(const Key('onboarding-save')), findsNothing);
    response.complete();
    await tester.pumpAndSettle();
    expect(find.text('Home destination'), findsNothing);
    expect(find.text('Your family'), findsNothing);
    expect(find.text('Your sign-in changed'), findsOneWidget);
  });

  testWidgets('legacy linked or older API profile does not force unknown DOB',
      (tester) async {
    final api = GenealogyApiService(
        client: MockClient(
            (_) async => jsonResponse({'personId': 'fictional-legacy-person'})))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await render(tester, api);
    expect(find.text('Home destination'), findsOneWidget);
  });

  testWidgets(
      'saving in the app offers family, then Home leads to the trusted invitation entry',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      switch (request.url.path) {
        case '/auth/mfa/status':
          return jsonResponse(
              {'required': false, 'verified': false, 'enrolled': false});
        case '/profile/me':
          return jsonResponse(incomplete);
        case '/profile/onboarding':
          return jsonResponse({
            'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
          });
        case '/genealogy/search':
          return jsonResponse({'items': [], 'total': 0});
        default:
          return jsonResponse({}, 404);
      }
    }));
    addTearDown(api.dispose);
    if (snapshots.isNotEmpty) {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    await tester.pumpWidget(RepaintBoundary(
        key: const Key('capture'),
        child: KashyapApp(apiService: api, initialToken: 'fictional-session')));
    await tester.pumpAndSettle();
    await capture(tester, 'first-run-personal-profile');
    await fill(tester);
    await tester.tap(find.byKey(const Key('onboarding-save')));
    await tester.pumpAndSettle();
    await capture(tester, 'first-run-your-family');
    await press(tester, 'family-step-skip');
    expect(
        tester
            .widget<HeritageNavigation>(find.byType(HeritageNavigation))
            .selected,
        AppTab.home);
    await tester.tap(find.text('Tree'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Find my family'), findsOneWidget);
    await capture(tester, 'first-run-family-discovery');
    await tester.tap(find.textContaining('Use the admin’s code'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('person-invitation-token')), findsOneWidget);
    await capture(tester, 'first-run-family-invitation');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('returning unlinked members can redeem an invitation from Home',
      (tester) async {
    var redeems = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      switch (request.url.path) {
        case '/auth/mfa/status':
          return jsonResponse(
              {'required': false, 'verified': false, 'enrolled': false});
        case '/profile/me':
          return jsonResponse({
            'onboarding': {
              'required': false,
              'completed': true,
              'familyStatus': 'UNLINKED'
            }
          });
        case '/genealogy/search':
          return jsonResponse({'items': [], 'total': 0});
        case '/person-invitations/redeem':
          redeems++;
          expect(request.method, 'POST');
          expect(jsonDecode(request.body), {'token': 'a' * 43});
          return jsonResponse(
              {'status': 'LINKED', 'personId': 'fictional-person'});
        default:
          return jsonResponse({}, 404);
      }
    }));
    addTearDown(api.dispose);
    await tester.pumpWidget(
        KashyapApp(apiService: api, initialToken: 'fictional-session'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<HeritageNavigation>(find.byType(HeritageNavigation))
            .selected,
        AppTab.home);
    await tester.tap(find.text('Tree'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Use the admin’s code'));
    await tester.pumpAndSettle();
    expect(redeems, 0);
    await tester.enterText(
        find.byKey(const Key('person-invitation-token')), 'a' * 43);
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.pumpAndSettle();
    expect(find.textContaining('connected to your name in the family tree'),
        findsOneWidget);
    expect(redeems, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Use the admin’s code'), findsNothing);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Find my family'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('family discovery distinguishes first visit, no match and retry',
      (tester) async {
    var searches = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      switch (request.url.path) {
        case '/auth/mfa/status':
          return jsonResponse(
              {'required': false, 'verified': false, 'enrolled': false});
        case '/profile/me':
          return jsonResponse({
            'onboarding': {
              'required': false,
              'completed': true,
              'familyStatus': 'UNLINKED'
            }
          });
        case '/genealogy/search':
          searches++;
          return searches == 2
              ? jsonResponse({'message': 'internal search detail'}, 503)
              : jsonResponse({'items': [], 'total': 0});
        default:
          return jsonResponse([], 200);
      }
    }));
    addTearDown(api.dispose);
    await tester.pumpWidget(
        KashyapApp(apiService: api, initialToken: 'fictional-session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tree'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a name in Nepali or English.'), findsOneWidget);
    expect(find.textContaining('No matching records'), findsNothing);
    expect(searches, 1);
    await tester.enterText(
        find.byKey(const Key('family-search-query')), 'Fictional relative');
    await tester.pumpAndSettle();
    expect(find.text('Retry search'), findsOneWidget);
    expect(find.textContaining('internal search detail'), findsNothing);
    await tester.ensureVisible(find.text('Retry search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry search'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No matching records'), findsOneWidget);
    expect(find.byKey(const Key('family-search-ask')), findsOneWidget);
    expect(searches, 3);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only an eligible result offers review of the existing record',
      (tester) async {
    final requests = <String>[];
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path == '/auth/mfa/status') {
        return jsonResponse({'required': false, 'verified': false, 'enrolled': false});
      }
      if (request.url.path == '/profile/me') {
        return jsonResponse({
          'onboarding': {
            'required': false, 'completed': true, 'familyStatus': 'UNLINKED',
          },
        });
      }
      if (request.url.path != '/genealogy/search') return jsonResponse([]);
      if (request.url.queryParameters['query']?.isNotEmpty != true) {
        return jsonResponse({'items': [], 'total': 0});
      }
      requests.add('${request.method} ${request.url.path}');
      return jsonResponse({
        'items': [
          {
            'id': 'fictional-claimed',
            'primaryNameNepali': 'काल्पनिक अभिलेख',
            'branchName': 'Fictional South branch',
            'generation': 7,
            'livingStatus': 'LIVING',
            'isClaimed': true,
          },
          {
            'id': 'fictional-candidate',
            'primaryNameNepali': 'काल्पनिक सदस्य',
            'branchName': 'Fictional North branch',
            'generation': 6,
            'livingStatus': 'LIVING',
          },
        ],
        'total': 2
      });
    }));
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(480, 1250));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        KashyapApp(apiService: api, initialToken: 'fictional-session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tree'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('family-search-query')), 'Fictional');
    await tester.pumpAndSettle();
    expect(requests, ['GET /genealogy/search']);
    expect(find.text('Retry search'), findsNothing);
    final review = find.text('This is my record');
    final claimed = find.textContaining('Fictional South branch');
    expect(claimed, findsOneWidget);
    final claimedCard = find.ancestor(of: claimed, matching: find.byType(Card));
    expect(find.descendant(of: claimedCard, matching: review), findsNothing);
    expect(find.textContaining('Fictional North branch · Generation 6'),
        findsOneWidget);
    expect(review, findsOneWidget);
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ClaimProfileScreen>(find.byType(ClaimProfileScreen))
            .personId,
        'fictional-candidate');
  });

  testWidgets(
      'invitation paste trims whitespace and rejected codes have a recovery path',
      (tester) async {
    final token = 'a' * 43;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': '  $token\n'} : null);
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final api = GenealogyApiService(client: MockClient((request) async {
      expect(jsonDecode(request.body), {'token': token});
      return jsonResponse({'message': 'internal failure detail'}, 400);
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: PersonInvitationScreen(api: api)));
    await tester.tap(find.text('Paste code'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('person-invitation-token')))
            .controller!
            .text,
        token);
    await tester.tap(find.byKey(const Key('person-invitation-redeem')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ask your family admin for a new code'),
        findsOneWidget);
    expect(find.textContaining('internal failure detail'), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('ne')]) {
    testWidgets(
        'Onboarding birth date page renders at 360px and 1.5x text scale in ${locale.languageCode}',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = GenealogyApiService(
        client: MockClient((_) async => jsonResponse(incomplete)),
      )..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: PersonalProfileOnboarding(
            api: api,
            profile: const {
              'id': 'fictional-member',
              'personalProfile': {
                'fullName': 'Prakash Bahadur Adhikari Fictional',
                'nameLanguage': 'en',
                'birthDate': {'calendar': 'AD', 'value': '1995-04-12'},
              },
            },
            onCompleted: (_) {},
            onSignOut: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await press(tester, 'onboarding-next');
      expect(find.byKey(const Key('onboarding-save')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
