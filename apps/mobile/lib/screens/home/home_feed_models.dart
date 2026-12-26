import '../../services/elder_answers.dart';
import '../../services/family_dates.dart';
import '../../services/relative_invitations.dart';
import '../link_requests_screen.dart';

/// Day bucket used to group Home feed entries in Nepal time.
enum HomeDayBucket { today, yesterday, thisWeek, older }

/// Kind of item shown inside the Home "Family news" feed.
enum HomeFeedItemKind {
  post,
  newEvent,
  notice,
  noticeGroup,
  confirmedLink,
  confirmedLinkGroup,
  treeGap,
  culture,
  elderQuestion,
}

/// One waiting action shown in the fixed "Needs your reply" block at the top.
enum NeedsReplyKind { eventInvite, proxyInvite, linkRequest, joinReply, addition }

class NeedsReplyItem {
  const NeedsReplyItem({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle,
    this.event,
    this.proxyPersonId,
    this.linkRequest,
    this.joinReply,
    this.isCloseFamily = false,
  });

  final String id;
  final NeedsReplyKind kind;
  final String title;
  final String? subtitle;
  final FamilyDateItem? event;
  final String? proxyPersonId;
  final LinkRequest? linkRequest;

  /// Someone opened the member's invitation and waits for a yes or no.
  final JoinReply? joinReply;
  final bool isCloseFamily;

  String get keyId => '${kind.name}:$id';
}

/// One published cultural article returned by `/cultural/content/published`.
class CultureArticle {
  const CultureArticle({
    required this.id,
    required this.titleNepali,
    this.titleEnglish,
    required this.contentNepali,
    this.contentEnglish,
    required this.provenance,
    this.publishedAt,
    this.prepared = false,
    this.version = 1,
    this.hasPicture = false,
    this.pictureDescription,
    this.pictureCredit,
  });

  final String id;
  final String titleNepali;
  final String? titleEnglish;
  final String contentNepali;
  final String? contentEnglish;
  final String provenance;
  final DateTime? publishedAt;

  /// One of the short articles that came with the app: the day it was loaded
  /// says nothing, so no date is shown.
  final bool prepared;

  /// Which published wording this is; a new picture comes with a new one.
  final int version;
  final bool hasPicture;
  final String? pictureDescription, pictureCredit;

  String title({required bool nepali}) {
    final en = titleEnglish?.trim() ?? '';
    return !nepali && en.isNotEmpty ? en : titleNepali;
  }

  String content({required bool nepali}) {
    final en = contentEnglish?.trim() ?? '';
    return !nepali && en.isNotEmpty ? en : contentNepali;
  }

  /// Estimated reading time in minutes (at least 1 minute).
  int readMinutes({required bool nepali}) {
    final words = content(nepali: nepali)
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;
    final mins = (words / 180).ceil();
    return mins < 1 ? 1 : mins;
  }
}

/// A relative who joined the app this week, from `/chat/newly-joined`.
class NewlyJoinedRelative {
  const NewlyJoinedRelative({
    required this.personId,
    required this.nameNepali,
    required this.nameEnglish,
    required this.canMessage,
    this.photoVersion,
  });

  final String personId;
  final String? nameNepali, nameEnglish, photoVersion;

  /// The server would open a private chat with them.
  final bool canMessage;

  String get promptId => 'joined:$personId';

  String name(bool nepali) =>
      (nepali ? nameNepali : nameEnglish) ?? nameEnglish ?? nameNepali ?? '';

  static List<NewlyJoinedRelative> parse(Object? raw) {
    final items = raw is Map ? raw['items'] : null;
    return [
      if (items is List)
        for (final item in items.whereType<Map>())
          if (item['personId'] is String)
            NewlyJoinedRelative(
              personId: item['personId'] as String,
              nameNepali: (item['nameNepali'] ?? item['name']) as String?,
              nameEnglish: (item['nameEnglish'] ?? item['name']) as String?,
              photoVersion: item['photoVersion'] as String?,
              canMessage: item['canMessage'] == true,
            ),
    ].where((relative) => relative.name(true).isNotEmpty).toList();
  }
}

