import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/events/answer_for_sheet.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;

const _outDir = String.fromEnvironment('ANSWER_FOR_OUT');
const _dark = bool.fromEnvironment('GALLERY_DARK');
const _small = bool.fromEnvironment('GALLERY_SMALL');
const _captureKey = Key('answer-for-capture');

String _token() =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'member'})))}.signature';

Future<void> _loadFonts() async {
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
  await (FontLoader('Mukta')
        ..addFont(rootBundle.load('assets/fonts/Mukta-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Medium.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-SemiBold.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Bold.ttf')))
      .load();
  await (FontLoader('NotoSansDevanagari')
        ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf')))
      .load();
}

Widget _shell(Widget child, {required String locale}) => RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        darkTheme: AppTheme.dark,
        themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(_small ? 2.0 : 1.0),
            disableAnimations: true,
          ),
          child: inner!,
        ),
        home: child,
      ),
    );

GenealogyApiService _api(Map<String, dynamic> event,
    {Map<String, dynamic>? roster}) {
  final api = ChatTestApi(
    FakeChatConnection(),
    MockClient((req) async {
      if (req.url.path.endsWith('/roster')) {
        return jsonResponse(roster ?? {'eventId': 'evt-1', 'counts': {}, 'groups': [], 'people': []});
      }
      return jsonResponse(event);
    }),
  )..setAuthToken(_token());
  addTearDown(api.dispose);
  return api;
}

Future<void> _savePng(WidgetTester tester, String name) async {
  if (_outDir.isEmpty) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1.0));
  final byteData =
      await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  final file = File('$_outDir/$name.png');
  await tester.runAsync(() async {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(byteData!.buffer.asUint8List());
  });
  image?.dispose();
}

