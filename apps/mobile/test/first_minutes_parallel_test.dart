import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/follow_manager_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

/// Requests that do not need each other start together, so a slow network is
/// waited for once. Nothing is ever answered here: only what was asked counts.
void main() {
  for (final (name, screen, paths) in <(
    String,
    Widget Function(GenealogyApiService),
    List<String>
  )>[
    (
      'messages',
      (api) => ChatScreen(apiService: api),
      ['/chat/conversations', '/profile/me']
    ),
    (
      'family connections',
      (api) => LinkRequestsScreen(api: api),
      ['/profile/me', '/genealogy/link-requests', '/change-requests/to-confirm']
    ),
    (
      'follows',
      (api) => FollowManagerScreen(apiService: api),
      ['/notifications/follows', '/genealogy/branches']
    ),
  ]) {
    testWidgets('$name asks for everything at once', (tester) async {
      final asked = <String>[];
      final api = GenealogyApiService(client: MockClient((request) {
        asked.add(request.url.path);
        return Completer<http.Response>().future;
      }))
        ..setAuthToken('h.eyJzdWIiOiJmaWN0aW9uYWwifQ.s');
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(home: screen(api)));
      await tester.pump();
      expect(asked, containsAll(paths));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 2));
    });
  }
}
