import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// The kinds of article, with the server's codes.
const articleCategories = <(String, String, String)>[
  ('STORY', 'कथा', 'Story'),
  ('HERITAGE', 'पुर्ख्यौली र परिवारको इतिहास', 'Roots, heritage and lineage'),
  ('FESTIVAL', 'चाडपर्व', 'Festival'),
  ('CEREMONY', 'संस्कार', 'Ceremony'),
  ('VILLAGE_HISTORY', 'गाउँ र परिवारको इतिहास', 'Village and family history'),
  ('PROVERB', 'उखान', 'Proverb'),
  ('CHILDREN_WORDS', 'बालबालिकाका लागि', 'For children'),
  ('RECIPE', 'खानेकुरा', 'Food'),
];

/// The words of an article as they are being written. Never the photo itself:
/// it is large, and the phone still has it.
class ArticleDraft {
  const ArticleDraft({
    this.titleNepali = '',
    this.contentNepali = '',
    this.titleEnglish = '',
    this.contentEnglish = '',
    this.category,
    this.source = '',
    this.photoAbout = '',
    this.photoBy = '',
    this.hadPhoto = false,
    this.slug,
  });

  final String titleNepali, contentNepali, titleEnglish, contentEnglish;
  final String source, photoAbout, photoBy;
  final String? category;
  final bool hadPhoto;

  /// Made once for a new article, so sending it twice adds it once.
  final String? slug;

  bool get isEmpty => [
        titleNepali, contentNepali, titleEnglish, contentEnglish, source,
        photoAbout, photoBy, //
      ].every((words) => words.trim().isEmpty);

  Map<String, dynamic> toJson() => {
        'titleNepali': titleNepali,
        'contentNepali': contentNepali,
        'titleEnglish': titleEnglish,
        'contentEnglish': contentEnglish,
        'category': category,
        'source': source,
        'photoAbout': photoAbout,
        'photoBy': photoBy,
        'hadPhoto': hadPhoto,
        'slug': slug,
      };

  static ArticleDraft? tryParse(Object? raw) {
    if (raw is! Map) return null;
    String words(String key) => raw[key] is String ? raw[key] as String : '';
    return ArticleDraft(
      titleNepali: words('titleNepali'),
      contentNepali: words('contentNepali'),
      titleEnglish: words('titleEnglish'),
      contentEnglish: words('contentEnglish'),
      category: articleCategories.any((c) => c.$1 == raw['category'])
          ? raw['category'] as String
          : null,
      source: words('source'),
      photoAbout: words('photoAbout'),
      photoBy: words('photoBy'),
      hadPhoto: raw['hadPhoto'] == true,
      slug: raw['slug'] is String ? raw['slug'] as String : null,
    );
  }
}

/// An article of this writer that nobody else can read yet.
class MyArticle {
  const MyArticle({
    required this.id,
    required this.version,
    required this.sentBack,
    required this.words,
    this.note,
    this.pictureId,
    this.toldBy,
    this.keywords = const [],
  });

  final String id;
  final int version;
  final bool sentBack;
  final ArticleDraft words;
  final String? note, pictureId, toldBy;
  final List<String> keywords;

  static MyArticle? tryParse(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['version'] is! int) {
      return null;
    }
    String? words(String key) {
      final value = raw[key];
      return value is String && value.trim().isNotEmpty ? value : null;
    }

    return MyArticle(
      id: raw['id'] as String,
      version: raw['version'] as int,
      sentBack: raw['state'] == 'SENT_BACK',
      note: words('note'),
      pictureId: words('picture_asset_id'),
      toldBy: words('told_by'),
      keywords: raw['keywords'] is List
          ? (raw['keywords'] as List).whereType<String>().toList()
          : const [],
      words: ArticleDraft(
        titleNepali: words('title_nepali') ?? '',
        contentNepali: words('content_nepali') ?? '',
        titleEnglish: words('title_english') ?? '',
        contentEnglish: words('content_english') ?? '',
        category: words('category'),
        source: words('provenance') ?? '',
        photoAbout: words('picture_description') ?? '',
        photoBy: words('picture_credit') ?? '',
      ),
    );
  }
}

Future<List<MyArticle>> fetchMyArticles(GenealogyApiService api) async {
  final raw = await api.requestJson('/cultural/content/mine');
  return raw is Map && raw['items'] is List
      ? (raw['items'] as List)
          .map(MyArticle.tryParse)
          .whereType<MyArticle>()
          .toList()
      : const [];
}

