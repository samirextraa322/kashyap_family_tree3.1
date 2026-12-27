import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/distant_join_flows.dart';
import 'package:kashyap_mobile/screens/new_family/family_pages_models.dart';
import 'package:kashyap_mobile/screens/new_family/find_their_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/how_related_path_screen.dart';
import 'package:kashyap_mobile/screens/new_family/place_not_known_screen.dart';
import 'package:kashyap_mobile/screens/new_family/second_yes_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

Widget _wrap(
  Widget child, {
  String language = 'en',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) {
  return MaterialApp(
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: AppTheme.forLanguage(brightness, nepali: language == 'ne'),
    builder: (context, body) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: body!,
    ),
    home: child,
  );
}

Future<void> _pumpSmall2x(WidgetTester tester, Widget widget) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 740);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(widget);
  await tester.pumpAndSettle();
}

void main() {
  test('Capabilities parses familyDistantJoin defaulting to false', () {
    expect(Capabilities.fromServer({}).familyDistantJoin, isFalse);
    expect(
      Capabilities.fromServer({'familyDistantJoin': true}).familyDistantJoin,
      isTrue,
    );
    expect(Capabilities.none.familyDistantJoin, isFalse);
  });

  for (final lang in ['en', 'ne']) {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'Page 16 HowRelatedPathScreen renders cleanly ($lang, ${brightness.name}, 2x on 320px)',
        (tester) async {
          final info = HowRelatedPathInfo(
            targetName: 'Mohan Chaudhary',
            currentStep: 5,
            totalSteps: 5,
            steps: const [
              RelationPathStep(
                name: 'Sunita Chaudhary',
                isViewer: true,
                isInTree: true,
              ),
              RelationPathStep(
                name: null,
                relationLabel: 'Father',
                isInTree: false,
                fillInLater: true,
              ),
              RelationPathStep(
                name: 'Mohan Chaudhary',
                relationLabel: 'Son',
                isTarget: true,
              ),
            ],
          );
          await _pumpSmall2x(
            tester,
            _wrap(
              HowRelatedPathScreen(
                info: info,
                onAddMissingPeople: () async {},
                onNotSure: () async {},
                onSaveForLater: () async {},
              ),
              language: lang,
              brightness: brightness,
              textScale: 2.0,
            ),
          );
          expect(tester.takeException(), isNull);
          expect(
            find.text(lang == 'ne' ? 'नाम थाहा छैन' : 'Name not known'),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'Page 17 SecondYesScreen renders cleanly ($lang, ${brightness.name}, 2x on 320px)',
        (tester) async {
          final info = SecondYesInfo(
            personName: 'Mohan Chaudhary',
            inviterName: 'Sunita Chaudhary',
            fatherName: 'Gopal Chaudhary',
            place: 'Dhangadhi',
            familyName: 'Chaudhary Family',
            pathSteps: const [
              RelationPathStep(name: 'Sunita', isInTree: true),
              RelationPathStep(name: null),
              RelationPathStep(name: 'Mohan', isTarget: true),
            ],
          );
          await _pumpSmall2x(
            tester,
            _wrap(
              SecondYesScreen(
                info: info,
                onConfirmYes: () async {},
                onSomeoneElse: () async {},
                onNotSure: () async {},
              ),
              language: lang,
              brightness: brightness,
              textScale: 2.0,
            ),
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('second-yes-confirm')), findsOneWidget);
        },
      );

      testWidgets(
        'Page 18 PlaceNotKnownScreen renders cleanly ($lang, ${brightness.name}, 2x on 320px)',
        (tester) async {
          const info = PlaceNotKnownInfo(
            viewerName: 'Salma Ansari',
            familyName: 'Ansari Family',
            inviterName: 'Imran Ansari',
          );
          await _pumpSmall2x(
            tester,
            _wrap(
              PlaceNotKnownScreen(
                info: info,
                onChat: () async {},
                onViewInvites: () async {},
              ),
              language: lang,
              brightness: brightness,
              textScale: 2.0,
            ),
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('place-not-known-chat')), findsOneWidget);
        },
      );

      testWidgets(
        'Page 19 FindTheirPlaceScreen renders cleanly ($lang, ${brightness.name}, 2x on 320px)',
        (tester) async {
          const members = [
            WaitingMemberInfo(
              id: 'm1',
              name: 'Resham Magar',
              invitedByName: 'Kamala Magar',
              daysAgo: 3,
            ),
            WaitingMemberInfo(
              id: 'm2',
              name: 'Binita Tamang',
              invitedByName: 'Sushil Magar',
              status: WaitingMemberStatus.mitOrFriend,
            ),
          ];
          await _pumpSmall2x(
            tester,
            _wrap(
              FindTheirPlaceScreen(
                familyName: 'Magar Family',
                members: members,
                onPlaceInTree: (_) async {},
                onChat: (_) async {},
                onViewDetails: (_) async {},
              ),
              language: lang,
              brightness: brightness,
              textScale: 2.0,
            ),
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('find-place-member-m1')), findsOneWidget);
          expect(find.byKey(const Key('find-place-member-m2')), findsOneWidget);
        },
      );
    }
  }

  testWidgets('DistantInviteChoiceScreen exposes existing-person distant invite option', (tester) async {
    final api = GenealogyApiService(baseUrl: 'http://127.0.0.1:0');
    await _pumpSmall2x(
      tester,
      _wrap(DistantInviteChoiceScreen(api: api), language: 'en', textScale: 1.0),
    );
    expect(find.byKey(const Key('distant-choice-existing')), findsOneWidget);
    expect(find.byKey(const Key('distant-choice-path')), findsOneWidget);
    expect(find.byKey(const Key('distant-choice-unplaced')), findsOneWidget);
    expect(find.byKey(const Key('distant-choice-mit')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