void main() {
  setUpAll(_loadFonts);
  const size = _small ? Size(320, 640) : Size(390, 844);
  const mode = '${_dark ? 'dark' : 'light'}-${_small ? 'small' : 'normal'}';

  final sampleTargets = [
    ProxyTarget.fromJson({
      'personId': 'p-laxmi',
      'displayName': 'Laxmi Adhikari',
      'displayNameEnglish': 'Laxmi Adhikari',
      'displayNameNepali': 'लक्ष्मी अधिकारी',
      'response': 'INVITED',
      'isCloseRelative': true,
    }),
    ProxyTarget.fromJson({
      'personId': 'p-hari',
      'displayName': 'Hari Adhikari',
      'displayNameEnglish': 'Hari Adhikari',
      'displayNameNepali': 'हरि अधिकारी',
      'response': 'GOING',
      'proxyBy': 'member',
      'answeredByMe': true,
      'isCloseRelative': true,
    }),
    ProxyTarget.fromJson({
      'personId': 'p-maya',
      'displayName': 'Maya Adhikari',
      'displayNameEnglish': 'Maya Adhikari',
      'displayNameNepali': 'माया अधिकारी',
      'response': 'MAYBE',
      'proxyBy': 'sita-id',
      'proxyByName': 'Sita Adhikari',
      'proxyByNameEnglish': 'Sita Adhikari',
      'proxyByNameNepali': 'सीता अधिकारी',
      'answeredByMe': false,
      'isCloseRelative': false,
    }),
  ];

  final sampleEvent = {
    'id': 'evt-1',
    'title': 'Puja at Ram’s home',
    'description': 'Morning puja followed by prasad.',
    'location': 'Ram’s courtyard',
    'audienceScope': 'INVITED_ONLY',
    'lifecycleState': 'ACTIVE',
    'startsAt': DateTime.utc(2027, 1, 15, 4, 15).toIso8601String(),
    'myRsvp': 'GOING',
    'myRsvpProxyBy': 'hari-id',
    'myRsvpProxyByName': 'Hari Adhikari',
    'myRsvpProxyByNameEnglish': 'Hari Adhikari',
    'myRsvpProxyByNameNepali': 'हरि अधिकारी',
    'canManage': true,
    'answerFor': [
      {
        'personId': 'p-laxmi',
        'displayName': 'Laxmi Adhikari',
        'displayNameEnglish': 'Laxmi Adhikari',
        'displayNameNepali': 'लक्ष्मी अधिकारी',
        'response': 'INVITED',
        'isCloseRelative': true,
      },
      {
        'personId': 'p-hari',
        'displayName': 'Hari Adhikari',
        'displayNameEnglish': 'Hari Adhikari',
        'displayNameNepali': 'हरि अधिकारी',
        'response': 'GOING',
        'proxyBy': 'member',
        'answeredByMe': true,
        'isCloseRelative': true,
      },
    ],
    'answerForTotal': 2,
  };

  for (final locale in ['en', 'ne']) {
    testWidgets('01 event page with answer-for row ($mode, $locale)',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final api = _api(sampleEvent, roster: {
        'eventId': 'evt-1',
        'counts': {'going': 1, 'maybe': 0, 'declined': 0, 'notGoing': 0, 'awaiting': 1, 'total': 2},
        'groups': [],
        'people': [],
      });
      await tester.pumpWidget(_shell(
        CalendarEventDetailScreen(api: api, eventId: 'evt-1'),
        locale: locale,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, '01-event-$mode-$locale');
    });

    testWidgets('02 answer-for sheet ($mode, $locale)', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_shell(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Material(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              clipBehavior: Clip.antiAlias,
              child: AnswerForSheet(
                api: _api(sampleEvent),
                targets: sampleTargets,
                total: 53,
                onAnswer: (_, __) async => (
                  targets: sampleTargets,
                  total: 53,
                  over: false,
                  cancelled: false,
                  notice: null,
                  isError: false,
                ),
                onOpenRoster: () {},
              ),
            ),
          ),
        ),
        locale: locale,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, '02-sheet-$mode-$locale');
    });

    testWidgets('03 guest list inline answer buttons ($mode, $locale)',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final api = _api(sampleEvent, roster: {
        'eventId': 'evt-1',
        'counts': {'going': 1, 'maybe': 0, 'declined': 0, 'notGoing': 0, 'awaiting': 1, 'total': 2},
        'groups': [],
        'people': [
          {
            'personId': 'p-laxmi',
            'userId': null,
            'displayName': 'Laxmi Adhikari',
            'displayNameEnglish': 'Laxmi Adhikari',
            'displayNameNepali': 'लक्ष्मी अधिकारी',
            'response': 'INVITED',
            'hasApp': false,
            'marker': 'no app',
            'canAnswerFor': true,
          },
          {
            'personId': 'p-hari',
            'userId': null,
            'displayName': 'Hari Adhikari',
            'displayNameEnglish': 'Hari Adhikari',
            'displayNameNepali': 'हरि अधिकारी',
            'response': 'GOING',
            'hasApp': false,
            'marker': 'no app',
            'proxyBy': 'member',
            'answeredByMe': true,
            'canAnswerFor': true,
          },
        ],
      });
      await tester.pumpWidget(_shell(
        EventRosterScreen(api: api, event: sampleEvent),
        locale: locale,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, '03-roster-$mode-$locale');
    });

    testWidgets('04 home needs reply and photo card ($mode, $locale)',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final dateItem = FamilyDateItem(
        kind: FamilyDateKind.event,
        id: 'evt-1',
        title: locale == 'ne' ? 'रामको घरमा पूजा' : 'Puja at Ram’s home',
        nepalDateYmd: '2027-01-15',
        daysAway: 3,
        venue: locale == 'ne' ? 'रामको आँगन' : 'Ram’s courtyard',
        startsAt: DateTime.utc(2027, 1, 15, 4, 15).toIso8601String(),
      );
      await tester.pumpWidget(_shell(
        Scaffold(
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                HomeNextStep.photo(
                  name: locale == 'ne' ? 'सीता' : 'Sita',
                  onPressed: () {},
                  onLater: () {},
                ),
                const SizedBox(height: 20),
                HomeNeedsReplySection(
                  onAnswerEvent: (_, __) async => true,
                  api: _api(sampleEvent),
                  onAnswered: () {},
                  items: [
                    NeedsReplyItem(
                      id: 'evt-1:p-laxmi',
                      kind: NeedsReplyKind.proxyInvite,
                      title: locale == 'ne'
                          ? 'लक्ष्मी: रामको घरमा पूजा'
                          : 'Laxmi: Puja at Ram’s home',
                      event: dateItem,
                      proxyPersonId: 'p-laxmi',
                      isCloseFamily: true,
                    ),
                  ],
                  onTapItem: (_) {},
                  onSeeAll: () {},
                ),
              ],
            ),
          ),
        ),
        locale: locale,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, '04-home-$mode-$locale');
    });
  }
}
