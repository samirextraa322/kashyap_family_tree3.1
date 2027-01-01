import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_filters.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/calendar_day.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('DESIGN-61-01 PageHeader keeps top and bottom breathing room at 1.3x',
      (tester) async {
    tester.view.padding = FakeViewPadding.zero;
    addTearDown(tester.view.resetPadding);
    await pumpSmall(
      tester,
      Scaffold(
        body: PageHeader(
          actions: [
            MessagesIconButton(unreadCount: 3, onPressed: () {}),
          ],
          child: const PageTitle('कार्यक्रम',
              subtitle: '१७ पुस · शुक्र, १ जनवरी', showLogo: true),
        ),
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 740,
      scale: 1.3,
    );
    await tester.pumpAndSettle();
    final headerRect = tester.getRect(find.byType(PageHeader));
    final titleRect = tester.getRect(find.text('कार्यक्रम'));
    expect(titleRect.top - headerRect.top, greaterThanOrEqualTo(8));
    expect(
      headerRect.bottom - tester.getRect(find.text('१७ पुस · शुक्र, १ जनवरी')).bottom,
      greaterThanOrEqualTo(10),
    );
  });

  testWidgets('DESIGN-61-02 MessagesIconButton badge stays clear of top edge',
      (tester) async {
    await pumpSmall(
      tester,
      Scaffold(
        body: PageHeader(
          actions: [
            MessagesIconButton(unreadCount: 3, onPressed: () {}),
          ],
          child: const PageTitle('Home', showLogo: true),
        ),
      ),
      language: 'en',
      dark: false,
      width: 360,
      height: 740,
      scale: 1.3,
    );
    await tester.pumpAndSettle();
    final badgeRect =
        tester.getRect(find.byKey(const ValueKey('messages-unread-badge')));
    final headerRect = tester.getRect(find.byType(PageHeader));
    expect(badgeRect.top, greaterThanOrEqualTo(headerRect.top + 4));
  });

  testWidgets('DESIGN-61-03 Calendar Today header button is wider than a circle',
      (tester) async {
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      NepaliCalendarScreen(
        api: api,
        header: const SizedBox.shrink(),
        now: () => DateTime.utc(2027, 1, 1, 6),
        messagesAction: MessagesIconButton(unreadCount: 3, onPressed: () {}),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final todayFinder = find.widgetWithText(TextButton, 'Today');
    expect(todayFinder, findsOneWidget);
    final rect = tester.getRect(todayFinder);
    expect(rect.width, greaterThan(64));
  });

  testWidgets('DESIGN-61-04 CalendarDay keeps breathing room inside selected circle',
      (tester) async {
    await pumpSmall(
      tester,
      Scaffold(
        body: Center(
          child: SizedBox(
            width: 52,
            child: CalendarDay(
              number: '१७',
              other: '1',
              label: '17 Poush',
              selected: true,
              marked: true,
              onTap: () {},
            ),
          ),
        ),
      ),
      language: 'ne',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CalendarDay)).height,
        greaterThanOrEqualTo(52));
    final numberRect = tester.getRect(find.text('१७'));
    final cellRect = tester.getRect(find.byType(CalendarDay));
    expect(numberRect.top - cellRect.top, greaterThanOrEqualTo(3));
  });

  testWidgets('DESIGN-61-05 Calendar On this day events sit in a RowsCard',
      (tester) async {
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      NepaliCalendarScreen(
        api: api,
        header: const SizedBox.shrink(),
        // The made-up event is on the real today, so the page's day is too.
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final eventRow = find.text('Evening tea call');
    expect(eventRow, findsOneWidget);
    expect(
      find.ancestor(of: eventRow, matching: find.byType(SoftCard)),
      findsOneWidget,
    );
  });

  testWidgets('DESIGN-61-06 Selected Community filter chip uses softPeach instead of solid sindoor',
      (tester) async {
    await pumpSmall(
      tester,
      Scaffold(
        body: CommunityFilterChips(
          selected: CommunityFilter.all,
          onSelected: (_) {},
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final material = tester.widget<Material>(
      find.byKey(const ValueKey('community-filter-all')),
    );
    expect(material.color, AppColors.light.softPeach);
    expect(material.color, isNot(AppTheme.sindoor));
  });

  testWidgets('DESIGN-61-07 Tree folded branch pill dots are distinct from pill surface in dark mode',
      (tester) async {
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      ReadOnlyTreeScreen(
        rootPersonId: GalleryFixture.mePersonId,
        apiService: api,
      ),
      language: 'en',
      dark: true,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final pills = find.textContaining('+2 people');
    expect(pills, findsWidgets);
    final pillInk = find.ancestor(of: pills.first, matching: find.byType(InkWell)).first;
    final dotBoxes = tester
        .widgetList<DecoratedBox>(
            find.descendant(of: pillInk, matching: find.byType(DecoratedBox)))
        .where((box) {
      final dec = box.decoration;
      return dec is BoxDecoration &&
          dec.shape == BoxShape.circle &&
          dec.color != AppColors.dark.surface;
    }).toList();
    expect(dotBoxes.length, greaterThanOrEqualTo(2));
    for (final box in dotBoxes) {
      final c = (box.decoration as BoxDecoration).color!;
      expect(
        (c.computeLuminance() - AppColors.dark.surface.computeLuminance()).abs(),
        greaterThan(0.05),
      );
    }
  });

  testWidgets('DESIGN-61-08 Messages list aligns Yesterday timestamp with title line',
      (tester) async {
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      ChatScreen(apiService: api),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final titleRect = tester.getRect(find.text('Krishna Adhikari'));
    // Just after midnight the newer chats say "Yesterday" too: take the one
    // nearest to this name.
    final timeRect = tester
        .widgetList(find.text('Yesterday'))
        .map((text) => tester.getRect(find.byWidget(text)))
        .reduce((a, b) => (a.top - titleRect.top).abs() <
                (b.top - titleRect.top).abs()
            ? a
            : b);
    expect((timeRect.top - titleRect.top).abs(), lessThanOrEqualTo(6));
  });

  testWidgets('DESIGN-61-09 Comments refresh link is muted and centered when loaded, Reply aligns with text',
      (tester) async {
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      CommunityCommentsScreen(
        api: api,
        post: const {
          'id': 'post-1',
          'title': 'Old Bhaktapur photos',
          'commentsEnabled': true,
          'moderationStatus': 'PUBLISHED',
        },
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final refreshFinder = find.byKey(const ValueKey('refresh-comments'));
    expect(refreshFinder, findsOneWidget);
    final refreshButton = tester.widget<TextButton>(refreshFinder);
    final fg = refreshButton.style?.foregroundColor?.resolve({});
    expect(fg, AppColors.light.muted);
    final refreshRect = tester.getRect(refreshFinder);
    expect((refreshRect.center.dx - 195).abs(), lessThanOrEqualTo(12));
    // Reply text aligns with comment body text directly above it.
    final commentRect =
        tester.getRect(find.textContaining('I have one of grandfather'));
    final replyRect = tester.getRect(find.text('Reply').first);
    expect((replyRect.left - commentRect.left).abs(), lessThanOrEqualTo(6));
  });

  testWidgets('DESIGN-61-10 Home Coming up and Needs your reply links use quiet muted color',
      (tester) async {
    final fixture = GalleryFixture(nepali: false);
    final api = GalleryApi(fixture: fixture, signedIn: true);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      PersonSearchScreen(apiService: api),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final comingUpAction =
        tester.widget<TextButton>(find.byKey(const ValueKey('home-all-events')));
    expect(comingUpAction.style?.foregroundColor?.resolve({}),
        AppColors.light.muted);
    final items = [
      for (var i = 0; i < 3; i++)
        NeedsReplyItem(
          id: 'r$i',
          kind: NeedsReplyKind.linkRequest,
          title: 'Person $i',
          subtitle: 'Subtitle',
        ),
    ];
    await pumpSmall(
      tester,
      Scaffold(
        body: HomeNeedsReplySection(
          api: api,
          items: items,
          onTapItem: (_) {},
          onSeeAll: () {},
          onAnswered: () {},
          onAnswerEvent: (_, __) async => true,
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    final replySeeAll = tester.widget<TextButton>(
        find.byKey(const ValueKey('home-needs-reply-see-all')));
    expect(replySeeAll.style?.foregroundColor?.resolve({}),
        AppColors.light.muted);
  });
}
