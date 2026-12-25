// Pictures of the family feed, drawn only when asked for:
// flutter test --dart-define=FEED_PIC_DIR=/some/folder test/family_feed_pictures_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'family_feed_test.dart' show Server, comeBack, homePage, leave, post, scrollTo;

const _dir = String.fromEnvironment('FEED_PIC_DIR');
const _key = Key('feed-pic');

Future<void> _fonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
  await load('Mukta', [
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold'])
      'assets/fonts/Mukta-$weight.ttf',
  ]);
  await load('NotoSansDevanagari', ['assets/fonts/NotoSansDevanagari.ttf']);
}

Future<void> _save(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_key));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_dir).create(recursive: true);
    await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  if (_dir.isEmpty) {
    test('family feed pictures are drawn only with FEED_PIC_DIR', () {},
        skip: true);
    return;
  }
  setUpAll(_fonts);

  for (final (tag, ne, dark, size, scale) in [
    ('en', false, false, const Size(390, 844), 1.0),
    ('ne-dark', true, true, const Size(390, 844), 1.0),
    ('en-dark-320-2x', false, true, const Size(320, 700), 2.0),
    ('ne-320-2x', true, false, const Size(320, 700), 2.0),
  ]) {
    Widget wrap(Widget screen) => RepaintBoundary(
          key: _key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            locale: Locale(ne ? 'ne' : 'en'),
            supportedLocales: const [Locale('en'), Locale('ne')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: screen,
          ),
        );
    void shape(WidgetTester tester) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
    }

    final words = ne ? 'शनिबार पुरानो घरमा भेटौँ।' : 'Let us meet at the old house.';
    Server filled() => Server()
      ..posts = [
        post('a', mine: true, audience: 'RELATIVES', reviewed: false, content: words),
        post('b', mine: true, audience: 'EVERYONE', reviewed: false, content: words, minutesAgo: 200),
        for (var i = 0; i < 9; i++) post('c$i', content: words, minutesAgo: 300 + i),
      ]
      ..joined = [
        {'personId': 'p-sita', 'nameEnglish': 'Sita', 'nameNepali': 'सीता', 'canMessage': true},
      ];

    testWidgets('community $tag', (tester) async {
      shape(tester);
      var now = DateTime.utc(2026, 12, 24, 6);
      final server = filled();
      await tester.pumpWidget(wrap(
          CommunityScreen(apiService: server.api(), now: () => now)));
      await _save(tester, '1-community-$tag');
      await tester.tap(find.byKey(const ValueKey('community-write')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('community-write-post')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-post-audience')));
      await _save(tester, '2-choice-$tag');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      leave(tester);
      server.posts = [post('new', content: words, minutesAgo: 0), ...server.posts];
      now = now.add(const Duration(minutes: 9));
      comeBack(tester);
      await _save(tester, '3-new-posts-$tag');
    });

    testWidgets('refused choice $tag', (tester) async {
      shape(tester);
      final server = Server()
        ..audience = {'canChooseRelatives': false, 'reason': 'NOT_IN_TREE'};
      await tester.pumpWidget(wrap(CommunityPostEditor(api: server.api())));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-post-audience')));
      await _save(tester, '4-choice-not-in-tree-$tag');
    });

    testWidgets('writing $tag', (tester) async {
      shape(tester);
      await tester.pumpWidget(wrap(CommunityPostEditor(api: Server().api())));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('new-post-content')), words);
      await _save(tester, '5-new-post-$tag');
      await tester.pumpWidget(wrap(CommunityPostEditor(
          key: const Key('edit'),
          api: Server().api(),
          post: post('a', mine: true, reviewed: true, content: words))));
      await _save(tester, '6-edit-checked-$tag');
    });

    testWidgets('home $tag', (tester) async {
      shape(tester);
      await tester.pumpWidget(wrap(homePage(filled().api())));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.byKey(const ValueKey('home-joined')));
      await _save(tester, '7b-home-joined-$tag');
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('post-time-a')), 100,
          scrollable: find.byType(Scrollable).first);
      await _save(tester, '7-home-$tag');
    });

    testWidgets('inbox and settings $tag', (tester) async {
      shape(tester);
      final server = Server()
        ..inbox = [
          {
            'id': 'n1',
            'category': 'COMMUNITY',
            'action': 'COMMUNITY_POST_ANSWERED',
            'destination': '/community',
            'postId': 'a',
            'subject': words,
            'messageEn': '3 people answered your post',
            'messageNe': '३ जनाले तपाईंको पोस्टमा जवाफ दिनुभयो',
            'createdAt': '2026-12-24T05:00:00Z',
          }
        ];
      await tester.pumpWidget(
          wrap(NotificationInboxScreen(apiService: server.api())));
      await _save(tester, '8-inbox-$tag');
      await tester.pumpWidget(
          wrap(NotificationSettingsScreen(apiService: server.api())));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await _save(tester, '9-settings-$tag');
    });
  }
}
