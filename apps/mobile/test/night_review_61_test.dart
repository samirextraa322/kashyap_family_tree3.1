import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/home/several_family_home.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/unsent_words.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'several_family_foundation_test.dart' as f;

class _DelayedReadDraftStore extends MemoryUnsentWordsStore {
  Completer<void>? readGate;

  @override
  Future<String?> read() async {
    final gate = readGate;
    if (gate != null) await gate.future;
    return super.read();
  }
}

void main() {
  test(
      'NIGHT-61-01 capabilities failure after mid-flight family choice must not stick at Capabilities.none',
      () async {
    var calls = 0;
    final held = Completer<http.Response>();
    final api = GenealogyApiService(
      baseUrl: 'https://api.example.test',
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          calls++;
          if (calls == 1) return held.future;
          return http.Response(
            jsonEncode({'severalFamilies': true, 'familyCodes': true}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return jsonResponse({});
      }),
    )..setAuthToken(f.token('acc-1'));
    addTearDown(api.dispose);

    // Start capabilities() before a family is chosen.
    final first = api.capabilities();
    await Future<void>.delayed(Duration.zero);

    // Choose family A and invoke capabilities() again while the first call is in flight.
    await api.familyPlaces.capability(true);
    await api.familyPlaces.acceptDirectory(f.directory(2));
    expect(api.familyPlaces.chosenFamilyId, f.a);
    final second = api.capabilities();

    // First request fails transiently.
    held.complete(http.Response('{"message":"unavailable"}', 503));
    expect((await first).familyCodes, isFalse);
    expect((await second).familyCodes, isFalse);

    // Next lookup must retry and recover instead of returning stuck Capabilities.none.
    final recovered = await api.capabilities();
    expect(calls, 2);
    expect(recovered.familyCodes, isTrue);
  });

  testWidgets(
      'NIGHT-61-02 delayed comment draft restore must not overwrite a newly chosen reply target',
      (tester) async {
    final store = _DelayedReadDraftStore();
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      unsentWordsStore: store,
      client: MockClient((request) async {
        if (request.url.path == '/community/posts/post-1/comments/browse') {
          return jsonResponse({
            'items': [
              {
                'id': 'comment-a',
                'content': 'Old target comment',
                'authorName': 'Fictional A',
                'createdAt': '2026-12-01T00:00:00Z',
              },
              {
                'id': 'comment-b',
                'content': 'Chosen target comment',
                'authorName': 'Fictional B',
                'createdAt': '2026-12-01T00:01:00Z',
              },
            ],
            'nextBefore': null,
          });
        }
        return jsonResponse({});
      }),
    )..setAuthToken(f.token('member-1'));
    addTearDown(api.dispose);

    // Pre-seed an older draft replying to comment-a.
    await api.unsentWords.write('comment:post-1', {
      'content': 'Old draft words',
      'parentCommentId': 'comment-a',
    });

    // Hold the draft read until after the user chooses Reply on comment-b.
    final gate = Completer<void>();
    store.readGate = gate;

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.forLanguage(Brightness.light, nepali: false),
      home: CommunityCommentsScreen(
        api: api,
        post: const {'id': 'post-1', 'content': 'Fictional post'},
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Tap Reply on comment-b before draft restore resolves.
    final replyButtons = find.widgetWithText(TextButton, 'Reply');
    expect(replyButtons, findsNWidgets(2));
    await tester.tap(replyButtons.at(1));
    await tester.pump();

    // Now let the delayed draft read complete.
    gate.complete();
    await tester.pumpAndSettle();

    // Old draft must not clobber the chosen reply target (comment-b) or text.
    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.controller!.text, isEmpty);
    expect(find.textContaining('Fictional B'), findsWidgets);
    expect(find.textContaining('Replying to Fictional A'), findsNothing);
  });

  testWidgets(
      'NIGHT-61-04 shared Home like action applies authoritative server likesCount and isLiked',
      (tester) async {
    final api = f.makeApi((request) async {
      if (request.url.path == '/me/home') {
        return jsonResponse({
          'families': [
            {
              'id': f.a,
              'nameEnglish': 'Karki family',
              'nameNepali': 'कार्की परिवार',
              'letter': 'K',
              'pictureUrl': null,
            },
          ],
          'comingDates': {'status': 'available', 'items': [], 'nextCursor': null},
          'news': {
            'status': 'available',
            'items': [
              {
                'id': 'post-a',
                'familyId': f.a,
                'familyName': 'Karki family',
                'kind': 'POST',
                'date': '2026-12-01T00:00:00Z',
                'title': 'Courtyard update',
                'content': 'We cleaned the courtyard.',
                'authorName': 'Tara Karki',
                'likesCount': 2,
                'isLiked': false,
                'commentsCount': 0,
              },
            ],
            'nextCursor': null,
          },
          'openRequests': {'status': 'available', 'items': [], 'nextCursor': null},
          'unread': {'status': 'available', 'notifications': 0, 'chat': 0, 'families': []},
          'unavailable': [],
        });
      }
      if (request.url.path == '/community/posts/post-a/like') {
        // Authoritative server response shows another member also liked (or it was already liked).
        return jsonResponse({'likesCount': 5, 'isLiked': true});
      }
      return jsonResponse({});
    });
    await api.familyPlaces.capability(true);
    await api.familyPlaces.acceptDirectory(f.directory(1));
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.forLanguage(Brightness.light, nepali: false),
      home: Scaffold(
        body: SeveralFamilyHome(
          api: api,
          header: const SizedBox.shrink(),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final likeBtn = find.byKey(const ValueKey('post-like-post-a'));
    await tester.ensureVisible(likeBtn);
    await tester.pumpAndSettle();
    await tester.tap(likeBtn);
    await tester.pumpAndSettle();

    // Must reflect the server's likesCount=5, not just the optimistic 2+1=3.
    expect(find.text('5'), findsOneWidget);
    expect(find.text('3'), findsNothing);
  });
}
