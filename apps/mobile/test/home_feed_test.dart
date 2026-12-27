import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/home/home_feed_builder.dart';
import 'package:kashyap_mobile/screens/home/home_feed_controller.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

/// 24 Dec 2026, 11:45 NPT (06:00 UTC).
final _now = DateTime.utc(2026, 12, 24, 6);

/// Minimal valid 1x1 PNG (transparent pixel) for lazy image tests.
final _tinyPng = Uint8List.fromList(base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
));

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

class _NoSocketApi extends GenealogyApiService {
  _NoSocketApi({
    super.sessionStore,
    super.chatOutboxStore,
    super.lastSeenStore,
    super.client,
  });

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat socket in tests');
}

class _FakeElderQuestionSource implements ElderQuestionSource {
  _FakeElderQuestionSource(this.question);
  ElderQuestion? question;

  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async => question;
}

PersonSummary _person(
  String id,
  String en,
  String ne, {
  int generation = 3,
}) =>
    PersonSummary(
      id: id,
      primaryNameEnglish: en,
      primaryNameNepali: ne,
      gender: Gender.male,
      livingStatus: LivingStatus.living,
      generation: generation,
    );

FamilyDateItem _event({
  required String id,
  required String title,
  required int daysAway,
  String? myRsvp,
  DateTime? createdAt,
  bool isPrivate = false,
}) {
  final day = DateTime.utc(2026, 12, 24).add(Duration(days: daysAway));
  final ymd =
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  return FamilyDateItem(
    kind: FamilyDateKind.event,
    id: id,
    title: title,
    nepalDateYmd: ymd,
    daysAway: daysAway,
    startsAt: '${ymd}T04:15:00Z',
    myRsvp: myRsvp,
    isPrivate: isPrivate,
    rawEvent: {
      'id': id,
      'title': title,
      'createdAt': (createdAt ?? _now).toIso8601String(),
      'myRsvp': myRsvp,
    },
  );
}

Map<String, dynamic> _post(
  String id, {
  String title = 'Sample post',
  String content = 'Fictional family news.',
  String authorEn = 'Hari Adhikari',
  String authorNe = 'हरि अधिकारी',
  Duration ago = const Duration(hours: 2),
  String? mediaAssetId,
  bool liked = false,
  int likesCount = 3,
}) =>
    {
      'id': id,
      'title': title,
      'content': content,
      'authorNameEnglish': authorEn,
      'authorNameNepali': authorNe,
      'createdAt': _now.subtract(ago).toIso8601String(),
      'category': 'DISCUSSION',
      'moderationStatus': 'PUBLISHED',
      'isLiked': liked,
      'likesCount': likesCount,
      'commentsCount': 0,
      'commentsEnabled': true,
      if (mediaAssetId != null)
        'media': {
          'assetId': mediaAssetId,
          'mimeType': 'image/png',
          'fileName': '$mediaAssetId.png',
        },
    };

CultureArticle _article(String id, {String titleEn = 'Old bridge story'}) =>
    CultureArticle(
      id: id,
      titleNepali: 'पुरानो पुलको कथा',
      titleEnglish: titleEn,
      contentNepali: 'यो एक काल्पनिक कथा हो।',
      contentEnglish: 'This is a fictional story from the village archive.',
      provenance: 'Fictional Family Archive',
      publishedAt: _now.subtract(const Duration(days: 2)),
    );

const _sampleQuestion = ElderQuestion(
  id: 'q-week-1',
  questionEn: 'What was your school like when you were small?',
  questionNe: 'तपाईं सानो हुँदा विद्यालय कस्तो थियो?',
  suggestedPersonId: 'p-hari',
  suggestedPersonName: 'Hari',
);

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('en'),
  ThemeData? theme,
  double textScale = 1.0,
}) =>
    MaterialApp(
      theme: theme ?? AppTheme.light,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, widget) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: widget!,
      ),
      home: Scaffold(body: child),
    );

class _FakeBackend {
  bool linked = true;
  bool offline = false;
  String? avatarAssetId;
  List<Map<String, dynamic>> familyChildren = [];
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> birthdays = [];
  bool birthdaysEnabled = false;
  Map<String, dynamic> linkRequests = {
    'incoming': <Map<String, dynamic>>[],
    'outgoing': <Map<String, dynamic>>[],
  };
  List<Map<String, dynamic>> postsPage1 = [];
  List<Map<String, dynamic>> postsPage2 = [];
  String? nextCursor;
  List<Map<String, dynamic>> broadcasts = [];
  List<Map<String, dynamic>> culture = [];
  Map<String, dynamic>? tree;
  final List<String> requestedPaths = [];
  final List<String> mediaRequests = [];
  int createPostStatus = 201;
  final List<Map> createdPosts = [];
  final List<Map> uploadedPhotos = [];
  int rsvpStatus = 200;
  int postLikeStatus = 200;
  final List<String> rsvpCalls = [];

