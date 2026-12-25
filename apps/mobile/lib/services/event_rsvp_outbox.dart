import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class EventRsvpOutboxStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureEventRsvpOutboxStore implements EventRsvpOutboxStore {
  static const _key = 'kashyap_event_rsvp_outbox_v1';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryEventRsvpOutboxStore implements EventRsvpOutboxStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> clear() async => value = null;
}

class EventRsvpSendFailure implements Exception {
  const EventRsvpSendFailure(this.status, {this.errorCode});
  final int status;
  final String? errorCode;
}

class QueuedEventRsvp {
  const QueuedEventRsvp({
    required this.eventId,
    required this.response,
    required this.createdAt,
    this.seenVersion,
    this.partySize,
    this.clearPartySize = false,
    this.onBehalfOfPersonId,
    this.state = 'pending',
    this.reasonCode,
    this.attempts = 0,
    this.nextAttemptAt = 0,
  });

  final String eventId;
  final String response;
  final int? seenVersion;
  final int? partySize;
  final bool clearPartySize;
  final String? onBehalfOfPersonId;
  final int createdAt;

  /// `'pending'` = will be sent when signal returns.
  /// `'needs_confirm'` = event changed/cancelled/over; ask the member again.
  final String state;
  final String? reasonCode;
  final int attempts;
  final int nextAttemptAt;

  String get key => '$eventId|${onBehalfOfPersonId ?? ''}';
  bool get isPending => state == 'pending';
  bool get needsConfirm => state == 'needs_confirm';

  Map<String, dynamic> toJson() => {
        'eventId': eventId,
        'response': response,
        'createdAt': createdAt,
        if (seenVersion != null) 'seenVersion': seenVersion,
        if (partySize != null) 'partySize': partySize,
        if (clearPartySize) 'clearPartySize': true,
        if (onBehalfOfPersonId != null)
          'onBehalfOfPersonId': onBehalfOfPersonId,
        'state': state,
        if (reasonCode != null) 'reasonCode': reasonCode,
        'attempts': attempts,
        'nextAttemptAt': nextAttemptAt,
      };

  static QueuedEventRsvp? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final eventId = raw['eventId'];
    final response = raw['response'];
    final createdAt = raw['createdAt'];
    final state = raw['state'];
    if (eventId is! String ||
        eventId.isEmpty ||
        !const {'GOING', 'MAYBE', 'DECLINED'}.contains(response) ||
        createdAt is! int ||
        !const {'pending', 'needs_confirm'}.contains(state)) {
      return null;
    }
    return QueuedEventRsvp(
      eventId: eventId,
      response: response as String,
      createdAt: createdAt,
      seenVersion: raw['seenVersion'] is int ? raw['seenVersion'] as int : null,
      partySize: raw['partySize'] is int ? raw['partySize'] as int : null,
      clearPartySize: raw['clearPartySize'] == true,
      onBehalfOfPersonId: raw['onBehalfOfPersonId'] is String
          ? raw['onBehalfOfPersonId'] as String
          : null,
      state: state as String,
      reasonCode: raw['reasonCode'] is String ? raw['reasonCode'] as String : null,
      attempts: raw['attempts'] is int ? raw['attempts'] as int : 0,
      nextAttemptAt:
          raw['nextAttemptAt'] is int ? raw['nextAttemptAt'] as int : 0,
    );
  }

  QueuedEventRsvp markNeedsConfirm(String? code) => QueuedEventRsvp(
        eventId: eventId,
        response: response,
        createdAt: createdAt,
        seenVersion: seenVersion,
        partySize: partySize,
        clearPartySize: clearPartySize,
        onBehalfOfPersonId: onBehalfOfPersonId,
        state: 'needs_confirm',
        reasonCode: code ?? 'EVENT_CHANGED',
        attempts: attempts,
        nextAttemptAt: nextAttemptAt,
      );

  QueuedEventRsvp failedAttempt(int nextAttempts, int nextAt) =>
      QueuedEventRsvp(
        eventId: eventId,
        response: response,
        createdAt: createdAt,
        seenVersion: seenVersion,
        partySize: partySize,
        clearPartySize: clearPartySize,
        onBehalfOfPersonId: onBehalfOfPersonId,
        state: 'pending',
        attempts: nextAttempts,
        nextAttemptAt: nextAt,
      );
}

