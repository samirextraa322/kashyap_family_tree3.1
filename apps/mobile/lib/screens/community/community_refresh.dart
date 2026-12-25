/// How the newest page of posts replaces what is on screen without a jump.
library;

DateTime? _at(Map post) => DateTime.tryParse('${post['createdAt']}');

/// Posts on screen that the server no longer shows. [more] tells that older
/// posts exist beyond this page; about those the page says nothing.
Set<String> postsNoLongerShown(Iterable<Map> shown, List<Map> fresh,
    {required bool more}) {
  final ids = {for (final post in fresh) post['id']};
  final oldest = more && fresh.isNotEmpty ? _at(fresh.last) : null;
  return {
    for (final post in shown)
      if (!ids.contains(post['id']) &&
          (!more ||
              (oldest != null && (_at(post)?.isAfter(oldest) ?? false))))
        '${post['id']}',
  };
}

bool hasNewPosts(Iterable<Map> shown, List<Map> fresh) {
  final ids = {for (final post in shown) post['id']};
  return fresh.any((post) => !ids.contains(post['id']));
}

/// The same posts in the same order, with new counts and words and without
/// any post the server did not send again.
List<T> refreshedInPlace<T extends Map>(List<T> shown, List<T> fresh) {
  final byId = {for (final post in fresh) post['id']: post};
  return [
    for (final post in shown)
      if (byId[post['id']] case final again?) again,
  ];
}
