import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The secret part of an invitation link inside [text], so that pasting a
/// relative's whole message works. Null when there is no link.
String? joinTokenIn(String? text) => RegExp(
        r'(?:https://[^\s#/]+|kashyapfamily:/)/join/?#([A-Za-z0-9_-]{43})(?![A-Za-z0-9_-])')
    .firstMatch(text ?? '')
    ?.group(1);

abstract class JoinInvitationStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureJoinInvitationStore implements JoinInvitationStore {
  static const _key = 'kashyap_join_invitation';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryJoinInvitationStore implements JoinInvitationStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> clear() async => value = null;
}

/// The invitation link this phone was opened with. Kept in secure storage
/// through signing up and restarts, until it is used, refused, 7 days old, or
/// the member signs out. Never logged and never sent anywhere but the server.
class JoinInvitation extends ChangeNotifier {
  JoinInvitation(this._store, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  static const keepFor = Duration(days: 7);
  static const channel = MethodChannel('kashyap/join');

  final JoinInvitationStore _store;
  final DateTime Function() _now;
  String? _token;
  DateTime? _savedAt;
  bool _closed = false;

  /// Counts the links received, so each is offered on screen once.
  int get serial => _serial;
  int _serial = 0;

  String? get token {
    final at = _savedAt;
    if (at == null || _now().difference(at) >= keepFor) return null;
    return _token;
  }

  /// Reads the kept link, then listens for links the phone opens.
  Future<void> start() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'link') accept(call.arguments as String?);
    });
    await restore();
    try {
      accept(await channel.invokeMethod<String>('takeLink'));
    } catch (_) {
      // This phone has no link channel; a link can still be pasted.
    }
  }

  Future<void> restore() async {
    try {
      final raw = await _store.read();
      if (raw == null || _token != null) return;
      final saved = jsonDecode(raw);
      final at = DateTime.tryParse('${saved['savedAt']}');
      final token = saved['token'];
      if (at == null ||
          token is! String ||
          _now().difference(at) >= keepFor) {
        await _store.clear();
        return;
      }
      _set(token, at);
    } catch (_) {
      // Without the kept copy, the link can be opened again.
    }
  }

  /// True when [text] holds an invitation link, which is now kept.
  bool accept(String? text) {
    final token = joinTokenIn(text);
    if (token == null) return false;
    final at = _now();
    _set(token, at);
    unawaited(_store
        .write(jsonEncode({'token': token, 'savedAt': at.toIso8601String()}))
        .catchError((Object _) {}));
    return true;
  }

  Future<void> forget() async {
    _token = null;
    _savedAt = null;
    if (!_closed) notifyListeners();
    try {
      await _store.clear();
    } catch (_) {
      // The server refuses a used link anyway.
    }
  }

  void _set(String token, DateTime at) {
    if (_closed) return;
    _token = token;
    _savedAt = at;
    _serial++;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
