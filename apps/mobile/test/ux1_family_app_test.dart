import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_format.dart';
import 'package:kashyap_mobile/screens/community/community_post_card.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

String _jwtForUser(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

Widget _localizedApp(
  Widget home, {
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: home,
      ),
    );

/// Refuses the live chat socket at once, so no connection timer outlives a test.
class _NoSocketApi extends GenealogyApiService {
  _NoSocketApi({super.sessionStore, super.chatOutboxStore, super.client});

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat socket in tests');
}

class _FakeTreeApi extends GenealogyApiService {
  _FakeTreeApi(this.tree)
      : super(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((request) async => jsonResponse({})),
        );

  final TreeNode tree;
  final calls = <String>[];

  @override
  Future<TreeNode> getTree(
    String id, {
    int ancestors = 2,
    int descendants = 2,
  }) async {
    calls.add(id);
    return tree;
  }
}

void main() {
  group('UX-1 Community formatting & controls', () {
    test('author fallback hides null, blank, and legacy Community member without exposing IDs', () {
      expect(communityAuthorName(null, nepali: false), 'Family member');
      expect(communityAuthorName('', nepali: false), 'Family member');
      expect(communityAuthorName('  ', nepali: true), 'परिवारका सदस्य');
      expect(communityAuthorName('Community member', nepali: false), 'Family member');
      expect(communityAuthorName('community member', nepali: true), 'परिवारका सदस्य');
      expect(communityAuthorName('Sita Sharma', nepali: false), 'Sita Sharma');
      expect(communityAuthorName('सीता शर्मा', nepali: true), 'सीता शर्मा');
    });

    test('relative time formats Just now, minutes ago, Yesterday, and date in Nepal time', () {
      // 2026-12-24 02:00 UTC == 2026-12-24 07:45 Nepal time
      final now = DateTime.utc(2026, 12, 24, 2, 0);
      expect(
        communityRelativeTime('2026-12-24T01:59:40Z', nepali: false, now: now),
        'Just now',
      );
      expect(
        communityRelativeTime('2026-12-24T01:55:00Z', nepali: false, now: now),
        '5 minutes ago',
      );
      expect(
        communityRelativeTime('2026-12-24T01:55:00Z', nepali: true, now: now),
        '५ मिनेट अघि',
      );
      // 2026-12-23 18:00 UTC == 2026-12-23 23:45 Nepal time (previous Nepal day)
      expect(
        communityRelativeTime('2026-12-23T18:00:00Z', nepali: false, now: now),
        'Yesterday',
      );
      expect(
        communityRelativeTime('2026-12-23T18:00:00Z', nepali: true, now: now),
        'हिजो',
      );
      expect(
        communityRelativeTime('2026-12-20T05:00:00Z', nepali: false, now: now),
        '20 Dec 2026',
      );
      expect(
        communityRelativeTime('2026-12-20T05:00:00Z', nepali: true, now: now),
        '२० डिसेम्बर २०२६',
      );
    });

    test('status mapping covers known values and never leaks raw codes', () {
      expect(communityStatusLabel('PENDING', nepali: false), 'Waiting for review');
      expect(communityStatusLabel('PENDING_MODERATION', nepali: false), 'Waiting for review');
      expect(communityStatusLabel('HIDDEN', nepali: false), 'Hidden');
      expect(communityStatusLabel('REMOVED', nepali: false), 'Removed');
      expect(communityStatusLabel('REJECTED', nepali: false), 'Not approved');
      expect(communityStatusLabel('FLAGGED', nepali: false), 'Flagged for review');
      expect(communityStatusLabel('ESCALATED', nepali: false), 'Escalated for review');
      expect(communityStatusLabel('ARCHIVED', nepali: false), 'Archived');
      expect(communityStatusLabel('DRAFT', nepali: false), 'Draft');
      expect(communityStatusLabel('SOME_FUTURE_CODE', nepali: false), 'Status unavailable');
      expect(communityStatusLabel('SOME_FUTURE_CODE', nepali: true), 'स्थिति उपलब्ध छैन');
    });

    test('submit result mapping reflects real moderationStatus', () {
      expect(communitySubmitNoticeKey({'moderationStatus': 'PUBLISHED'}), 'posted');
      expect(communitySubmitNoticeKey({'moderationStatus': 'PENDING'}), 'sentForReview');
      expect(communitySubmitNoticeKey({'moderationStatus': 'UNKNOWN'}), 'submittedNeutral');
      expect(communitySubmitNoticeKey({'version': 2}), 'submittedNeutral');
      expect(communityNoticeText('posted', nepali: false), 'Posted');
      expect(
        communityNoticeText('sentForReview', nepali: false),
        'Sent for review. It will appear once approved.',
      );
      expect(
        communityNoticeText('submittedNeutral', nepali: false),
        isNot(contains('review')),
      );
    });

    testWidgets('card shows only Like and Comment with 48dp targets, hides chip when published, and scopes menu by role', (tester) async {
      final now = DateTime.utc(2026, 12, 24, 2, 0);
      final api = GenealogyApiService();
      addTearDown(api.dispose);
      Widget card(Map post) => _localizedApp(
            Scaffold(
              body: CommunityPostCard(
                api: api,
                post: post,
                busy: false,
                showReels: false,
                now: now,
                onLike: () {},
                onComments: () {},
                onMenuSelected: (_) {},
                onPlayReel: () {},
              ),
            ),
          );

      // Owner post
      await tester.pumpWidget(card({
        'id': 'p-owner',
        'title': 'Owner post',
        'content': 'Body text',
        'authorName': null,
        'authorUserId': 'secret-user-id-123',
        'createdAt': '2026-12-24T01:55:00Z',
        'moderationStatus': 'PUBLISHED',
        'likesCount': 2,
        'commentsCount': 3,
        'isLiked': false,
        'canEdit': true,
        'canDelete': true,
        'canViewRevisions': true,
      }));
      await tester.pumpAndSettle();
      expect(find.text('5 minutes ago'), findsOneWidget);
      expect(find.textContaining('secret-user-id-123'), findsNothing);
      expect(find.byType(Chip), findsNothing);
      expect(find.text('Edit'), findsNothing);
      expect(tester.getSize(find.byKey(const ValueKey('post-like-p-owner'))).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byKey(const ValueKey('post-comments-p-owner'))).height, greaterThanOrEqualTo(48));
      await tester.tap(find.byKey(const ValueKey('post-menu-p-owner')));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Add photo'), findsOneWidget);
      expect(find.text('Location/contact sharing'), findsNothing);
      expect(find.text('Revision history'), findsNothing);
      expect(find.text('Moderation history'), findsNothing);
      expect(find.text('Report'), findsNothing);
      expect(find.text('Remove'), findsOneWidget);
      expect(find.text('Review'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Moderator post
      await tester.pumpWidget(card({
        'id': 'p-mod',
        'title': 'Mod post',
        'content': 'Pending body',
        'authorName': 'Community member',
        'createdAt': '2026-12-23T18:00:00Z',
        'moderationStatus': 'PENDING',
        'canModerate': true,
        'canViewReports': true,
        'canEscalate': true,
        'canViewRevisions': true,
        'canDelete': true,
      }));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Waiting for review'), findsOneWidget);
      expect(find.byKey(const ValueKey('post-like-p-mod')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('post-menu-p-mod')));
      await tester.pumpAndSettle();
      expect(find.text('Review'), findsOneWidget);
      expect(find.text('Report evidence'), findsOneWidget);
      expect(find.text('Escalate to central'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Other member post
      await tester.pumpWidget(card({
        'id': 'p-other',
        'title': 'Other post',
        'content': 'Body',
        'authorName': 'Gita Devi',
        'createdAt': '2026-12-24T01:59:50Z',
        'moderationStatus': 'PUBLISHED',
        'likesCount': 0,
        'commentsCount': 0,
      }));
      await tester.pumpAndSettle();
      expect(find.text('Just now'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('post-menu-p-other')));
      await tester.pumpAndSettle();
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Review'), findsNothing);
      expect(find.text('Remove'), findsNothing);
    });

    testWidgets('create post shows Posted on PUBLISHED, neutral on unknown, and review note for sensitive categories', (tester) async {
      var submitStatus = 'PUBLISHED';
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          if (request.method == 'POST') {
            return jsonResponse({'id': 'new', 'moderationStatus': submitStatus}, 201);
          }
          return jsonResponse([]);
        }),
      )..setAuthToken(_jwtForUser('u-1'));
      addTearDown(api.dispose);

      await tester.pumpWidget(_localizedApp(CommunityScreen(apiService: api)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Write'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-write-post')));
    await tester.pumpAndSettle();

      expect(find.text('Posts in this category are checked before they appear.'), findsNothing);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Property / room').last);
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(find.text('Posts in this category are checked before they appear.'),
          find.byType(ListView).last, const Offset(0, -80));
      expect(find.text('Posts in this category are checked before they appear.'), findsOneWidget);

      await tester.enterText(
          find.byKey(const ValueKey('new-post-content')), 'Synthetic details');
      await tester.ensureVisible(find.text('Send for review'));
      await tester.tap(find.text('Send for review'));
      await tester.pumpAndSettle();
      expect(find.text('Posted'), findsOneWidget);

      submitStatus = 'SOME_OTHER';
      await tester.tap(find.byTooltip('Write'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-write-post')));
    await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('new-post-content')), 'Body');
      await tester.ensureVisible(find.text('Post'));
      await tester.tap(find.text('Post'));
      await tester.pumpAndSettle();
      expect(find.text('Saved. Check the feed for its current status.'), findsOneWidget);
    });

    testWidgets('comments show author fallback and keep input pinned outside ListView', (tester) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          return jsonResponse({
            'items': [
              {
                'id': 'c-1',
                'content': 'Welcome home',
                'authorName': null,
                'createdAt': '2026-12-24T01:55:00Z',
              },
            ],
            'nextBefore': null,
          });
        }),
      )..setAuthToken(_jwtForUser('u-1'));
      addTearDown(api.dispose);

      await tester.pumpWidget(_localizedApp(
        CommunityCommentsScreen(api: api, post: const {'id': 'p-1'}),
      ));
      await tester.pumpAndSettle();
      // Over the post and over its comment.
      expect(find.textContaining('Family member'), findsNWidgets(2));
      expect(find.text('Older comments'), findsNothing);
      expect(find.text('Latest comments'), findsNothing);
      expect(
        find.descendant(of: find.byType(ListView), matching: find.byType(TextField)),
        findsNothing,
      );
    });
  });

  group('UX-1 Person page actions, messaging, kinship path & rows', () {
    testWidgets('self shows only View tree; deceased hides Message and Invite; living shows all appropriate actions', (tester) async {
      Future<void> pumpPerson(Map<String, dynamic> payload) async {
        final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((_) async => jsonResponse(payload)),
        )..setAuthToken(_jwtForUser('me-user'));
        addTearDown(api.dispose);
        await tester.pumpWidget(_localizedApp(
          PersonDetailScreen(key: ValueKey(payload['id']), personId: payload['id'] as String, apiService: api),
        ));
        await tester.pumpAndSettle();
      }

      // Self
      await pumpPerson({
        'id': 'p-self',
        'primaryNameNepali': 'म आफैं',
        'primaryNameEnglish': 'Myself Test',
        'gender': 'MALE',
        'livingStatus': 'LIVING',
        'generation': 4,
        'isClaimed': true,
        'claimedByUserId': 'me-user',
      });
      expect(find.byKey(const Key('person-action-tree')), findsOneWidget);
      expect(find.byKey(const Key('person-action-message')), findsNothing);
      expect(find.byKey(const Key('person-action-relationship')), findsNothing);
      expect(find.byKey(const Key('person-action-invite')), findsNothing);
      expect(find.textContaining('Generation 4'), findsOneWidget);
      expect(find.text('—'), findsNothing);

      // Living unclaimed
      await pumpPerson({
        'id': 'p-living',
        'primaryNameNepali': 'हरि',
        'primaryNameEnglish': 'Hari Test',
        'gender': 'MALE',
        'livingStatus': 'LIVING',
        'isClaimed': false,
      });
      expect(find.byKey(const Key('person-action-message')), findsOneWidget);
      expect(find.byKey(const Key('person-action-relationship')), findsOneWidget);
      expect(find.byKey(const Key('person-action-tree')), findsOneWidget);
      expect(find.byKey(const Key('person-action-invite')), findsOneWidget);
      expect(find.text('—'), findsNothing);

      // Deceased
      await pumpPerson({
        'id': 'p-dec',
        'primaryNameNepali': 'स्व. राम',
        'primaryNameEnglish': 'Late Ram Test',
        'gender': 'MALE',
        'livingStatus': 'DECEASED',
        'isClaimed': false,
      });
      expect(find.byKey(const Key('person-action-message')), findsNothing);
      expect(find.byKey(const Key('person-action-invite')), findsNothing);
      expect(find.byKey(const Key('person-action-relationship')), findsOneWidget);
      expect(find.byKey(const Key('person-action-tree')), findsOneWidget);
    });

    testWidgets('Message opens conversation on success and offers Invite on refusal', (tester) async {
      // Success path
      Map<String, dynamic>? postedBody;
      final successApi = _NoSocketApi(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          if (request.url.path == '/genealogy/people/p-2') {
            return jsonResponse({
              'id': 'p-2',
              'primaryNameNepali': 'सीता',
              'primaryNameEnglish': 'Sita Test',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
              'isClaimed': true,
            });
          }
          if (request.url.path == '/chat/conversations' && request.method == 'POST') {
            postedBody = jsonDecode(request.body) as Map<String, dynamic>;
            return jsonResponse({
              'id': 'conv-1',
              'type': 'DIRECT',
              'title': 'Sita Test',
              'isParticipant': true,
            }, 201);
          }
          if (request.url.path.contains('/profile') || request.url.path.endsWith('/me')) {
            return jsonResponse({'id': 'me-user'});
          }
          return jsonResponse([]);
        }),
      )..setAuthToken(_jwtForUser('me-user'));
      addTearDown(successApi.dispose);

      await tester.pumpWidget(_localizedApp(
        PersonDetailScreen(personId: 'p-2', apiService: successApi),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('person-action-message')));
      await tester.pumpAndSettle();
      expect(postedBody, {'type': 'DIRECT', 'personId': 'p-2'});
      expect(find.byType(ChatConversationScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // Refusal path -> Invite
      var asked = 0;
      final refusalApi = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          if (request.url.path == '/genealogy/people/p-3') {
            return jsonResponse({
              'id': 'p-3',
              'primaryNameNepali': 'श्याम',
              'primaryNameEnglish': 'Shyam Test',
              'gender': 'MALE',
              'livingStatus': 'LIVING',
              'isClaimed': false,
            });
          }
          // The page could not ask; the refusal asks again.
          if (request.url.path == '/chat/reach/p-3') {
            return ++asked == 1
                ? jsonResponse({}, 503)
                : jsonResponse({'action': 'INVITE'});
          }
          if (request.url.path == '/chat/conversations' && request.method == 'POST') {
            return jsonResponse({'message': 'Recipient has no account'}, 403);
          }
          return jsonResponse({'items': [], 'nextCursor': null});
        }),
      )..setAuthToken(_jwtForUser('me-user'));
      addTearDown(refusalApi.dispose);

      await tester.pumpWidget(_localizedApp(
        PersonDetailScreen(personId: 'p-3', apiService: refusalApi),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('person-action-message')));
      await tester.pumpAndSettle();
      expect(find.textContaining('cannot be messaged yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cannot-message-invite')));
      await tester.pumpAndSettle();
      expect(find.byType(AccessInviteScreen), findsOneWidget);
    });

    testWidgets('kinship path renders neutral steps, hidden member, no kinship terms, and handles 404', (tester) async {
      var return404 = false;
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          if (request.url.path == '/genealogy/people/p-target/path') {
            if (return404) {
              return jsonResponse({'message': 'No kinship path available'}, 404);
            }
            return jsonResponse({
              'path': {
                'nodes': [
                  {'personId': 'p-me'},
                  {'hidden': true},
                  {'personId': 'p-mid'},
                  {'personId': 'p-target'},
                ],
                'steps': ['parent', 'spouse', 'child'],
                'hops': 3,
              },
            });
          }
          if (request.url.path == '/genealogy/people/p-mid') {
            return jsonResponse({
              'id': 'p-mid',
              'primaryNameNepali': 'गीता',
              'primaryNameEnglish': 'Gita Mid',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
            });
          }
          if (request.url.path == '/genealogy/people/p-target') {
            return jsonResponse({
              'id': 'p-target',
              'primaryNameNepali': 'राम',
              'primaryNameEnglish': 'Ram Target',
              'gender': 'MALE',
              'livingStatus': 'LIVING',
            });
          }
          return jsonResponse({'incoming': [], 'outgoing': [], 'personId': 'p-me'});
        }),
      )..setAuthToken(_jwtForUser('me-user'));
      addTearDown(api.dispose);

      await tester.pumpWidget(_localizedApp(
        PersonDetailScreen(personId: 'p-target', apiService: api),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('person-action-relationship')));
      await tester.pumpAndSettle();

      expect(find.text('You'), findsOneWidget);
      expect(find.text('A relative'), findsOneWidget);
      expect(find.text('Gita Mid'), findsOneWidget);
      expect(find.text('Your parent'), findsOneWidget);
      expect(find.text('Their spouse'), findsOneWidget);
      expect(find.text('Gita Mid’s child'), findsOneWidget);

      const forbiddenTerms = [
        'kaka',
        'mama',
        'uncle',
        'aunt',
        'cousin',
        'grandfather',
        'grandmother',
        'nephew',
        'niece',
        'fupu',
        'bua',
      ];
      final allText = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => (t.data ?? '').toLowerCase())
          .join(' ');
      for (final term in forbiddenTerms) {
        expect(allText, isNot(contains(term)));
      }

      // Close sheet and test 404
      await tester.tap(find.byWidgetPredicate((widget) => widget is AppIcon && widget.glyph == AppGlyph.close));
      await tester.pumpAndSettle();
      return404 = true;
      await tester.tap(find.byKey(const Key('person-action-relationship')));
      await tester.pumpAndSettle();
      expect(find.text('No confirmed connection found yet'), findsOneWidget);
      await tester.tap(find.byKey(const Key('kinship-open-family-connections')));
      await tester.pumpAndSettle();
      expect(find.byType(LinkRequestsScreen), findsOneWidget);
    });
  });

  group('UX-1 Search & Home greeting localization', () {
    testWidgets('search shows a name once, in the chosen language (PEOPLE-65)', (tester) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async => jsonResponse({
              'items': [
                {
                  'id': 'p-1',
                  'primaryNameNepali': 'हरि प्रसाद',
                  'primaryNameEnglish': 'Hari Prasad',
                  'gender': 'MALE',
                  'livingStatus': 'LIVING',
                  'generation': 4,
                  'branchName': 'Kaski',
                },
              ],
              'total': 1,
              'page': 1,
              'limit': 20,
              'hasMore': false,
            })),
      );
      addTearDown(api.dispose);

      // English
      await tester.pumpWidget(_localizedApp(
        PersonSearchScreen(apiService: api),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('family-search-query')), 'Hari');
      await tester.pumpAndSettle();
      expect(find.text('Hari Prasad'), findsOneWidget);
      expect(find.text('हरि प्रसाद'), findsNothing);
      expect(find.text('Kaski · Generation 4'), findsOneWidget);

      // Nepali
      await tester.pumpWidget(_localizedApp(
        PersonSearchScreen(key: const ValueKey('ne-search'), apiService: api),
        locale: const Locale('ne'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-search-button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('family-search-query')), 'हरि');
      await tester.pumpAndSettle();
      expect(find.text('हरि प्रसाद'), findsOneWidget);
      expect(find.text('Hari Prasad'), findsNothing);
      expect(find.text('Kaski · पुस्ता ४'), findsOneWidget);
    });

    testWidgets('home greeting picks the chosen language name and falls back when blank', (tester) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          if (request.url.path.contains('profile') || request.url.path.endsWith('/me')) {
            return jsonResponse({
              'personId': 'p-me',
              'person': {
                'primaryNameNepali': 'सीता शर्मा',
                'primaryNameEnglish': '   ',
              },
            });
          }
          if (request.url.path == '/genealogy/people/p-me') {
            return jsonResponse({
              'id': 'p-me',
              'primaryNameNepali': 'सीता शर्मा',
              'primaryNameEnglish': '   ',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
            });
          }
          return jsonResponse([]);
        }),
      )..setAuthToken(_jwtForUser('me-user'));
      addTearDown(api.dispose);

      await tester.pumpWidget(_localizedApp(
        Scaffold(
          body: SingleChildScrollView(
            child: HomeDashboard(
              api: api,
              directory: const [],
              onPerson: (_) {},
              onTree: (_) {},
              onCalendar: () {},
              onNotices: () {},
              onCulture: () {},
              onProfile: () {},
            ),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();
      // Home header now shows the Bansaj brand mark instead of the greeting.
      expect(find.text('Bansaj'), findsOneWidget);
      expect(find.byKey(const Key('home-greeting')), findsNothing);
    });
  });

  group('UX-1 Tree readability & Invite sharing', () {
    testWidgets('tree cards meet font sizes, say Your family, open bottom sheet, and do not overflow at 1.5x', (tester) async {
      final root = TreeNode(
        id: 'root',
        nameNepali: 'राम बहादुर',
        nameEnglish: 'Ram Bahadur',
        gender: Gender.male,
        generation: 4,
        livingStatus: LivingStatus.living,
        ancestors: [
          TreeNode(
            id: 'dad',
            nameNepali: 'हरि प्रसाद',
            nameEnglish: 'Hari Prasad',
            gender: Gender.male,
            generation: 3,
            livingStatus: LivingStatus.deceased,
            hasMoreAncestors: true,
          ),
        ],
        children: [
          TreeNode(
            id: 'kid',
            nameNepali: 'गीता',
            nameEnglish: 'Gita',
            gender: Gender.female,
            generation: 5,
            livingStatus: LivingStatus.living,
            hasMoreDescendants: true,
          ),
        ],
      );
      final api = _FakeTreeApi(root);
      addTearDown(api.dispose);

      for (final scale in [1.0, 1.5]) {
        await tester.pumpWidget(_localizedApp(
          ReadOnlyTreeScreen(
              rootPersonId: 'root', apiService: api, myPersonId: 'root'),
          textScale: scale,
        ));
        await tester.pumpAndSettle();
        expect(find.text('You'), findsOneWidget);
        expect(find.text('Focus person'), findsNothing);
        expect(tester.widget<Text>(find.text('Ram Bahadur')).style!.fontSize, greaterThanOrEqualTo(14.5));
        expect(tester.widget<Text>(find.text('You')).style!.fontSize, greaterThanOrEqualTo(12));
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.byKey(const ValueKey('tree-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tree-list')));
      await tester.pumpAndSettle();
      final dadNode = find.byKey(const ValueKey('tree-node-dad'));
      await tester.scrollUntilVisible(
        dadNode,
        180,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(dadNode);
      await tester.pumpAndSettle();
      expect(find.text('View profile'), findsOneWidget);
      expect(find.text('Show the tree from here'), findsOneWidget);
      expect(find.text('Show parents and before'), findsOneWidget);
      expect(find.text('Show children and after'), findsOneWidget);
    });

    testWidgets('Tree tab centres on signed-in linked person', (tester) async {
      final requestedPaths = <String>[];
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          requestedPaths.add(request.url.path);
          if (request.url.path == '/genealogy/search') {
            return jsonResponse({
              'items': [],
              'total': 0,
              'page': 1,
              'limit': 20,
              'hasMore': false,
            });
          }
          if (request.url.path.contains('profile') ||
              request.url.path.endsWith('/me')) {
            return jsonResponse({
              'personId': 'p-self',
              'person': {
                'primaryNameNepali': 'सीता',
                'primaryNameEnglish': 'Sita Self',
              },
            });
          }
          if (request.url.path == '/genealogy/people/p-self') {
            return jsonResponse({
              'id': 'p-self',
              'primaryNameNepali': 'सीता',
              'primaryNameEnglish': 'Sita Self',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
            });
          }
          if (request.url.path.contains('/tree')) {
            return jsonResponse({
              'id': 'p-self',
              'nameNepali': 'सीता',
              'nameEnglish': 'Sita Self',
              'gender': 'FEMALE',
              'generation': 4,
              'livingStatus': 'LIVING',
              'spouses': [],
              'children': [],
              'ancestors': [],
              'hasMoreAncestors': false,
              'hasMoreDescendants': false,
            });
          }
          return jsonResponse([]);
        }),
      )..setAuthToken(_jwtForUser('me-user'));
      addTearDown(api.dispose);

      await tester.pumpWidget(_localizedApp(PersonSearchScreen(apiService: api)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tree'));
      await tester.pumpAndSettle();
      expect(
        requestedPaths.any((p) => p.contains('/p-self/tree')),
        isTrue,
      );
      expect(find.text('Sita Self'), findsWidgets);
    });

    testWidgets('Tree tab opens the tree once a relative confirms, without signing in again', (tester) async {
      var joined = false;
      final requestedPaths = <String>[];
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          requestedPaths.add(request.url.path);
          if (request.url.path == '/genealogy/search') {
            return jsonResponse({
              'items': [],
              'total': 0,
              'page': 1,
              'limit': 20,
              'hasMore': false,
            });
          }
          if (request.url.path.contains('profile') ||
              request.url.path.endsWith('/me')) {
            return jsonResponse({
              'personId': joined ? 'p-self' : null,
              'person': {
                'primaryNameNepali': 'सीता',
                'primaryNameEnglish': 'Sita Self',
              },
            });
          }
          if (request.url.path == '/genealogy/people/p-self') {
            return jsonResponse({
              'id': 'p-self',
              'primaryNameNepali': 'सीता',
              'primaryNameEnglish': 'Sita Self',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
            });
          }
          if (request.url.path.contains('/tree')) {
            return jsonResponse({
              'id': 'p-self',
              'nameNepali': 'सीता',
              'nameEnglish': 'Sita Self',
              'gender': 'FEMALE',
              'generation': 4,
              'livingStatus': 'LIVING',
              'spouses': [],
              'children': [],
              'ancestors': [],
              'hasMoreAncestors': false,
              'hasMoreDescendants': false,
            });
          }
          return jsonResponse([]);
        }),
      )..setAuthToken(_jwtForUser('me-user'));
      addTearDown(api.dispose);

      await tester.pumpWidget(_localizedApp(
          PersonSearchScreen(apiService: api, canFindFamily: true)));
      await tester.pumpAndSettle();
      joined = true;
      await tester.tap(find.text('Tree'));
      await tester.pumpAndSettle();
      expect(
        requestedPaths.any((p) => p.contains('/p-self/tree')),
        isTrue,
      );
      expect(find.text('Sita Self'), findsWidgets);
    });

    test('share text includes safe steps and only valid HTTPS download URL', () {
      final enText = buildInviteShareText(
        inviterName: 'Sita Sharma',
        nepali: false,
        downloadUrl: 'https://example.org/app',
      );
      expect(enText, contains('Sita Sharma'));
      expect(enText, contains('Family connections'));
      expect(enText, contains('My parent'));
      expect(enText, contains('My child'));
      expect(enText, contains('https://example.org/app'));
      expect(enText, isNot(contains('@')));
      expect(enText, isNot(contains('token')));
      expect(enText, isNot(contains('code')));

      final noHttpLink = buildInviteShareText(
        inviterName: 'Sita Sharma',
        nepali: false,
        downloadUrl: 'http://insecure.example.org/app',
      );
      expect(noHttpLink, isNot(contains('http://')));
      expect(normalizedInviteDownloadUrl(''), isNull);
      expect(normalizedInviteDownloadUrl('http://example.org'), isNull);
      expect(normalizedInviteDownloadUrl('https://example.org/get'), 'https://example.org/get');

      final neText = buildInviteShareText(
        inviterName: 'सीता शर्मा',
        nepali: true,
        downloadUrl: '',
      );
      expect(neText, contains('सीता शर्मा'));
      expect(neText, contains('पारिवारिक सम्बन्ध'));
      expect(neText, isNot(contains('http')));
    });

    testWidgets('share button handles NO_APP and generic channel errors', (tester) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async => jsonResponse(
            request.url.path == '/capabilities'
                ? {'accessInvitesEnforced': true}
                : {'items': [], 'nextCursor': null})),
      )..setAuthToken(_jwtForUser('u-1'));
      addTearDown(api.dispose);

      var mode = 'NO_APP';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, (call) async {
        expect(call.method, 'shareText');
        if (mode == 'NO_APP') {
          throw PlatformException(code: 'NO_APP', message: 'None');
        }
        throw PlatformException(code: 'SHARE_FAILED', message: 'Boom');
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, null));

      await tester.pumpWidget(_localizedApp(
        AccessInviteScreen(api: api, inviterName: 'Sita Sharma'),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Allow by email'), findsOneWidget);
      await tester.tap(find.byKey(const Key('access-invite-share')));
      await tester.pumpAndSettle();
      expect(find.text('No app is available to share right now.'), findsOneWidget);

      mode = 'ERR';
      await tester.tap(find.byKey(const Key('access-invite-share')));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not open sharing right now. Please try again.'),
        findsOneWidget,
      );
    });
  });
}
