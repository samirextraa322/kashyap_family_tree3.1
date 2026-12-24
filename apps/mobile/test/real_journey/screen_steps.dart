// The app's real screens, filled by the running server: no error on the page and
// nothing that does not fit. Test clock and real network take turns.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';

import '../support/gallery_api.dart';
import 'family.dart';
import 'support.dart';

/// Words a screen shows when something went wrong.
final _wrong = RegExp(
    r'try again|retry|could not|couldn.t|unable|unavailable|failed|went wrong|'
    r'Exception|फेरि प्रयास|सकिएन|भएन|उपलब्ध छैन',
    caseSensitive: false);

/// Lets the server answer and the screen draw, until nothing is loading.
Future<void> _settle(WidgetTester tester) async {
  var quiet = 0;
  for (var i = 0; i < 100 && quiet < 8; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 100));
    final loading = find.byType(CircularProgressIndicator).evaluate().isNotEmpty ||
        find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
    quiet = loading ? 0 : quiet + 1;
  }
}

void _look(WidgetTester tester, String where) {
  Object? error;
  while ((error = tester.takeException()) != null) {
    check('$where draws without error', false,
        '$error'.split('\n').take(3).join(' / '));
  }
  final texts = [
    for (final w in tester.widgetList<Text>(find.byType(Text)))
      w.data ?? w.textSpan?.toPlainText() ?? '',
  ];
  check('$where shows something', texts.length > 2, texts);
  final bad = texts.where(_wrong.hasMatch).toList();
  check('$where has no error words', bad.isEmpty, bad);
  check('$where has finished loading',
      find.byType(CircularProgressIndicator).evaluate().isEmpty);
  // ignore: avoid_print
  print('SCREEN $where: ${texts.join(' | ')}');
}

Future<void> screenSteps(WidgetTester tester,
    {required Locale locale, required Size size, required double scale,
    required bool dark}) async {
  await tester.runAsync(() async {
    for (final font in {
      'MaterialIcons': ['fonts/MaterialIcons-Regular.otf'],
      'Mukta': [
        for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold'])
          'assets/fonts/Mukta-$w.ttf'
      ],
      'NotoSansDevanagari': ['assets/fonts/NotoSansDevanagari.ttf'],
    }.entries) {
      final loader = FontLoader(font.key);
      for (final asset in font.value) {
        loader.addFont(rootBundle.load(asset));
      }
      await loader.load();
    }
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final tag = '${locale.languageCode}/${size.width.toInt()}x$scale';

  late GenealogyApiService api;
  late String event, chat;
  await tester.runAsync(() async {
    api = GenealogyApiService(
        baseUrl: apiUrl,
        client: http.Client(),
        sessionStore: GallerySessionStore(),
        chatOutboxStore: GalleryChatOutboxStore(),
        lastSeenStore: MemoryLastSeenStore());
    await api.signInWithPassword(ram.email, ram.password, platform: 'android');
    final start = DateTime.now().toUtc().add(const Duration(days: 3));
    event = (await ram.post('/calendar/events', {
      'creationKey': uuid(),
      'title': 'नमुना पूजा Made-up puja',
      'location': 'Pokhara',
      'eventType': 'GENERAL_EVENT',
      'audienceScope': 'COMMUNITY',
      'startsAt':
          DateTime.utc(start.year, start.month, start.day, 9).toIso8601String(),
      'reminderOffsets': <int>[],
    }) as Map)['id'] as String;
    chat = (await ram.post('/chat/conversations',
        {'type': 'DIRECT', 'personId': hari.personId}) as Map)['id'] as String;
  });
  final conversations = await tester.runAsync(
      () async => (await api.requestJson('/chat/conversations') as List));

  Future<void> show(String where, Widget screen,
      {Future<void> Function()? then}) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.theme,
      darkTheme: AppTheme.dark,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: child!),
      home: screen,
    ));
    await _settle(tester);
    _look(tester, '$tag $where');
    await then?.call();
  }

  Future<void> tab(int index, String where) async {
    final bar = find.byType(HeritageNavigation);
    final label = find.descendant(of: bar, matching: find.byType(Text));
    await tester.tap(label.at(index));
    await _settle(tester);
    _look(tester, '$tag $where');
  }

  await step('screens $tag', () async {
    await show('home', PersonSearchScreen(apiService: api), then: () async {
      // Down the whole home page, then the other tabs.
      for (var i = 0; i < 4; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
        await _settle(tester);
      }
      _look(tester, '$tag home, scrolled');
      await tab(1, 'events tab');
      await tab(2, 'tree tab');
    });
    await show('tree',
        ReadOnlyTreeScreen(rootPersonId: ram.personId, apiService: api,
            myPersonId: ram.personId));
    await show('person',
        PersonDetailScreen(personId: hari.personId, apiService: api,
            viewerPersonId: ram.personId));
    await show('event',
        CalendarEventDetailScreen(api: api, eventId: event));
    await show('messages', ChatScreen(apiService: api));
    await show(
        'conversation',
        ChatConversationScreen(
            api: api,
            userId: api.chatAccountId!,
            conversation: Map<String, dynamic>.from(conversations!
                .cast<Map>()
                .firstWhere((c) => c['id'] == chat))));
    await show('notifications', NotificationInboxScreen(apiService: api));
    // Where notifications open (claims open the home page, seen above).
    await show('community', CommunityScreen(apiService: api));
    await show('link requests', LinkRequestsScreen(api: api));
    await show('change requests', MyChangeRequestsScreen(api: api));
  });
  // Let the screens' timers and sockets finish.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)));
  await tester.pump(const Duration(minutes: 2));
}
