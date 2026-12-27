import '../../models/person.dart';
import '../../models/tree_node.dart';
import '../../services/calendar_time.dart';
import '../../services/family_dates.dart';
import '../link_requests_screen.dart';
import 'elder_question_source.dart';
import 'home_feed_models.dart';

const Duration treeGapDismissDuration = Duration(days: 30);

/// The single discovery/prompt card shown after Family news on Home.
enum HomeCardOfDayKind { elder, grow, culture }

/// Counts distinct non-empty person IDs visible in a loaded [TreeNode].
int countTreePeople(TreeNode? tree) {
  if (tree == null) return 0;
  final ids = <String>{};
  void visit(TreeNode node) {
    if (node.id.isNotEmpty) ids.add(node.id);
    for (final s in node.spouses) {
      if (s.id.isNotEmpty) ids.add(s.id);
    }
    for (final a in node.ancestors) {
      visit(a);
    }
    for (final d in node.children) {
      visit(d);
    }
  }

  visit(tree);
  return ids.length;
}

/// Picks ONE card of the day steadily by Nepal date (never random per opening).
///
/// An unfinished tree of 3 or fewer people always gets [HomeCardOfDayKind.grow]
/// when a grow step is available.
HomeCardOfDayKind? pickCardOfTheDay({
  required DateTime now,
  required int? treePeopleCount,
  required bool hasElder,
  required bool hasGrow,
  required bool hasCulture,
}) {
  if (hasGrow && treePeopleCount != null && treePeopleCount <= 3) {
    return HomeCardOfDayKind.grow;
  }
  final available = <HomeCardOfDayKind>[
    if (hasElder) HomeCardOfDayKind.elder,
    if (hasGrow) HomeCardOfDayKind.grow,
    if (hasCulture) HomeCardOfDayKind.culture,
  ];
  if (available.isEmpty) return null;
  final today = nepalTodayDate(now);
  final epochDay = today.difference(DateTime.utc(2020, 1, 1)).inDays.abs();
  return available[epochDay % available.length];
}

/// Selects one culture article steadily by Nepal date.
CultureArticle? pickCultureArticleOfTheDay(
  List<CultureArticle> articles,
  DateTime now,
) {
  if (articles.isEmpty) return null;
  final today = nepalTodayDate(now);
  final epochDay = today.difference(DateTime.utc(2020, 1, 1)).inDays.abs();
  return articles[epochDay % articles.length];
}

/// Parses `GET /cultural/content/published` into typed articles.
List<CultureArticle> parseCultureArticles(Object? raw) {
  if (raw is! List) return const [];
  String? words(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  final out = <CultureArticle>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final id = entry['id'];
    final titleNe = entry['title_nepali'];
    final contentNe = entry['content_nepali'];
    if (id is! String ||
        id.isEmpty ||
        titleNe is! String ||
        titleNe.trim().isEmpty ||
        contentNe is! String ||
        contentNe.trim().isEmpty) {
      continue;
    }
    final titleEn = entry['title_english'];
    final contentEn = entry['content_english'];
    final provenance = entry['provenance'];
    final publishedRaw = entry['published_at'];
    out.add(
      CultureArticle(
        id: id,
        titleNepali: titleNe.trim(),
        titleEnglish:
            titleEn is String && titleEn.trim().isNotEmpty ? titleEn.trim() : null,
        contentNepali: contentNe.trim(),
        contentEnglish: contentEn is String && contentEn.trim().isNotEmpty
            ? contentEn.trim()
            : null,
        provenance: provenance is String ? provenance.trim() : '',
        publishedAt: publishedRaw is String
            ? DateTime.tryParse(publishedRaw)?.toUtc()
            : null,
        prepared: '${entry['slug']}'.startsWith('learn-'),
        version: entry['version'] is int ? entry['version'] as int : 1,
        hasPicture: entry['has_picture'] == true,
        pictureDescription: words(entry['picture_description']),
        pictureCredit: words(entry['picture_credit']),
      ),
    );
  }
  return out;
}

/// Parses `GET /notifications/broadcasts` into typed notices.
List<HomeNotice> parseBroadcasts(Object? raw) {
  if (raw is! List) return const [];
  final out = <HomeNotice>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final id = entry['id'];
    final title = entry['title'];
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty) {
      continue;
    }
    final body = entry['body'] ?? entry['content'];
    final tsRaw = entry['publishedAt'] ?? entry['createdAt'];
    out.add(
      HomeNotice(
        id: id,
        title: title.trim(),
        body: body is String && body.trim().isNotEmpty ? body.trim() : null,
        createdAt: tsRaw is String ? DateTime.tryParse(tsRaw)?.toUtc() : null,
      ),
    );
  }
  return out;
}

