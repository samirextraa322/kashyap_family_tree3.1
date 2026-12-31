import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/my_photo_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'support/pictures.dart';

/// Fictional member only.
final token =
    'h.${base64Url.encode(utf8.encode(json.encode({'sub': 'u-1'})))}.s';

http.Response reply(Object body) => http.Response.bytes(
    utf8.encode(json.encode(body)), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> person(String id, String name) => {
      'id': id,
      'primaryNameEnglish': name,
      'primaryNameNepali': 'काल्पनिक सदस्य',
      'gender': 'OTHER',
      'livingStatus': 'LIVING',
    };

/// A member at one point of the first days.
GenealogyApiService memberApi({
  bool linked = true,
  String? avatar,
  bool parent = false,
  bool sent = false,
}) {
  final api = GenealogyApiService(chatOutboxStore: MemoryChatOutboxStore(), client: MockClient((request) async {
    return switch (request.url.path) {
      '/profile/me' => reply({
          'id': 'u-1',
          'personId': linked ? 'me' : null,
          'avatarAssetId': avatar,
          'personalProfile': {'fullName': 'Fictional Member'},
          if (linked)
            'person': {
              'primaryNameEnglish': 'Fictional Member',
              'primaryNameNepali': 'काल्पनिक सदस्य',
            },
        }),
      '/genealogy/people/me' => reply({
          ...person('me', 'Fictional Member'),
          'parents': [
            if (parent)
              {
                'relationshipId': 'r1',
                'role': 'BIOLOGICAL',
                'person': person('p1', 'Fictional Parent'),
              }
          ],
        }),
      '/genealogy/link-requests' => reply({
          'incoming': <Object>[],
          'outgoing': [
            if (sent)
              {
                'id': 'l1',
                'parentPersonId': 'p1',
                'childPersonId': null,
                'viewerSide': 'child',
                'parentRole': 'BIOLOGICAL',
                'status': 'half_accepted',
                'childAcceptedAt': '2026-01-01T00:00:00Z',
              }
          ],
        }),
      '/claims/mine' => reply({'items': <Object>[]}),
      _ => reply(<String, Object>{}),
    };
  }))
    ..setAuthToken(token);
  addTearDown(api.dispose);
  return api;
}

Widget home(GenealogyApiService api, {TreeGapDismissalStore? store}) =>
    Scaffold(
        body: HomeDashboard(
            api: api,
            useSliverList: true,
            treeGapStore: store ?? MemoryTreeGapDismissalStore(),
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
            onFindFamily: () {},
            onEnableAlerts: () async => true));

const growCard = ValueKey('home-card-of-day-grow');
const growAdd = ValueKey('home-grow-add');
const growNotNow = ValueKey('home-grow-not-now');

void main() {
  setUpAll(loadFonts);

  Future<void> open(WidgetTester tester, Widget page) async {
    // Tall enough for the reminder below the family.
    await tester.binding.setSurfaceSize(const Size(400, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pumpAndSettle();
  }

  testWidgets('after joining, the photo comes first and alone', (tester) async {
    await open(tester, home(memberApi()));
    expect(find.byKey(growCard), findsOneWidget);
    expect(find.text('Add your photo'), findsOneWidget);
    expect(find.text('Add your parents'), findsNothing);
    // The family and its news come before the reminder.
    expect(tester.getTopLeft(find.byKey(growCard)).dy,
        greaterThan(tester.getTopLeft(find.text('मेरो परिवार').evaluate().isEmpty ? find.text('My family') : find.text('मेरो परिवार')).dy));
    await tester.tap(find.byKey(growAdd));
    await tester.pumpAndSettle();
    expect(find.byType(MyPhotoScreen), findsOneWidget);
  });

  testWidgets('then parents, which opens the add form', (tester) async {
    await open(tester, home(memberApi(avatar: 'a1')));
    expect(find.text('Add your photo'), findsNothing);
    expect(find.text('Add your parents'), findsOneWidget);
    await tester.tap(find.byKey(growAdd));
    await tester.pumpAndSettle();
    expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
    // The page is read first: no keyboard over the choices.
    expect(
        tester
            .widget<TextField>(find.byKey(const Key('link-search')))
            .autofocus,
        isFalse);
  });

  testWidgets('both done, or a parent asked for: nothing more to do',
      (tester) async {
    await open(tester, home(memberApi(avatar: 'a1', parent: true)));
    expect(find.byKey(growCard), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await open(tester, home(memberApi(avatar: 'a1', sent: true)));
    expect(find.byKey(growCard), findsNothing);
  });

  testWidgets('"Not now" moves on and is remembered', (tester) async {
    final store = MemoryTreeGapDismissalStore();
    await open(tester, home(memberApi(), store: store));
    await tester.tap(find.byKey(growNotNow));
    await tester.pumpAndSettle();
    expect(find.text('Add your photo'), findsNothing);
    expect(find.text('Add your parents'), findsOneWidget);
    expect(store.dismissals.keys, contains('next:photo'));
  });

  testWidgets('a sent request is shown as waiting, not as find yourself',
      (tester) async {
    await open(tester, home(memberApi(linked: false, sent: true)));
    expect(find.text('Waiting for your relative to confirm'), findsOneWidget);
    expect(find.text('Find yourself in the family tree'), findsNothing);
    expect(find.text('Add your photo'), findsOneWidget);
    // Alerts no longer wait for the photo.
    expect(find.text('Turn on alerts'), findsOneWidget);
  });

  testWidgets('sign-up asks for two things on two pages', (tester) async {
    await open(
        tester,
        PersonalProfileOnboarding(
            api: memberApi(linked: false),
            profile: const {},
            onCompleted: (_) {},
            onSignOut: () async {}));
    expect(find.text('1 of 2'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.descendant(
                of: find.byKey(const Key('onboarding-name')),
                matching: find.byType(TextField)))
            .autofocus,
        isTrue);
  });

  testWidgets('the phone Back button goes one page back while signing in',
      (tester) async {
    await open(
        tester,
        SignInScreen(
            apiService: memberApi(),
            passwordSignIn: true,
            onSignedIn: () {}));
    await tester.enterText(
        find.byKey(const Key('sign-in-email')), 'member@example.test');
    await tester.ensureVisible(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sign-in-password')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sign-in-password')), findsOneWidget);
    expect(find.text('member@example.test'), findsOneWidget);
  });

  testWidgets('a new relative sees the question, Add me and Later only',
      (tester) async {
    await open(
        tester,
        FamilyStep(
            api: memberApi(linked: false), canAddChild: false, onDone: () {}));
    expect(find.byKey(const Key('family-step-not-listed')), findsOneWidget);
    expect(find.byKey(const Key('family-step-skip')), findsOneWidget);
    expect(find.byKey(const Key('family-step-parent')), findsNothing);
    expect(find.byKey(const Key('family-step-child')), findsNothing);
  });

  for (final (name: look, :language, :dark) in looks) {
    testWidgets('pictures $look', (tester) async {
      for (final (name, page, height) in <(String, Widget Function(), double)>[
        ('next-photo', () => home(memberApi()), 640),
        ('next-parents', () => home(memberApi(avatar: 'a1')), 640),
        ('waiting', () => home(memberApi(linked: false, sent: true)), 900),
        ('find-me', () => home(memberApi(linked: false)), 640),
        (
          'name',
          () => PersonalProfileOnboarding(
              api: memberApi(linked: false),
              profile: const {},
              onCompleted: (_) {},
              onSignOut: () async {}),
          640
        ),
        (
          'family',
          () => FamilyStep(
              api: memberApi(linked: false),
              canAddChild: false,
              onDone: () {}),
          760
        ),
      ]) {
        await pumpSmall(tester, page(),
            language: language, dark: dark, height: height);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: name);
        await picture(tester, 'first-$name-$look');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}
