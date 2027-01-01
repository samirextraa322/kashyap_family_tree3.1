import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/community/community_post_card.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/page_header.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

List<SemanticsNode> _allSemantics(SemanticsNode root) {
  final out = <SemanticsNode>[root];
  root.visitChildren((child) {
    out.addAll(_allSemantics(child));
    return true;
  });
  return out;
}

void main() {
  setUpAll(loadFonts);

  testWidgets('ELDER-62-01 SignIn shows phone box and Send button at 360x640 2.0x Nepali',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true), signedIn: false);
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      SignInScreen(
        apiService: api,
        onSignedIn: () {},
        onLanguageSelected: (_) {},
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final phoneRect = tester.getRect(find.byKey(const Key('sign-in-phone')));
    final submitRect = tester.getRect(find.byKey(const Key('sign-in-submit')));
    expect(phoneRect.bottom, lessThanOrEqualTo(640));
    expect(submitRect.top, lessThan(640));
  });

  testWidgets('ELDER-62-02 SignIn password field has a Nepali TalkBack label',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true), signedIn: false);
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      SignInScreen(
        apiService: api,
        passwordSignIn: true,
        onSignedIn: () {},
        onLanguageSelected: (_) {},
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();
    final nodes = _allSemantics(
        tester.getSemantics(find.byType(MaterialApp)));
    final fieldNodes = nodes
        .where((n) => n.getSemanticsData().flagsCollection.isTextField)
        .toList();
    expect(
      fieldNodes.any((n) => n.getSemanticsData().label.contains('पासवर्ड')),
      isTrue,
      reason: 'Password text field must speak पासवर्ड in TalkBack',
    );
    handle.dispose();
  });

  testWidgets('ELDER-62-03 PageHeader keeps back button on the left at large text',
      (tester) async {
    await pumpSmall(
      tester,
      const Scaffold(
        body: PageHeader(
          compact: true,
          leading: HeaderBack(),
          child: PageTitle('परिवारमा जोडिनुहोस्', compact: true),
        ),
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final backRect = tester.getRect(find.byType(HeaderBack));
    expect(backRect.left, lessThan(80),
        reason: 'Back button must stay on the left edge even at 2.0x text');
  });

  testWidgets('ELDER-62-04 Family code boxes are at least 48 px tall on 360px phone',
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
      dark: false,
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final boxRect = tester.getRect(find.byKey(const Key('fcjoin-box-0')));
    expect(boxRect.height, greaterThanOrEqualTo(48));
  });

  testWidgets('ELDER-62-05 Tree add-sibling label is never truncated at 2.0x Nepali',
      (tester) async {
    await pumpSmall(
      tester,
      Scaffold(
        body: Center(
          child: SizedBox(
            width: 96,
            child: TreePerson(
              personId: '',
              name: 'दाजुभाइ वा\nदिदीबहिनी थप्नुहोस्',
              avatar: const SizedBox.shrink(),
              faceSize: 56,
              isAddPlace: true,
              waiting: true,
              semanticsLabel: 'दाजुभाइ वा दिदीबहिनी थप्नुहोस्',
              tapKey: const ValueKey('tree-add-place-sibling'),
              onTap: () {},
            ),
          ),
        ),
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.text('दाजुभाइ वा\nदिदीबहिनी थप्नुहोस्'));
    expect(text.maxLines == null || text.maxLines! >= 5, isTrue);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
  });

  testWidgets('ELDER-62-06 Tree card speaks Nepali once without English duplicate',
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
    final nodes = _allSemantics(
        tester.getSemantics(find.byType(MaterialApp)));
    final hari = nodes.where((n) =>
        n.getSemanticsData().label.contains('हरि अधिकारी') &&
        !n.getSemanticsData().label.contains('थप')).toList();
    expect(hari, isNotEmpty);
    for (final n in hari) {
      final label = n.getSemanticsData().label;
      expect(label.contains('Hari Adhikari'), isFalse,
          reason: 'Nepali tree card should not read English name: $label');
      expect('हरि अधिकारी'.allMatches(label).length, 1,
          reason: 'Nepali tree card should not repeat name: $label');
    }
    handle.dispose();
  });

  testWidgets('ELDER-62-07 Community post like and comment buttons are not nested duplicates',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      Scaffold(
        body: CommunityPostCard(
          api: api,
          post: const {
            'id': 'post-1',
            'title': 'बिहानको मन्दिर यात्रा',
            'body': 'नमस्ते परिवार',
            'moderationStatus': 'PUBLISHED',
            'isLiked': true,
            'likesCount': 24,
            'commentsCount': 6,
            'commentsEnabled': true,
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
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();
    final nodes = _allSemantics(
        tester.getSemantics(find.byType(MaterialApp)));
    expect(
      nodes.where((n) => n.getSemanticsData().label == '२४'),
      isEmpty,
      reason: 'Bare like count button must not be a separate TalkBack node',
    );
    expect(
      nodes.where((n) => n.getSemanticsData().label == '६'),
      isEmpty,
      reason: 'Bare comment count button must not be a separate TalkBack node',
    );
    handle.dispose();
  });

  testWidgets('ELDER-62-08 Settings keeps Language and Appearance labels separate in TalkBack',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      AppearanceScope(
        mode: ThemeMode.system,
        onSelected: (_) {},
        child: SettingsScreen(api: api, onLanguageSelected: (_) {}),
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();
    final nodes = _allSemantics(
        tester.getSemantics(find.byType(MaterialApp)));
    expect(
      nodes.any((n) =>
          n.getSemanticsData().label.contains('भाषा') &&
          n.getSemanticsData().label.contains('रूप')),
      isFalse,
      reason: 'Language and Appearance headings must not merge into one node',
    );
    handle.dispose();
  });

  testWidgets('ELDER-62-09 Home needs-reply card keeps avatar beside name at 2.0x text',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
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
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final avatarRect = tester.getRect(find.byType(HeritageAvatar));
    final titleRect = tester.getRect(find.text('निशा अधिकारी'));
    expect(titleRect.left, greaterThan(avatarRect.right),
        reason: 'Avatar should sit beside the name at 2.0x to save vertical space');
  });

  testWidgets('ELDER-62-10 Event invitation shows RSVP buttons higher & person gotra has TalkBack label',
      (tester) async {
    final api = GalleryApi(fixture: GalleryFixture(nepali: true));
    addTearDown(api.dispose);
    await pumpSmall(
      tester,
      CalendarEventDetailScreen(
        api: api,
        eventId: GalleryFixture.gatheringEventId,
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 2.0,
    );
    await tester.pumpAndSettle();
    final going = find.text('जानेछु');
    expect(going, findsOneWidget);
    expect(tester.getRect(going).top, lessThan(700),
        reason: 'RSVP choice should be much closer to the top at 2.0x on 360x640');

    final handle = tester.ensureSemantics();
    await pumpSmall(
      tester,
      PersonDetailScreen(
        personId: GalleryFixture.hariPersonId,
        apiService: api,
        viewerPersonId: GalleryFixture.mePersonId,
      ),
      language: 'ne',
      dark: false,
      width: 360,
      height: 640,
      scale: 1.6,
    );
    await tester.pumpAndSettle();
    final nodes = _allSemantics(
        tester.getSemantics(find.byType(MaterialApp)));
    final gotraBtn = nodes.where((n) =>
        n.getSemanticsData().hasAction(SemanticsAction.tap) &&
        n.getSemanticsData().label.contains('गोत्र'));
    expect(gotraBtn, isNotEmpty,
        reason: 'Gotra tappable row must speak गोत्र in TalkBack');
    handle.dispose();
  });
}
