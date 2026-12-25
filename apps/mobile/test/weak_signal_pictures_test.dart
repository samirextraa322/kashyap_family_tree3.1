import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/event_rsvp_outbox.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/photo_disk_cache.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

const _dir = String.fromEnvironment('WEAK_PIC_DIR');
const _key = Key('weak-pic');
const _base = 'http://localhost:4000';

String _jwt(String user) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': user}))).replaceAll('=', '')}.s';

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

GenealogyApiService _api(
  Future<http.Response> Function(http.Request) handler, {
  MemoryLastSeenStore? lastSeen,
  MemoryEventRsvpOutboxStore? rsvps,
}) =>
    GenealogyApiService(
      baseUrl: _base,
      client: MockClient(handler),
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      lastSeenStore: lastSeen ?? MemoryLastSeenStore(),
      photoDiskStore: MemoryPhotoDiskStore(),
      eventRsvpOutboxStore: rsvps ?? MemoryEventRsvpOutboxStore(),
    )..setAuthToken(_jwt('u-1'));

Widget _wrap(Widget screen, {required Locale locale, bool dark = false, double scale = 1.0}) =>
    RepaintBoundary(
      key: _key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: screen,
      ),
    );

Future<void> _save(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_key));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_dir).create(recursive: true);
    await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  if (_dir.isEmpty) {
    test('weak signal pictures skipped when WEAK_PIC_DIR is empty', () {}, skip: true);
    return;
  }

  setUpAll(_loadFonts);

  final soon = DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String();

  for (final (tag, locale, dark, size, scale) in [
    ('en-light', const Locale('en'), false, const Size(390, 844), 1.0),
    ('ne-light', const Locale('ne'), false, const Size(390, 844), 1.0),
    ('en-dark-320-2x', const Locale('en'), true, const Size(320, 700), 2.0),
  ]) {
    testWidgets('pic event-will-be-sent $tag', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _api((r) async {
        if (r.method == 'POST') throw http.ClientException('offline');
        if (r.url.path == '/calendar/events/e-1') {
          return jsonResponse({
            'id': 'e-1',
            'title': locale.languageCode == 'ne' ? 'पारिवारिक पूजा' : 'Family Puja',
            'startsAt': soon,
            'audienceScope': 'COMMUNITY',
            'lifecycleState': 'ACTIVE',
            'version': 2,
            'createdByUserId': 'other',
          });
        }
        return jsonResponse({'items': []});
      });
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(CalendarEventDetailScreen(api: api, eventId: 'e-1'),
          locale: locale, dark: dark, scale: scale));
      await tester.pumpAndSettle();
      await api.eventRsvpOutbox.enqueue(eventId: 'e-1', response: 'GOING', seenVersion: 2);
      await tester.pumpAndSettle();
      await _save(tester, '01-event-will-be-sent-$tag');
      await tester.pumpWidget(const SizedBox());
      api.dispose();
    });

    testWidgets('pic chat-list-stale $tag', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var offline = false;
      final store = MemoryLastSeenStore();
      final api = _api((r) async {
        if (offline) throw http.ClientException('offline');
        if (r.url.path == '/chat/conversations') {
          return jsonResponse([
            {
              'id': 'c-1',
              'type': 'GROUP',
              'title': locale.languageCode == 'ne' ? 'परिवार कुराकानी' : 'Family chat',
              'isParticipant': true,
              'lastMessage': {
                'text': locale.languageCode == 'ne' ? 'नमस्ते सबैलाई' : 'Namaste everyone',
                'kind': 'TEXT',
                'isMine': false,
              },
            },
          ]);
        }
        return jsonResponse({'id': 'u-1', 'personId': 'p-me'});
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.requestJson('/chat/conversations');
      await api.getMyProfile();
      offline = true;
      await tester.pumpWidget(_wrap(ChatScreen(apiService: api),
          locale: locale, dark: dark, scale: scale));
      await _save(tester, '02-chat-list-stale-$tag');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pic my-family-stale $tag', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var offline = false;
      final store = MemoryLastSeenStore();
      final api = _api((r) async {
        if (offline) throw http.ClientException('offline');
        return jsonResponse({'id': 'u-1', 'personId': 'p-me'});
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.getMyProfile();
      offline = true;
      await tester.pumpWidget(_wrap(MyFamilyScreen(api: api),
          locale: locale, dark: dark, scale: scale));
      await _save(tester, '03-my-family-stale-$tag');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pic post-failed-kept $tag', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _api((r) async {
        if (r.method == 'POST') throw http.ClientException('offline');
        return jsonResponse([]);
      });
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(
        CommunityScreen(
          apiService: api,
          draft: {
            'title': 'Hello',
            'content': locale.languageCode == 'ne'
                ? 'सबै परिवारजनलाई नमस्कार'
                : 'Namaste to our fictional family',
            'category': 'DISCUSSION',
          },
        ),
        locale: locale,
        dark: dark,
        scale: scale,
      ));
      await _save(tester, '04-post-failed-kept-$tag');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pic person-retry $tag', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _api((r) async => throw http.ClientException('offline'));
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(
        PersonDetailScreen(personId: 'p-missing', apiService: api),
        locale: locale,
        dark: dark,
        scale: scale,
      ));
      await _save(tester, '05-person-retry-$tag');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