/// Keeps event answers given without signal, bound to one account and server.
/// Never sends an answer over a changed/cancelled event: on 409 it asks again.
class EventRsvpOutbox {
  EventRsvpOutbox({
    required this.store,
    required this.server,
    required this.currentOwner,
    required this.send,
    required this.onForbidden,
    int Function()? now,
  }) : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const int maxItems = 50;

  final EventRsvpOutboxStore store;
  final String server;
  final String? Function() currentOwner;
  final Future<void> Function(QueuedEventRsvp item, String owner) send;
  final Future<void> Function(String eventId) onForbidden;
  final int Function() now;

  final _changes = StreamController<void>.broadcast();
  final Map<String, QueuedEventRsvp> _memory = {};
  String? _loadedOwner;
  int _generation = 0;
  Future<void> _tail = Future<void>.value();
  Future<void>? _pumping;
  Timer? _timer;
  bool _auto = false;
  bool _disposed = false;

  Stream<void> get changes => _changes.stream;

  void _notify() {
    if (!_disposed) _changes.add(null);
  }

  Future<T> _locked<T>(Future<T> Function(String owner, int gen) work) {
    final owner = currentOwner();
    final gen = _generation;
    if (owner == null || owner.isEmpty) {
      throw StateError('Sign in to keep event answers');
    }
    final pending = _tail.then((_) async {
      if (gen != _generation || currentOwner() != owner) {
        throw StateError('Session changed');
      }
      await _load(owner);
      if (gen != _generation || currentOwner() != owner) {
        throw StateError('Session changed');
      }
      return work(owner, gen);
    });
    _tail = pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return pending;
  }

