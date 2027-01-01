import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_slivers.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_post_card.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/pull_to_refresh.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

List<SemanticsNode> _flatten(SemanticsNode root) {
  final out = <SemanticsNode>[root];
  root.visitChildren((child) {
    out.addAll(_flatten(child));
    return true;
  });
  return out;
}

Rect _worldRect(SemanticsNode node) {
  var transform = Matrix4.identity();
  final chain = <SemanticsNode>[];
  SemanticsNode? cur = node;
  while (cur != null) {
    chain.add(cur);
    cur = cur.parent;
  }
  for (final n in chain.reversed) {
    final t = n.transform;
    if (t != null) transform = transform * t;
  }
  return MatrixUtils.transformRect(transform, node.rect);
}

int _indexOfLabel(List<SemanticsNode> nodes, String needle) =>
    nodes.indexWhere((n) {
      final d = n.getSemanticsData();
      return d.label.contains(needle) || d.tooltip.contains(needle);
    });

void main() {
  setUpAll(loadFonts);

  testWidgets(
      'ELDER-63-12 Home reads header before body and bottom bar last',
      (tester) async {
    final api = GalleryApi(
      fixture: GalleryFixture(
        nepali: true,
        homeScenario: GalleryHomeScenario.birthdayTomorrow,
      ),
    );
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      PersonSearchScreen(
        apiService: api,
        onLanguageSelected: (_) {},
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();

    final nodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final headerIdx = _indexOfLabel(nodes, 'वंशज');
    final searchIdx = _indexOfLabel(nodes, 'खोज्नुहोस्');
    final bellIdx = _indexOfLabel(nodes, 'सूचनाहरू');
    final chatIdx = _indexOfLabel(nodes, 'सन्देश');
    final bodyIdx = _indexOfLabel(nodes, 'तपाईंको जवाफ चाहिएको');
    final navIdx = _indexOfLabel(nodes, 'होम');

    expect(headerIdx, greaterThanOrEqualTo(0));
    expect(searchIdx, greaterThanOrEqualTo(0));
    expect(bellIdx, greaterThanOrEqualTo(0));
    expect(chatIdx, greaterThanOrEqualTo(0));
    expect(bodyIdx, greaterThanOrEqualTo(0));
    expect(navIdx, greaterThanOrEqualTo(0));

    expect(headerIdx, lessThan(bodyIdx),
        reason: 'Home header title must be read before body content');
    expect(searchIdx, lessThan(bodyIdx),
        reason: 'Home search button must be read before body content');
    expect(bellIdx, lessThan(bodyIdx),
        reason: 'Home bell button must be read before body content');
    expect(chatIdx, lessThan(bodyIdx),
        reason: 'Home chat button must be read before body content');
    expect(bodyIdx, lessThan(navIdx),
        reason: 'Home bottom navigation bar must be read after body content');
    handle.dispose();
  });

  testWidgets(
      'ELDER-63-12 Tree tab reads header before cards, add button after, bar last',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      PersonSearchScreen(
        apiService: api,
        onLanguageSelected: (_) {},
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.0,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tab-tree')));
    await tester.pumpAndSettle();

    final nodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final headerIdx = nodes.indexWhere((n) {
      final d = n.getSemanticsData();
      return d.flagsCollection.isHeader && d.label.contains('वंशवृक्ष');
    });
    final cardIdx = _indexOfLabel(nodes, 'हरि अधिकारी');
    final fabIdx = _indexOfLabel(nodes, 'नातेदार थप्नुहोस्');
    final navIdx = _indexOfLabel(nodes, 'होम');

    expect(headerIdx, greaterThanOrEqualTo(0));
    expect(cardIdx, greaterThanOrEqualTo(0));
    expect(fabIdx, greaterThanOrEqualTo(0));
    expect(navIdx, greaterThanOrEqualTo(0));

    expect(headerIdx, lessThan(cardIdx),
        reason: 'Tree header must be read before tree cards');
    expect(cardIdx, lessThan(fabIdx),
        reason: 'Tree add FAB must be read after tree cards');
    expect(fabIdx, lessThan(navIdx),
        reason: 'Bottom bar must be read after tree FAB');
    handle.dispose();
  });

  testWidgets(
      'ELDER-63-12 Community tab reads header before feed, write FAB after, bar last',
      (tester) async {
    final api = GalleryApi(
      fixture: GalleryFixture(
        nepali: true,
        homeScenario: GalleryHomeScenario.feedNormal,
      ),
    );
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      PersonSearchScreen(
        apiService: api,
        onLanguageSelected: (_) {},
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.0,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tab-community')));
    await tester.pumpAndSettle();

    final nodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final headerIdx = nodes.indexWhere((n) {
      final d = n.getSemanticsData();
      return d.flagsCollection.isHeader && d.label.contains('समुदाय');
    });
    final postIdx = _indexOfLabel(nodes, 'बिहानको मन्दिर यात्रा');
    final fabIdx = _indexOfLabel(nodes, 'लेख्नुहोस्');
    final navIdx = _indexOfLabel(nodes, 'होम');

    expect(headerIdx, greaterThanOrEqualTo(0));
    expect(postIdx, greaterThanOrEqualTo(0));
    expect(fabIdx, greaterThanOrEqualTo(0));
    expect(navIdx, greaterThanOrEqualTo(0));

    expect(headerIdx, lessThan(postIdx));
    expect(postIdx, lessThan(fabIdx));
    expect(fabIdx, lessThan(navIdx));
    handle.dispose();
  });

  testWidgets(
      'ELDER-63-12 Events and Profile tabs read header before body and bar last',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      PersonSearchScreen(
        apiService: api,
        onLanguageSelected: (_) {},
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.0,
    );
    await tester.pumpAndSettle();

    // Events tab
    await tester.tap(find.byKey(const ValueKey('tab-events')));
    await tester.pumpAndSettle();
    final eventNodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final evHeaderIdx = eventNodes.indexWhere((n) {
      final d = n.getSemanticsData();
      return d.flagsCollection.isHeader && d.label.contains('कार्यक्रम');
    });
    final evChatIdx = _indexOfLabel(eventNodes, 'सन्देश');
    final evBodyIdx = _indexOfLabel(eventNodes, 'पारिवारिक भेटघाट');
    final evFabIdx = _indexOfLabel(eventNodes, 'कार्यक्रम थप्नुहोस्');
    final evNavIdx = _indexOfLabel(eventNodes, 'होम');
    expect(evHeaderIdx, greaterThanOrEqualTo(0));
    expect(evChatIdx, greaterThanOrEqualTo(0));
    expect(evBodyIdx, greaterThanOrEqualTo(0));
    expect(evNavIdx, greaterThanOrEqualTo(0));
    expect(evHeaderIdx, lessThan(evBodyIdx));
    expect(evChatIdx, lessThan(evBodyIdx));
    if (evFabIdx >= 0) {
      expect(evBodyIdx, lessThan(evFabIdx));
      expect(evFabIdx, lessThan(evNavIdx));
    } else {
      expect(evBodyIdx, lessThan(evNavIdx));
    }

    // Profile tab
    await tester.tap(find.byKey(const ValueKey('tab-profile')));
    await tester.pumpAndSettle();
    final profNodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final prHeaderIdx = profNodes.indexWhere((n) {
      final d = n.getSemanticsData();
      return d.flagsCollection.isHeader && d.label.contains('मेरो प्रोफाइल');
    });
    final prBellIdx = _indexOfLabel(profNodes, 'सूचनाहरू');
    final prBodyIdx = _indexOfLabel(profNodes, 'मेरो विवरण');
    final prNavIdx = _indexOfLabel(profNodes, 'होम');
    expect(prHeaderIdx, greaterThanOrEqualTo(0));
    expect(prBellIdx, greaterThanOrEqualTo(0));
    expect(prBodyIdx, greaterThanOrEqualTo(0));
    expect(prNavIdx, greaterThanOrEqualTo(0));
    expect(prHeaderIdx, lessThan(prBodyIdx));
    expect(prBellIdx, lessThan(prBodyIdx));
    expect(prBodyIdx, lessThan(prNavIdx));
    handle.dispose();
  });

  testWidgets('ELDER-63-17 Tree add and Chat compose FABs are single named buttons',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();

    await pumpSmall(
      tester,
      ReadOnlyTreeScreen(
        apiService: api,
        rootPersonId: GalleryFixture.mePersonId,
        myPersonId: GalleryFixture.mePersonId,
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();
    final treeNodes = _flatten(tester.getSemantics(find.byKey(const ValueKey('tree-add'))));
    final treeBtns = treeNodes.where((n) => n.getSemanticsData().flagsCollection.isButton).toList();
    expect(treeBtns, hasLength(1),
        reason: 'Tree round + button must be one single button node, got ${treeBtns.length}');
    expect(treeBtns.single.getSemanticsData().label, contains('नातेदार थप्नुहोस्'));

    await pumpSmall(
      tester,
      ChatScreen(apiService: api),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();
    final chatFab = find.byType(FloatingActionButton);
    expect(chatFab, findsOneWidget);
    final chatNodes = _flatten(tester.getSemantics(chatFab));
    final chatBtns = chatNodes.where((n) => n.getSemanticsData().flagsCollection.isButton).toList();
    expect(chatBtns, hasLength(1),
        reason: 'Chat compose FAB must be one single button node, got ${chatBtns.length}');
    expect(chatBtns.single.getSemanticsData().label, contains('नयाँ सन्देश'));

    handle.dispose();
  });

  testWidgets(
      'ELDER-63-18 PullToRefresh does not cover first heading and Comments does not duplicate it',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PullToRefresh(
          onRefresh: () async {},
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [
              Padding(
                padding: EdgeInsets.all(12),
                child: Text('First heading'),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final headingRect = tester.getRect(find.text('First heading'));
    final refreshRect = _worldRect(
        tester.getSemantics(find.byKey(const ValueKey('refresh-action'))));
    expect(refreshRect.overlaps(headingRect), isFalse,
        reason: 'Invisible refresh button $refreshRect must not cover heading $headingRect');

    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      CommunityCommentsScreen(
        api: api,
        post: const {
          'id': 'post-1',
          'title': 'भक्तपुर घरका पुराना तस्बिर',
          'commentsEnabled': true,
          'moderationStatus': 'PUBLISHED',
        },
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();

    final allNodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final refreshButtons = allNodes.where((n) {
      final d = n.getSemanticsData();
      return d.flagsCollection.isButton && d.label.contains('टिप्पणी फेरि लोड');
    }).toList();
    expect(refreshButtons.length, 1,
        reason: 'Comments should not expose duplicate refresh buttons in TalkBack');
    handle.dispose();
  });

  testWidgets(
      'ELDER-63-22 Avatars beside names are decorative while standalone avatar keeps its label',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();

    // Standalone avatar keeps its name
    await pumpSmall(
      tester,
      const Scaffold(body: Center(child: HeritageAvatar(name: 'हरि अधिकारी'))),
      language: 'ne',
      dark: false,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byType(HeritageAvatar)).getSemanticsData().label,
      'हरि अधिकारी',
    );

    // Home NeedsReply row does not repeat name
    await pumpSmall(
      tester,
      Scaffold(
        body: HomeNeedsReplySection(
          api: api,
          onAnswered: () {},
          onAnswerEvent: (_, __) async => true,
          onSeeAll: () {},
          onTapItem: (_) {},
          items: const [
            NeedsReplyItem(
              id: 'nr-1',
              kind: NeedsReplyKind.addition,
              title: 'निशा अधिकारी',
              subtitle: 'तपाईंको सन्तानको रूपमा जोडिन अनुरोध',
            ),
          ],
        ),
      ),
      language: 'ne',
      dark: false,
    );
    await tester.pumpAndSettle();
    final homeNodes = _flatten(tester.getSemantics(find.byType(HomeNeedsReplySection)));
    final nishaLabel = homeNodes
        .firstWhere((n) => n.getSemanticsData().label.contains('निशा अधिकारी'))
        .getSemanticsData()
        .label;
    expect('निशा अधिकारी'.allMatches(nishaLabel).length, 1,
        reason: 'Home row must not read name twice: $nishaLabel');

    // Person detail does not repeat relative name
    await pumpSmall(
      tester,
      PersonDetailScreen(
        personId: GalleryFixture.hariPersonId,
        apiService: api,
        viewerPersonId: GalleryFixture.mePersonId,
      ),
      language: 'ne',
      dark: false,
    );
    await tester.pumpAndSettle();
    final personNodes = _flatten(tester.getSemantics(find.byType(MaterialApp)));
    final vishnuLabels = personNodes
        .map((n) => n.getSemanticsData().label)
        .where((l) => l.contains('विष्णु अधिकारी'))
        .toList();
    expect(vishnuLabels, isNotEmpty);
    for (final l in vishnuLabels) {
      expect('विष्णु अधिकारी'.allMatches(l).length, 1,
          reason: 'Person relative row must not read name twice: $l');
    }

    // Community post does not repeat author name
    await pumpSmall(
      tester,
      Scaffold(
        body: CommunityPostCard(
          api: api,
          post: const {
            'id': 'post-1',
            'authorName': 'कृष्ण अधिकारी',
            'title': 'बिहानको मन्दिर यात्रा',
            'body': 'नमस्ते परिवार',
            'moderationStatus': 'PUBLISHED',
          },
          busy: false,
          showReels: false,
          onLike: () {},
          onComments: () {},
          onPlayReel: () {},
        ),
      ),
      language: 'ne',
      dark: false,
    );
    await tester.pumpAndSettle();
    final postNodes = _flatten(tester.getSemantics(find.byType(CommunityPostCard)));
    for (final l in postNodes.map((n) => n.getSemanticsData().label)) {
      if (l.contains('कृष्ण अधिकारी')) {
        expect('कृष्ण अधिकारी'.allMatches(l).length, 1,
            reason: 'Community post must not read author twice: $l');
      }
    }

    handle.dispose();
  });

  testWidgets(
      'ELDER-63-20 ReadingScope keeps SnackBars longer for slow readers and persists actionable ones under accessibleNavigation',
      (tester) async {
    Future<void> pumpSnack(SnackBar bar, {required bool accessible}) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(accessibleNavigation: accessible),
          child: ReadingScope(child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () =>
                  ScaffoldMessenger.of(context).showSnackBar(bar),
              child: const Text('Show'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
    }

    // Short message stays longer than Flutter's 4s default (still visible after 5s + exit animation).
    await pumpSnack(const SnackBar(content: Text('Saved')), accessible: false);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Saved'), findsOneWidget);

    // Long message stays even longer (still visible after 9s + exit animation).
    final longText = 'A ' * 70;
    await pumpSnack(SnackBar(content: Text(longText)), accessible: false);
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(longText), findsOneWidget);

    // With accessibleNavigation + action, SnackBar persists indefinitely until closed.
    await pumpSnack(
      SnackBar(
        content: const Text('Undoable'),
        action: SnackBarAction(label: 'Undo', onPressed: () {}),
      ),
      accessible: true,
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Undoable'), findsOneWidget);
  });

  testWidgets('ELDER-63-DARK Family code boxes stand out clearly from dark background',
      (tester) async {
    final api = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('{}', 200)),
    )..setAuthToken(galleryToken(GalleryFixture.meUserId));
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      EnterFamilyCodeScreen(api: api),
      language: 'ne',
      dark: true,
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final box = tester.widget<Container>(find.byKey(const Key('fcjoin-box-0')));
    final deco = box.decoration! as BoxDecoration;
    final bg = AppTheme.dark.extension<AppColors>()!.background;
    final boxColor = deco.color!;
    final delta = (boxColor.computeLuminance() - bg.computeLuminance()).abs();
    expect(delta, greaterThan(0.03),
        reason: 'Empty dark family code box should contrast clearly with dark background');
  });

  testWidgets('a Home card keeps its state when another appears above it',
      (tester) async {
    Widget list(List<String> names) => MaterialApp(
        home: CustomScrollView(slivers: [
          SliverList(
              delegate: homeBlocksDelegate([
            for (final name in names) _Counter(key: ValueKey(name)),
          ])),
        ]));
    await tester.pumpWidget(list(['news']));
    await tester.tap(find.byKey(const ValueKey('news')));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    await tester.pumpWidget(list(['greeting', 'news']));
    expect(find.text('1'), findsOneWidget);
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => taps++),
      child: SizedBox(height: 60, child: Text('$taps')));
}
