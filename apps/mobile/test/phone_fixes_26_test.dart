// What the phone tester still found, made for version 26.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/dev_preview/preview_repository.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'family_feed_test.dart' show Server;
import 'heritage_ui_test.dart' show shell;
import 'native_session_test.dart' show MemorySessionStore;
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show jsonResponse;

/// A linked member whose Home has a story from an elder.
class _Stories extends PreviewRepository {
  _Stories() : super('Regular Member');

  String? story = 'We walked to school for two hours.';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == '/elder-answers/home') {
      final response = jsonResponse({
        'answer': story == null
            ? null
            : {
                'id': 'story-$story',
                'questionId': 'q-1',
                'questionNepali': 'नमूना प्रश्न',
                'questionEnglish': 'Sample question',
                'elderPersonId': 'preview-parent',
                'elderNameEnglish': 'Synthetic Parent',
                'kind': 'TEXT',
                'text': story,
                'audience': 'RELATIVES',
                'keptAt': '2026-10-30T04:00:00Z',
              }
      });
      return http.StreamedResponse(
          Stream.value(response.bodyBytes), response.statusCode,
          headers: response.headers);
    }
    return super.send(request);
  }

  @override
  Map<String, dynamic> get profile => {
        ...super.profile,
        'personId': 'preview-member',
        'person': people[1],
        'personalProfile': {'fullName': 'Fictional member'},
      };
}