/// Parses `GET /community/posts?limit=10` (or legacy bare array).
({List<Map<String, dynamic>> items, String? nextCursor})
    parseCommunityPostsPage(Object? raw) {
  if (raw is List) {
    return (
      items: [
        for (final entry in raw)
          if (entry is Map && entry['id'] is String)
            Map<String, dynamic>.from(entry),
      ],
      nextCursor: null,
    );
  }
  if (raw is Map && raw['items'] is List) {
    final next = raw['nextCursor'];
    return (
      items: [
        for (final entry in raw['items'] as List)
          if (entry is Map && entry['id'] is String)
            Map<String, dynamic>.from(entry),
      ],
      nextCursor: next is String && next.isNotEmpty ? next : null,
    );
  }
  return (items: const [], nextCursor: null);
}

/// Parses `GET /genealogy/link-requests` keeping raw maps for timestamps.
({
  List<LinkRequest> incoming,
  List<LinkRequest> outgoing,
  Map<String, Map<String, dynamic>> rawById,
}) parseLinkRequestsResponse(Object? raw) {
  if (raw is! Map) {
    return (incoming: const [], outgoing: const [], rawById: const {});
  }
  final rawById = <String, Map<String, dynamic>>{};
  List<LinkRequest> parseList(Object? list) {
    if (list is! List) return const [];
    final out = <LinkRequest>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      try {
        final req = LinkRequest.parse(entry);
        rawById[req.id] = Map<String, dynamic>.from(entry);
        out.add(req);
      } on FormatException {
        continue;
      }
    }
    return out;
  }

  return (
    incoming: parseList(raw['incoming']),
    outgoing: parseList(raw['outgoing']),
    rawById: rawById,
  );
}

/// Extracts confirmed parent/child link items from the viewer's own requests.
List<ConfirmedLinkItem> buildConfirmedLinks({
  required List<LinkRequest> incoming,
  required List<LinkRequest> outgoing,
  required Map<String, Map<String, dynamic>> rawById,
  required List<PersonSummary> closeFamily,
  required bool nepali,
}) {
  final familyById = {for (final p in closeFamily) p.id: p};
  final seen = <String>{};
  final out = <ConfirmedLinkItem>[];

  for (final req in [...incoming, ...outgoing]) {
    if (req.status != 'committed' || !seen.add(req.id)) continue;
    final raw = rawById[req.id];
    final otherId = req.otherPersonId;
    final person = otherId != null ? familyById[otherId] : null;
    final parentEn = req.parentNames['en'] ?? '';
    final parentNe = req.parentNames['ne'] ?? '';
    final childName = req.childName ?? '';

    final nameEn = person?.primaryNameEnglish ??
        (req.viewerSide == 'parent' ? childName : parentEn);
    final nameNe = person?.primaryNameNepali ??
        (req.viewerSide == 'parent' ? childName : parentNe);

    final acceptedA = raw?['parentAcceptedAt'];
    final acceptedB = raw?['childAcceptedAt'];
    final dtA = acceptedA is String ? DateTime.tryParse(acceptedA)?.toUtc() : null;
    final dtB = acceptedB is String ? DateTime.tryParse(acceptedB)?.toUtc() : null;
    final confirmedAt = switch ((dtA, dtB)) {
      (final a?, final b?) => a.isAfter(b) ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      _ => null,
    };

    out.add(
      ConfirmedLinkItem(
        id: req.id,
        linkRequest: req,
        otherNameEnglish: nameEn,
        otherNameNepali: nameNe,
        confirmedAt: confirmedAt,
        isCloseFamily: true, // Always the viewer's own parent/child link.
      ),
    );
  }
  return out;
}

