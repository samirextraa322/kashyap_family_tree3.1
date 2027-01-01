import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/family_visibility_choice.dart';
import 'package:kashyap_mobile/widgets/profile_photo_editor.dart';
import 'native_session_test.dart' show jsonResponse;

String accountToken(String owner) =>
    'fixture.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': owner
        })))}.fixture';

Map<String, dynamic> privateProfile(String owner) => {
      'personId': 'fictional-person',
      'avatarAssetId': '$owner-private-avatar',
      'person': {
        'currentAddress': '$owner-private-address',
        'occupation': '$owner-private-occupation',
        'education': '$owner-private-education',
        'biography': '$owner-private-biography',
      },
      'privacy': {
        'profileVisibility': 'PRIVATE',
        'contactVisibility': 'PRIVATE',
        'addressVisibility': 'PRIVATE',
      },
    };

// Fake profile callbacks deliberately bypass the transport's generation fence:
// these regressions verify that the displayed form has its own session fence.
class SessionProfileApi extends GenealogyApiService {
  final Future<Map<String, dynamic>> Function() readProfile;
  Future<Map<String, dynamic>> Function()? finishSave;
  final writes = <Map<String, dynamic>>[];
  int reads = 0;
  SessionProfileApi(this.readProfile)
      : super(
            client:
                MockClient((_) async => jsonResponse({'status': 'FAILED'})));

  @override
  Future<Map<String, dynamic>> getMyProfile() {
    reads++;
    return readProfile();
  }

  @override
  Future<Map<String, dynamic>> updateProfileDetails({
    String? occupation,
    String? education,
    String? biography,
    String? currentAddress,
    Map<String, Object>? privacy,
  }) async {
    writes.add({
      'owner': chatAccountId,
      'currentAddress': currentAddress,
      'occupation': occupation,
      'education': education,
      'biography': biography,
      'privacy': Map<String, Object>.from(privacy ?? {}),
    });
    return finishSave == null ? {} : await finishSave!();
  }
}

const saveLabel = 'Save changes';
const sessionLabel = 'Your sign-in changed. Sign in and reopen your profile.';
const successLabel = 'Changes saved.';

void expectExpired(WidgetTester tester) {
  expect(find.text(sessionLabel), findsOneWidget);
  expect(find.textContaining('A-private-'), findsNothing);
  expect(find.byType(TextField), findsNothing);
  expect(find.byType(FamilyVisibilityChoice), findsNothing);
  expect(find.byType(ProfilePhotoEditor), findsNothing);
  expect(find.text(saveLabel), findsNothing);
  expect(find.byKey(const Key('account-deletion-open')), findsNothing);
}

