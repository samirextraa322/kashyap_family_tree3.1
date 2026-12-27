import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/our_roots_screen.dart';
import 'package:kashyap_mobile/screens/write_article_screen.dart';
import 'package:kashyap_mobile/services/article_writing.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'support/gallery_api.dart';
import 'support/our_roots_api.dart';

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

Widget _app(Widget home, {String locale = 'en', double scale = 1}) => MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: home,
    );

class _InboxApi extends OurRootsApi {
  _InboxApi({required super.fixture});

  @override
  Future<dynamic> requestJson(String path,
      {String method = 'GET', Map<String, dynamic>? data, String? boundAccountId}) async {
    if (path == '/notifications') {
      return {
        'items': [
          {
            'id': 'notice-1',
            'category': 'WORKFLOW',
            'action': 'CULTURE_ARTICLE_RETURNED',
            'message': 'x',
            'messageNe': 'तपाईंको लेखमा केही मिलाउनुपर्छ।',
            'messageEn': 'Your article needs a change.',
            'destination': '/community',
            'createdAt': '2026-12-25T04:00:00.000Z',
            'readAt': null,
          }
        ],
        'unreadCount': 1,
        'nextCursor': null,
      };
    }
    if (path.startsWith('/notifications/')) return const {};
    return super.requestJson(path, method: method, data: data, boundAccountId: boundAccountId);
  }
}

GalleryFixture get _fixture => GalleryFixture(
    nepali: false, homeScenario: GalleryHomeScenario.birthdayTomorrow);

OurRootsApi _api({RootsScene scene = RootsScene.full, bool writes = true}) {
  final api = OurRootsApi(fixture: _fixture, scene: scene)..writesArticles = writes;
  addTearDown(api.dispose);
  return api;
}

void _tall(WidgetTester tester, {double width = 390, double height = 5000}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void _photoOnPhone() {
  const channel = MethodChannel('kashyap/chat_attachments');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'pickPhoto'
          ? {'mimeType': 'image/png', 'dataBase64': _png}
          : null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

Future<void> _type(WidgetTester tester, String key, String words) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.enterText(find.byKey(Key(key)), words);
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}

final _write = find.byKey(const Key('roots-write-article'));
final _send = find.byKey(const Key('article-send'));

Future<void> _fill(WidgetTester tester) async {
  await _type(tester, 'article-title', 'नमुना शीर्षक');
  await _type(tester, 'article-text', 'नमुना लेख।');
  await _type(tester, 'article-source', 'नमुना स्रोत');
  await _tap(tester, find.byKey(const Key('article-category')));
  await tester.tap(find.text('Proverb').last);
  await tester.pumpAndSettle();
}

String _error(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('article-error'))).data!;

