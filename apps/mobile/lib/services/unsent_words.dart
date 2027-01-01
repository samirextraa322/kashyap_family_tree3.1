import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where words typed and not sent yet are kept on this phone.
abstract class UnsentWordsStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureUnsentWordsStore implements UnsentWordsStore {
  static const _key = 'kashyap_unsent_words';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryUnsentWordsStore implements UnsentWordsStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> clear() async => value = null;
}

/// A post or comment being written, so leaving the page does not lose it. One
/// account only: it goes when somebody signs out, and another account never
/// reads it. A phone that cannot keep it still sends.
class UnsentWords {
  UnsentWords({required this.store, required this.server, required this.owner});

  final UnsentWordsStore store;
  final String server;
  final String? Function() owner;
  Future<void> _tail = Future<void>.value();

  /// The oldest go first beyond this many.
  static const _most = 20;

  Future<T?> _next<T>(
      Future<T?> Function(String account, Map<String, dynamic> kept) work) {
    final account = owner();
    if (account == null || account.isEmpty) return Future<T?>.value();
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

  /// Reading also removes what another account left here.
  Future<Map<String, dynamic>> _load(String account) async {
    final raw = await store.read();
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw) as Map;
      if (data['owner'] == account && data['server'] == server) {
        return Map<String, dynamic>.from(data['words'] as Map);
      }
    } catch (_) {
      // Damaged: removed below.
    }
    await store.clear();
    return {};
  }

  Future<Map<String, dynamic>?> read(String place) =>
      _next((_, kept) async => kept[place] is Map
          ? Map<String, dynamic>.from(kept[place] as Map)
          : null);

  Future<void> _save(String account, Map<String, dynamic> kept) async {
    while (kept.length > _most) {
      kept.remove(kept.keys.first);
    }
    if (kept.isEmpty) {
      await store.clear();
    } else {
      await store.write(
          jsonEncode({'owner': account, 'server': server, 'words': kept}));
    }
  }

  /// Null removes it.
  Future<void> write(String place, Map<String, dynamic>? words) =>
      _next<void>((account, kept) async {
        kept.remove(place);
        if (words != null) kept[place] = words;
        await _save(account, kept);
      });

  /// Removes what was sent from the stored draft only when the stored text
  /// still equals or starts with [sentText]. Reply target and linked question
  /// are removed only when they still match what was sent.
  Future<void> removeSent(
    String place, {
    required String sentText,
    String? replyKey,
    String? sentReplyId,
    String? sentQuestionId,
    Map<String, dynamic>? fallbackWhenAbsent,
  }) =>
      _next<void>((account, kept) async {
        final raw = kept[place];
        if (raw is! Map) {
          if (fallbackWhenAbsent == null) return;
          kept[place] = fallbackWhenAbsent;
        } else {
          if (sentText.trim().isEmpty) return;
          final current = Map<String, dynamic>.from(raw);
          final storedText = current['content'] is String
              ? current['content'] as String
              : '${current['content'] ?? ''}';
          if (!storedText.startsWith(sentText)) return;
          final remaining = storedText.substring(sentText.length);
          final storedReply = replyKey != null ? current[replyKey] : null;
          final storedReplyId = storedReply is Map
              ? storedReply['id']
              : (storedReply is String ? storedReply : null);
          final replyDiffers = replyKey != null &&
              storedReply != null &&
              storedReplyId != sentReplyId;
          final storedQuestion = current['questionId'];
          final questionDiffers =
              storedQuestion != null && storedQuestion != sentQuestionId;
          if (remaining.trim().isEmpty) {
            if (replyDiffers || questionDiffers) return;
            kept.remove(place);
          } else {
            final next = <String, dynamic>{'content': remaining};
            if (replyDiffers) next[replyKey] = storedReply;
            if (questionDiffers) next['questionId'] = storedQuestion;
            kept[place] = next;
          }
        }
        await _save(account, kept);
      });

  Future<void> clear() => _tail = _tail.then((_) async {
        try {
          await store.clear();
        } catch (_) {
          // Another account cannot open it either way.
        }
      });
}
