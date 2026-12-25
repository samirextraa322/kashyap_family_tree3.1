import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where "Add my close family" keeps what was typed until it is sent.
abstract class FamilyDraftStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureFamilyDraftStore implements FamilyDraftStore {
  static const _key = 'kashyap_family_draft';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryFamilyDraftStore implements FamilyDraftStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> clear() async => value = null;
}

/// The draft of one account on this phone. It goes when somebody signs out, and
/// another account never reads it. A phone that cannot keep it still sends.
class FamilyDraft {
  FamilyDraft(
      {required this.store, required this.server, required this.owner});

  final FamilyDraftStore store;
  final String server;
  final String? Function() owner;
  Future<void> _tail = Future<void>.value();

  Future<T?> _next<T>(Future<T?> Function(String account) work) {
    final account = owner();
    if (account == null || account.isEmpty) return Future<T?>.value();
    final pending = _tail.then<T?>((_) async {
      try {
        return owner() == account ? await work(account) : null;
      } catch (_) {
        return null;
      }
    });
    _tail = pending.then<void>((_) {});
    return pending;
  }

  /// Reading also removes what another account left here.
  Future<Map<String, dynamic>?> read() => _next((account) async {
        final raw = await store.read();
        if (raw == null) return null;
        try {
          final kept = jsonDecode(raw) as Map;
          if (kept['owner'] == account && kept['server'] == server) {
            return Map<String, dynamic>.from(kept['draft'] as Map);
          }
        } catch (_) {
          // Damaged: removed below.
        }
        await store.clear();
        return null;
      });

  /// Null removes it.
  Future<void> write(Map<String, dynamic>? draft) =>
      _next<void>((account) async {
        if (draft == null) {
          await store.clear();
        } else {
          await store.write(jsonEncode(
              {'owner': account, 'server': server, 'draft': draft}));
        }
      });

  Future<void> clear() => _tail = _tail.then((_) async {
        try {
          await store.clear();
        } catch (_) {
          // Another account cannot open it either way.
        }
      });
}