void main() {
  testWidgets('Only somebody the server allows is offered to write', (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(OurRootsScreen(api: _api(writes: false))));
    await tester.pumpAndSettle();
    expect(_write, findsNothing);

    // Also an editor who has no place in the family tree, before any article exists.
    await tester.pumpWidget(_app(OurRootsScreen(
        key: UniqueKey(), api: _api(scene: RootsScene.unlinked))));
    await tester.pumpAndSettle();
    expect(_write, findsOneWidget);
  });

  testWidgets('An article with a photo is sent for a check, once', (tester) async {
    _tall(tester);
    _photoOnPhone();
    final api = _api();
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    await _tap(tester, _write);

    await _tap(tester, _send);
    expect(_error(tester), 'Write the title in Nepali.');
    await _fill(tester);
    await _tap(tester, find.byKey(const Key('article-add-photo')));
    await _tap(tester, _send);
    expect(_error(tester), 'Write what the photo shows.');
    await _type(tester, 'article-photo-about', 'नमुना फोटो');
    await _tap(tester, _send);
    expect(_error(tester), 'Write who took the photo.');
    await _type(tester, 'article-photo-by', 'Test Photographer');
    expect(api.sent, isEmpty);

    await _tap(tester, _send);
    expect(find.byType(WriteArticleScreen), findsNothing);
    expect(find.textContaining('Sent. Everyone in your family can read it once'), findsOneWidget);
    expect(api.sent.map((s) => s.$1),
        ['/cultural/content/pictures', '/cultural/content/documents']);
    final body = api.sent.last.$2!;
    expect(body, containsPair('send', true));
    expect(body, containsPair('category', 'PROVERB'));
    expect(body, containsPair('provenance', 'नमुना स्रोत'));
    expect(body, containsPair('pictureAssetId', 'asset-1'));
    expect(body, containsPair('pictureCredit', 'Test Photographer'));
    expect(body['slug'], startsWith('story-'));
    expect(await api.articleDrafts.get(null), isNull);
    expect(find.text('Write an article'), findsOneWidget);
  });

  testWidgets('Words survive leaving the page and a lost signal', (tester) async {
    _tall(tester);
    final api = _api();
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    await _tap(tester, _write);
    await _fill(tester);
    api.articleFailure = http.ClientException('Offline');
    await _tap(tester, _send);
    expect(_error(tester), contains('No connection'));
    // Left at once after the last letter.
    await _type(tester, 'article-text', 'नमुना लेख, अझै लामो।');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Finish your article'), findsOneWidget);

    await _tap(tester, _write);
    expect(find.text('नमुना लेख, अझै लामो।'), findsOneWidget);
    expect(find.text('Proverb'), findsOneWidget);
    // The first try did arrive: the same article is not added twice.
    api.articleFailure = const ApiRequestException(409, 'made-up');
    await _tap(tester, _send);
    expect(find.byType(WriteArticleScreen), findsNothing);
    expect(api.sent.first.$2!['slug'], api.sent.last.$2!['slug']);
    expect(find.text('Write an article'), findsOneWidget);
  });

  testWidgets('Words thrown away are gone', (tester) async {
    _tall(tester);
    final api = _api();
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    await _tap(tester, _write);
    await _type(tester, 'article-title', 'नमुना');
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('article-throw-away')));
    await _tap(tester, find.byKey(const Key('article-throw-away-yes')));
    expect(find.text('Write an article'), findsOneWidget);
    expect(await api.articleDrafts.get(null), isNull);
  });

  test('Words belong to one account and go when it signs out', () async {
    final store = MemoryArticleDraftStore();
    var owner = 'a';
    final drafts = ArticleDrafts(store: store, server: 's', owner: () => owner);
    await drafts.put(null, const ArticleDraft(titleNepali: 'नमुना'));
    expect((await drafts.get(null))!.titleNepali, 'नमुना');
    owner = 'b';
    expect(await drafts.get(null), isNull);
    expect(store.value, isNull);
    await drafts.put('x', const ArticleDraft(titleNepali: 'नमुना'));
    await drafts.clear();
    expect(store.value, isNull);
  });

  testWidgets('The writer sees what waits, and why one was sent back', (tester) async {
    _tall(tester);
    final api = _api();
    api.myArticles = [
      api.myArticle('back', note: 'Please add the year.', picture: 'old-asset'),
      api.myArticle('wait'),
    ];
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Being checked'), findsOneWidget);
    expect(find.text('Needs a change'), findsOneWidget);
    expect(find.text('The checker says: Please add the year.'), findsOneWidget);
    expect(find.byKey(const ValueKey('roots-change-article-wait')), findsNothing);

    await _tap(tester, find.byKey(const ValueKey('roots-change-article-back')));
    expect(find.byKey(const Key('article-note')), findsOneWidget);
    await _type(tester, 'article-text', 'मिलाइएको लेख।');
    await _tap(tester, _send);
    final (path, body) = api.sent.single;
    expect(path, '/cultural/content/documents/back/revisions');
    expect(body, containsPair('version', 3));
    expect(body, containsPair('contentNepali', 'मिलाइएको लेख।'));
    // What this page does not show is not lost.
    expect(body, containsPair('pictureAssetId', 'old-asset'));
    expect(body, containsPair('toldBy', 'Test Storyteller'));
    expect(body, containsPair('keywords', ['नमुना']));
  });

  testWidgets('Many waiting articles are one line', (tester) async {
    _tall(tester);
    final api = _api();
    api.myArticles = [
      api.myArticle('back', note: 'Made-up note'),
      for (var i = 0; i < 9; i++) api.myArticle('wait-$i'),
    ];
    await tester.pumpWidget(_app(OurRootsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('9 of your articles are being checked.'), findsOneWidget);
    expect(find.text('Being checked'), findsNothing);
    expect(find.text('Needs a change'), findsOneWidget);
  });

  testWidgets('A change somebody else made first is not called sent', (tester) async {
    _tall(tester);
    final api = _api();
    api.myArticles = [api.myArticle('back', note: 'Made-up note')];
    await tester.pumpWidget(_app(WriteArticleScreen(
        api: api, old: MyArticle.tryParse(api.myArticles.single))));
    await tester.pumpAndSettle();
    api.articleFailure = const ApiRequestException(409, 'made-up');
    await _tap(tester, _send);
    expect(find.byType(WriteArticleScreen), findsOneWidget);
    expect(_error(tester), contains('changed in the meantime'));
  });

  testWidgets('The notice about an article opens Our roots, articles first', (tester) async {
    _tall(tester, height: 900);
    final api = _InboxApi(fixture: _fixture)..writesArticles = true;
    addTearDown(api.dispose);
    api.myArticles = [api.myArticle('back', note: 'Made-up note')];
    await tester.pumpWidget(_app(NotificationInboxScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your article needs a change.'));
    await tester.pumpAndSettle();
    expect(find.byType(OurRootsScreen), findsOneWidget);
    expect(tester.getTopLeft(find.text('Learn')).dy, lessThan(500));
  });

  for (final locale in ['en', 'ne']) {
    testWidgets('Fits a small phone with big text, $locale', (tester) async {
      _tall(tester, width: 320, height: 640);
      _photoOnPhone();
      final api = _api();
      api.myArticles = [api.myArticle('back', note: 'Made-up note')];
      await tester.pumpWidget(
          _app(OurRootsScreen(api: api, learnFirst: true), locale: locale, scale: 2));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(_write, 200,
          scrollable: find.byType(Scrollable).first);
      await _tap(tester, _write);
      await _tap(tester, find.byKey(const Key('article-add-photo')));
      await _tap(tester, find.byKey(const Key('article-english')));
      await _tap(tester, _send);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('article-error')), findsOneWidget);
    });
  }
}