/// One family notice broadcast returned by `/notifications/broadcasts`.
class HomeNotice {
  const HomeNotice({
    required this.id,
    required this.title,
    this.body,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String? body;
  final DateTime? createdAt;
}

/// A prompt asking who someone's parents were when missing from the tree.
class TreeGapPrompt {
  const TreeGapPrompt({
    required this.gapId,
    required this.personId,
    required this.nameEnglish,
    required this.nameNepali,
  });

  final String gapId;
  final String personId;
  final String nameEnglish;
  final String nameNepali;

  String displayName({required bool nepali}) {
    final en = nameEnglish.trim();
    final ne = nameNepali.trim();
    if (nepali) return ne.isNotEmpty ? ne : en;
    return en.isNotEmpty ? en : ne;
  }
}

/// A confirmed parent/child link derived from `/genealogy/link-requests`.
class ConfirmedLinkItem {
  const ConfirmedLinkItem({
    required this.id,
    required this.linkRequest,
    required this.otherNameEnglish,
    required this.otherNameNepali,
    required this.confirmedAt,
    required this.isCloseFamily,
  });

  final String id;
  final LinkRequest linkRequest;
  final String otherNameEnglish;
  final String otherNameNepali;
  final DateTime? confirmedAt;
  final bool isCloseFamily;

  String displayName({required bool nepali}) {
    final en = otherNameEnglish.trim();
    final ne = otherNameNepali.trim();
    if (nepali) return ne.isNotEmpty ? ne : en;
    return en.isNotEmpty ? en : ne;
  }
}

/// One rendered entry in the mixed Home feed.
class HomeFeedItem {
  const HomeFeedItem({
    required this.id,
    required this.kind,
    required this.timestamp,
    this.isCloseFamily = false,
    this.post,
    this.event,
    this.notice,
    this.notices,
    this.confirmedLink,
    this.confirmedLinks,
    this.treeGap,
    this.cultureArticle,
    this.elderQuestionId,
    this.elderQuestionEn,
    this.elderQuestionNe,
    this.elderPersonId,
    this.elderPersonName,
    this.elderChoices,
  });

  final String id;
  final HomeFeedItemKind kind;
  final DateTime? timestamp;
  final bool isCloseFamily;
  final Map<String, dynamic>? post;
  final FamilyDateItem? event;
  final HomeNotice? notice;
  final List<HomeNotice>? notices;
  final ConfirmedLinkItem? confirmedLink;
  final List<ConfirmedLinkItem>? confirmedLinks;
  final TreeGapPrompt? treeGap;
  final CultureArticle? cultureArticle;
  final String? elderQuestionId;
  final String? elderQuestionEn;
  final String? elderQuestionNe;
  final String? elderPersonId;
  final String? elderPersonName;
  final ElderChoices? elderChoices;

  /// The eldest is asked for a story instead of being sent to someone younger.
  bool get tellsStory => elderChoices?.eldest ?? false;

  /// No older relative can be messaged, so it is asked at home.
  bool get asksAtHome =>
      !tellsStory && elderPersonId == null && elder == null;

  /// Who the question goes to; null when there is nobody to name.
  ElderChoice? get elder => elderChoices?.elders.firstOrNull;

  /// Culture and elder question items obey the anti-bunching / 1-per-4 rule.
  bool get isExtra =>
      kind == HomeFeedItemKind.culture ||
      kind == HomeFeedItemKind.elderQuestion;

  bool get isFamilyItem => !isExtra && kind != HomeFeedItemKind.treeGap;

  String get keyId => '${kind.name}:$id';
}

/// One day heading and its items.
class HomeDayGroup {
  const HomeDayGroup({
    required this.bucket,
    required this.nepalDateYmd,
    required this.items,
  });

  final HomeDayBucket bucket;
  final String nepalDateYmd;
  final List<HomeFeedItem> items;
}

/// Result of running the feed builder for the current data snapshot.
class BuiltHomeFeed {
  const BuiltHomeFeed({
    required this.thisWeekGroups,
    required this.olderGroups,
    required this.nothingHappening,
  });

  final List<HomeDayGroup> thisWeekGroups;
  final List<HomeDayGroup> olderGroups;
  final bool nothingHappening;

  List<HomeFeedItem> get allThisWeekItems => [
        for (final group in thisWeekGroups) ...group.items,
      ];

  List<HomeFeedItem> get allOlderItems => [
        for (final group in olderGroups) ...group.items,
      ];

  bool get isEmpty => thisWeekGroups.isEmpty && olderGroups.isEmpty;
}