  Future<http.Response> handle(http.Request request) async {
    final full = request.url.query.isEmpty
        ? request.url.path
        : '${request.url.path}?${request.url.query}';
    requestedPaths.add('${request.method} $full');

    if (request.method == 'POST' && request.url.path == '/community/posts') {
      if (createPostStatus != 201) return jsonResponse({}, createPostStatus);
      createdPosts.add(jsonDecode(request.body) as Map);
      return jsonResponse(
          {'id': 'new-post', 'version': 1, 'moderationStatus': 'PUBLISHED'}, 201);
    }
    if (request.url.path == '/community/posts/new-post/media') {
      uploadedPhotos.add(jsonDecode(request.body) as Map);
      return jsonResponse({'assetId': 'asset-new', 'version': 2}, 201);
    }

    if (request.url.path.contains('/media/')) {
      mediaRequests.add(request.url.path);
      if (offline) throw http.ClientException('offline');
      return http.Response.bytes(_tinyPng, 200,
          headers: {'content-type': 'image/png'});
    }

    if (offline) throw http.ClientException('offline');

    switch (request.url.path) {
      case '/profile/me':
        return jsonResponse({
          'id': 'u-maya',
          'personId': linked ? 'p-maya' : null,
          if (avatarAssetId != null) 'avatarAssetId': avatarAssetId,
          'personalProfile': {'fullName': 'Maya Adhikari'},
          'person': linked
              ? {
                  'primaryNameEnglish': 'Maya Adhikari',
                  'primaryNameNepali': 'माया अधिकारी',
                }
              : null,
        });
      case '/claims/mine':
        return jsonResponse({'items': const [], 'nextCursor': null});
      case '/genealogy/people/p-maya':
        return jsonResponse({
          'id': 'p-maya',
          'primaryNameEnglish': 'Maya Adhikari',
          'primaryNameNepali': 'माया अधिकारी',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'children': familyChildren,
        });
      case '/genealogy/people/p-maya/tree':
        return jsonResponse(tree ??
            {
              'id': 'p-maya',
              'nameEnglish': 'Maya Adhikari',
              'nameNepali': 'माया अधिकारी',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
              'spouses': const [],
              'children': const [],
              'ancestors': const [],
              'hasMoreAncestors': true,
              'hasMoreDescendants': false,
            });
      case '/life/birthdays/upcoming':
        return jsonResponse(
            {'enabled': birthdaysEnabled, 'items': birthdays});
      case '/calendar/events':
        return jsonResponse(events);
      case '/genealogy/link-requests':
        return jsonResponse(linkRequests);
      case '/notifications/broadcasts':
        return jsonResponse(broadcasts);
      case '/cultural/content/published':
        return jsonResponse(culture);
      case '/community/posts':
        // Without a page size the server answers with a plain list.
        if (!request.url.queryParameters.containsKey('limit')) {
          return jsonResponse(postsPage1);
        }
        if (request.url.queryParameters['cursor'] != null) {
          return jsonResponse({'items': postsPage2, 'nextCursor': null});
        }
        return jsonResponse({
          'items': postsPage1,
          'nextCursor': nextCursor,
        });
      case '/chat/conversations':
        if (request.method == 'POST') {
          return jsonResponse({
            'id': 'conv-1',
            'type': 'DIRECT',
            'title': 'Hari Adhikari',
            'isParticipant': true,
          }, 201);
        }
        return jsonResponse([
          {'id': 'conv-1', 'type': 'DIRECT', 'unreadCount': 2},
        ]);
    }

    if (request.url.path.endsWith('/rsvp') && request.method == 'POST') {
      rsvpCalls.add('${request.url.path}:${request.body}');
      return jsonResponse({'success': true}, rsvpStatus);
    }
    if (request.url.path.endsWith('/like') && request.method == 'PUT') {
      return jsonResponse({'success': true}, postLikeStatus);
    }
    return jsonResponse([]);
  }

  GenealogyApiService api({MemoryLastSeenStore? lastSeenStore}) {
    final api = _NoSocketApi(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      lastSeenStore: lastSeenStore ?? MemoryLastSeenStore(),
      client: MockClient(handle),
    );
    api.setAuthToken(_jwt('u-maya'));
    return api;
  }
}

