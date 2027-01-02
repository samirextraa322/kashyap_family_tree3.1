import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/community/community_audience.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/services/post_audience.dart';
import 'package:kashyap_mobile/widgets/newcomer_question.dart';
import 'package:kashyap_mobile/widgets/notification_invite.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'first_week_38_test.dart';
import 'support/book_families.dart';
import 'support/pictures.dart';

const _looks = [
  (name: 'ne-light-10', language: 'ne', dark: false, scale: 1.0),
  (name: 'ne-light-16', language: 'ne', dark: false, scale: 1.6),
  (name: 'en-dark', language: 'en', dark: true, scale: 1.0),
];

void main() {
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    resetNotificationInviteGuard();
  });

  for (final look in _looks) {
    testWidgets('pictures ${look.name}', (tester) async {
      Future<void> open(Widget home) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpSmall(tester, home,
            language: look.language,
            dark: look.dark,
            width: 360,
            height: 740,
            scale: look.scale);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pumpAndSettle();
      }

      Future<void> take(String name) async {
        expect(tester.takeException(), isNull, reason: name);
        await picture(tester, '$name-${look.name}');
      }

      Future<void> see(Finder finder) async {
        await tester.scrollUntilVisible(finder, 150,
            scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      Future<void> tap(String value) async {
        await see(key(value));
        await tester.tap(key(value));
        await tester.pumpAndSettle();
      }

      final member = Server();
      await open(Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                  onPressed: () => chooseAudience(context,
                      api: member.api, current: PostAudience.relatives),
                  child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await take('01-audience');

      await open(Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                  onPressed: () {
                    markNotificationWorthyAct(member.api);
                    offerNotificationsAfterAct(context,
                        api: member.api, onEnable: () async => true);
                  },
                  child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await take('02-alerts-question');
      resetNotificationInviteGuard();

      final invited = Server();
      invited.api.joinInvitation.accept(link);
      await open(PersonalProfileOnboarding(
          api: invited.api,
          profile: const {},
          onCompleted: (_) {},
          onSignOut: () async {}));
      await take('03-details-invited');

      final stranger = Server(signedIn: false);
      stranger.api.joinInvitation.accept(link);
      await open(signIn(stranger));
      await take('04a-new-phone-invited');
      await see(key('sign-in-back-to-password'));
      await take('04b-already-have-account');

      final blank = Server(signedIn: false);
      await open(signIn(blank));
      await tap('sign-in-have-link');
      await tester.enterText(key('sign-in-link-input'), 'ABCD-2345');
      await tap('sign-in-link-open');
      await see(key('sign-in-link-open'));
      await take('05-paste-link');

      final alone = Server()
        ..personId = 'me'
        ..solo = true;
      await open(dashboard(alone));
      await see(key('home-grow-invite'));
      await take('06-home-alone');

      await open(dashboard(Server(), onEnableAlerts: () async => true));
      await see(key('waiting-turn-on-alerts'));
      await take('07-waiting-alerts');

      final admin = Server()
        ..personId = 'me'
        ..codes = [
          {
            'id': 'a',
            'expiresAt': '2099-01-01T00:00:00.000Z',
            'useCount': 20,
            'maxUses': 20,
          },
          {
            'id': 'b',
            'expiresAt': '2099-01-01T00:00:00.000Z',
            'useCount': 12,
            'maxUses': 20,
          },
        ];
      await open(AccessInviteScreen(api: admin.api));
      await see(key('family-code-new-a'));
      await take('08-code-full');
      await see(key('family-code-cancel-b'));
      await take('08b-code-count');

      final newcomer = Server();
      await open(Scaffold(
          body: SafeArea(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: InvitedQuestion(
                      api: newcomer.api,
                      onAddMe: () {},
                      onCodeAccepted: () {},
                      onLater: () {})))));
      await take('09-question');

      await open(hero('कुल पूजा'));
      await take('10a-event-puja');
      await open(hero(look.language == 'ne' ? 'वनभोज' : 'Family picnic'));
      await take('10b-event-other');
      await open(dashboard(Server(signedIn: false), sliver: false));
      await tester.ensureVisible(find.byType(Image).last);
      await tester.pumpAndSettle();
      await take('10c-culture-card');

      await open(FamilyBookScreen(
          apiService: BookApi(smallFamily()),
          focusId: 'm',
          loaderPause: Duration.zero,
          now: DateTime.utc(2026, 12, 24, 12)));
      await see(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.download));
      await take('12a-book-button');

      await open(signIn(Server(signedIn: false)));
      await tap('sign-in-create');
      await tester.enterText(key('sign-in-email'), 'new@example.test');
      await tap('sign-in-submit');
      await see(find.textContaining('Spam'));
      await take('12b-spam');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 90));
    });
  }
}
