import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/chat/chat_photo.dart';
import 'package:kashyap_mobile/widgets/chat_parts.dart';

import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'support/pictures.dart' show looks, loadFonts, picture, pumpSmall;

// Fictional solid green 120x80 PNG, generated for this test.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAHgAAABQCAIAAABd+SbeAAAAqElEQVR4nO3QAQkAIADAMOMYxzjGt4XCHTzA2Zh76ULj+cEngQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnQr0KBbgQbdCjToVqBBtwINuhVo0K1Ag24FGnSrAwzJKg43K+SFAAAAAElFTkSuQmCC';
Uint8List get _bytes => base64Decode(_png);
Map<String, dynamic> _message(String id, int sequence,
        {String content = 'Attachment',
        String mime = 'image/png',
        bool deleted = false}) =>
    {
      'id': id,
      'sequence': sequence,
      'senderUserId': 'fictional-sender',
      'senderName': 'Tara',
      'content': content,
      'isDeleted': deleted,
      'readByUserIds': <String>[],
      'deliveredToUserIds': <String>[],
      'attachment': {
        'id': 'asset-$id',
        'mimeType': mime,
        'fileName': 'fictional.png'
      },
    };

class _Page {
  final chat = FakeChatConnection();
  final requests = <http.Request>[];
  late final ChatTestApi api;
  void snapshot(List<Map<String, dynamic>> messages) => chat.events.add({
        'type': 'snapshot',
        'conversationId': conversation,
        'typingUserIds': <String>[],
        'messages': messages,
      });
  List<http.Request> get photos =>
      requests.where((r) => r.url.path.endsWith('/attachment')).toList();
}

Future<_Page> _open(
  WidgetTester tester, {
  List<Map<String, dynamic>>? messages,
  Future<http.Response> Function(http.Request)? response,
  String language = 'en',
  bool dark = false,
  Future<void> Function(ChatTestApi)? prepare,
}) async {
  final page = _Page();
  page.api = ChatTestApi(page.chat, MockClient((request) async {
    page.requests.add(request);
    if (response != null) return response(request);
    if (request.url.path.endsWith('/attachment')) {
      return http.Response.bytes(_bytes, 200);
    }
    return http.Response('{}', 200);
  }));
  page.api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({
        'sub': 'viewer'
      })))}.signature');
  addTearDown(page.api.dispose);
  if (prepare != null) await prepare(page.api);
  await pumpSmall(
      tester,
      ChatConversationScreen(
          api: page.api,
          conversation: const {
            'id': conversation,
            'title': 'Fictional chat',
            'type': 'DIRECT',
            'isParticipant': true
          },
          userId: 'viewer'),
      language: language,
      dark: dark);
  await tester.pump();
  await tester.pump();
  if (messages != null) {
    page.snapshot(messages);
    await _loaded(tester);
  }
  return page;
}