Future<void> comeBack(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Q6: a story taken back leaves Home on a pull and on coming back',
      (tester) async {
    final data = _Stories();
    final api = PreviewApiService(data);
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shell(Scaffold(
        body: HomeDashboard(
      api: api,
      useSliverList: true,
      now: () => DateTime.utc(2026, 11, 1),
      directory: const [],
      onPerson: (_) {},
      onTree: (_) {},
      onCalendar: () {},
      onNotices: () {},
      onCulture: () {},
      onProfile: () {},
      onViewVerification: () {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('We walked to school for two hours.'), findsOneWidget);

    data.story = null;
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('We walked to school for two hours.'), findsNothing);

    // A new one appears the same way, and goes when the app is opened again.
    data.story = 'My mother sang while she cooked.';
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('My mother sang while she cooked.'), findsOneWidget);
    data.story = null;
    await comeBack(tester);
    expect(find.text('My mother sang while she cooked.'), findsNothing);
  });

  testWidgets('E19: a cancelled event says so on its calendar day, also from the saved copy',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final today = BsDay.today(DateTime.utc(2026, 12, 28, 6))!;
    var offline = false;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (offline) return http.Response('', 503);
      final query = request.url.queryParameters;
      return jsonResponse({
        'days': [],
        'items': [
          if (query['view'] == 'DAY' &&
              (query['date'] == '2026-12-28' || query['date'] == today.iso)) ...[
            {'id': 'e-1', 'title': 'Made-up puja', 'lifecycleState': 'CANCELLED'},
            {'id': 'e-2', 'title': 'Made-up meal', 'lifecycleState': 'ACTIVE'},
          ],
        ],
      });
    }))
      ..setAuthToken('h.eyJzdWIiOiJtZSJ9.s');
    addTearDown(api.dispose);
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
          home: NepaliCalendarScreen(
              api: api, now: () => DateTime.utc(2026, 12, 28, 6))));
      await tester.pumpAndSettle();
    }

    Finder tile(String title) => find.widgetWithText(ListTile, title);
    await open();
    expect(find.descendant(of: tile('Made-up puja'), matching: find.text('Cancelled')),
        findsOneWidget);
    expect(find.descendant(of: tile('Made-up meal'), matching: find.text('Cancelled')),
        findsNothing);

    offline = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    expect(find.descendant(of: tile('Made-up puja'), matching: find.text('Cancelled')),
        findsOneWidget);
  });

  testWidgets('M6: Back on the Community tab asks nothing when nothing is written, and an unsent post waits there',
      (tester) async {
    final server = Server();
    final api = server.api();
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: PersonSearchScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Community'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Your post is not sent yet'), findsNothing);
    expect(find.byType(HomeDashboard), findsOneWidget);

    await tester.tap(find.text('Community'));
    await tester.pumpAndSettle();
    server.postStatus = 503;
    await tester.tap(find.byKey(const ValueKey('community-write')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-write-post')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('new-post-content')), 'Words worth keeping');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('new-post-send')));
    await tester.tap(find.byKey(const ValueKey('new-post-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your post was not sent.'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Your post is not sent yet'), findsNothing);
    await tester.tap(find.text('Community'));
    await tester.pumpAndSettle();
    expect(find.text('Words worth keeping'), findsOneWidget);
    server.postStatus = 201;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your post was not sent.'), findsNothing);
  });

  testWidgets('M3: removing your own comment asks once, without a reason',
      (tester) async {
    Object? sent;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'DELETE') {
        sent = jsonDecode(request.body);
        return jsonResponse({'success': true});
      }
      return jsonResponse({
        'items': [
          {
            'id': 'c1',
            'authorUserId': 'me',
            'content': 'My made-up comment',
            'canRemove': true
          },
        ],
        'nextBefore': null,
      });
    }))
      ..setAuthToken('h.eyJzdWIiOiJtZSJ9.s');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CommunityCommentsScreen(api: api, post: const {'id': 'p1'})));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove comment'));
    await tester.pumpAndSettle();
    expect(find.text('Remove this comment?'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    // The server still wants words for its record.
    expect(sent, {'reason': 'Removed by its writer'});
  });

  testWidgets('M8: a chat with somebody you blocked has a line instead of the box',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final calls = <String>[];
    final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');
      return jsonResponse({'success': true});
    }))
      ..setAuthToken('h.eyJzdWIiOiJtZSJ9.s');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(320, 700), textScaler: TextScaler.linear(2)),
            child: ChatConversationScreen(api: api, userId: 'me', conversation: const {
              'id': conversation,
              'type': 'DIRECT',
              'partnerName': 'Maya',
              'isParticipant': true,
              'blockedByMe': true,
            }))));
    await tester.pumpAndSettle();
    expect(find.text('You blocked Maya.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byKey(const Key('chat-unblock')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Unblock'));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /chat/conversations/$conversation/unblock'));
    expect(find.byType(TextField), findsOneWidget);
    // Blocking again names the person and closes the box at once.
    await tester.tap(find.byTooltip('Conversation options'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Block messages'));
    await tester.tap(find.text('Block messages'));
    await tester.pumpAndSettle();
    expect(find.text('Block Maya?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Block'));
    await tester.pumpAndSettle();
    expect(find.text('You blocked Maya.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('5: the sign-in page says why the server ended the sign-in, and nothing after signing out oneself',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Object refusal = {'errorCode': 'AUTH_1011', 'reason': 'ADMIN_LIMIT'};
    GenealogyApiService api(MemorySessionStore store) {
      final made = GenealogyApiService(
        sessionStore: store,
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async =>
            request.url.path == '/auth/logout'
                ? jsonResponse({'success': true})
                : jsonResponse(refusal, 401)),
      );
      addTearDown(made.dispose);
      return made;
    }

    MemorySessionStore saved() => MemorySessionStore()
      ..value = jsonEncode({'accessToken': 'old', 'refreshToken': 'ended'});
    final line = find.byKey(const Key('session-ended-reason'));
    Future<void> show(GenealogyApiService service) async {
      await tester.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: MediaQuery(
              data: const MediaQueryData(
                  size: Size(320, 700), textScaler: TextScaler.linear(2)),
              child: SignInScreen(apiService: service, onSignedIn: () {}))));
      await tester.pumpAndSettle();
    }

    final admin = api(saved());
    expect(await admin.restoreSession(), isFalse);
    await show(admin);
    expect(line, findsOneWidget);
    expect(find.text('You help run this app, so you sign in again every hour.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);

    // A server that does not say why yet.
    refusal = {'errorCode': 'AUTH_1006'};
    final other = api(saved());
    expect(await other.restoreSession(), isFalse);
    await show(other);
    expect(find.text('Your sign-in has ended. Please sign in again.'),
        findsOneWidget);

    final leaving = api(MemorySessionStore())..setAuthToken('h.e30.s');
    await leaving.logout();
    await show(leaving);
    expect(line, findsNothing);
  });

  testWidgets('F3: asking to change a name opens the name only, filled in, and sends what is different',
      (tester) async {
    Object? sent;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'POST') {
        sent = jsonDecode(request.body);
        return jsonResponse({'id': 'r1'}, 201);
      }
      if (request.url.path == '/profile/me') {
        return jsonResponse({
          'id': 'me',
          'personId': 'p1',
          'version': 1,
          'person': {
            'primaryNameNepali': 'माया नमूना',
            'primaryNameEnglish': 'Maya Sampel',
          },
        });
      }
      return jsonResponse({}, 404);
    }))
      ..setAuthToken('h.eyJzdWIiOiJtZSJ9.s');
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: ProfilePrivacyScreen(apiService: api)));
    await tester.pumpAndSettle();
    final ask = find.byKey(const Key('profile-name-change'));
    await tester.scrollUntilVisible(ask, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(ask);
    await tester.pumpAndSettle();
    expect(find.text('Change name'), findsOneWidget);
    expect(find.text('Add child'), findsNothing);
    expect(find.text('Record a passing'), findsNothing);
    final english = find.byKey(const ValueKey('edit-english-name'));
    expect(tester.widget<TextField>(english).controller!.text, 'Maya Sampel');
    final send = find.byKey(const ValueKey('new-proposal-submit'));
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('Write the right name.'), findsOneWidget);
    expect(sent, isNull);
    await tester.enterText(english, 'Maya Sample');
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect((sent as Map)['proposedChanges'],
        {'primaryNameEnglish': 'Maya Sample'});
  });

  testWidgets('12: a sheet with few words is as wide as the phone', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                    context: context, builder: (_) => const Text('Short')),
                child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final sheet = find.descendant(
        of: find.byType(BottomSheet), matching: find.byType(Material)).first;
    expect(tester.getSize(sheet).width, 400);
  });

  testWidgets('Badge: the unread number is asked again as soon as the server has noted the reading', (tester) async {
    final chat = FakeChatConnection();
    final api = ChatTestApi(chat, MockClient((_) async => jsonResponse([])));
    addTearDown(api.dispose);
    var noted = 0;
    api.chatReads.addListener(() => noted++);
    await tester.pumpWidget(MaterialApp(
        home: ChatConversationScreen(
            api: api,
            conversation: const {'id': conversation, 'type': 'DIRECT', 'partnerName': 'Sita', 'isParticipant': true},
            userId: 'viewer')));
    await tester.pump();
    void arrive(List<String> readBy) => chat.events.add({
          'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[],
          'messages': [
            {'id': 'm-1', 'senderUserId': 'sita', 'sequence': 1, 'content': 'Namaste', 'isDeleted': false,
              'readByUserIds': readBy, 'deliveredToUserIds': <String>[]},
          ],
        });
    arrive([]);
    await tester.pumpAndSettle();
    expect(noted, 0);
    arrive(['viewer']);
    await tester.pumpAndSettle();
    expect(noted, 1);
    arrive(['viewer']);
    await tester.pumpAndSettle();
    expect(noted, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
