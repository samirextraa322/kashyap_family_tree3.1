import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';

import 'gallery_api.dart';

/// One request on the pretend clock, in milliseconds since the log began.
class Asked {
  Asked(this.method, this.path, this.asked);
  final String method;
  final String path;

  /// When the app asked; [sent] is later when all six places were taken.
  final int asked;
  int? sent;
  int? done;
  int status = 0;

  @override
  String toString() => '$asked ${sent ?? '-'} ${done ?? '-'} $status '
      '${method == 'GET' ? '' : '$method '}$path';
}

/// The made-up family server behind a slow connection: every answer takes
/// [delay], at most [width] travel at once, and each request is written down.
class SlowServer {
  SlowServer({
    this.delay = const Duration(milliseconds: 300),
    this.width = 6,
    GalleryFixture? fixture,
  }) : fixture = fixture ?? GalleryFixture(nepali: false);

  final Duration delay;
  final int width;
  final GalleryFixture fixture;
  final List<Asked> log = [];
  final MemoryLastSeenStore lastSeen = MemoryLastSeenStore();

  /// The chat line the app opened last.
  ChatConnection? chat;

  /// Lets a test change or refuse an answer.
  http.Response? Function(http.Request request)? answer;

  late DateTime Function() clock;
  late DateTime _start;
  int _busy = 0;
  final _queue = Queue<Completer<void>>();

  int get now => clock().difference(_start).inMilliseconds;

  GenealogyApiService api(WidgetTester tester) {
    clock = tester.binding.clock.now;
    _start = clock();
    return _SlowApi(this, MockClient(_handle), lastSeen);
  }

  /// Forgets what has been written down and starts the clock again.
  void mark() {
    log.clear();
    _start = clock();
  }

  /// Requests sent more than once since [mark], with their number.
  Map<String, int> get repeated {
    final counts = <String, int>{};
    for (final entry in log) {
      final key = '${entry.method} ${entry.path}';
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts..removeWhere((_, count) => count < 2);
  }

  int get lastDone => log.fold(
      0, (latest, e) => (e.done ?? 0) > latest ? e.done! : latest);

  bool get idle => log.every((e) => e.done != null);

  String report() => log.join('\n');

  Future<http.Response> _handle(http.Request request) async {
    final query = request.url.query;
    final entry = Asked(request.method,
        query.isEmpty ? request.url.path : '${request.url.path}?$query', now);
    log.add(entry);
    if (_busy >= width) {
      final turn = Completer<void>();
      _queue.add(turn);
      await turn.future;
    } else {
      _busy++;
    }
    entry.sent = now;
    try {
      await Future<void>.delayed(delay);
      final response = answer?.call(request) ??
          _extra(request) ??
          await GalleryApi.answer(fixture, request);
      entry.status = response.statusCode;
      return response;
    } finally {
      entry.done = now;
      if (_queue.isNotEmpty) {
        _queue.removeFirst().complete();
      } else {
        _busy--;
      }
    }
  }

  /// What the gallery family does not answer by itself.
  http.Response? _extra(http.Request request) {
    http.Response ok(Object body) => http.Response(jsonEncode(body), 200,
        headers: {'content-type': 'application/json; charset=utf-8'});
    final path = request.url.path;
    return switch (path) {
      '/auth/mfa/status' => ok({
        'required': false,
        'verified': false,
        'enrolled': false,
        'eligible': false
      }),
      '/change-requests/to-confirm' => ok(<Object>[]),
      '/relative-invitations' => ok({'relatives': [], 'replies': []}),
      '/chat/newly-joined' => ok(<Object>[]),
      '/families/mine' => ok({'canStartFamily': false, 'families': []}),
      '/elder-answers/home' => ok({'answer': null}),
      '/cultural/content/questions/this-week' => ok({'question': null}),
      '/community/audience' => ok({'audience': 'FAMILY'}),
      _ => null,
    };
  }
}

class _SlowApi extends GenealogyApiService {
  _SlowApi(this.server, http.Client client, LastSeenStore lastSeen)
      : super(
          client: client,
          sessionStore: GallerySessionStore(),
          chatOutboxStore: GalleryChatOutboxStore(),
          lastSeenStore: lastSeen,
        );

  final SlowServer server;

  @override
  Future<ChatConnection> openChatConnection() async =>
      server.chat = GalleryChatConnection(server.fixture.messagesFor);
}
