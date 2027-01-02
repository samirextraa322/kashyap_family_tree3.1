import 'distant_join.dart';
import 'genealogy_api_service.dart';

class OpenReport {
  const OpenReport(this.kind, this.id, this.postId,
      {this.reviewId, this.eventId, this.reportedAt, this.reportCount = 1});
  final String kind, id;
  final String? postId;

  /// One of the open reports, and the event of an event or photo.
  final String? reviewId, eventId;

  /// The oldest open report, and how many there are.
  final String? reportedAt;
  final int reportCount;
  bool get onPhone => switch (kind) {
        'COMMENT' || 'POST' => postId != null,
        'EVENT' || 'EVENT_PHOTO' => reviewId != null && eventId != null,
        'CHAT_MESSAGE' => reviewId != null,
        _ => false,
      };
}

class OpenReports {
  const OpenReports({this.items = const [], this.total = 0});
  final List<OpenReport> items;
  final int total;
}

/// A server which does not have this, or does not give it to this account.
bool _notOffered(Object error) =>
    error is ApiRequestException &&
    const {400, 403, 404}.contains(error.statusCode);

// Optional reads must never take away the existing review cards or their count.
// With [orFail] a lost answer is said, so that it is not shown as none.
Future<OpenReports> loadOpenReports(GenealogyApiService api,
    {bool orFail = false}) async {
  try {
    // `phone=1`: this app decides events, photos and chat messages itself.
    final page = await api.requestJson('/me/open-reports?phone=1',
        boundAccountId: api.chatAccountId);
    if (page is! Map || page['items'] is! List || page['total'] is! int) {
      return const OpenReports();
    }
    return OpenReports(total: page['total'] as int, items: [
      for (final row in page['items'] as List)
        if (row is Map && row['id'] is String && row['kind'] is String)
          OpenReport(row['kind'] as String, row['id'] as String,
              row['postId'] as String?,
              reviewId:
                  row['reviewId'] is String ? row['reviewId'] as String : null,
              eventId: row['eventId'] is String ? row['eventId'] as String : null,
              reportedAt: row['reportedAt'] is String
                  ? row['reportedAt'] as String
                  : null,
              reportCount: row['reportCount'] is int
                  ? row['reportCount'] as int
                  : 1),
    ]);
  } catch (error) {
    if (orFail && !_notOffered(error)) rethrow;
    return const OpenReports();
  }
}

Future<List<DistantJoinRequestItem>> loadReviewSecondYes(
    GenealogyApiService api, String familyId,
    {bool orFail = false}) async {
  try {
    if (!(await api.capabilities()).familyDistantJoin) return const [];
    return (await loadPendingSecondYes(api))
        .where((item) => item.familyId == familyId).toList();
  } catch (error) {
    if (orFail && !_notOffered(error)) rethrow;
    return const [];
  }
}

int reviewWaitingCount(int requests, int codeJoins, int distant, int reports) =>
    requests + codeJoins + distant + reports;
