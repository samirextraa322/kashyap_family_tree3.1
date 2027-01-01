import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// One bounded wait, including pauses between safe gateway retries.
/// Writes replay only when the gateway proves they never reached the server.
class ServerWait {
  static const limit = Duration(seconds: 80);
  static const pause = Duration(seconds: 3);
  final fuller = ValueNotifier<bool>(false);
  final Set<Object> _fullRequests = {};
  final slow = ValueNotifier<bool>(false);
  final Set<Object> _slowRequests = {};
  final Set<VoidCallback> _cancel = {};
  bool _disposed = false;

  Future<http.Response> run(Future<http.Response> Function() send,
      {bool replay = false, bool replayUnreceived = false, Duration timeout = limit}) async {
    if (_disposed) throw StateError('Request wait ended');
    final key = Object();
    final result = Completer<http.Response>();
    Timer? retry;
    final deadline = Timer(timeout, () {
      if (!result.isCompleted) {
        result.completeError(TimeoutException('Request wait ended', timeout));
      }
    });
    final notice = Timer(const Duration(seconds: 6), () {
      if (!_disposed && !result.isCompleted) {
        _slowRequests.add(key);
        slow.value = true;
      }
    });
    final fullNotice = Timer(const Duration(seconds: 15), () {
      if (!_disposed && !result.isCompleted) {
        _fullRequests.add(key);
        fuller.value = true;
      }
    });
    void cancel() {
      deadline.cancel();
      notice.cancel();
      fullNotice.cancel();
      retry?.cancel();
      if (!result.isCompleted) result.completeError(StateError('Request wait ended'));
    }
    _cancel.add(cancel);

    Future<void> attempt() async {
      if (result.isCompleted) return;
      try {
        final response = await send();
        if (result.isCompleted) return;
        if (!(replay && _stillWaking(response)) &&
            !(replayUnreceived && _neverReceived(response))) {
          result.complete(response);
          return;
        }
      } catch (error, stack) {
        if (result.isCompleted) return;
        // Connection loss is offline, not evidence of a sleeping server.
        result.completeError(error, stack);
        return;
      }
      if (!result.isCompleted) {
        retry = Timer(pause, () => unawaited(attempt()));
      }
    }

    unawaited(attempt());
    try {
      return await result.future;
    } finally {
      deadline.cancel();
      notice.cancel();
      fullNotice.cancel();
      retry?.cancel();
      _cancel.remove(cancel);
      _fullRequests.remove(key);
      if (!_disposed) fuller.value = _fullRequests.isNotEmpty;
      _slowRequests.remove(key);
      if (!_disposed) slow.value = _slowRequests.isNotEmpty;
    }
  }

  /// The hosting company's own page while it starts our server. A 503 that our
  /// server sends itself is data, a real answer, and is shown at once.
  static bool _stillWaking(http.Response response) =>
      const {502, 503, 504}.contains(response.statusCode) &&
      (response.headers.containsKey('x-render-routing') ||
          (response.headers['content-type'] ?? '').contains('text/html'));

  static bool _neverReceived(http.Response response) {
    final routing = response.headers['x-render-routing'] ?? '';
    return const {502, 503, 504}.contains(response.statusCode) &&
        (routing.startsWith('no-deploy') || routing.startsWith('hibernate'));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final cancel in _cancel.toList()) {
      cancel();
    }
    _slowRequests.clear();
    _fullRequests.clear();
    fuller.dispose();
    slow.dispose();
  }
}
