import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/home/several_family_home.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/unsent_words.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'several_family_foundation_test.dart' as f;
import 'week_60_chat_draft_test.dart' show DraftChatApi, WaitingOutboxStore, chatA;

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
    expect(find.text('Liked · 5'), findsOneWidget);
    expect(find.text('Liked · 3'), findsNothing);
  });

  testWidgets(
      'NIGHT-61-03a late chat send after leaving and reopening must not erase newer draft',
      (tester) async {
    final drafts = MemoryUnsentWordsStore();
    final outbox = WaitingOutboxStore();
    final api = DraftChatApi(drafts, outbox: outbox)
      ..setAuthToken(f.token('member-1'));
    addTearDown(api.dispose);

    Widget chatPage() => MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: AppTheme.forLanguage(Brightness.light, nepali: false),
          home: ChatConversationScreen(
            api: api,
            conversation: const {
              'id': chatA,
              'title': 'Fictional chat',
              'type': 'GROUP',
              'isParticipant': true,
            },
            userId: api.chatAccountId!,
          ),
        );

    await tester.pumpWidget(chatPage());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'First message');
    await tester.pump();

    final gate = Completer<void>();
    outbox.gate = gate;
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();

    // Leave while send is still pending, reopen, write a brand new draft.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(chatPage());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Brand new draft');
    await tester.pump(const Duration(milliseconds: 500));

    // Late send completes now.
    gate.complete();
    await tester.pumpAndSettle();

    final stored = await api.unsentWords.read('chat:$chatA');
    expect(stored?['content'], 'Brand new draft');
    api.chatOutbox.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
      'NIGHT-61-03b late comment send after leaving and reopening must not erase newer draft or reply target',
      (tester) async {
    final drafts = MemoryUnsentWordsStore();
    final postGate = Completer<http.Response>();
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      unsentWordsStore: drafts,
      client: MockClient((request) async {
        if (request.url.path == '/community/posts/post-1/comments/browse') {
          return jsonResponse({
            'items': [
              {
                'id': 'c-1',
                'content': 'First parent',
                'authorName': 'Fictional A',
                'createdAt': '2026-12-01T00:00:00Z',
              },
              {
                'id': 'c-2',
                'content': 'Second parent',
                'authorName': 'Fictional B',
                'createdAt': '2026-12-01T00:01:00Z',
              },
            ],
            'nextBefore': null,
          });
        }
        if (request.method == 'POST' &&
            request.url.path == '/community/posts/post-1/comments') {
          return postGate.future;
        }
        return jsonResponse({});
      }),
    )..setAuthToken(f.token('member-1'));
    addTearDown(api.dispose);

    Widget commentsPage() => MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: AppTheme.forLanguage(Brightness.light, nepali: false),
          home: CommunityCommentsScreen(
            api: api,
            post: const {'id': 'post-1', 'content': 'Fictional post'},
          ),
        );

    await tester.pumpWidget(commentsPage());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Reply').at(0));
    await tester.enterText(find.byType(TextField), 'First comment');
    await tester.pump();
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pump();

    // Leave while POST is pending, reopen, reply to c-2 with text starting with sent text.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(commentsPage());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Reply').at(1));
    await tester.enterText(find.byType(TextField), 'First comment and more');
    await tester.pump(const Duration(milliseconds: 500));

    postGate.complete(jsonResponse({'id': 'created-1'}, 201));
    await tester.pumpAndSettle();

    final stored = await api.unsentWords.read('comment:post-1');
    expect(stored?['content'], ' and more');
    expect(stored?['parentCommentId'], 'c-2');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  test(
      'NIGHT-61-03c removeSent keeps newer replyTo/questionId even when text equals sentText',
      () async {
    final store = UnsentWords(
      store: MemoryUnsentWordsStore(),
      server: 'https://api.example.test',
      owner: () => 'u-1',
    );
    await store.write('chat:1', {
      'content': 'Same words',
      'replyTo': {'id': 'msg-new', 'content': 'New target'},
      'questionId': 'q-new',
    });
    await store.removeSent(
      'chat:1',
      sentText: 'Same words',
      replyKey: 'replyTo',
      sentReplyId: 'msg-old',
      sentQuestionId: 'q-old',
    );
    final kept = await store.read('chat:1');
    expect(kept?['content'], 'Same words');
    expect((kept?['replyTo'] as Map?)?['id'], 'msg-new');
    expect(kept?['questionId'], 'q-new');

    // When text starts with sentText and target matches, only remaining text stays.
    await store.write('chat:1', {
      'content': 'Same words extra',
      'replyTo': {'id': 'msg-old'},
      'questionId': 'q-old',
    });
    await store.removeSent(
      'chat:1',
      sentText: 'Same words',
      replyKey: 'replyTo',
      sentReplyId: 'msg-old',
      sentQuestionId: 'q-old',
    );
    expect(await store.read('chat:1'), {'content': ' extra'});
  });

  testWidgets(
      'NIGHT-61-05 cached waiting code join clears on 403/404/410 and stays on 503/offline',
      (tester) async {
    final waitingCopy = {
      'id': 'req-1',
      'familyId': 'fam-1',
      'familyNameEnglish': 'Gurung family',
      'familyNameNepali': 'गुरुङ परिवार',
      'kind': 'ADD_SELF',
      'status': 'WAITING',
      'createdAt': '2026-12-01T00:00:00Z',
    };
    for (final status in [403, 404, 410, 503, 0]) {
      final phone = MemoryLastSeenStore();
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        lastSeenStore: phone,
        client: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/profile/me')) {
            return jsonResponse({
              'onboarding': {
                'required': true,
                'completed': true,
                'familyStatus': 'UNLINKED',
              }
            });
          }
          if (path.endsWith('/capabilities')) {
            return jsonResponse({'familyCodeJoin': false});
          }
          if (path.endsWith('/family-code-join/me')) {
            if (status == 0) throw http.ClientException('offline');
            return jsonResponse({}, status);
          }
          return jsonResponse({}, 404);
        }),
      )..setAuthToken(f.token('u-waiting'));
      addTearDown(api.dispose);
      await api.lastSeen.put('/family-code-join/waiting', waitingCopy);

      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.forLanguage(Brightness.light, nepali: false),
        home: PersonalProfileGate(
          api: api,
          onSignOut: () async {},
          content: (_, __) => const Scaffold(body: Text('HOME')),
        ),
      ));
      await tester.pumpAndSettle();

      if (status == 503 || status == 0) {
        expect(find.byType(HalfApprovedShell), findsOneWidget,
            reason: 'status $status must keep waiting shell');
        expect(await api.lastSeen.get('/family-code-join/waiting'), isNotNull);
      } else {
        expect(find.byType(HalfApprovedShell), findsNothing,
            reason: 'status $status must exit waiting shell');
        expect(await api.lastSeen.get('/family-code-join/waiting'), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
      'NIGHT-61-07 refreshing comments keeps older-page reply target until server rejects or all pages read',
      (tester) async {
    var nextBeforePage1 = 'cursor-page-2';
    var rejectSend = false;
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      unsentWordsStore: MemoryUnsentWordsStore(),
      client: MockClient((request) async {
        if (request.url.path == '/community/posts/post-1/comments/browse') {
          if (request.url.queryParameters['before'] == 'cursor-page-2') {
            return jsonResponse({
              'items': [
                {
                  'id': 'c-old',
                  'content': 'Older page comment',
                  'authorName': 'Fictional Older',
                  'createdAt': '2026-12-01T00:00:00Z',
                },
              ],
              'nextBefore': null,
            });
          }
          return jsonResponse({
            'items': [
              {
                'id': 'c-new',
                'content': 'Latest page comment',
                'authorName': 'Fictional Newer',
                'createdAt': '2026-12-01T01:00:00Z',
              },
            ],
            'nextBefore': nextBeforePage1.isEmpty ? null : nextBeforePage1,
          });
        }
        if (request.method == 'POST' &&
            request.url.path == '/community/posts/post-1/comments') {
          if (rejectSend) {
            return jsonResponse(
                {'message': 'Reply must belong to this post'}, 400);
          }
          return jsonResponse({'id': 'reply-1'}, 201);
        }
        return jsonResponse({});
      }),
    )..setAuthToken(f.token('member-1'));
    addTearDown(api.dispose);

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
    await tester.pumpAndSettle();

    // Load page 2 and tap Reply on the older comment.
    final listScroll = find.descendant(
        of: find.byType(ListView), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.text('Older comments'), 120,
        scrollable: listScroll);
    await tester.tap(find.text('Older comments'));
    await tester.pumpAndSettle();
    final olderReply = find.widgetWithText(TextButton, 'Reply').at(1);
    await tester.ensureVisible(olderReply);
    await tester.tap(olderReply);
    await tester.enterText(find.byType(TextField), 'My reply');
    await tester.pump();

    // Refresh loads only page 1 (with nextBefore still set): reply target stays available!
    final refreshBtn = find.byKey(const ValueKey('refresh-comments'));
    await tester.ensureVisible(refreshBtn);
    await tester.pumpAndSettle();
    await tester.tap(refreshBtn);
    await tester.pumpAndSettle();
    expect(find.text('The comment you were replying to is unavailable.'),
        findsNothing);
    expect(find.text('Replying to: Older page comment'), findsOneWidget);
    final sendBtn = tester.widget<IconButton>(find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'Send comment'));
    expect(sendBtn.onPressed, isNotNull);

    // Server refuses reply because parent was removed -> marks unavailable.
    rejectSend = true;
    await tester.tap(find.byTooltip('Send comment'));
    await tester.pumpAndSettle();
    expect(find.text('The comment you were replying to is unavailable.'),
        findsOneWidget);

    // Reset with a fresh reply target, then refresh when all pages are read (nextBefore: null).
    nextBeforePage1 = '';
    await tester.tap(find.text('Make this a new comment'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Older comments'));
    await tester.tap(find.text('Older comments'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(olderReply);
    await tester.tap(olderReply);
    await tester.pump();
    await tester.ensureVisible(refreshBtn);
    await tester.pumpAndSettle();
    await tester.tap(refreshBtn);
    await tester.pumpAndSettle();
    expect(find.text('The comment you were replying to is unavailable.'),
        findsOneWidget);
  });
}