Future<String> uploadArticlePhoto(GenealogyApiService api,
    {required String uploadId,
    required String mimeType,
    required String dataBase64}) async {
  final raw = await api.requestJson('/cultural/content/pictures',
      method: 'POST',
      data: {
        'clientUploadId': uploadId,
        'mimeType': mimeType,
        'dataBase64': dataBase64,
      });
  if (raw is! Map || raw['assetId'] is! String) {
    throw const FormatException('Unexpected answer');
  }
  return raw['assetId'] as String;
}

/// Saves the article and sends it for a check in one step. When the answer to
/// an earlier try was lost, the server already has it and that counts as sent.
Future<void> sendArticle(GenealogyApiService api, ArticleDraft words,
    {MyArticle? old, String? pictureId}) async {
  final body = {
    'titleNepali': words.titleNepali.trim(),
    'contentNepali': words.contentNepali.trim(),
    'titleEnglish': words.titleEnglish.trim(),
    'contentEnglish': words.contentEnglish.trim(),
    'category': words.category,
    'provenance': words.source.trim(),
    if (old != null) 'keywords': old.keywords,
    if (old?.toldBy != null) 'toldBy': old!.toldBy,
    if (pictureId != null) ...{
      'pictureAssetId': pictureId,
      'pictureDescription': words.photoAbout.trim(),
      'pictureCredit': words.photoBy.trim(),
    },
    'send': true,
  };
  try {
    if (old == null) {
      await api.requestJson('/cultural/content/documents',
          method: 'POST', data: {'slug': words.slug, ...body});
    } else {
      await api.requestJson('/cultural/content/documents/${old.id}/revisions',
          method: 'POST', data: {'version': old.version, ...body});
    }
  } catch (error) {
    if (failureStatus(error) != 409) rethrow;
    if (old == null) return;
    final now = (await fetchMyArticles(api)).where((a) => a.id == old.id);
    if (now.isEmpty || now.first.sentBack) rethrow;
  }
}

abstract class ArticleDraftStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureArticleDraftStore implements ArticleDraftStore {
  static const _key = 'kashyap_article_drafts_v1';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryArticleDraftStore implements ArticleDraftStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> clear() async => value = null;
}

/// Unsent words, kept on this phone for one account. They outlive the hourly
/// sign-in of an editor, and go when somebody signs out or another person
/// signs in. A phone that cannot keep them still sends articles.
class ArticleDrafts {
  ArticleDrafts({required this.store, required this.server, required this.owner});

  final ArticleDraftStore store;
  final String server;
  final String? Function() owner;
  Future<void> _tail = Future<void>.value();

  Future<T?> _locked<T>(Future<T?> Function(String owner, Map<String, dynamic>) work) {
    final account = owner();
    if (account == null || account.isEmpty) return Future<T?>.value(null);
    final pending = _tail.then<T?>((_) async {
      try {
        if (owner() != account) return null;
        return await work(account, await _load(account));
      } catch (_) {
        return null;
      }
    });
    _tail = pending.then<void>((_) {});
    return pending;
  }

  Future<Map<String, dynamic>> _load(String account) async {
    final raw = await store.read();
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw) as Map;
      if (data['owner'] == account && data['server'] == server) {
        return Map<String, dynamic>.from(data['drafts'] as Map);
      }
    } catch (_) {
      // Damaged: removed below.
    }
    await store.clear();
    return {};
  }

  /// [article] is the id of one that was sent back, or null for a new one.
  Future<ArticleDraft?> get(String? article) => _locked(
      (_, drafts) async => ArticleDraft.tryParse(drafts[article ?? 'new']));

  /// Null removes the words.
  Future<void> put(String? article, ArticleDraft? draft) =>
      _locked<void>((account, drafts) async {
        if (draft == null) {
          drafts.remove(article ?? 'new');
        } else {
          drafts[article ?? 'new'] = draft.toJson();
        }
        await store.write(jsonEncode(
            {'owner': account, 'server': server, 'drafts': drafts}));
      });

  Future<void> clear() => _tail = _tail.then((_) async {
        try {
          await store.clear();
        } catch (_) {
          // Another account cannot open it either way.
        }
      });
}
