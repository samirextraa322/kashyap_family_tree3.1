// SOCIAL-66: Sita, 34, shares fictional news on an ordinary day.
// Stop 17 is the same chat seen by a fictional 68-year-old reader.
// Each stop starts independently; no real people or calendar claims.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community/community_filters.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'support/fake_voice_audio.dart';
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];
const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

class _Journey {
  _Journey({this.empty = false, this.ne = false}) {
    api = ChatTestApi(connection, MockClient(_answer))
      ..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'sita'})))}.s');
    addTearDown(api.dispose);
  }
  final bool empty, ne;
  final connection = FakeChatConnection();
  late final ChatTestApi api;
  final writes = <Map<String, dynamic>>[];
  final comments = <Map<String, dynamic>>[];
  final filters = <String>[];
  Completer<http.Response>? sending;
  bool fail = false, sent = false, removed = false, left = false;
  bool mine = false;
  String get words => ne ? 'आज घरको बगैँचामा फूल फुल्यो। सबैलाई नमस्ते।' : 'Flowers opened in our garden today. Namaste everyone.';

  Map<String, dynamic> post(String id, {String? content, String category = 'DISCUSSION', bool photo = false}) => {
    'id': id, 'title': content ?? words, 'content': content ?? words,
    'category': category, 'authorUserId': mine ? 'sita' : 'asha',
    'authorNameEnglish': mine ? 'Sita Test' : 'Asha Test',
    'authorNameNepali': mine ? 'सीता परीक्षण' : 'आशा परीक्षण',
    'authorName': mine ? 'Sita Test' : 'Asha Test',
    'createdAt': DateTime.now().toUtc().subtract(const Duration(minutes: 20)).toIso8601String(),
    'version': 1, 'moderationStatus': 'PUBLISHED', 'changesAreReviewed': false,
    'canEdit': mine, 'canDelete': mine, 'audience': 'RELATIVES',
    'isLiked': true, 'likesCount': 6, 'commentsCount': 8,
    if (photo) 'media': {'assetId': 'asset-$id', 'mimeType': 'image/png'},
  };

  Map<String, dynamic> get group => {
    'id': conversation, 'title': ne ? 'परीक्षण परिवार' : 'Test family',
    'type': 'GROUP', 'isParticipant': true, 'memberCount': 3,
    'unreadCount': 2, 'lastReadSequence': 0,
    'lastMessage': {'kind': 'TEXT', 'text': ne ? 'नमस्ते' : 'Namaste',
      'senderName': 'Asha Test', 'senderNameNepali': 'आशा परीक्षण', 'isMine': false,
      'createdAt': DateTime.now().toUtc().toIso8601String()},
  };
  Map<String, dynamic> message(String id, int sequence, String content, {bool own = false}) => {
    'id': id, 'sequence': sequence, 'senderUserId': own ? 'sita' : 'asha',
    'senderName': 'Asha Test', 'senderNameEnglish': 'Asha Test', 'senderNameNepali': 'आशा परीक्षण',
    'content': content, 'createdAt': DateTime.now().toUtc().toIso8601String(),
    'isDeleted': false, 'readByUserIds': <String>[], 'deliveredToUserIds': <String>[],
  };

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    if (path == '/profile/me') return jsonResponse({'id': 'sita', 'personId': 'sita-person', 'roles': ['VERIFIED_FAMILY_MEMBER']});
    if (path == '/community/audience') return jsonResponse({'canChooseRelatives': true});
    if (path.contains('/media/')) return http.Response.bytes(base64Decode(_png), 200, headers: {'content-type': 'image/png'});
    if (path == '/community/posts' && request.method == 'POST') {
      writes.add(jsonDecode(request.body) as Map<String, dynamic>);
      if (sending != null) return sending!.future;
      if (fail) return jsonResponse({'message': 'Temporary failure'}, 503);
      sent = true;
      return jsonResponse({'id': 'sent', 'version': 1, 'moderationStatus': 'PUBLISHED'}, 201);
    }
    if (path == '/community/posts') {
      final category = request.url.queryParameters['category'];
      filters.add(request.url.query);
      final rows = empty && !sent ? <Map<String, dynamic>>[] : [
        if (sent) post('sent'),
        post('words'), post('photo', photo: true),
        // MISSING: 02 three-photo posts; the real media shape has one asset.
        post('photos-unavailable', content: ne ? 'बगैँचाको अर्को समाचार।' : 'Another garden update.'),
        post('event', category: 'COMMUNITY_PROGRAM', content: ne ? 'परिवारको भेटबारे कुरा गरौँ।' : 'Let us discuss a family gathering.'),
        // MISSING: 02 a dedicated article card; show a real titled text post.
        {...post('article', content: ne ? 'बगैँचाको हेरचाह गर्दा सिकेका कुरा।' : 'What we learned while caring for the garden.'),
          'title': ne ? 'हाम्रो बगैँचा' : 'Our garden'},
      ];
      final visible = category == null ? rows : rows.where((p) => category.split(',').contains(p['category'])).toList();
      return request.url.queryParameters.containsKey('limit')
          ? jsonResponse({'items': visible, 'nextCursor': null}) : jsonResponse(visible);
    }
    if (path.endsWith('/comments/browse')) return jsonResponse({'items': comments, 'nextBefore': null});
    if (path.endsWith('/comments') && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      writes.add(body);
      comments.add({'id': 'own-comment', 'content': body['content'], 'authorUserId': 'sita',
        'authorName': 'Sita Test', 'authorNameNepali': 'सीता परीक्षण', 'canRemove': true});
      return jsonResponse({'id': 'own-comment'}, 201);
    }
    if (path.endsWith('/comments/own-comment') && request.method == 'DELETE') {
      removed = true; comments.removeWhere((c) => c['id'] == 'own-comment');
      return jsonResponse({'success': true});
    }
    if (path.startsWith('/community/posts/')) return jsonResponse(post('words'));
    if (path == '/chat/conversations') return jsonResponse(empty ? [] : [group]);
    if (path.endsWith('/leave')) { left = true; return jsonResponse({'success': true}); }
    if (path.endsWith('/messages') && request.method == 'POST') {
      writes.add(jsonDecode(request.body) as Map<String, dynamic>);
      return jsonResponse({'message': 'Temporary failure'}, 503);
    }
    if (path == '/chat/conversations/$conversation') {
      return jsonResponse({
      ...group, 'description': '', 'version': 1, 'myRole': 'MEMBER', 'canManage': false, 'isOwner': false,
      'members': [
        {'userId': 'asha', 'name': 'Asha Test', 'nameEnglish': 'Asha Test', 'nameNepali': 'आशा परीक्षण', 'role': 'OWNER'},
        {'userId': 'sita', 'name': 'Sita Test', 'nameEnglish': 'Sita Test', 'nameNepali': 'सीता परीक्षण', 'role': 'MEMBER'},
        {'userId': 'hari', 'name': 'Hari Test', 'nameEnglish': 'Hari Test', 'nameNepali': 'हरि परीक्षण', 'role': 'MEMBER'},
      ],
    });
    }
    if (path == '/genealogy/search') {
      return jsonResponse({'items': [
      {'id': 'asha-person', 'primaryNameEnglish': 'Asha Test', 'primaryNameNepali': 'आशा परीक्षण',
        'gender': 'OTHER', 'livingStatus': 'LIVING', 'isClaimed': true},
    ]});
    }
    if (path == '/genealogy/people/sita-person') {
      return jsonResponse({
      'id': 'sita-person', 'primaryNameEnglish': 'Sita Test', 'primaryNameNepali': 'सीता परीक्षण',
      'gender': 'FEMALE', 'livingStatus': 'LIVING', 'parents': [], 'spouses': [], 'children': [], 'siblings': [],
    });
    }
    return jsonResponse({}, 404);
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
Future<void> _key(WidgetTester tester, String key) => _tap(tester, find.byKey(ValueKey(key)));

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    final ne = look.language == 'ne';
    _Journey story({bool empty = false}) => _Journey(empty: empty, ne: ne);
    Future<void> show(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }
    Future<void> snap(WidgetTester tester, String step) async {
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }
    Future<void> form(WidgetTester tester, _Journey s) async {
      await show(tester, CommunityScreen(apiService: s.api));
      await _key(tester, 'community-write');
      await _key(tester, 'community-write-post');
    }
    Future<void> fill(WidgetTester tester, _Journey s) async {
      await tester.enterText(find.byKey(const ValueKey('new-post-content')), s.words);
      tester.testTextInput.hide();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }
    Future<void> chat(WidgetTester tester, _Journey s, List<Map<String, dynamic>> messages) async {
      await show(tester, ChatConversationScreen(api: s.api, conversation: s.group,
        userId: 'sita', voiceAudio: FakeVoiceAudio()));
      s.connection.events.add({'type': 'snapshot', 'conversationId': conversation,
        'typingUserIds': <String>[], 'messages': messages});
      await tester.pumpAndSettle();
    }
    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('SOCIAL-66 01 empty community ${look.name}', (tester) async {
      await show(tester, CommunityScreen(apiService: story(empty: true).api));
      expect(find.text(ne ? 'अहिलेसम्म कुनै पोस्ट छैन। पारिवारिक समाचार लेखेर सुरु गर्नुहोस्।'
          : 'No posts yet. Share a family update to get started.'), findsOneWidget);
      await snap(tester, '01-empty-community');
    });
    testWidgets('SOCIAL-66 02 five posts ${look.name}', (tester) async {
      await show(tester, CommunityScreen(apiService: story().api));
      for (final id in ['words', 'photo', 'photos-unavailable', 'event', 'article']) {
        final target = find.byKey(ValueKey('post-menu-$id'));
        await tester.scrollUntilVisible(target, 160, scrollable: find.byType(Scrollable).last);
        await Scrollable.ensureVisible(tester.element(target), alignment: 0.1);
        await snap(tester, '02-post-$id');
      }
    });
    testWidgets('SOCIAL-66 03 filters ${look.name}', (tester) async {
      final s = story();
      await show(tester, CommunityScreen(apiService: s.api));
      for (final filter in CommunityFilter.values) {
        await _key(tester, 'community-filter-${filter.name}');
        await snap(tester, '03-filter-${filter.name}');
      }
      expect(s.filters.length, greaterThan(1));
    });
    testWidgets('SOCIAL-66 04 empty post ${look.name}', (tester) async {
      await form(tester, story(empty: true));
      expect(find.byType(CommunityPostEditor), findsOneWidget);
      expect(find.byKey(const ValueKey('new-post-content')), findsOneWidget);
      await snap(tester, '04-post-empty');
    });
    testWidgets('SOCIAL-66 05 filled post and photo ${look.name}', (tester) async {
      // MISSING: 05 two chosen photos; CommunityPostEditor holds one photo.
      const channel = MethodChannel('kashyap/chat_attachments');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickPhoto');
        return {'mimeType': 'image/png', 'dataBase64': _png};
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final s = story(empty: true);
      await form(tester, s); await fill(tester, s);
      await _key(tester, 'new-post-add-photo');
      expect(find.byKey(const ValueKey('new-post-preview')), findsOneWidget);
      await snap(tester, '05-filled-one-photo');
    });
    testWidgets('SOCIAL-66 06 who sees the post ${look.name}', (tester) async {
      final s = story(empty: true);
      await form(tester, s); await fill(tester, s);
      await _key(tester, 'new-post-audience');
      await snap(tester, '06-audience');
    });
    testWidgets('SOCIAL-66 07 sending and sent ${look.name}', (tester) async {
      final s = story(empty: true)..sending = Completer<http.Response>();
      await form(tester, s); await fill(tester, s);
      await _key(tester, 'new-post-send');
      expect(s.writes.single['content'], s.words);
      expect(find.text(ne ? 'पठाउँदै…' : 'Sending…'), findsOneWidget);
      await snap(tester, '07-sending');
      s.sent = true;
      s.sending!.complete(jsonResponse({'id': 'sent', 'version': 1, 'moderationStatus': 'PUBLISHED'}, 201));
      await tester.pumpAndSettle();
      await snap(tester, '07-sent');
    });
    testWidgets('SOCIAL-66 08 failed post retained ${look.name}', (tester) async {
      final s = story(empty: true)..fail = true;
      await form(tester, s); await fill(tester, s);
      await _key(tester, 'new-post-send');
      expect(s.writes.single['content'], s.words);
      expect(find.text(s.words), findsOneWidget);
      expect(find.text(ne ? 'फेरि प्रयास गर्नुहोस्' : 'Try again'), findsWidgets);
      await snap(tester, '08-post-not-sent-kept');
      await close(tester);
      await show(tester, CommunityScreen(apiService: s.api));
      expect(find.text(s.words), findsOneWidget);
      await snap(tester, '08-return-to-kept-post');
    });
    testWidgets('SOCIAL-66 09 reactions and eight comments ${look.name}', (tester) async {
      final s = story();
      s.comments.addAll([for (var i = 0; i < 8; i++) {
        'id': 'comment-$i', 'content': ne ? 'फूलको समाचार राम्रो लाग्यो। ${i + 1}' : 'Lovely news about the flowers. ${i + 1}',
        'authorName': 'Test relative ${i + 1}', 'authorUserId': 'relative-$i', 'canRemove': false,
      }]);
      await show(tester, CommunityScreen(apiService: s.api));
      await snap(tester, '09-post-reactions');
      await _key(tester, 'post-comments-words');
      expect(find.byType(CommunityCommentsScreen), findsOneWidget);
      await snap(tester, '09-eight-comments');
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -1200));
      await tester.pumpAndSettle();
      await snap(tester, '09-comments-lower');
    });
    testWidgets('SOCIAL-66 10 write and delete comment ${look.name}', (tester) async {
      final s = story();
      await show(tester, CommunityCommentsScreen(api: s.api, post: s.post('words')));
      final words = ne ? 'यो समाचारले खुसी लाग्यो।' : 'This news made me smile.';
      await tester.enterText(find.byType(TextField), words);
      tester.testTextInput.hide();
      await snap(tester, '10-comment-writing');
      await _tap(tester, find.byTooltip(ne ? 'पठाउनुहोस्' : 'Send comment'));
      expect(s.comments.single['content'], words);
      await snap(tester, '10-comment-sent');
      await _tap(tester, find.byTooltip(ne ? 'टिप्पणी हटाउनुहोस्' : 'Remove comment'));
      await snap(tester, '10-delete-check');
      await _key(tester, 'comment-remove-confirm');
      expect(s.removed, isTrue); expect(s.comments, isEmpty);
      await snap(tester, '10-comment-deleted');
    });
    testWidgets('SOCIAL-66 11 other and own post menus ${look.name}', (tester) async {
      // MISSING: 11 Hide post; the other-person menu offers Report and Block.
      for (final mine in [false, true]) {
        final s = story()..mine = mine;
        await show(tester, CommunityScreen(apiService: s.api));
        await _key(tester, 'post-menu-words');
        expect(find.text(mine ? (ne ? 'सम्पादन' : 'Edit') : (ne ? 'रिपोर्ट' : 'Report')), findsOneWidget);
        await snap(tester, mine ? '11-own-menu' : '11-other-menu');
        await close(tester);
      }
    });
    testWidgets('SOCIAL-66 12 empty chats and unread ${look.name}', (tester) async {
      for (final empty in [true, false]) {
        await show(tester, ChatScreen(apiService: story(empty: empty).api));
        await snap(tester, empty ? '12-chats-empty' : '12-chats-unread');
        await close(tester);
      }
    });
    testWidgets('SOCIAL-66 13 everyday chat messages ${look.name}', (tester) async {
      // MISSING: 13 inline chat photo; photos render Download attachment.
      final s = story();
      final messages = [
        s.message('long', 1, '${s.words}\n${s.words}\n${s.words}'),
        s.message('short', 2, ne ? 'राम्रो छ।' : 'Lovely.', own: true),
        {...s.message('photo', 3, ne ? 'बगैँचाको फोटो' : 'Garden photo'),
          'attachment': {'id': 'photo-asset', 'mimeType': 'image/png', 'byteSize': base64Decode(_png).length, 'fileName': 'garden.png'}},
        {...s.message('voice', 4, 'Voice message'),
          'attachment': {'id': 'voice-asset', 'mimeType': 'audio/mp4', 'byteSize': 3, 'fileName': 'hello.m4a', 'durationSeconds': 42}},
        {...s.message('event', 5, ''), 'eventCard': {
          'eventId': 'gathering', 'available': true, 'title': ne ? 'परीक्षण परिवारको भेट' : 'Test family gathering',
          'isAllDay': true, 'eventType': 'GENERAL_EVENT', 'lifecycleState': 'ACTIVE',
          // No date supplied: the app must show its real unavailable state.
        }},
      ];
      await chat(tester, s, messages);
      await snap(tester, '13-chat-newest');
      for (final id in ['voice', 'photo', 'short', 'long']) {
        final target = find.byKey(ValueKey('chat-message-$id'));
        await tester.scrollUntilVisible(target, -140, scrollable: find.byType(Scrollable).first);
        await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
        await snap(tester, '13-chat-$id');
      }
      await close(tester);
    });
    testWidgets('SOCIAL-66 14 reply and message not sent ${look.name}', (tester) async {
      final s = story();
      await chat(tester, s, [s.message('hello', 1, s.words)]);
      await tester.longPress(find.byKey(const ValueKey('chat-message-hello')));
      await tester.pumpAndSettle();
      await _tap(tester, find.text(ne ? 'जवाफ दिनुहोस्' : 'Reply'));
      await tester.enterText(find.byType(TextField), ne ? 'धन्यवाद।' : 'Thank you.');
      tester.testTextInput.hide();
      await snap(tester, '14-reply-writing');
      await _tap(tester, find.byTooltip(ne ? 'सन्देश पठाउनुहोस्' : 'Send message'));
      // The store refuses here: the words and the answered message stay.
      expect(find.text(ne ? 'धन्यवाद।' : 'Thank you.'), findsOneWidget);
      await snap(tester, '14-message-not-sent');
      await close(tester);
    });
    testWidgets('SOCIAL-66 15 family group members and leaving ${look.name}', (tester) async {
      final s = story();
      await show(tester, ChatScreen(apiService: s.api));
      await _tap(tester, find.text(s.group['title'] as String));
      s.connection.events.add({'type': 'snapshot', 'conversationId': conversation,
        'typingUserIds': <String>[], 'messages': [s.message('hello', 1, s.words)]});
      await tester.pumpAndSettle();
      final menu = find.byTooltip(ne ? 'कुराकानी विकल्पहरू' : 'Conversation options');
      await _tap(tester, menu);
      await _tap(tester, find.text(ne ? 'समूह जानकारी' : 'Group information'));
      await snap(tester, '15-group-information');
      final member = find.textContaining(ne ? 'हरि परीक्षण' : 'Hari Test');
      await tester.scrollUntilVisible(member, 160, scrollable: find.byType(Scrollable).last);
      await Scrollable.ensureVisible(tester.element(member), alignment: 0.5);
      await snap(tester, '15-group-members');
      Navigator.of(tester.element(find.byType(Scrollable).last)).pop(); await tester.pumpAndSettle();
      await _tap(tester, menu);
      await _tap(tester, find.text(ne ? 'कुराकानी छोड्नुहोस्' : 'Leave conversation'));
      expect(s.left, isFalse);
      await snap(tester, '15-leave-check');
      await _tap(tester, find.widgetWithText(FilledButton, ne ? 'छोड्नुहोस्' : 'Leave'));
      expect(s.left, isTrue);
      expect(find.byType(ChatScreen), findsOneWidget);
      await snap(tester, '15-left-group');
      await close(tester);
    });
    testWidgets('SOCIAL-66 16 new chat choose relative ${look.name}', (tester) async {
      final s = story(empty: true);
      await show(tester, ChatScreen(apiService: s.api));
      await _tap(tester, find.byTooltip(ne ? 'नयाँ सन्देश' : 'New message'));
      await tester.enterText(find.byType(TextField), ne ? 'आशा' : 'Asha');
      await tester.pump(const Duration(milliseconds: 400));
      tester.testTextInput.hide(); await tester.pumpAndSettle();
      expect(find.text(ne ? 'आशा परीक्षण' : 'Asha Test'), findsOneWidget);
      await snap(tester, '16-choose-relative');
    });
    testWidgets('SOCIAL-66 17 older reader keyboard open ${look.name}', (tester) async {
      final s = story();
      await chat(tester, s, [s.message('hello', 1, s.words), s.message('answer', 2, ne ? 'सबैलाई नमस्ते।' : 'Namaste everyone.', own: true)]);
      await tester.enterText(find.byType(TextField), ne ? 'म पनि खुसी छु।' : 'I am happy too.');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      addTearDown(tester.view.resetViewInsets);
      await tester.showKeyboard(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await snap(tester, '17-older-reader-keyboard');
      await close(tester);
    });
  }
}
