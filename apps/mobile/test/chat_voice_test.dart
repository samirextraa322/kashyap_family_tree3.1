import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/services/voice_audio.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'support/fake_voice_audio.dart';

class _Page {
  final api = <http.Request>[];
  final voice = FakeVoiceAudio();
  final chat = FakeChatConnection();
  late final ChatTestApi service;
}

Future<_Page> _open(WidgetTester tester,
    {bool capability = true, http.Response Function(http.Request)? reply, List<Map<String, dynamic>>? messages}) async {
  final page = _Page();
  page.service = ChatTestApi(page.chat, MockClient((request) async {
    page.api.add(request);
    if (reply != null) return reply(request);
    final path = request.url.path;
    if (path.endsWith('/attachment-intents')) {
      return http.Response(jsonEncode({'intentId': 'intent-1', 'upload': {'url': '/chat/attachment-uploads/intent-1?expires=1&sig=abc'}}), 201);
    }
    if (request.method == 'PUT') return http.Response('{}', 200);
    if (path.endsWith('/attachment')) return http.Response.bytes([9, 9, 9], 200);
    return http.Response('{"id":"m-new"}', 201);
  }))
    ..caps = Capabilities(chatVoiceMessages: capability);
  page.service.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature');
  addTearDown(page.service.dispose);
  await tester.pumpWidget(MaterialApp(
    home: ChatConversationScreen(
      api: page.service,
      conversation: const {'id': conversation, 'title': 'Fictional family', 'type': 'DIRECT', 'isParticipant': true},
      userId: 'viewer',
      voiceAudio: page.voice,
    ),
  ));
  await tester.pump();
  await tester.pump();
  if (messages != null) {
    page.chat.events.add({'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[], 'messages': messages});
    await tester.pump();
    await tester.pump();
  }
  return page;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _tapRecord(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('voice-record')));
  await tester.pumpAndSettle();
  // First tap shows the plain microphone notice before Android asks.
  final ok = find.byKey(const Key('mic-notice-continue'));
  if (ok.evaluate().isNotEmpty) {
    await tester.tap(ok);
  }
  await tester.pump();
  await tester.pump();
}

Map<String, dynamic> _voiceMessage(String id, int sequence) => {
      'id': id,
      'senderUserId': 'asha',
      'sequence': sequence,
      'content': 'आवाज सन्देश',
      'isDeleted': false,
      'readByUserIds': <String>[],
      'deliveredToUserIds': <String>[],
      'attachment': {'id': 'a-$id', 'mimeType': 'audio/mp4', 'byteSize': 3, 'fileName': 'x.m4a', 'durationSeconds': 42},
    };

void main() {
  testWidgets('The microphone replaces send only for an empty box on a server that takes voice', (tester) async {
    await _open(tester);
    expect(find.byKey(const Key('voice-record')), findsOneWidget);
    expect(find.byTooltip('Send message'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Namaste');
    await tester.pump();
    expect(find.byKey(const Key('voice-record')), findsNothing);
    expect(find.byTooltip('Send message'), findsOneWidget);
    await _close(tester);
    await _open(tester, capability: false);
    expect(find.byKey(const Key('voice-record')), findsNothing);
    expect(find.byTooltip('Send message'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('Record then send uploads through an intent with the length', (tester) async {
    final page = await _open(tester);
    await _tapRecord(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Recording'), findsOneWidget);
    expect(find.text('0:02'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byKey(const Key('voice-send')));
    await tester.pumpAndSettle();
    expect(page.voice.calls, containsAllInOrder(['start', 'stop']));
    expect(page.api.map((r) => '${r.method} ${r.url.path.split('/').sublist(r.url.path.split('/').indexOf('chat')).join('/')}'), [
      'POST chat/conversations/$conversation/attachment-intents',
      'PUT chat/attachment-uploads/intent-1',
      'POST chat/conversations/$conversation/attachments',
    ]);
    expect(jsonDecode(page.api[0].body), {'mimeType': 'audio/mp4', 'byteSize': 4, 'durationSeconds': 4});
    expect(page.api[1].bodyBytes, [1, 2, 3, 4]);
    expect(page.api[1].headers['Content-Type'], 'audio/mp4');
    expect(page.api[1].url.query, 'expires=1&sig=abc');
    final sent = jsonDecode(page.api[2].body) as Map;
    expect(sent.keys, unorderedEquals(['content', 'clientMessageId', 'intentId']));
    expect(sent['content'], 'Voice message');
    expect(find.byType(TextField), findsOneWidget);
    await _close(tester);
  });

  testWidgets('An upload address on another server is refused', (tester) async {
    for (final target in ['//elsewhere.example.test/x', r'/\elsewhere.example.test/x']) {
      final page = await _open(tester, reply: (_) => http.Response(jsonEncode({'intentId': 'intent-1', 'upload': {'url': target}}), 201));
      await _tapRecord(tester);
      await tester.tap(find.byKey(const Key('voice-send')));
      await tester.pumpAndSettle();
      expect(page.api.where((r) => r.method == 'PUT'), isEmpty);
      // It keeps trying after the chat is left, so the app is closed here.
      page.service.chatOutbox.stop();
      await _close(tester);
    }
  });

  testWidgets('A failed upload stays queued as a voice message', (tester) async {
    final page = await _open(tester, reply: (_) => http.Response('{}', 503));
    await _tapRecord(tester);
    await tester.tap(find.byKey(const Key('voice-send')));
    await tester.pumpAndSettle();
    expect(find.text('Voice message · 0:04'), findsOneWidget);
    expect(find.textContaining('Not sent yet. Trying again.'), findsOneWidget);
    page.service.chatOutbox.stop();
    await _close(tester);
  });

  testWidgets('Delete discards and sends nothing', (tester) async {
    final page = await _open(tester);
    await _tapRecord(tester);
    await tester.tap(find.byKey(const Key('voice-delete')));
    await tester.pumpAndSettle();
    expect(page.voice.calls, contains('cancel'));
    expect(page.api, isEmpty);
    expect(find.byKey(const Key('voice-record')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('Under one second is dropped with a gentle hint', (tester) async {
    final page = await _open(tester);
    page.voice.recording = VoiceRecording(Uint8List.fromList([1]), 600);
    await _tapRecord(tester);
    await tester.tap(find.byKey(const Key('voice-send')));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('too short'), findsOneWidget);
    expect(page.api, isEmpty);
    expect(find.byKey(const Key('voice-record')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('Recording stops by itself at five minutes and waits to be sent or deleted', (tester) async {
    final page = await _open(tester);
    page.voice.recording = VoiceRecording(Uint8List.fromList([1, 2]), 300000);
    await _tapRecord(tester);
    await tester.pump(const Duration(seconds: 299));
    expect(page.voice.calls, isNot(contains('stop')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(page.voice.calls, contains('stop'));
    expect(find.text('Ready to send'), findsOneWidget);
    expect(find.text('5:00'), findsOneWidget);
    expect(page.api, isEmpty);
    expect(find.byKey(const Key('voice-delete')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('A call or the background keeps what was recorded', (tester) async {
    final page = await _open(tester);
    await _tapRecord(tester);
    page.voice.emit(VoiceEventType.recordingStopped, page.voice.recording);
    await tester.pump();
    expect(find.text('Ready to send'), findsOneWidget);
    expect(page.api, isEmpty);
    await _close(tester);
  });

  testWidgets('Leaving the page while recording discards it', (tester) async {
    final page = await _open(tester);
    await _tapRecord(tester);
    await _close(tester);
    expect(page.voice.calls, contains('cancel'));
    expect(page.api, isEmpty);
  });

  testWidgets('A refused microphone explains and offers settings', (tester) async {
    final page = await _open(tester);
    page.voice.startResult = VoiceStart.denied;
    expect(page.voice.calls, isEmpty, reason: 'nothing is asked before the first tap');
    await _tapRecord(tester);
    await tester.pumpAndSettle();
    expect(find.text('Allow the microphone'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(page.voice.calls, contains('openSettings'));
    expect(find.byKey(const Key('voice-record')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('Plays only when asked, one at a time, downloading once', (tester) async {
    final page = await _open(tester, messages: [_voiceMessage('one', 1), _voiceMessage('two', 2)]);
    expect(page.voice.calls, isEmpty, reason: 'never autoplay');
    expect(page.api, isEmpty);
    expect(find.text('आवाज सन्देश'), findsNothing);
    expect(find.text('Voice message'), findsNWidgets(2));
    expect(find.text('0:42'), findsNWidgets(2));
    final one = find.byKey(const ValueKey('voice-play-one'));
    await tester.tap(one);
    await tester.pump();
    await tester.pump();
    expect(page.voice.calls, contains('play 3'));
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.tap(one);
    await tester.pump();
    expect(page.voice.calls.last, 'pause');
    await tester.tap(one);
    await tester.pump();
    expect(page.voice.calls.last, 'resume');
    await tester.tap(find.byKey(const ValueKey('voice-play-two')));
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Pause'), findsOneWidget);
    page.voice.emit(VoiceEventType.playbackDone);
    await tester.pump();
    expect(find.byTooltip('Pause'), findsNothing);
    final downloads = page.api.length;
    await tester.tap(one);
    await tester.pump();
    await tester.pump();
    expect(page.api.length, downloads);
    page.voice.calls.clear();
    await _close(tester);
    expect(page.voice.calls, contains('stopPlayback'));
  });

  testWidgets('A failed download offers a retry', (tester) async {
    var fail = true;
    final page = await _open(tester,
        messages: [_voiceMessage('one', 1)],
        reply: (_) => fail ? http.Response('{}', 500) : http.Response.bytes([1], 200));
    await tester.tap(find.byKey(const ValueKey('voice-play-one')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Could not play'), findsOneWidget);
    fail = false;
    await tester.tap(find.byTooltip('Try again'));
    await tester.pump();
    await tester.pump();
    expect(page.voice.calls, contains('play 1'));
    await _close(tester);
  });

  testWidgets('The conversation list shows who wrote what last', (tester) async {
    for (final voice in [true, false]) {
      final api = ChatTestApi(FakeChatConnection(), MockClient((request) async {
        if (request.url.path.endsWith('/chat/conversations')) {
          return http.Response(jsonEncode([
            {'id': conversation, 'type': 'GROUP', 'title': 'Fictional family', 'isParticipant': true, 'unreadCount': 0, 'lastMessage': {
              'kind': voice ? 'VOICE' : 'TEXT', 'text': voice ? '' : 'See you\nthere', 'isMine': !voice,
              'senderName': 'Sita', 'senderNameNepali': null, 'senderNameEnglish': 'Sita', 'createdAt': '2026-12-24T08:11:20.180Z',
            }}
          ]), 200);
        }
        return http.Response('{"id":"viewer","user":{"id":"viewer"}}', 200);
      }));
      api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature');
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(key: ValueKey(voice), home: ChatScreen(apiService: api)));
      await tester.pumpAndSettle();
      expect(find.text('Sita: Voice message'), voice ? findsOneWidget : findsNothing);
      expect(find.text('You: See you there'), voice ? findsNothing : findsOneWidget);
    }
  });

}
