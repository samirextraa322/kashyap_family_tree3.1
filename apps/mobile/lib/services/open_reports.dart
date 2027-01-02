import 'distant_join.dart';
import 'genealogy_api_service.dart';

class OpenReport {
  const OpenReport(this.kind, this.id, this.postId,
      {this.reportedAt, this.reportCount = 1});
  final String kind, id;
  final String? postId;

  /// The oldest open report, and how many there are.
  final String? reportedAt;
  final int reportCount;
  bool get onPhone => (kind == 'COMMENT' || kind == 'POST') && postId != null;
}

class OpenReports {
  const OpenReports({this.items = const [], this.total = 0});
  final List<OpenReport> items;
  final int total;
}

// Optional reads must never take away the existing review cards or their count.
Future<OpenReports> loadOpenReports(GenealogyApiService api) async {
  try {
    final page = await api.requestJson('/me/open-reports',
        boundAccountId: api.chatAccountId);
    if (page is! Map || page['items'] is! List || page['total'] is! int) {
      return const OpenReports();
    }
    return OpenReports(total: page['total'] as int, items: [
      for (final row in page['items'] as List)
        if (row is Map && row['id'] is String && row['kind'] is String)
          OpenReport(row['kind'] as String, row['id'] as String,
              row['postId'] as String?,
              reportedAt: row['reportedAt'] is String
                  ? row['reportedAt'] as String
                  : null,
              reportCount: row['reportCount'] is int
                  ? row['reportCount'] as int
                  : 1),
    ]);
  } catch (_) {
    return const OpenReports();
  }
}

Future<List<DistantJoinRequestItem>> loadReviewSecondYes(
    GenealogyApiService api, String familyId) async {
  try {
    if (!(await api.capabilities()).familyDistantJoin) return const [];
    return (await loadPendingSecondYes(api))
        .where((item) => item.familyId == familyId).toList();
  } catch (_) {
    return const [];
  }
}

int reviewWaitingCount(int requests, int codeJoins, int distant, int reports) =>
    requests + codeJoins + distant + reports;