/// Builds the full list of waiting items for "Needs your reply".
/// Caller displays at most 2, then "See all". Done and past items are excluded.
List<NeedsReplyItem> buildNeedsReply({
  required List<FamilyDateItem> upcomingDates,
  required List<LinkRequest> incomingLinkRequests,
  required List<LinkRequest> outgoingLinkRequests,
  required List<PersonSummary> closeFamily,
  required bool nepali,
  Set<String> excludeEventIds = const {},
  Set<String> answeredHereIds = const {},
  String? viewerId,
}) {
  final familyById = {for (final p in closeFamily) p.id: p};
  final out = <NeedsReplyItem>[];

  // Unanswered upcoming event invitations (daysAway >= 0, not private/cancelled).
  for (final item in upcomingDates) {
    if (item.isBirthday || item.daysAway < 0 || item.isPrivate) continue;
    final rsvp = item.myRsvp;
    // The organizer is never asked to reply to their own event.
    final own = viewerId != null && item.rawEvent?['createdByUserId'] == viewerId;
    if (!own &&
        !excludeEventIds.contains(item.id) &&
        // One answered just now on Home stays, so it can be changed.
        (rsvp == null ||
            rsvp == 'INVITED' ||
            answeredHereIds.contains(item.id))) {
      out.add(
        NeedsReplyItem(
          id: item.id,
          kind: NeedsReplyKind.eventInvite,
          title: item.title,
          event: item,
          isCloseFamily: false,
        ),
      );
    }
    // Close relatives without the app who still need a reply (one line each).
    for (final proxy in item.pendingProxyInvites) {
      final personName = proxy.nameFor(nepali: nepali);
      out.add(
        NeedsReplyItem(
          id: '${item.id}:${proxy.personId}',
          kind: NeedsReplyKind.proxyInvite,
          title: '$personName: ${item.title}',
          event: item,
          proxyPersonId: proxy.personId,
          isCloseFamily: true,
        ),
      );
    }
  }

  // Incoming or outgoing link requests where this viewer still needs to accept.
  final seenRequests = <String>{};
  for (final req in [...incomingLinkRequests, ...outgoingLinkRequests]) {
    if (!req.actionable || req.viewerAccepted || !seenRequests.add(req.id)) {
      continue;
    }
    final otherId = req.otherPersonId;
    final person = otherId != null ? familyById[otherId] : null;
    final name = person != null
        ? person.displayName(nepali)
        : req.viewerSide == 'parent'
            ? (req.childName ?? '')
            : (nepali
                ? (req.parentNames['ne'] ?? req.parentNames['en'] ?? '')
                : (req.parentNames['en'] ?? req.parentNames['ne'] ?? ''));
    out.add(
      NeedsReplyItem(
        id: req.id,
        kind: NeedsReplyKind.linkRequest,
        title: name,
        linkRequest: req,
        isCloseFamily: true,
      ),
    );
  }

  return out;
}

/// Finds at most one tree gap (someone missing parents in the tree),
/// ignoring gaps dismissed within the past 30 days.
TreeGapPrompt? findTreeGap({
  required TreeNode? tree,
  required Map<String, int> dismissedUntilMs,
  required DateTime now,
}) {
  if (tree == null) return null;
  final nowMs = now.millisecondsSinceEpoch;
  final candidates = <TreeNode>[
    ...tree.spouses,
    ...tree.ancestors,
    tree,
  ];
  for (final node in candidates) {
    // Nothing can be added to someone known by name only.
    if (node.id.isEmpty || node.nameOnly) continue;
    if (node.ancestors.isNotEmpty || node.hasMoreAncestors) continue;
    final gapId = 'parents:${node.id}';
    final hiddenUntil = dismissedUntilMs[gapId];
    if (hiddenUntil != null && hiddenUntil > nowMs) continue;
    final en = node.nameEnglish?.trim() ?? '';
    final ne = node.nameNepali.trim();
    if (en.isEmpty && ne.isEmpty) continue;
    return TreeGapPrompt(
      gapId: gapId,
      personId: node.id,
      nameEnglish: en,
      nameNepali: ne,
    );
  }
  return null;
}