void main() {
  testWidgets(
      'unlinked profile keeps details editable without sharing controls',
      (tester) async {
    final profile = privateProfile('A')
      ..remove('personId')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'PUBLIC',
        'contactVisibility': 'PUBLIC',
        'addressVisibility': 'PUBLIC',
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('stay off the community profile'), findsOneWidget);
    expect(find.byType(FamilyVisibilityChoice), findsNothing);
    expect(find.text('Public'), findsNothing);
    final save = find.byKey(const Key('profile-privacy-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(api.writes.single['privacy'], isEmpty);
    expect(find.text(successLabel), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('unavailable visibility is disabled and omitted from the save',
      (tester) async {
    final profile = privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'PRIVATE',
        'addressVisibility': 'LEGACY'
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    final contact = find.byKey(const ValueKey('contactVisibility'));
    expect(tester.widget<DropdownButtonFormField<dynamic>>(contact).onChanged,
        isNull);
    // An older server knows no family line, so it is not offered.
    expect(find.byKey(const ValueKey('family-visibility-line')), findsNothing);
    final scope = find.byKey(const ValueKey('family-visibility-close'));
    await tester.ensureVisible(scope);
    await tester.tap(scope);
    await tester.pumpAndSettle();
    expect(api.writes.single['privacy'],
        {'profileVisibility': 'IMMEDIATE_FAMILY'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'the choices for one field go from widest to narrowest and save',
      (tester) async {
    final profile = privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'RELATIVES',
        'contactVisibility': 'PRIVATE',
        'addressVisibility': 'IMMEDIATE_FAMILY',
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FamilyVisibilityChoice>(find.byType(FamilyVisibilityChoice))
            .value,
        FamilyVisibility.relatives);
    expect(find.textContaining('up to a set number of generations'), findsWidgets);
    expect(find.textContaining('Everyone in this family app'), findsNothing);

    final address = find.byKey(const ValueKey('addressVisibility'));
    await tester.ensureVisible(address);
    await tester.tap(address);
    await tester.pumpAndSettle();

    final onlyMeY = tester.getTopLeft(find.text('Only me').last).dy;
    final familyY = tester.getTopLeft(find.text('Parents, children, spouse').last).dy;
    final relativesY = tester.getTopLeft(find.text('My relatives').last).dy;
    expect(relativesY, lessThan(familyY));
    expect(familyY, lessThan(onlyMeY));

    await tester.tap(find.text('My relatives').last);
    await tester.pumpAndSettle();
    expect(api.writes.single['privacy'], {'addressVisibility': 'RELATIVES'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'unknown server visibility stays untouched on save unless user changes it',
      (tester) async {
    final profile = privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'PRIVATE',
        'contactVisibility': 'FUTURE_SCOPE',
        'addressVisibility': 'LEGACY',
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();

    final save = find.byKey(const Key('profile-privacy-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(api.writes.single['privacy'], isEmpty);

    final address = find.byKey(const ValueKey('addressVisibility'));
    await tester.ensureVisible(address);
    await tester.tap(address);
    await tester.pumpAndSettle();
    await tester.tap(find.text('My relatives').last);
    await tester.pumpAndSettle();

    expect(api.writes.last['privacy'], {'addressVisibility': 'RELATIVES'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the four plain choices include the birthday', (tester) async {
    final profile = privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'VERIFIED_COMMUNITY',
        'contactVisibility': 'PUBLIC',
        'addressVisibility': 'PRIVATE',
        'dobVisibility': 'VERIFIED_COMMUNITY',
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    for (final title in [
      'My name and details',
      'My phone number',
      'My address',
      'My birthday',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    final birthday = find.byKey(const ValueKey('dobVisibility'));
    await tester.ensureVisible(birthday);
    await tester.tap(birthday);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Only me').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('no birthday reminder is sent'), findsOneWidget);
    expect(api.writes.single['privacy'], {'dobVisibility': 'PRIVATE'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('RELATIVES renders Nepali label when Nepali locale is active',
      (tester) async {
    final profile = privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'RELATIVES',
        'contactVisibility': 'PRIVATE',
        'addressVisibility': 'PRIVATE',
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ne'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('en'), Locale('ne')],
      home: ProfilePrivacyScreen(apiService: api),
    ));
    await tester.pumpAndSettle();
    expect(find.text('मेरा नातेदार'), findsOneWidget);
    expect(find.text('My relatives'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fresh email account can reach privacy without a family link',
      (tester) async {
    final profile = privateProfile('A')
      ..remove('personId')
      ..remove('avatarAssetId')
      ..['isPhoneVerified'] = false;
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: MemberAccountScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Not in the family tree yet'), findsOneWidget);
    expect(find.text('Use the admin’s code'), findsOneWidget);
    expect(find.text('Check my request'), findsOneWidget);
    expect(find.text('Invite family', skipOffstage: false), findsNothing);
    final settings = find.text('Settings');
    await tester.scrollUntilVisible(
      settings,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(settings);
    await tester.pumpAndSettle();
    await tester.tap(settings.hitTestable());
    await tester.pumpAndSettle();
    final privacy = find.text('Who can see my details');
    await tester.scrollUntilVisible(
      privacy,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(privacy);
    await tester.pumpAndSettle();
    await tester.tap(privacy.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePrivacyScreen), findsOneWidget);
    expect(find.byType(FamilyVisibilityChoice), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a linked account can open the invite screen entry', (tester) async {
    final api = SessionProfileApi(() async => privateProfile('A'))
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: MemberAccountScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Invite family'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Invite family'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group(
      'Profile form session isolation (fake callbacks; not real-device acceptance)',
      () {
    testWidgets(
        'replacement clears loaded private state synchronously and stale actions cannot patch B',
        (tester) async {
      final api = SessionProfileApi(() async => privateProfile('A'))
        ..setAuthToken(accountToken('A'));
      addTearDown(api.dispose);
      await tester
          .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
      await tester.pumpAndSettle();
      expect(find.text('A-private-address'), findsOneWidget);
      expect(
          tester
              .widget<ProfilePhotoEditor>(find.byType(ProfilePhotoEditor))
              .initialAsset,
          'A-private-avatar');
      final controllers = tester
          .widgetList<TextField>(find.byType(TextField))
          .map((field) => field.controller!)
          .toList();
      final staleSave = tester
          .widget<ElevatedButton>(
              find.widgetWithText(ElevatedButton, saveLabel))
          .onPressed!;
      final staleDelete = tester
          .widget<TextButton>(find.byKey(const Key('account-deletion-open')))
          .onPressed!;
      final staleChoice = tester
          .widget<FamilyVisibilityChoice>(find.byType(FamilyVisibilityChoice))
          .onChanged!;

      api.setAuthToken(accountToken('B'));
      expect(
          controllers.every((controller) => controller.text.isEmpty), isTrue);
      staleSave();
      staleDelete();
      staleChoice(FamilyVisibility.close);
      await tester.pumpAndSettle();
      expectExpired(tester);
      expect(api.writes, isEmpty);
      expect(find.byType(AccountDeletionScreen), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'late old profile load cannot restore private fields or avatar after replacement',
        (tester) async {
      final response = Completer<Map<String, dynamic>>();
      final api = SessionProfileApi(() => response.future)
        ..setAuthToken(accountToken('A'));
      addTearDown(api.dispose);
      await tester
          .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
      await tester.pump();
      api.setAuthToken(accountToken('B'));
      response.complete(privateProfile('A'));
      await tester.pumpAndSettle();
      expectExpired(tester);
      expect(api.reads, 1);
      expect(api.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final failed in [false, true]) {
      testWidgets(
          'late ${failed ? 'failed' : 'successful'} old save cannot change replacement state',
          (tester) async {
        final response = Completer<Map<String, dynamic>>();
        final api = SessionProfileApi(() async => privateProfile('A'))
          ..setAuthToken(accountToken('A'));
        api.finishSave = () => response.future;
        addTearDown(api.dispose);
        await tester.pumpWidget(
            MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
        await tester.pumpAndSettle();
        final save = find.widgetWithText(ElevatedButton, saveLabel);
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pump();
        expect(api.writes.single['owner'], 'A');
        expect(
            tester
                .widgetList<TextField>(find.byType(TextField))
                .every((field) => field.enabled == false),
            isTrue);
        api.setAuthToken(accountToken('B'));
        if (failed) {
          response.completeError(Exception('A-private-server-diagnostic'));
        } else {
          response.complete({});
        }
        await tester.pumpAndSettle();
        expectExpired(tester);
        expect(find.text(successLabel), findsNothing);
        expect(api.writes.length, 1);
        expect(api.writes.where((write) => write['owner'] == 'B'), isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets(
        'replacement API cannot inherit the old form even without a session notification',
        (tester) async {
      final first = SessionProfileApi(() async => privateProfile('A'))
        ..setAuthToken(accountToken('A'));
      final second = SessionProfileApi(() async => privateProfile('B'))
        ..setAuthToken(accountToken('B'));
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      const key = ValueKey('same-profile-route');
      await tester.pumpWidget(
          MaterialApp(home: ProfilePrivacyScreen(key: key, apiService: first)));
      await tester.pumpAndSettle();
      final staleSave = tester
          .widget<ElevatedButton>(
              find.widgetWithText(ElevatedButton, saveLabel))
          .onPressed!;
      await tester.pumpWidget(MaterialApp(
          home: ProfilePrivacyScreen(key: key, apiService: second)));
      staleSave();
      await tester.pumpAndSettle();
      expectExpired(tester);
      expect(first.writes, isEmpty);
      expect(second.writes, isEmpty);
      expect(second.reads, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'signed-out opening exposes no form, profile read, photo or deletion action',
        (tester) async {
      final api = SessionProfileApi(() async => privateProfile('A'));
      addTearDown(api.dispose);
      await tester
          .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
      await tester.pumpAndSettle();
      expectExpired(tester);
      expect(api.reads, 0);
      expect(api.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'profile failure hides raw diagnostics and cannot submit empty defaults',
        (tester) async {
      final api = SessionProfileApi(
          () async => throw Exception('A-private-server-diagnostic'))
        ..setAuthToken(accountToken('A'));
      addTearDown(api.dispose);
      await tester
          .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
      await tester.pumpAndSettle();
      expect(find.textContaining('A-private-'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text(saveLabel), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      expect(api.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  for (final locale in const [Locale('en'), Locale('ne')]) {
    testWidgets(
        'Profile screen renders cleanly at 360px with 1.5x text scale in ${locale.languageCode}',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = SessionProfileApi(() async => {
            ...privateProfile('A'),
            'person': {
              'primaryNameEnglish': 'Maya Devi Adhikari Long Fictional Name',
              'primaryNameNepali': 'माया देवी अधिकारी काल्पनिक लामो नाम',
              'generation': 6,
              'currentAddress': 'Bhaktapur Durbar Square Area, Fictional',
              'occupation': 'Teacher',
            },
            'phoneNumber': '+9779800000001',
          })
        ..setAuthToken(accountToken('A'));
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
          home: MemberAccountScreen(
            api: api,
            onLanguageSelected: (_) {},
            onSignOut: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('one plain choice sets who in the family sees the member',
      (tester) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final profile = privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'VERIFIED_COMMUNITY',
        'contactVisibility': 'PRIVATE',
        'addressVisibility': 'PRIVATE',
        'showInFamilyLine': false,
      };
    final api = SessionProfileApi(() async => profile)
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    Future<void> choose(String name) async {
      final option = find.byKey(ValueKey('family-visibility-$name'));
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
    }

    // An open page is no longer offered to someone who never chose it.
    expect(find.byKey(const ValueKey('family-visibility-me')), findsOneWidget);
    expect(find.byKey(const ValueKey('family-visibility-everyone')), findsNothing);
    expect(find.text('Anyone'), findsNothing);
    await choose('line');
    expect(api.writes.last['privacy'], {'showInFamilyLine': true});
    await choose('close');
    expect(api.writes.last['privacy'],
        {'profileVisibility': 'IMMEDIATE_FAMILY', 'showInFamilyLine': false});
    await choose('relatives');
    expect(api.writes.last['privacy'],
        {'profileVisibility': 'VERIFIED_COMMUNITY'});
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('nothing chosen or typed is lost', () {
    Map<String, dynamic> relatives() => privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'VERIFIED_COMMUNITY',
        'contactVisibility': 'PRIVATE',
        'addressVisibility': 'PRIVATE',
        'dobVisibility': 'RELATIVES',
        'showInFamilyLine': false,
      };
    const result = Key('privacy-choice-result');
    const undo = Key('privacy-choice-undo');
    FamilyVisibility? shown(WidgetTester tester) => tester
        .widget<FamilyVisibilityChoice>(find.byType(FamilyVisibilityChoice))
        .value;

    Future<SessionProfileApi> open(WidgetTester tester,
        {bool editDetails = false}) async {
      tester.view.physicalSize = const Size(400, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = SessionProfileApi(() async => relatives())
        ..setAuthToken(accountToken('A'));
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ProfilePrivacyScreen(
                          apiService: api, editDetails: editDetails))),
                  child: const Text('open page')))));
      await tester.tap(find.text('open page'));
      await tester.pumpAndSettle();
      return api;
    }

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    testWidgets('a privacy choice is saved at once and one tap undoes it',
        (tester) async {
      final api = await open(tester);
      await tap(tester, find.byKey(const ValueKey('family-visibility-me')));
      expect(api.writes.single['privacy'], {'profileVisibility': 'PRIVATE'});
      expect(api.writes.single['currentAddress'], isNull);
      expect(find.text('Saved.'), findsOneWidget);
      await tap(tester, find.byKey(undo));
      expect(api.writes.last['privacy'],
          {'profileVisibility': 'VERIFIED_COMMUNITY'});
      expect(shown(tester), FamilyVisibility.relatives);
      // Back does not ask about a choice that is already saved.
      await tap(tester, find.byTooltip('Back'));
      expect(find.text('open page'), findsOneWidget);
    });

    testWidgets('a choice that could not be saved says so and shows the old one',
        (tester) async {
      final api = await open(tester);
      api.finishSave = () async => throw const ApiRequestException(422, 'refused');
      await tap(tester, find.byKey(const ValueKey('family-visibility-line')));
      expect(shown(tester), FamilyVisibility.relatives);
      expect(tester.widget<Text>(find.byKey(result)).data,
          startsWith('Could not save.'));
      expect(find.byKey(undo), findsNothing);
      await tap(tester, find.byKey(const ValueKey('dobVisibility')));
      await tap(tester, find.text('Only me').last);
      expect(find.byKey(result), findsOneWidget);
      expect(find.textContaining('no birthday reminder is sent'), findsNothing);
    });

    testWidgets('a lost reply does not claim the choice was not saved',
        (tester) async {
      final api = await open(tester);
      api.finishSave = () async => throw Exception('offline');
      await tap(tester, find.byKey(const ValueKey('family-visibility-line')));
      expect(shown(tester), FamilyVisibility.relatives);
      expect(tester.widget<Text>(find.byKey(result)).data,
          startsWith('Save not confirmed.'));
      expect(find.byKey(undo), findsNothing);
      expect(find.byKey(const Key('privacy-check')), findsOneWidget);
    });

    testWidgets('typed details are kept while a choice is saved, and Back asks',
        (tester) async {
      final api = await open(tester);
      final job = find.widgetWithText(TextField, 'Occupation');
      await tester.enterText(job, 'Fictional baker');
      await tap(tester, find.byKey(const ValueKey('family-visibility-close')));
      expect(api.writes.single['occupation'], isNull);
      expect(find.text('Fictional baker'), findsOneWidget);

      await tap(tester, find.byTooltip('Back'));
      expect(find.text('Save what you wrote?'), findsOneWidget);
      api.finishSave = () async => throw Exception('offline');
      await tap(tester, find.byKey(const Key('profile-leave-save')));
      expect(find.byType(ProfilePrivacyScreen), findsOneWidget);
      expect(find.text('Fictional baker'), findsOneWidget);

      api.finishSave = null;
      await tap(tester, find.byTooltip('Back'));
      await tap(tester, find.byKey(const Key('profile-leave-save')));
      expect(api.writes.last['occupation'], 'Fictional baker');
      expect(find.text('open page'), findsOneWidget);
    });

    testWidgets('Edit profile starts with the photo, name and details',
        (tester) async {
      final api = await open(tester, editDetails: true);
      expect(find.text('Edit profile'), findsOneWidget);
      expect(tester.getTopLeft(find.byType(ProfilePhotoEditor)).dy,
          lessThan(tester.getTopLeft(find.text('Who can see my details')).dy));
      // The choices themselves have their own page.
      expect(find.text('Who can see what?'), findsNothing);
      // The last thing on the page, in words.
      expect(tester.getTopLeft(find.text('Delete my account')).dy,
          greaterThan(tester.getTopLeft(find.text('Who can see my details')).dy));
      await tester.enterText(
          find.widgetWithText(TextField, 'Occupation'), 'Not kept');
      await tester.pump();
      await tap(tester, find.byTooltip('Back'));
      await tap(tester, find.byKey(const Key('profile-leave-discard')));
      expect(find.text('open page'), findsOneWidget);
      expect(api.writes, isEmpty);
    });
  });

  testWidgets('someone whose page is open to anyone still sees that and can change it',
      (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = SessionProfileApi(() async => privateProfile('A')
      ..remove('avatarAssetId')
      ..['privacy'] = {
        'profileVisibility': 'PUBLIC',
        'contactVisibility': 'PRIVATE',
        'addressVisibility': 'PRIVATE',
        'showInFamilyLine': false,
      })
      ..setAuthToken(accountToken('A'));
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('family-visibility-everyone')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('family-visibility-close')));
    await tester.pumpAndSettle();
    // Still there until saved, so a slip can be taken back.
    expect(find.byKey(const ValueKey('family-visibility-everyone')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