void main() {
  test('the weekly question comes from the server, Nepali when English is missing',
      () async {
    Object body = {
      'question': {'id': 'q-1', 'textNepali': 'पहिलो घर कस्तो थियो?', 'textEnglish': null}
    };
    final asked = <String>[];
    final api = _NoSocketApi(client: MockClient((request) async {
      asked.add(request.url.path);
      return jsonResponse(body);
    }));

    final source = ServerElderQuestionSource(api);
    final question = await source.fetchWeeklyQuestion();
    // Who to ask is fetched after the question itself.
    expect(asked.first, endsWith('/cultural/content/questions/this-week'));
    expect(question!.questionNe, 'पहिलो घर कस्तो थियो?');
    expect(question.questionEn, question.questionNe);
    body = {'question': null};
    expect(await source.fetchWeeklyQuestion(), isNull);
    api.dispose();
  });

  group('Pure builder rules', () {
    test('Needs your reply excludes answered, private, and past events', () {
      final items = buildNeedsReply(
        upcomingDates: [
          _event(id: 'past', title: 'Past', daysAway: -1),
          _event(id: 'gone', title: 'Answered', daysAway: 2, myRsvp: 'GOING'),
          _event(
            id: 'priv',
            title: 'Private',
            daysAway: 2,
            isPrivate: true,
          ),
          _event(id: 'open1', title: 'Open 1', daysAway: 1, myRsvp: 'INVITED'),
          _event(id: 'open2', title: 'Open 2', daysAway: 3),
          _event(id: 'open3', title: 'Open 3', daysAway: 5),
        ],
        incomingLinkRequests: const [
          LinkRequest(
            id: 'lr-1',
            parentPersonId: 'p-me',
            childPersonId: 'p-child',
            childName: 'Nisha',
            viewerSide: 'parent',
            parentRole: 'BIOLOGICAL',
            status: 'proposed',
            viewerAccepted: false,
          ),
          LinkRequest(
            id: 'lr-done',
            parentPersonId: 'p-me',
            childPersonId: 'p-child2',
            viewerSide: 'parent',
            parentRole: 'BIOLOGICAL',
            status: 'committed',
            viewerAccepted: true,
          ),
        ],
        outgoingLinkRequests: const [],
        closeFamily: [_person('p-child', 'Nisha', 'निशा')],
        nepali: false,
      );
      expect(items.map((i) => i.id), ['open1', 'open2', 'open3', 'lr-1']);
    });

    test('groups by day in Nepal time (UTC+05:45)', () {
      // 2026-12-23T18:20:00Z == 2026-12-24 00:05 NPT (Today!)
      // 2026-12-23T18:00:00Z == 2026-12-23 23:45 NPT (Yesterday!)
      final built = buildHomeFeed(
        posts: [
          {
            ..._post('today-npt'),
            'createdAt': '2026-12-23T18:20:00Z',
          },
          {
            ..._post('yesterday-npt'),
            'createdAt': '2026-12-23T18:00:00Z',
          },
          {
            ..._post('this-week'),
            'createdAt': _now.subtract(const Duration(days: 4)).toIso8601String(),
          },
          {
            ..._post('older'),
            'createdAt': _now.subtract(const Duration(days: 9)).toIso8601String(),
          },
        ],
        upcomingDates: const [],
        notices: const [],
        confirmedLinks: const [],
        cultureArticles: const [],
        elderQuestion: null,
        treeGap: null,
        closeFamily: const [],
        now: _now,
      );
      expect(
        built.thisWeekGroups.map((g) => g.bucket),
        [HomeDayBucket.today, HomeDayBucket.yesterday, HomeDayBucket.thisWeek],
      );
      expect(built.thisWeekGroups[0].items.single.id, 'today-npt');
      expect(built.thisWeekGroups[1].items.single.id, 'yesterday-npt');
      expect(built.thisWeekGroups[2].items.single.id, 'this-week');
      expect(built.olderGroups.single.items.single.id, 'older');
    });

    test('closest relatives come first inside the same day', () {
      final built = buildHomeFeed(
        posts: [
          _post('distant-newer',
              authorEn: 'Distant Cousin',
              authorNe: 'टाढाको आफन्त',
              ago: const Duration(minutes: 10)),
          _post('close-older',
              authorEn: 'Hari Adhikari', ago: const Duration(hours: 3)),
        ],
        upcomingDates: const [],
        notices: const [],
        confirmedLinks: const [],
        cultureArticles: const [],
        elderQuestion: null,
        treeGap: null,
        closeFamily: [_person('p-hari', 'Hari Adhikari', 'हरि अधिकारी')],
        now: _now,
      );
      expect(
        built.thisWeekGroups.single.items.map((i) => i.id),
        ['close-older', 'distant-newer'],
      );
    });

    test('joins multiple notices and confirmed links within the same day', () {
      final built = buildHomeFeed(
        posts: const [],
        upcomingDates: const [],
        notices: [
          HomeNotice(id: 'n1', title: 'Notice 1', createdAt: _now),
          HomeNotice(id: 'n2', title: 'Notice 2', createdAt: _now),
        ],
        confirmedLinks: [
          ConfirmedLinkItem(
            id: 'l1',
            linkRequest: const LinkRequest(
              id: 'l1',
              parentPersonId: 'p-me',
              childPersonId: 'p-1',
              viewerSide: 'parent',
              parentRole: 'BIOLOGICAL',
              status: 'committed',
              viewerAccepted: true,
            ),
            otherNameEnglish: 'Rohan',
            otherNameNepali: 'रोहन',
            confirmedAt: _now,
            isCloseFamily: true,
          ),
          ConfirmedLinkItem(
            id: 'l2',
            linkRequest: const LinkRequest(
              id: 'l2',
              parentPersonId: 'p-me',
              childPersonId: 'p-2',
              viewerSide: 'parent',
              parentRole: 'BIOLOGICAL',
              status: 'committed',
              viewerAccepted: true,
            ),
            otherNameEnglish: 'Nisha',
            otherNameNepali: 'निशा',
            confirmedAt: _now,
            isCloseFamily: true,
          ),
        ],
        cultureArticles: const [],
        elderQuestion: null,
        treeGap: null,
        closeFamily: const [],
        now: _now,
      );
      final kinds = built.thisWeekGroups.single.items.map((i) => i.kind).toList();
      expect(kinds, [
        HomeFeedItemKind.confirmedLinkGroup,
        HomeFeedItemKind.noticeGroup,
      ]);
      expect(built.thisWeekGroups.single.items[0].confirmedLinks!.length, 2);
      expect(built.thisWeekGroups.single.items[1].notices!.length, 2);
    });

    test('never places two culture/question items in a row and caps at 1 per 4 family items', () {
      final built = buildHomeFeed(
        posts: [
          for (var i = 0; i < 8; i++)
            _post('p-$i', ago: Duration(minutes: i + 1)),
        ],
        upcomingDates: const [],
        notices: const [],
        confirmedLinks: const [],
        cultureArticles: [_article('c-1'), _article('c-2'), _article('c-3')],
        elderQuestion: _sampleQuestion,
        treeGap: null,
        closeFamily: const [],
        now: _now,
      );
      final items = built.allThisWeekItems;
      final extras = items.where((i) => i.isExtra).toList();
      final family = items.where((i) => i.isFamilyItem).toList();
      expect(family.length, 8);
      expect(extras.length, lessThanOrEqualTo(family.length ~/ 4));
      expect(extras.length, 2);
      for (var i = 1; i < items.length; i++) {
        expect(items[i].isExtra && items[i - 1].isExtra, isFalse,
            reason: 'Two culture/question items in a row at index $i');
      }
    });

    test('nothing happening moves question to top and never puts two extras in a row', () {
      final built = buildHomeFeed(
        posts: const [],
        upcomingDates: const [],
        notices: const [],
        confirmedLinks: const [],
        cultureArticles: [_article('c-1')],
        elderQuestion: _sampleQuestion,
        treeGap: const TreeGapPrompt(
          gapId: 'parents:p-anil',
          personId: 'p-anil',
          nameEnglish: 'Anil',
          nameNepali: 'अनिल',
        ),
        closeFamily: const [],
        now: _now,
      );
      expect(built.nothingHappening, isTrue);
      final kinds = built.allThisWeekItems.map((i) => i.kind).toList();
      expect(kinds, [
        HomeFeedItemKind.elderQuestion,
        HomeFeedItemKind.treeGap,
        HomeFeedItemKind.culture,
      ]);

      // Without a separator (no tree gap), only 1 extra is shown.
      final noGap = buildHomeFeed(
        posts: const [],
        upcomingDates: const [],
        notices: const [],
        confirmedLinks: const [],
        cultureArticles: [_article('c-1')],
        elderQuestion: _sampleQuestion,
        treeGap: null,
        closeFamily: const [],
        now: _now,
      );
      expect(noGap.allThisWeekItems.map((i) => i.kind).toList(), [
        HomeFeedItemKind.elderQuestion,
      ]);
    });

    test('tree gap respects 30-day dismissal and hasMoreAncestors', () {
      final tree = TreeNode(
        id: 'p-maya',
        nameNepali: 'माया',
        nameEnglish: 'Maya',
        gender: Gender.female,
        livingStatus: LivingStatus.living,
        hasMoreAncestors: true,
        spouses: [
          TreeNode(
            id: 'p-anil',
            nameNepali: 'अनिल',
            nameEnglish: 'Anil',
            gender: Gender.male,
            livingStatus: LivingStatus.living,
          ),
        ],
      );
      final found = findTreeGap(tree: tree, dismissedUntilMs: const {}, now: _now);
      expect(found?.personId, 'p-anil');

      final hidden = findTreeGap(
        tree: tree,
        dismissedUntilMs: {
          'parents:p-anil': _now.add(const Duration(days: 30)).millisecondsSinceEpoch,
        },
        now: _now,
      );
      expect(hidden, isNull);

      final expired = findTreeGap(
        tree: tree,
        dismissedUntilMs: {
          'parents:p-anil': _now.subtract(const Duration(seconds: 1)).millisecondsSinceEpoch,
        },
        now: _now,
      );
      expect(expired?.personId, 'p-anil');
    });

    test('never asks to add parents for someone known by name only', () {
      final tree = TreeNode(
        id: 'p-maya',
        nameNepali: 'माया',
        gender: Gender.female,
        livingStatus: LivingStatus.living,
        hasMoreAncestors: true,
        spouses: [
          TreeNode(
            id: 'p-anil',
            nameNepali: 'अनिल',
            gender: Gender.male,
            livingStatus: LivingStatus.living,
            nameOnly: true,
          ),
        ],
      );
      expect(findTreeGap(tree: tree, dismissedUntilMs: const {}, now: _now),
          isNull);
    });

    test('scales cleanly with 3, 30, and 300 relatives', () {
      for (final count in [3, 30, 300]) {
        final close = [
          for (var i = 0; i < count; i++)
            _person('p-$i', 'Relative $i', 'आफन्त $i'),
        ];
        final built = buildHomeFeed(
          posts: [
            for (var i = 0; i < (count < 10 ? count : 10); i++)
              _post('post-$i', authorEn: 'Relative $i'),
          ],
          upcomingDates: const [],
          notices: [
            for (var i = 0; i < 4; i++)
              HomeNotice(id: 'n-$i', title: 'Notice $i', createdAt: _now),
          ],
          confirmedLinks: const [],
          cultureArticles: [_article('c-1')],
          elderQuestion: _sampleQuestion,
          treeGap: null,
          closeFamily: close,
          now: _now,
        );
        final items = built.allThisWeekItems;
        for (var i = 1; i < items.length; i++) {
          expect(items[i].isExtra && items[i - 1].isExtra, isFalse);
        }
        expect(
          items.where((i) => i.kind == HomeFeedItemKind.noticeGroup).length,
          1,
        );
      }
    });
  });

  group('Weak internet and lastSeen privacy', () {
    test('caches safe feed endpoints and scrubs private fields from chat copies', () {
      expect(keepsLastSeen('/community/posts?limit=10'), isTrue);
      expect(keepsLastSeen('/genealogy/link-requests'), isTrue);
      expect(keepsLastSeen('/notifications/broadcasts'), isTrue);
      expect(keepsLastSeen('/cultural/content/published'), isTrue);
      // WEAK-SIGNAL keeps the conversation list and last 30 messages, scrubbed.
      expect(keepsLastSeen('/chat/conversations'), isTrue);
      expect(keepsLastSeen('/chat/conversations/abc/messages'), isTrue);
      expect(keepsLastSeen('/chat/conversations/abc/messages?before=10'), isFalse);
      final chatCopy = lastSeenCopy('/chat/conversations/abc/messages', [
        {'content': 'hi', 'phone': '+9779800000000', 'audioUrl': 'https://x/a'}
      ]) as List;
      expect((chatCopy.first as Map).containsKey('phone'), isFalse);
      expect((chatCopy.first as Map).containsKey('audioUrl'), isFalse);
      final scrubbed = lastSeenCopy('/community/posts?limit=10', {
        'items': [
          {'id': '1', 'title': 'Hi', 'contactPhone': '+9779800000000'}
        ],
        'nextCursor': null,
      }) as Map;
      expect((scrubbed['items'] as List).first.containsKey('contactPhone'),
          isFalse);
    });
  });

  group('Needs your reply: answering on the card', () {
    Map<String, dynamic> invite(String id, String title, int day) => {
          'id': id,
          'title': title,
          'version': 4,
          'startsAt': '2026-12-${day}T04:15:00Z',
          'audienceScope': 'INVITED_ONLY',
          'lifecycleState': 'ACTIVE',
          'myRsvp': 'INVITED',
          'createdAt': _now.toIso8601String(),
        };

    Future<_FakeBackend> open(WidgetTester tester,
        {Locale locale = const Locale('en'), double textScale = 1}) async {
      final backend = _FakeBackend()
        ..events = [invite('e-1', 'Gathering', 29), invite('e-2', 'Lunch', 30)];
      final api = backend.api();
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(
          HomeDashboard(
            api: api,
            useSliverList: true,
            now: () => _now,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
          ),
          locale: locale,
          textScale: textScale));
      await tester.pumpAndSettle();
      return backend;
    }

    testWidgets('Going is sent from Home with the version seen, then Change',
        (tester) async {
      final backend = await open(tester);
      await tester.tap(find.byKey(const ValueKey('home-rsvp-e-1-GOING')));
      await tester.pumpAndSettle();
      expect(backend.rsvpCalls.single, contains('/calendar/events/e-1/rsvp'));
      expect(backend.rsvpCalls.single, contains('"seenVersion":4'));
      // The card stays and says what was sent; the other one still asks.
      expect(find.text('Your reply: Going'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-rsvp-e-1-GOING')), findsNothing);
      expect(find.byKey(const ValueKey('home-rsvp-e-2-GOING')), findsOneWidget);
      // Still on Home.
      expect(find.byType(CalendarEventDetailScreen), findsNothing);
      await tester.tap(find.byKey(const ValueKey('home-reply-change-e-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-rsvp-e-1-MAYBE')));
      await tester.pumpAndSettle();
      expect(backend.rsvpCalls.last, contains('"response":"MAYBE"'));
      expect(find.text('Your reply: Maybe'), findsOneWidget);
    });

    testWidgets('a refused reply says so and keeps the buttons',
        (tester) async {
      final backend = await open(tester);
      backend.rsvpStatus = 409;
      await tester.tap(find.byKey(const ValueKey('home-rsvp-e-1-GOING')));
      await tester.pumpAndSettle();
      expect(find.text('Your reply was not saved. Please try again.'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('home-rsvp-e-1-GOING')), findsOneWidget);
    });

    testWidgets('tapping the rest of the card opens the event',
        (tester) async {
      await open(tester);
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('home-reply-open-e-1')),
          matching: find.text('Gathering')));
      await tester.pumpAndSettle();
      expect(find.byType(CalendarEventDetailScreen), findsOneWidget);
    });

    for (final code in ['en', 'ne']) {
      testWidgets('fits 320 wide at twice the text size ($code)',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await open(tester, locale: Locale(code), textScale: 2);
        final going = find.byKey(const ValueKey('home-rsvp-e-1-GOING'));
        await tester.scrollUntilVisible(going, 150,
            scrollable: find
                .descendant(
                    of: find.byType(CustomScrollView),
                    matching: find.byType(Scrollable))
                .first);
        await tester.ensureVisible(going);
        await tester.pumpAndSettle();
        await tester.tap(going);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-reply-change-e-1')),
            findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('HomeDashboard widget integration', () {
    testWidgets('shows blocks, max 2 needs-reply + See all, composer audience, footer, and hides empty culture/question', (tester) async {
      final backend = _FakeBackend()
        ..events = [
          {
            'id': 'e-1',
            'title': 'Gathering',
            'startsAt': '2026-12-26T04:15:00Z',
            'audienceScope': 'COMMUNITY',
            'lifecycleState': 'ACTIVE',
            'myRsvp': 'INVITED',
            'createdAt': _now.toIso8601String(),
          },
          {
            'id': 'e-2',
            'title': 'Lunch',
            'startsAt': '2026-12-27T04:15:00Z',
            'audienceScope': 'COMMUNITY',
            'lifecycleState': 'ACTIVE',
            'myRsvp': null,
            'createdAt': _now.toIso8601String(),
          },
          {
            'id': 'e-3',
            'title': 'Tea',
            'version': 4,
            'startsAt': '2026-12-28T04:15:00Z',
            'audienceScope': 'COMMUNITY',
            'lifecycleState': 'ACTIVE',
            'myRsvp': 'INVITED',
            'createdAt': _now.toIso8601String(),
          },
          {
            'id': 'e-4',
            'title': 'Supper',
            'version': 4,
            'startsAt': '2026-12-29T04:15:00Z',
            'audienceScope': 'COMMUNITY',
            'lifecycleState': 'ACTIVE',
            'myRsvp': 'INVITED',
            'createdAt': _now.toIso8601String(),
          },
        ]
        ..postsPage1 = [_post('p-1', title: 'Morning walk')]
        ..postsPage2 = [
          _post('p-old', title: 'Old autumn photo', ago: const Duration(days: 12))
        ]
        ..nextCursor = 'cursor-2';
      final api = backend.api();
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(HomeDashboard(
        api: api,
        useSliverList: true,
        now: () => _now,
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      )));
      await tester.pumpAndSettle();

      final verticalScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ).first;
      // Needs your reply caps at 2 and shows See all.
      expect(find.text('Needs your reply'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-needs-reply-see-all')), findsOneWidget);
      // Audience disclosure on writing box.
      await tester.scrollUntilVisible(
        find.text('All members of your family will see this.'),
        200,
        scrollable: verticalScroll,
      );
      expect(
        find.text('All members of your family will see this.'),
        findsOneWidget,
      );
      // No culture articles, no elder question invented.
      expect(find.text('Culture'), findsNothing);
      expect(find.text('Ask an elder'), findsNothing);
      // Scroll to footer and load older news.
      final seeOlder = find.byKey(const ValueKey('home-see-older-news'));
      await tester.scrollUntilVisible(seeOlder, 300, scrollable: verticalScroll);
      await tester.ensureVisible(seeOlder);
      await tester.pumpAndSettle();
      expect(find.text('You have seen this week’s news'), findsOneWidget);
      await tester.tap(seeOlder);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Old autumn photo'), 300, scrollable: verticalScroll);
      expect(find.text('Old autumn photo'), findsOneWidget);

      // e-1 and e-2 wait for a reply and e-3 is coming up. Answering e-4 in the feed removes it.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('feed-rsvp-going-e-4')),
        -300,
        scrollable: verticalScroll,
      );
      await tester.tap(find.byKey(const ValueKey('feed-rsvp-going-e-4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('feed-event-e-4')), findsNothing);
      expect(backend.rsvpCalls.single, contains('/calendar/events/e-4/rsvp'));
      // E2: the server is told which edit the reply was made to.
      expect(backend.rsvpCalls.single, contains('"seenVersion":4'));
    });

    testWidgets('pulling to refresh brings in a new family request', (tester) async {
      final backend = _FakeBackend();
      final api = backend.api();
      addTearDown(api.dispose);
      final controller = HomeFeedController(
          api: api,
          elderQuestionSource: _FakeElderQuestionSource(null),
          treeGapStore: MemoryTreeGapDismissalStore(),
          now: () => _now);
      addTearDown(controller.dispose);
      await controller.loadLinkRequests();
      expect(controller.incomingLinks, isEmpty);
      backend.linkRequests = {
        'incoming': [
          {
            'id': 'r-1',
            'parentPersonId': 'p-hari',
            'childPersonId': 'p-maya',
            'viewerSide': 'child',
            'parentRole': 'FATHER',
            'status': 'parent_pending',
            'parentNames': {'en': 'Hari Adhikari'},
          },
        ],
        'outgoing': <Map<String, dynamic>>[],
      };
      // Home asks for both at once.
      await Future.wait([
        controller.loadLinkRequests(force: true),
        controller.loadFeed(linked: false, userInitiated: true),
      ]);
      expect(controller.incomingLinks, hasLength(1));
    });

    testWidgets('a post written on Home keeps its words and photo until they are sent', (tester) async {
      const channel = MethodChannel('kashyap/chat_attachments');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async =>
          {'mimeType': 'image/png', 'dataBase64': base64Encode(_tinyPng)});
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final backend = _FakeBackend()..createPostStatus = 500;
      final api = backend.api();
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(HomeDashboard(
        api: api,
        useSliverList: true,
        now: () => _now,
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      )));
      await tester.pumpAndSettle();
      final composer = find.byKey(const ValueKey('home-composer'));
      await tester.scrollUntilVisible(composer, 200,
          scrollable: find
              .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable))
              .first);
      await tester.ensureVisible(composer);
      await tester.pumpAndSettle();
      await tester.tap(composer);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('new-post-content')), 'Words worth keeping');
      final addPhoto = find.byKey(const ValueKey('new-post-add-photo'));
      await tester.ensureVisible(addPhoto);
      await tester.tap(addPhoto);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-post-send')));
      await tester.pumpAndSettle();
      // Not sent: the words are still there, and Back asks first.
      expect(find.text('Words worth keeping'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Your post is not sent yet'), findsOneWidget);
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      backend.createPostStatus = 201;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(backend.createdPosts.single['content'], 'Words worth keeping');
      // Without a branch the server shows a post to every member; Home says so.
      expect(backend.createdPosts.single.containsKey('branchId'), isFalse);
      expect(backend.uploadedPhotos.single['dataBase64'], base64Encode(_tinyPng));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(HomeDashboard), findsOneWidget);
    });

    testWidgets('unlinked user never requests /community/posts and asks only to find yourself, with culture', (tester) async {
      final backend = _FakeBackend()
        ..linked = false
        ..culture = [
          {
            'id': 'cult-1',
            'title_nepali': 'पुरानो मन्दिर',
            'title_english': 'A temple on the hill',
            'content_nepali': 'कथा',
            'content_english': 'Story text here.',
            'provenance': 'Archive',
            'published_at': _now.toIso8601String(),
          },
        ];
      final api = backend.api();
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(HomeDashboard(
        api: api,
        useSliverList: true,
        now: () => _now,
        elderQuestionSource: _FakeElderQuestionSource(_sampleQuestion),
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
        onFindFamily: () {},
        onEnableAlerts: () async => true,
      )));
      await tester.pumpAndSettle();

      expect(
        backend.requestedPaths.any((p) => p.contains('/community/posts')),
        isFalse,
      );
      expect(find.text('Find yourself in the family tree'), findsOneWidget);
      // One next step at a time: nothing else is asked before finding yourself.
      expect(find.text('While you wait'), findsNothing);
      expect(find.text('Add your photo'), findsNothing);
      expect(find.text('Turn on alerts'), findsNothing);
      expect(find.text('A temple on the hill'), findsOneWidget);
      expect(find.text('Ask at home tonight'), findsOneWidget);
    });

    testWidgets('shows cached feed with stale notice when offline', (tester) async {
      final store = MemoryLastSeenStore();
      final backend = _FakeBackend()
        ..postsPage1 = [_post('p-cached', title: 'Saved family news')];
      final onlineApi = backend.api(lastSeenStore: store);
      addTearDown(onlineApi.dispose);

      // Warm cache while online.
      await onlineApi.getMyProfile();
      await onlineApi.requestJson('/community/posts?limit=10');

      // Now go offline.
      backend.offline = true;
      await tester.pumpWidget(_wrap(HomeDashboard(
        api: onlineApi,
        useSliverList: true,
        now: () => _now,
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      )));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('home-stale')), findsOneWidget);
      final verticalScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(find.text('Saved family news'), 300,
          scrollable: verticalScroll);
      expect(find.text('Saved family news'), findsOneWidget);
    });

    testWidgets('dismisses tree gap with Not now for 30 days', (tester) async {
      final gapStore = MemoryTreeGapDismissalStore();
      final backend = _FakeBackend()
        ..tree = {
          'id': 'p-maya',
          'nameEnglish': 'Maya',
          'nameNepali': 'माया',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'hasMoreAncestors': true,
          'spouses': [
            {
              'id': 'p-anil',
              'nameEnglish': 'Anil',
              'nameNepali': 'अनिल',
              'gender': 'MALE',
              'livingStatus': 'LIVING',
            },
          ],
        };
      final api = backend.api();
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(HomeDashboard(
        api: api,
        useSliverList: true,
        treeGapStore: gapStore,
        now: () => _now,
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      )));
      await tester.pumpAndSettle();

      final dismiss =
          find.byKey(const ValueKey('feed-tree-gap-dismiss-parents:p-anil'));
      final verticalScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(dismiss, 300, scrollable: verticalScroll);
      expect(find.text('Who were Anil’s parents?'), findsOneWidget);
      await tester.ensureVisible(dismiss);
      await tester.pumpAndSettle();
      await tester.tap(dismiss);
      await tester.pumpAndSettle();

      expect(find.text('Who were Anil’s parents?'), findsNothing);
      expect(gapStore.dismissals['parents:p-anil'], isNotNull);
    });

    testWidgets('lazy list does not request offscreen post images until scrolled near', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend()
        ..postsPage1 = [
          for (var i = 0; i < 8; i++)
            _post(
              'img-$i',
              title: 'Photo story $i',
              content: 'Long fictional paragraph ' * 12,
              mediaAssetId: 'asset-$i',
              ago: Duration(minutes: i + 1),
            ),
        ];
      final api = backend.api();
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(HomeDashboard(
        api: api,
        useSliverList: true,
        now: () => _now,
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      )));
      await tester.pumpAndSettle();

      // The last post is far below the fold, so its photo must not be fetched yet.
      expect(
        backend.mediaRequests.any((p) => p.contains('asset-7')),
        isFalse,
      );
      final verticalScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(find.text('Photo story 7'), 500,
          scrollable: verticalScroll);
      await tester.pumpAndSettle();
      expect(
        backend.mediaRequests.any((p) => p.contains('asset-7')),
        isTrue,
      );
    });

    testWidgets('fits 320px at 2x text in English and Nepali, light and dark', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final locale in const [Locale('en'), Locale('ne')]) {
        for (final theme in [AppTheme.light, AppTheme.dark]) {
          final backend = _FakeBackend()
            ..events = [
              {
                'id': 'e-1',
                'title': 'Family gathering in Bhaktapur',
                'startsAt': '2026-12-25T04:15:00Z',
                'audienceScope': 'COMMUNITY',
                'lifecycleState': 'ACTIVE',
                'myRsvp': 'INVITED',
                'createdAt': _now.toIso8601String(),
              },
            ]
            ..postsPage1 = [_post('p-1', title: 'Old photos')]
            ..broadcasts = [
              {
                'id': 'bc-1',
                'title': 'Bring old photographs',
                'createdAt': _now.toIso8601String(),
              },
            ]
            ..culture = [
              {
                'id': 'c-1',
                'title_nepali': 'हाम्रो गाउँको कथा',
                'title_english': 'Our village story',
                'content_nepali': 'कथा',
                'content_english': 'A short story from the archive.',
                'provenance': 'Archive',
                'published_at': _now.toIso8601String(),
              },
            ];
          final api = backend.api();
          addTearDown(api.dispose);

          await tester.pumpWidget(_wrap(
            HomeDashboard(
              api: api,
              useSliverList: true,
              elderQuestionSource: _FakeElderQuestionSource(_sampleQuestion),
              now: () => _now,
              directory: const [],
              onPerson: (_) {},
              onTree: (_) {},
              onCalendar: () {},
              onNotices: () {},
              onCulture: () {},
              onProfile: () {},
            ),
            locale: locale,
            theme: theme,
            textScale: 2.0,
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      }
    });

    testWidgets('Ask an elder opens direct chat with question draft', (tester) async {
      final backend = _FakeBackend()
        ..familyChildren = [
          {
            'id': 'rel-1',
            'personId': 'p-hari',
            'parentType': 'BIOLOGICAL',
            'person': {
              'id': 'p-hari',
              'primaryNameEnglish': 'Hari Adhikari',
              'primaryNameNepali': 'हरि अधिकारी',
              'gender': 'MALE',
              'livingStatus': 'LIVING',
            },
          },
        ];
      final api = backend.api();
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(HomeDashboard(
        api: api,
        useSliverList: true,
        elderQuestionSource: _FakeElderQuestionSource(_sampleQuestion),
        now: () => _now,
        directory: const [],
        onPerson: (_) {},
        onTree: (_) {},
        onCalendar: () {},
        onNotices: () {},
        onCulture: () {},
        onProfile: () {},
      )));
      await tester.pumpAndSettle();

      final ask = find.text('Ask Hari');
      final verticalScroll = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(ask, 300, scrollable: verticalScroll);
      await tester.ensureVisible(ask);
      await tester.pumpAndSettle();
      await tester.tap(ask);
      await tester.pumpAndSettle();
      expect(find.byType(ChatConversationScreen), findsOneWidget);
      final field = tester.widget<TextField>(find.descendant(
        of: find.byType(ChatConversationScreen),
        matching: find.byType(TextField),
      ));
      expect(field.controller!.text, _sampleQuestion.questionEn);
    });
  });
}