String _ymd(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

DateTime _nepalDay(DateTime utc) {
  final wall = nepalWallClock(utc.toUtc());
  return DateTime.utc(wall.year, wall.month, wall.day);
}

bool _isCloseName(String? name, Set<String> closeNames) {
  if (name == null) return false;
  final normalized = name.trim().toLowerCase();
  if (normalized.isEmpty) return false;
  return closeNames.contains(normalized);
}

/// Joins similar items within the same day:
/// - 2+ notices in a day -> single noticeGroup
/// - 2+ confirmed links in a day -> single confirmedLinkGroup
List<HomeFeedItem> _joinSameDay(List<HomeFeedItem> items) {
  final notices = <HomeNotice>[];
  DateTime? noticeTs;
  final links = <ConfirmedLinkItem>[];
  DateTime? linkTs;
  final others = <HomeFeedItem>[];

  for (final item in items) {
    if (item.kind == HomeFeedItemKind.notice && item.notice != null) {
      notices.add(item.notice!);
      if (noticeTs == null ||
          (item.timestamp != null && item.timestamp!.isAfter(noticeTs))) {
        noticeTs = item.timestamp;
      }
    } else if (item.kind == HomeFeedItemKind.confirmedLink &&
        item.confirmedLink != null) {
      links.add(item.confirmedLink!);
      if (linkTs == null ||
          (item.timestamp != null && item.timestamp!.isAfter(linkTs))) {
        linkTs = item.timestamp;
      }
    } else {
      others.add(item);
    }
  }

  final out = <HomeFeedItem>[...others];
  if (notices.length == 1) {
    out.add(HomeFeedItem(
      id: notices.single.id,
      kind: HomeFeedItemKind.notice,
      timestamp: noticeTs,
      notice: notices.single,
    ));
  } else if (notices.length > 1) {
    out.add(HomeFeedItem(
      id: 'group-${notices.map((n) => n.id).join('-')}',
      kind: HomeFeedItemKind.noticeGroup,
      timestamp: noticeTs,
      notices: notices,
    ));
  }

  if (links.length == 1) {
    out.add(HomeFeedItem(
      id: links.single.id,
      kind: HomeFeedItemKind.confirmedLink,
      timestamp: linkTs,
      isCloseFamily: links.single.isCloseFamily,
      confirmedLink: links.single,
    ));
  } else if (links.length > 1) {
    out.add(HomeFeedItem(
      id: 'group-${links.map((l) => l.id).join('-')}',
      kind: HomeFeedItemKind.confirmedLinkGroup,
      timestamp: linkTs,
      isCloseFamily: links.any((l) => l.isCloseFamily),
      confirmedLinks: links,
    ));
  }

  return out;
}

int _itemRank(HomeFeedItem item) {
  if (item.isCloseFamily) return 0;
  return switch (item.kind) {
    HomeFeedItemKind.post ||
    HomeFeedItemKind.newEvent ||
    HomeFeedItemKind.confirmedLink ||
    HomeFeedItemKind.confirmedLinkGroup =>
      1,
    HomeFeedItemKind.notice || HomeFeedItemKind.noticeGroup => 2,
    HomeFeedItemKind.treeGap => 3,
    HomeFeedItemKind.elderQuestion || HomeFeedItemKind.culture => 4,
  };
}

/// Pure builder that groups, sorts, joins, and paces the Home feed.
///
/// Rules enforced:
/// 1. Grouped by day in Nepal time (Today, Yesterday, This week, then older).
/// 2. Inside each day, closest relatives come first, then newest timestamp.
/// 3. Similar items (notices, confirmed links) in the same day are joined.
/// 4. Never two culture/question items in a row.
/// 5. At most 1 culture/question item per 4 family items when familyCount >= 4;
///    for 1..3 family items, at most 1 extra so small families aren't blank.
/// 6. At most 1 tree gap per week.
/// 7. When nothing happened this week (0 family items), question moves to top,
///    then tree gap / older post, then culture (never two extras in a row).
BuiltHomeFeed buildHomeFeed({
  required List<Map<String, dynamic>> posts,
  required List<FamilyDateItem> upcomingDates,
  required List<HomeNotice> notices,
  required List<ConfirmedLinkItem> confirmedLinks,
  required List<CultureArticle> cultureArticles,
  required ElderQuestion? elderQuestion,
  required TreeGapPrompt? treeGap,
  required List<PersonSummary> closeFamily,
  required DateTime now,
  Set<String> excludeEventIds = const {},
  Set<String> answeredHereIds = const {},
  String? viewerId,
}) {
  final today = nepalTodayDate(now);
  final closeIds = {for (final p in closeFamily) p.id};
  final closeNames = <String>{
    for (final p in closeFamily) ...[
      if (p.primaryNameEnglish?.trim().isNotEmpty == true)
        p.primaryNameEnglish!.trim().toLowerCase(),
      if (p.primaryNameNepali.trim().isNotEmpty)
        p.primaryNameNepali.trim().toLowerCase(),
    ],
  };

  final rawItems = <HomeFeedItem>[];

  // Posts stay (done items rule does not remove posts).
  for (final post in posts) {
    final id = post['id'];
    if (id is! String || id.isEmpty) continue;
    final createdRaw = post['createdAt'];
    final ts =
        createdRaw is String ? DateTime.tryParse(createdRaw)?.toUtc() : null;
    final authorPhoto = post['authorPhoto'];
    final authorPersonId = authorPhoto is Map ? authorPhoto['personId'] : null;
    final isClose = (authorPersonId is String &&
            closeIds.contains(authorPersonId)) ||
        _isCloseName(post['authorNameEnglish'] as String?, closeNames) ||
        _isCloseName(post['authorNameNepali'] as String?, closeNames);
    rawItems.add(
      HomeFeedItem(
        id: id,
        kind: HomeFeedItemKind.post,
        timestamp: ts,
        isCloseFamily: isClose,
        post: post,
      ),
    );
  }

  // Unanswered upcoming events (answered or past events leave; events already
  // shown above in the hero or Needs your reply top 2 are skipped).
  for (final item in upcomingDates) {
    if (item.isBirthday || item.daysAway < 0 || item.isPrivate) continue;
    if (excludeEventIds.contains(item.id)) continue;
    // The organizer is never asked to reply to their own event.
    if (viewerId != null && item.rawEvent?['createdByUserId'] == viewerId) {
      continue;
    }
    final rsvp = item.myRsvp;
    if (rsvp != null && rsvp != 'INVITED') continue;
    final createdRaw = item.rawEvent?['createdAt'];
    final ts = createdRaw is String
        ? DateTime.tryParse(createdRaw)?.toUtc()
        : today;
    rawItems.add(
      HomeFeedItem(
        id: item.id,
        kind: HomeFeedItemKind.newEvent,
        timestamp: ts,
        event: item,
      ),
    );
  }

  // Family notices.
  for (final notice in notices) {
    rawItems.add(
      HomeFeedItem(
        id: notice.id,
        kind: HomeFeedItemKind.notice,
        timestamp: notice.createdAt,
        notice: notice,
      ),
    );
  }

  // Confirmed parent/child links.
  for (final link in confirmedLinks) {
    rawItems.add(
      HomeFeedItem(
        id: link.id,
        kind: HomeFeedItemKind.confirmedLink,
        timestamp: link.confirmedAt,
        isCloseFamily: link.isCloseFamily,
        confirmedLink: link,
      ),
    );
  }

  // Partition into this week (0..6 days ago) vs older (7+ days ago).
  final thisWeekByBucket = <HomeDayBucket, List<HomeFeedItem>>{};
  final olderByDay = <String, List<HomeFeedItem>>{};
  final bucketYmd = <HomeDayBucket, String>{
    HomeDayBucket.today: _ymd(today),
    HomeDayBucket.yesterday: _ymd(today.subtract(const Duration(days: 1))),
    HomeDayBucket.thisWeek: _ymd(today.subtract(const Duration(days: 2))),
  };

  for (final item in rawItems) {
    final ts = item.timestamp;
    final day = ts != null ? _nepalDay(ts) : today;
    final diff = today.difference(day).inDays;
    if (diff <= 0) {
      thisWeekByBucket.putIfAbsent(HomeDayBucket.today, () => []).add(item);
    } else if (diff == 1) {
      thisWeekByBucket.putIfAbsent(HomeDayBucket.yesterday, () => []).add(item);
    } else if (diff <= 6) {
      thisWeekByBucket.putIfAbsent(HomeDayBucket.thisWeek, () => []).add(item);
    } else {
      olderByDay.putIfAbsent(_ymd(day), () => []).add(item);
    }
  }

  // Sort & join within each bucket.
  List<HomeFeedItem> sortAndJoin(List<HomeFeedItem> list) {
    final joined = _joinSameDay(list);
    joined.sort((a, b) {
      final byRank = _itemRank(a).compareTo(_itemRank(b));
      if (byRank != 0) return byRank;
      final ta = a.timestamp?.millisecondsSinceEpoch ?? 0;
      final tb = b.timestamp?.millisecondsSinceEpoch ?? 0;
      final byTime = tb.compareTo(ta);
      if (byTime != 0) return byTime;
      return a.id.compareTo(b.id);
    });
    return joined;
  }

  final thisWeekBuckets = [
    HomeDayBucket.today,
    HomeDayBucket.yesterday,
    HomeDayBucket.thisWeek,
  ];
  final thisWeekGroups = <HomeDayGroup>[
    for (final bucket in thisWeekBuckets)
      if (thisWeekByBucket[bucket]?.isNotEmpty == true)
        HomeDayGroup(
          bucket: bucket,
          nepalDateYmd: bucketYmd[bucket]!,
          items: sortAndJoin(thisWeekByBucket[bucket]!),
        ),
  ];

  final sortedOlderDays = olderByDay.keys.toList()
    ..sort((a, b) => b.compareTo(a));
  final olderGroups = <HomeDayGroup>[
    for (final day in sortedOlderDays)
      HomeDayGroup(
        bucket: HomeDayBucket.older,
        nepalDateYmd: day,
        items: sortAndJoin(olderByDay[day]!),
      ),
  ];

  // Prepare candidate extras (question first, then culture articles).
  final extraQueue = <HomeFeedItem>[
    // With nobody to message it is asked at home. No card while who may be
    // asked is not known.
    if (elderQuestion != null &&
        (elderQuestion.suggestedPersonId != null ||
            elderQuestion.choices != null))
      HomeFeedItem(
        id: elderQuestion.id,
        kind: HomeFeedItemKind.elderQuestion,
        timestamp: today,
        elderQuestionId: elderQuestion.id,
        elderQuestionEn: elderQuestion.questionEn,
        elderQuestionNe: elderQuestion.questionNe,
        elderPersonId: elderQuestion.suggestedPersonId,
        elderPersonName: elderQuestion.suggestedPersonName,
        elderChoices: elderQuestion.choices,
      ),
    for (final article in cultureArticles)
      HomeFeedItem(
        id: article.id,
        kind: HomeFeedItemKind.culture,
        timestamp: article.publishedAt,
        cultureArticle: article,
      ),
  ];

  final gapItem = treeGap == null
      ? null
      : HomeFeedItem(
          id: treeGap.gapId,
          kind: HomeFeedItemKind.treeGap,
          timestamp: today,
          treeGap: treeGap,
        );

  final totalThisWeekFamily = thisWeekGroups.fold<int>(
    0,
    (sum, g) => sum + g.items.where((i) => i.isFamilyItem).length,
  );

  // Case A: Nothing happening this week (0 family items).
  if (totalThisWeekFamily == 0) {
    final topItems = <HomeFeedItem>[];
    if (extraQueue.isNotEmpty) {
      topItems.add(extraQueue.removeAt(0));
    }
    if (gapItem != null) {
      topItems.add(gapItem);
    }
    // Only add a second extra if separated by the tree gap (never two in a row).
    if (extraQueue.isNotEmpty &&
        topItems.isNotEmpty &&
        !topItems.last.isExtra) {
      topItems.add(extraQueue.removeAt(0));
    }
    return BuiltHomeFeed(
      thisWeekGroups: topItems.isEmpty
          ? const []
          : [
              HomeDayGroup(
                bucket: HomeDayBucket.today,
                nepalDateYmd: _ymd(today),
                items: topItems,
              ),
            ],
      olderGroups: olderGroups,
      nothingHappening: true,
    );
  }

  // Case B: Normal / small family feed.
  // Pacing cap:
  // - >= 4 family items: strictly floor(familyCount / 4) extras.
  // - 1..3 family items: at most 1 extra so a small family isn't left blank.
  final maxExtras =
      totalThisWeekFamily >= 4 ? totalThisWeekFamily ~/ 4 : 1;
  var extrasPlaced = 0;
  var familySinceExtra = 0;
  var previousWasExtra = false;

  final pacedGroups = <HomeDayGroup>[];
  for (final group in thisWeekGroups) {
    final out = <HomeFeedItem>[];
    for (final item in group.items) {
      out.add(item);
      previousWasExtra = item.isExtra;
      if (item.isFamilyItem) {
        familySinceExtra++;
        final due = totalThisWeekFamily >= 4
            ? familySinceExtra >= 4
            : familySinceExtra == totalThisWeekFamily;
        if (due &&
            !previousWasExtra &&
            extrasPlaced < maxExtras &&
            extraQueue.isNotEmpty) {
          out.add(extraQueue.removeAt(0));
          extrasPlaced++;
          familySinceExtra = 0;
          previousWasExtra = true;
        }
      }
    }
    pacedGroups.add(
      HomeDayGroup(
        bucket: group.bucket,
        nepalDateYmd: group.nepalDateYmd,
        items: out,
      ),
    );
  }

  // Place the single weekly tree gap at the end of this week's feed.
  if (gapItem != null && pacedGroups.isNotEmpty) {
    final last = pacedGroups.last;
    pacedGroups[pacedGroups.length - 1] = HomeDayGroup(
      bucket: last.bucket,
      nepalDateYmd: last.nepalDateYmd,
      items: [...last.items, gapItem],
    );
  }

  return BuiltHomeFeed(
    thisWeekGroups: pacedGroups,
    olderGroups: olderGroups,
    nothingHappening: false,
  );
}