Future<void> _loaded(WidgetTester tester) async {
  // Let the engine inspect/decode the made-up PNG outside the fake async clock.
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  }
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUpAll(loadFonts);
  testWidgets(
      'CHATPHOTO-67 picture, shape, caption, semantics, viewer and long press',
      (tester) async {
    final page = await _open(tester, messages: [_message('photo', 1)]);
    expect(find.byType(ChatPhoto), findsOneWidget);
    expect(find.text('Attachment'), findsNothing);
    expect(find.text('Download attachment'), findsNothing);
    expect(page.photos.single.url.queryParameters['variant'], 'display');
    final image = find.descendant(
        of: find.byType(ChatPhoto), matching: find.byType(Image));
    expect(image, findsOneWidget);
    final size = tester.getSize(image);
    expect(size.height, closeTo(size.width / 1.5, 1));
    expect(size.height, lessThanOrEqualTo(280));
    expect((tester.widget<Image>(image).image as ResizeImage).width,
        size.width.round());
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Photo from Tara'), findsOneWidget);
    semantics.dispose();
    await tester.tap(image);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Save to phone'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatPhoto), findsOneWidget);
    await tester.longPress(image);
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Report message'), findsOneWidget);
    expect(page.photos, hasLength(1));
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 scrolling away and back reuses screen bytes',
      (tester) async {
    final messages = [
      for (var i = 0; i < 20; i++)
        _message('text-$i', i + 2,
            content: 'Fictional words $i', mime: 'application/pdf')
    ];
    final page =
        await _open(tester, messages: [_message('photo', 1), ...messages]);
    // Force both ends of the lazily mounted list into view.
    final list = find.byType(ListView).first;
    await tester.drag(list, const Offset(0, 10000));
    await _loaded(tester);
    await tester.drag(list, const Offset(0, -10000));
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, 10000));
    await _loaded(tester);
    expect(find.byType(ChatPhoto), findsOneWidget);
    expect(page.photos, hasLength(1));
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 at most two downloads and quiet placeholder',
      (tester) async {
    final waits = <Completer<http.Response>>[];
    final page = await _open(tester,
        messages: [for (var i = 0; i < 3; i++) _message('p$i', i + 1)],
        response: (r) async {
      if (!r.url.path.endsWith('/attachment')) return http.Response('{}', 200);
      final wait = Completer<http.Response>();
      waits.add(wait);
      return wait.future;
    });
    expect(waits, hasLength(2));
    expect(
        find.descendant(
            of: find.byType(ChatPhoto),
            matching: find.byType(CircularProgressIndicator)),
        findsNothing);
    expect(tester.getSize(find.byType(ChatPhoto).first).height, 180);
    waits.first.complete(http.Response.bytes(_bytes, 200));
    await _loaded(tester);
    expect(waits, hasLength(3));
    for (final wait in waits.skip(1)) {
      wait.complete(http.Response.bytes(_bytes, 200));
    }
    await _loaded(tester);
    expect(page.photos, hasLength(3));
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 the small copy is not ready: the photo itself',
      (tester) async {
    final page = await _open(tester,
        messages: [_message('photo', 1)],
        response: (r) async => !r.url.path.endsWith('/attachment')
            ? http.Response('{}', 200)
            : r.url.queryParameters['variant'] == 'display'
                ? http.Response('{}', 503)
                : http.Response.bytes(_bytes, 200));
    expect(
        find.descendant(
            of: find.byType(ChatPhoto), matching: find.byType(Image)),
        findsOneWidget);
    expect(page.photos, hasLength(2));
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 failure retries just that photo', (tester) async {
    var attempts = 0;
    final page = await _open(tester, messages: [_message('photo', 1)],
        response: (r) async {
      if (!r.url.path.endsWith('/attachment')) return http.Response('{}', 200);
      return ++attempts == 1
          ? http.Response('{}', 500)
          : http.Response.bytes(_bytes, 200);
    });
    final retry = find.text('Photo did not load · Try again');
    expect(retry, findsOneWidget);
    expect(
        tester
            .getSize(
                find.ancestor(of: retry, matching: find.byType(TextButton)))
            .height,
        greaterThanOrEqualTo(48));
    await tester.tap(retry);
    await _loaded(tester);
    expect(
        find.descendant(
            of: find.byType(ChatPhoto), matching: find.byType(Image)),
        findsOneWidget);
    expect(page.photos, hasLength(2));
    await _close(tester);
  });

  for (final status in [403, 404, 410]) {
    testWidgets('CHATPHOTO-67 unavailable $status has words without retry',
        (tester) async {
      await _open(tester,
          messages: [_message('photo', 1)],
          response: (_) async => http.Response('{}', status));
      expect(find.text('Photo not available'), findsOneWidget);
      expect(find.text('Photo did not load · Try again'), findsNothing);
      await _close(tester);
    });
  }

  testWidgets('CHATPHOTO-67 account change during load never reveals bytes',
      (tester) async {
    final wait = Completer<http.Response>();
    final page = await _open(tester,
        messages: [_message('photo', 1)], response: (_) => wait.future);
    page.api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'another-viewer'
        })))}.signature');
    wait.complete(http.Response.bytes(_bytes, 200));
    await _loaded(tester);
    expect(
        find.descendant(
            of: find.byType(ChatPhoto), matching: find.byType(Image)),
        findsNothing);
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 deleted and hidden rows reveal no photo',
      (tester) async {
    final page = await _open(tester, messages: [_message('photo', 1)]);
    page.snapshot([
      _message('photo', 1, deleted: true),
      {..._message('hidden', 2), 'isHidden': true}
    ]);
    await _loaded(tester);
    expect(find.byType(ChatPhoto), findsNothing);
    expect(page.photos, hasLength(1));
    await _close(tester);
  });

  testWidgets(
      'CHATPHOTO-67 PDF keeps worded download; real photo caption survives',
      (tester) async {
    await _open(tester, messages: [
      _message('photo', 1, content: 'Fictional garden'),
      _message('pdf', 2, mime: 'application/pdf')
    ]);
    expect(find.text('Fictional garden'), findsOneWidget);
    expect(find.text('Download attachment'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 chosen photo and queued photo use local bytes',
      (tester) async {
    final methods = <String>[];
    const channel = MethodChannel('kashyap/chat_attachments');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      methods.add(call.method);
      return {
        'mimeType': 'image/png',
        'dataBase64': _png,
        'fileName': 'fictional.png',
      };
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final page =
        await _open(tester, response: (_) async => http.Response('{}', 503));
    await tester.tap(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.clip).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-attach-photo')));
    await _loaded(tester);
    final picked = find.byWidgetPredicate(
        (w) => w is Image && w.width == 72 && w.height == 72);
    expect(picked, findsOneWidget);
    // The phone's picker that makes big photos smaller.
    expect(methods, ['pickPhoto']);
    await page.api.chatOutbox.enqueue(conversation, 'Attachment',
        attachment: {'mimeType': 'image/png', 'dataBase64': _png});
    await _loaded(tester);
    expect(find.byWidgetPredicate((w) => w is Image && w.height == 96),
        findsOneWidget);
    expect(find.text('Attachment'), findsNothing);
    expect(find.textContaining('Not sent yet'), findsOneWidget);
    page.api.chatOutbox.stop();
    await _close(tester);
  });

  for (final look in looks) {
    testWidgets('CHATPHOTO-67 320px text 2.0 ${look.name}', (tester) async {
      await _open(tester,
          language: look.language,
          dark: look.dark,
          messages: [_message('photo', 1, content: 'संलग्न फाइल')]);
      expect(find.byType(ChatPhoto), findsOneWidget);
      expect(find.text('संलग्न फाइल'), findsNothing);
      expect(tester.takeException(), isNull);
      await picture(tester, 'chatphoto-${look.name}');
      await tester.tap(find.byType(ChatPhoto));
      await tester.pumpAndSettle();
      expect(
          find.text(
              look.language == 'ne' ? 'फोनमा राख्नुहोस्' : 'Save to phone'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('CHATPHOTO-67 family capture changes while loading',
      (tester) async {
    final wait = Completer<http.Response>();
    final page = await _open(tester,
        messages: [_message('photo', 1)],
        prepare: (api) async {
          await api.familyPlaces.capability(true);
          await api.familyPlaces.acceptDirectory({
            'families': [
              {
                'familyId': 'fictional-a',
                'personId': 'person-a',
                'isActive': true
              },
              {'familyId': 'fictional-b', 'personId': 'person-b'},
            ]
          });
        },
        response: (_) => wait.future);
    await page.api.familyPlaces.choose('fictional-b');
    wait.complete(http.Response.bytes(_bytes, 200));
    await _loaded(tester);
    expect(
        find.descendant(
            of: find.byType(ChatPhoto), matching: find.byType(Image)),
        findsNothing);
    await _close(tester);
  });

  testWidgets(
      'CHATPHOTO-67 screen cache deduplicates and evicts least recently used above 24 MB',
      (tester) async {
    final calls = <String>[];
    final cache = ChatPhotos(
        current: () => true,
        load: (id) async {
          calls.add(id);
          // Valid PNG with padding: five 5 MB files exceed the 24 MB limit.
          return Uint8List(5 * 1024 * 1024)..setRange(0, _bytes.length, _bytes);
        });
    addTearDown(cache.dispose);
    for (final id in ['a', 'b', 'c', 'd']) {
      cache.request(id);
      cache.request(id);
      await _loaded(tester);
      expect(cache.peek(id), isNotNull);
    }
    cache.peek('a');
    cache.request('e');
    await _loaded(tester);
    expect(calls, ['a', 'b', 'c', 'd', 'e']);
    expect(cache.peek('b'), isNull);
    expect(cache.peek('a'), isNotNull);
    cache.retain({'e'});
    expect(cache.peek('a'), isNull);
    expect(cache.peek('e'), isNotNull);
  });

  testWidgets(
      'CHATPHOTO-67 save uses the original attachment and existing phone channel',
      (tester) async {
    const channel = MethodChannel('kashyap/chat_attachments');
    final saves = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      saves.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final page = await _open(tester, messages: [_message('photo', 1)]);
    expect(saves, isEmpty);
    await tester.tap(find.byType(ChatPhoto));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save to phone'));
    await tester.pumpAndSettle();
    expect(page.photos, hasLength(2));
    expect(page.photos.last.url.queryParameters, isEmpty);
    expect(saves.single.method, 'save');
    expect((saves.single.arguments as Map)['dataBase64'], _png);
    await _close(tester);
  });

  testWidgets(
      'CHATPHOTO-67 caption placeholders in either language and real words',
      (tester) async {
    for (final content in [
      'Attachment',
      'संलग्न फाइल',
      '',
      'Fictional caption'
    ]) {
      await _open(tester, messages: [_message('photo', 1, content: content)]);
      if (content.isNotEmpty) {
        expect(find.text(content),
            content == 'Fictional caption' ? findsOneWidget : findsNothing);
      }
      await _close(tester);
    }
  });

  testWidgets('CHATPHOTO-67 unknown quote kind keeps supplied words',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Text(chatQuotePreview(context,
                kind: 'TEXT', content: 'Attachment')))));
    expect(find.text('Attachment'), findsOneWidget);
  });

  for (final look in looks) {
    testWidgets('CHATPHOTO-67 worded retry and unavailable ${look.name}',
        (tester) async {
      await _open(tester,
          language: look.language,
          dark: look.dark,
          messages: [_message('photo', 1)],
          response: (_) async => http.Response('{}', 503));
      expect(
          find.text(look.language == 'ne'
              ? 'फोटो आएन · फेरि हेर्नुहोस्'
              : 'Photo did not load · Try again'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
      await _open(tester,
          language: look.language,
          dark: look.dark,
          messages: [_message('photo', 1)],
          response: (_) async => http.Response('{}', 404));
      expect(
          find.text(look.language == 'ne'
              ? 'फोटो उपलब्ध छैन'
              : 'Photo not available'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets(
        'CHATPHOTO-67 list knows photos, preserves real words and leaves unknown kind ${look.name}',
        (tester) async {
      final api = ChatTestApi(FakeChatConnection(), MockClient((r) async {
        if (r.url.path == '/chat/conversations') {
          return http.Response(
              jsonEncode([
                for (final row in [
                  {'id': 'photo', 'kind': 'PHOTO', 'text': 'Attachment'},
                  {
                    'id': 'caption',
                    'kind': 'PHOTO',
                    'text': 'Fictional garden'
                  },
                  {'id': 'unknown', 'kind': 'TEXT', 'text': 'Attachment'},
                ])
                  {
                    'id': row['id'],
                    'title': 'Fictional chat',
                    'type': 'DIRECT',
                    'isParticipant': true,
                    'lastMessage': row
                  },
              ]),
              200);
        }
        return http.Response('{"id":"viewer"}', 200);
      }));
      api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({
            'sub': 'viewer'
          })))}.signature');
      addTearDown(api.dispose);
      await pumpSmall(tester, ChatScreen(apiService: api),
          language: look.language, dark: look.dark, height: 1000);
      await tester.pumpAndSettle();
      expect(
          find.text(look.language == 'ne' ? 'फोटो' : 'Photo'), findsOneWidget);
      expect(find.text('Fictional garden'), findsOneWidget);
      expect(find.text('Attachment'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets(
      'CHATPHOTO-67 quotes identify photos only with supplied picture data',
      (tester) async {
    for (final kind in ['PHOTO', 'TEXT']) {
      await _open(tester, messages: [
        {
          ..._message('answer', 2,
              content: 'Fictional answer', mime: 'application/pdf'),
          'replyTo': {
            'available': true,
            'id': 'quoted',
            'senderName': 'Tara',
            'kind': kind,
            'content': 'Attachment'
          },
        }
      ]);
      expect(
          find.text(kind == 'PHOTO' ? 'Photo' : 'Attachment'), findsOneWidget);
      await _close(tester);
    }
  });

  testWidgets('CHATPHOTO-67 chosen PDF keeps its file name', (tester) async {
    const channel = MethodChannel('kashyap/chat_attachments');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => {
              'mimeType': 'application/pdf',
              'dataBase64': 'JVBERi0xLjc=',
              'fileName': 'fictional.pdf',
            });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await _open(tester);
    await tester.tap(find.byTooltip('Attach file'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-attach-file')));
    await tester.pumpAndSettle();
    expect(find.text('fictional.pdf'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 tall picture stops at 280 and covers',
      (tester) async {
    final tall = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAFAAAAGQCAIAAAC27HD6AAAByUlEQVR4nO3PAQkAIBDAQIOZxCTGN4awP1iA3drnjmp9PwAGBgYGBgYeE3A94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9YDrAdcDrgdcD7gecD3gesD1gOsB1wOuB1wPuB5wPeB6wPWA6wHXA64HXA+4HnA94HrA9R4dsd2um0xvrQAAAABJRU5ErkJggg==');
    await _open(tester,
        messages: [_message('photo', 1)],
        response: (_) async => http.Response.bytes(tall, 200));
    final image = find.descendant(
        of: find.byType(ChatPhoto), matching: find.byType(Image));
    expect(tester.getSize(image).height, 280);
    expect(tester.widget<Image>(image).fit, BoxFit.cover);
    await _close(tester);
  });

  testWidgets('CHATPHOTO-67 supplied photo kind gives photo quote words',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Text(chatQuotePreview(context,
                kind: 'PHOTO', content: 'Attachment')))));
    expect(find.text('Photo'), findsOneWidget);
  });
}