  Future<void> _load(String owner) async {
    if (_loadedOwner == owner) return;
    _memory.clear();
    final raw = await store.read();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map ||
            decoded['version'] != 1 ||
            decoded['server'] != server ||
            decoded['owner'] != owner ||
            decoded['items'] is! List) {
          throw const FormatException('Foreign event RSVP outbox');
        }
        for (final entry in decoded['items'] as List) {
          final parsed = QueuedEventRsvp.tryParse(entry);
          if (parsed != null) _memory[parsed.key] = parsed;
        }
      } catch (_) {
        _memory.clear();
        await store.clear();
      }
    }
    _loadedOwner = owner;
  }

  Future<void> _save(String owner, int gen) async {
    if (gen != _generation || currentOwner() != owner) {
      throw StateError('Session changed');
    }
    final payload = jsonEncode({
      'version': 1,
      'server': server,
      'owner': owner,
      'items': [for (final item in _memory.values) item.toJson()],
    });
    await store.write(payload);
  }

  /// Synchronously peeks the latest cached entry for the current owner.
  QueuedEventRsvp? peek(String eventId, {String? onBehalfOfPersonId}) {
    final owner = currentOwner();
    if (owner == null || owner != _loadedOwner) return null;
    return _memory['$eventId|${onBehalfOfPersonId ?? ''}'];
  }

  Future<List<QueuedEventRsvp>> list() => _locked((owner, gen) async {
        return List<QueuedEventRsvp>.unmodifiable(_memory.values);
      });

  Future<QueuedEventRsvp?> forEvent(String eventId,
      {String? onBehalfOfPersonId}) async {
    if (currentOwner() == null) return null;
    try {
      return await _locked((owner, gen) async {
        return _memory['$eventId|${onBehalfOfPersonId ?? ''}'];
      });
    } catch (_) {
      return null;
    }
  }

  Future<QueuedEventRsvp> enqueue({
    required String eventId,
    required String response,
    int? seenVersion,
    int? partySize,
    bool clearPartySize = false,
    String? onBehalfOfPersonId,
  }) =>
      _locked((owner, gen) async {
        if (!const {'GOING', 'MAYBE', 'DECLINED'}.contains(response)) {
          throw ArgumentError('Invalid RSVP response');
        }
        final item = QueuedEventRsvp(
          eventId: eventId,
          response: response,
          seenVersion: seenVersion,
          partySize: partySize,
          clearPartySize: clearPartySize,
          onBehalfOfPersonId: onBehalfOfPersonId,
          createdAt: now(),
        );
        if (_memory.length >= maxItems && !_memory.containsKey(item.key)) {
          final oldest = _memory.values
              .reduce((a, b) => a.createdAt <= b.createdAt ? a : b);
          _memory.remove(oldest.key);
        }
        _memory[item.key] = item;
        await _save(owner, gen);
        _notify();
        start();
        return item;
      });

  Future<void> discard(String eventId, {String? onBehalfOfPersonId}) async {
    if (currentOwner() == null) return;
    try {
      await _locked<void>((owner, gen) async {
        if (_memory.remove('$eventId|${onBehalfOfPersonId ?? ''}') != null) {
          await _save(owner, gen);
          _notify();
        }
      });
    } catch (_) {}
  }

  Future<void> clear() {
    _generation++;
    stop();
    _memory.clear();
    _loadedOwner = null;
    final pending = _tail.then((_) async {
      try {
        await store.clear();
      } catch (_) {}
      _notify();
    });
    _tail = pending;
    return pending;
  }

  /// Called when the app opens or comes back: sends what still waits, also
  /// from before the app was closed, and keeps trying while something is left.
  Future<void> resume() async {
    await pump(ignoreBackoff: true);
    if (_memory.values.any((item) => item.isPending)) start();
  }

  void start() {
    if (_disposed || _auto) return;
    _auto = true;
    _scheduleTick(const Duration(seconds: 5));
  }

  void stop() {
    _auto = false;
    _timer?.cancel();
    _timer = null;
  }

  void _scheduleTick(Duration delay) {
    _timer?.cancel();
    if (!_auto || _disposed) return;
    _timer = Timer(delay, () {
      if (!_auto || _disposed) return;
      unawaited(pump().whenComplete(() {
        if (_auto && !_disposed && _memory.values.any((e) => e.isPending)) {
          _scheduleTick(const Duration(seconds: 15));
        } else {
          _auto = false;
        }
      }));
    });
  }

  Future<void> pump({bool ignoreBackoff = false}) {
    if (_pumping != null) return _pumping!;
    final owner = currentOwner();
    if (owner == null || owner.isEmpty) return Future<void>.value();
    final pending = _drain(ignoreBackoff: ignoreBackoff);
    _pumping = pending;
    return pending.whenComplete(() => _pumping = null);
  }

  Future<void> _drain({required bool ignoreBackoff}) async {
    final owner = currentOwner();
    final gen = _generation;
    if (owner == null || owner.isEmpty) return;
    List<QueuedEventRsvp> items;
    try {
      items = await _locked((o, g) async => _memory.values
          .where((i) =>
              i.isPending && (ignoreBackoff || i.nextAttemptAt <= now()))
          .toList());
    } catch (_) {
      return;
    }
    for (final item in items) {
      if (_disposed || gen != _generation || currentOwner() != owner) return;
      try {
        await send(item, owner);
        if (_disposed || gen != _generation || currentOwner() != owner) return;
        await _locked<void>((o, g) async {
          if (_memory[item.key]?.createdAt == item.createdAt) {
            _memory.remove(item.key);
            await _save(o, g);
            _notify();
          }
        });
      } on EventRsvpSendFailure catch (e) {
        if (_disposed || gen != _generation || currentOwner() != owner) return;
        if (e.status == 409) {
          await _locked<void>((o, g) async {
            if (_memory[item.key]?.createdAt == item.createdAt) {
              _memory[item.key] = item.markNeedsConfirm(e.errorCode);
              await _save(o, g);
              _notify();
            }
          });
        } else if (e.status == 403 || e.status == 404) {
          await _locked<void>((o, g) async {
            if (_memory[item.key]?.createdAt == item.createdAt) {
              _memory.remove(item.key);
              await _save(o, g);
              _notify();
            }
          });
          unawaited(onForbidden(item.eventId));
        } else {
          await _backoff(item, owner, gen);
        }
      } catch (_) {
        if (_disposed || gen != _generation || currentOwner() != owner) return;
        await _backoff(item, owner, gen);
      }
    }
  }

  Future<void> _backoff(QueuedEventRsvp item, String owner, int gen) async {
    try {
      await _locked<void>((o, g) async {
        final current = _memory[item.key];
        if (current != null && current.createdAt == item.createdAt) {
          final attempts = min(100, current.attempts + 1);
          final delaySeconds = min(60, 5 * (1 << min(4, current.attempts)));
          _memory[item.key] = current.failedAttempt(
              attempts, now() + delaySeconds * 1000);
          await _save(o, g);
          _notify();
        }
      });
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _generation++;
    stop();
    unawaited(_changes.close());
  }
}
