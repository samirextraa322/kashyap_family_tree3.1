// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/community/community_audience.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community/community_post_card.dart';
import 'package:kashyap_mobile/screens/new_message_screen.dart';
import 'package:kashyap_mobile/services/post_audience.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'support/fake_voice_audio.dart';
import 'support/pictures.dart' show looks, loadFonts, pumpSmall;

const _draft = <String, dynamic>{
  'title': 'Fictional news',
  'content': 'Fictional garden update',
  'category': 'DISCUSSION',
  'audience': 'EVERYONE',
};
const _group = <String, dynamic>{
  'id': conversation,
  'title': 'Test family',
  'type': 'GROUP',
  'isParticipant': true,
  'memberCount': 3,
};

class _Social {
  _Social({this.wait, this.fail = false}) {
    api = ChatTestApi(connection, MockClient((request) async {
      final path = request.url.path;
      if (path == '/profile/me') {
        return jsonResponse({
          'id': 'sita',
          'personId': 'fictional-person',
          'roles': ['VERIFIED_FAMILY_MEMBER'],
        });
      }
      if (path == '/community/audience') {
        return jsonResponse({'canChooseRelatives': true});
      }
      if (path == '/community/posts' && request.method == 'POST') {
        posts++;
        if (wait != null) return wait!.future;
        if (fail) return jsonResponse({'message': 'Temporary failure'}, 503);
        return jsonResponse(
            {'id': 'post', 'version': 1, 'moderationStatus': 'PUBLISHED'}, 201);
      }
      if (path == '/community/posts') {
        return request.url.queryParameters.containsKey('limit')
            ? jsonResponse({'items': [], 'nextCursor': null})
            : jsonResponse([]);
      }
      if (path == '/chat/conversations') return jsonResponse([]);
      if (path.endsWith('/leave')) {
        leaves++;
        return jsonResponse({'success': true});
      }
      return jsonResponse({}, 404);
    }))
      ..setAuthToken(
          'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'sita'})))}.s');
    addTearDown(api.dispose);
  }
  final Completer<http.Response>? wait;
  final bool fail;
  final connection = FakeChatConnection();
  late final ChatTestApi api;
  int posts = 0, leaves = 0;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in looks) {
    for (final scale in [1.6, 2.0]) {
      final ne = look.language == 'ne';
      final suffix = '${look.name} $scale';
      Future<void> show(WidgetTester tester, Widget page) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, scale: scale);
        await tester.pumpAndSettle();
      }

      Future<void> close(WidgetTester tester) async {
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      }

      testWidgets('SOCIAL-66-01 the audience line promises nothing untrue $suffix',
          (tester) async {
        final s = _Social();
        await PostAudienceChoice.of(s.api).load();
        await show(tester, Scaffold(body: NewPostAudienceLine(api: s.api)));
        expect(
            find.text(ne
                ? 'तपाईंका आफन्तले यो देख्नेछन्।'
                : 'Your relatives will see this.'),
            findsOneWidget);
        await _tap(tester, find.byType(InkWell).first);
        await _tap(tester, find.byKey(const ValueKey('audience-EVERYONE')));
        expect(PostAudienceChoice.of(s.api).selected, PostAudience.everyone);
        await close(tester);
      });

      testWidgets('SOCIAL-66-02 writing box has visible words $suffix',
          (tester) async {
        final s = _Social();
        await show(tester, CommunityPostEditor(api: s.api));
        final label = find.byKey(const ValueKey('new-post-content-label'));
        expect(find.text(ne ? 'के समाचार छ?' : 'What is the news?'),
            findsOneWidget);
        await tester.enterText(
            find.byKey(const ValueKey('new-post-content')), 'Fictional news');
        await tester.pump();
        expect(label, findsOneWidget);
        expect(tester.getSize(label).height, greaterThan(0));
        final field = tester.widget<TextField>(find.descendant(
            of: find.byKey(const ValueKey('new-post-content')),
            matching: find.byType(TextField)));
        expect(field.decoration?.hintText,
            ne ? 'यहाँ समाचार लेख्नुहोस्' : 'Write your update here');
        await close(tester);
      });

      testWidgets(
          'SOCIAL-66-03 review and edit buttons tell their action $suffix',
          (tester) async {
        final s = _Social();
        await show(
            tester, CommunityPostEditor(api: s.api, category: 'ASSISTANCE'));
        expect(
            find.widgetWithText(FilledButton,
                ne ? 'जाँचका लागि पठाउनुहोस्' : 'Send for review'),
            findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await show(
            tester,
            CommunityPostEditor(api: s.api, post: const {
              ..._draft,
              'id': 'post',
              'version': 1,
              'changesAreReviewed': false,
            }));
        expect(
            find.widgetWithText(FilledButton,
                ne ? 'परिवर्तन सुरक्षित गर्नुहोस्' : 'Save changes'),
            findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await show(
            tester,
            CommunityPostEditor(api: s.api, post: const {
              ..._draft,
              'id': 'post',
              'version': 1,
              'changesAreReviewed': true,
            }));
        expect(
            find.widgetWithText(FilledButton,
                ne ? 'जाँचका लागि पठाउनुहोस्' : 'Send for review'),
            findsOneWidget);
        await close(tester);
      });

      testWidgets('SOCIAL-66-04 reactions have words and 48px controls $suffix',
          (tester) async {
        final s = _Social();
        var likes = 0, comments = 0;
        await show(
            tester,
            Scaffold(
                body: SingleChildScrollView(
                    child: CommunityPostCard(
              api: s.api,
              post: const {
                ..._draft,
                'id': 'post',
                'moderationStatus': 'PUBLISHED',
                'authorName': 'Fictional relative',
                'isLiked': true,
                'likesCount': 6,
                'commentsCount': 8
              },
              busy: false,
              showReels: false,
              onLike: () => likes++,
              onComments: () => comments++,
              onPlayReel: () {},
            ))));
        expect(find.text(ne ? 'मन पर्‍यो · ६' : 'Liked · 6'), findsOneWidget);
        expect(find.text(ne ? 'टिप्पणी · ८' : 'Comments · 8'), findsOneWidget);
        for (final key in ['post-like-post', 'post-comments-post']) {
          final control = find.byKey(ValueKey(key));
          await tester.ensureVisible(control);
          expect(tester.getSize(control).height, greaterThanOrEqualTo(48));
          await _tap(tester, control);
        }
        expect(likes, 1);
        expect(comments, 1);
        await close(tester);
      });

      testWidgets('SOCIAL-66-05 sending stays still $suffix', (tester) async {
        final gate = Completer<http.Response>();
        final s = _Social(wait: gate);
        // A bounded pump is intentional: the old indeterminate bar never settles.
        await pumpSmall(
            tester, CommunityScreen(apiService: s.api, draft: _draft),
            language: look.language, dark: look.dark, scale: scale);
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(s.posts, 1);
        expect(find.text(ne ? 'पठाउँदै…' : 'Sending…'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        gate.complete(jsonResponse(
            {'id': 'post', 'version': 1, 'moderationStatus': 'PUBLISHED'},
            201));
        await tester.pumpAndSettle();
        await close(tester);
      });

      testWidgets('SOCIAL-66-06 discard requires a choice $suffix',
          (tester) async {
        final s = _Social(fail: true);
        await show(tester, CommunityScreen(apiService: s.api, draft: _draft));
        expect(s.posts, 1);
        await _tap(tester,
            find.widgetWithText(TextButton, ne ? 'हटाउनुहोस्' : 'Discard'));
        expect(
            find.text(
                ne ? 'नपठाइएको पोस्ट मेटाउने?' : 'Discard the unsent post?'),
            findsOneWidget);
        await _tap(tester,
            find.widgetWithText(TextButton, ne ? 'राख्नुहोस्' : 'Keep it'));
        expect(find.text('Fictional garden update'), findsOneWidget);
        await _tap(tester,
            find.widgetWithText(TextButton, ne ? 'हटाउनुहोस्' : 'Discard'));
        await _tap(
            tester, find.byKey(const ValueKey('outgoing-discard-confirm')));
        expect(find.text('Fictional garden update'), findsNothing);
        expect(s.posts, 1);
        await close(tester);
      });

      testWidgets(
          'SOCIAL-66-07 leaving explains lost access before request $suffix',
          (tester) async {
        final s = _Social();
        await show(
            tester,
            ChatConversationScreen(
                api: s.api,
                conversation: _group,
                userId: 'sita',
                voiceAudio: FakeVoiceAudio()));
        await _tap(tester,
            find.byTooltip(ne ? 'कुराकानी विकल्पहरू' : 'Conversation options'));
        await _tap(tester,
            find.text(ne ? 'कुराकानी छोड्नुहोस्' : 'Leave conversation'));
        expect(
            find.text(ne
                ? 'तपाईं यहाँ पढ्न र लेख्न सक्नुहुने छैन। अरूका सन्देश मेटिँदैनन्।'
                : 'You can no longer read or write here. Other people’s messages stay.'),
            findsOneWidget);
        expect(s.leaves, 0);
        await _tap(
            tester, find.widgetWithText(TextButton, ne ? 'रद्द' : 'Cancel'));
        expect(s.leaves, 0);
        expect(find.byType(ChatConversationScreen), findsOneWidget);
        await close(tester);
      });

      testWidgets('SOCIAL-66-08 the new message button has words $suffix',
          (tester) async {
        final s = _Social();
        await show(tester, ChatScreen(apiService: s.api));
        final button = find.byKey(const ValueKey('chat-new-message'));
        expect(
            find.descendant(
                of: button,
                matching: find.text(ne ? 'नयाँ सन्देश' : 'New message')),
            findsOneWidget);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        await _tap(tester, button);
        expect(find.byType(NewMessageScreen), findsOneWidget);
        await close(tester);
      });
    }
  }
}
