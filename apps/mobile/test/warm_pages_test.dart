import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/arch_frame.dart';

import 'native_session_test.dart' show jsonResponse;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

GenealogyApiService _api(Object? Function(String path) answer) {
  final api = GenealogyApiService(client: MockClient((request) async {
    final body = answer(request.url.path);
    return body == null ? jsonResponse({}, 404) : jsonResponse(body);
  }))
    ..setAuthToken(
        'header.${base64Url.encode(utf8.encode('{"sub":"me"}'))}.signature');
  addTearDown(api.dispose);
  return api;
}

void main() {
  testWidgets('withdrawn requests wait behind one button', (tester) async {
    final api = _api((path) => path == '/change-requests'
        ? [
            for (final (id, status, name) in [
              ('a', 'PENDING', 'Waiting Name'),
              ('b', 'WITHDRAWN', 'Withdrawn Name'),
            ])
              {
                'id': id,
                'requesterUserId': 'me',
                'type': 'ADD_CHILD',
                'status': status,
                'proposedChanges': {'primaryNameEnglish': name},
              }
          ]
        : null);
    await tester.pumpWidget(MaterialApp(home: MyChangeRequestsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting Name'), findsOneWidget);
    expect(find.textContaining('Withdrawn Name'), findsNothing);
    await tester.tap(find.text('Show withdrawn requests'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Withdrawn Name'), findsOneWidget);
  });

  testWidgets('a sent request says whether the person is living',
      (tester) async {
    final api = _api((path) => path == '/change-requests/a'
        ? {
            'id': 'a',
            'requesterUserId': 'me',
            'type': 'ADD_PARENT',
            'status': 'PENDING',
            'proposedChanges': {
              'primaryNameEnglish': 'Fictional Parent',
              'livingStatus': 'DECEASED'
            },
          }
        : null);
    await tester.pumpWidget(
        MaterialApp(home: MyChangeRequestsScreen(api: api, initialId: 'a')));
    await tester.pumpAndSettle();
    expect(find.text('Passed away'), findsOneWidget);
  });

  testWidgets('a page of comments shows the post, also before the first one',
      (tester) async {
    final api = _api((_) => {'items': <Object>[], 'nextBefore': null});
    await tester.pumpWidget(MaterialApp(
        home: CommunityCommentsScreen(api: api, post: const {
      'id': 'p1',
      'authorName': 'Fictional Author',
      'content': 'Fictional words'
    })));
    await tester.pumpAndSettle();
    expect(find.text('Fictional Author'), findsOneWidget);
    expect(find.text('Fictional words'), findsOneWidget);
    expect(find.text('No comments yet. Write the first one.'), findsOneWidget);
  });

  testWidgets('a new post says who will see it', (tester) async {
    await tester
        .pumpWidget(MaterialApp(home: CommunityPostEditor(api: _api((_) => {}))));
    expect(find.text('Your relatives will see this.'), findsOneWidget);
    // A server without audiences shows every post to everyone.
    await tester.pumpAndSettle();
    expect(find.text('Your family will see this.'), findsOneWidget);
  });

  testWidgets('an empty page has a window; an empty search only words',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Column(children: [
      HeritageEmpty(icon: AppGlyph.chat, message: 'Nothing yet'),
      HeritageEmpty(message: 'No matching name'),
    ])));
    expect(find.byType(EmptyArch), findsOneWidget);
  });
}
