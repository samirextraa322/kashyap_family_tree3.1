import '../../models/person.dart';
import '../../models/tree_node.dart';
import '../../services/family_dates.dart';
import '../link_requests_screen.dart';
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

/// Parses `GET /community/posts?limit=2` (or legacy bare array).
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
