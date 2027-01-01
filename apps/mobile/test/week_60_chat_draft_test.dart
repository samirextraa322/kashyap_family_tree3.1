import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/family_places.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/services/unsent_words.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'chat_screen_test.dart' show FakeChatConnection;
import 'native_session_test.dart' show MemorySessionStore;
import 'support/pictures.dart' show loadFonts;

class BlockingDraftStore extends MemoryUnsentWordsStore {
  Completer<void>? gate;
  bool fail = false;

  @override
  Future<void> write(String value) async {
    final waiting = gate;
    if (waiting != null) {
      await waiting.future;
    }
    if (fail) {
      throw StateError('Fictional draft storage unavailable');
    }
    await super.write(value);
  }
}

class DraftChatApi extends GenealogyApiService {
  DraftChatApi(UnsentWordsStore store, {MemoryChatOutboxStore? outbox, http.Client? client})
      : super(
          sessionStore: MemorySessionStore(),
          unsentWordsStore: store,
          chatOutboxStore: outbox ?? MemoryChatOutboxStore(),
          familyPlacesStore: MemoryFamilyPlacesStore(),
          client: client ?? MockClient((_) async => http.Response('{}', 503)),
        );

  FakeChatConnection? connection;
  @override
  Future<ChatConnection> openChatConnection() async =>
      connection = FakeChatConnection();

  @override
  Future<Capabilities> capabilities() async => Capabilities.none;
}

class WaitingOutboxStore extends MemoryChatOutboxStore {
  Completer<void>? gate;
  bool reject = false;
  @override
  Future<void> write(String value) async {
    final waiting = gate;
    if (waiting != null) {
      await waiting.future;
      gate = null;
      if (reject) {
        throw StateError('Fictional storage unavailable');
      }
    }
    await super.write(value);
  }
}

String token(String owner) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': owner
        })))}.signature';
const chatA = '11111111-1111-4111-8111-111111111111';
const chatB = '22222222-2222-4222-8222-222222222222';

Future<void> openChat(WidgetTester tester, DraftChatApi api, String language,
    Brightness brightness,
    {String id = chatA, String? initialDraft, String? questionId}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: AppTheme.forLanguage(brightness, nepali: language == 'ne'),
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: child!),
    home: ChatConversationScreen(
        api: api,
        conversation: {
          'id': id,
          'title': 'Fictional chat',
          'type': 'GROUP',
          'isParticipant': true
        },
        userId: api.chatAccountId!,
        initialDraft: initialDraft,
        initialQuestionId: questionId),
  ));
  await tester.pumpAndSettle();
}

Future<void> leaveChat(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

String words(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

void main() {
  setUpAll(loadFonts);
  for (final language in ['en', 'ne']) {
    for (final brightness in Brightness.values) {
      for (final success in [false, true]) {
        for (final leave in [false, true]) {
          for (final changedBeginning in [false, true]) {
            testWidgets(
                'WEEK-60-03 pending enqueue retains newer words '
                '$language ${brightness.name} success=$success leave=$leave changed=$changedBeginning',
                (tester) async {
              addTearDown(tester.view.reset);
              final outbox = WaitingOutboxStore();
              final api = DraftChatApi(MemoryUnsentWordsStore(), outbox: outbox)
                ..setAuthToken(token('fictional-member'));
              addTearDown(api.dispose);
              await openChat(tester, api, language, brightness);
              await tester.enterText(find.byType(TextField), 'Fictional sent');
              await tester.pump();
              tester.testTextInput.log.clear();
              final gate = Completer<void>();
              outbox.gate = gate;
              outbox.reject = !success;
              await tester.tap(find.byTooltip(
                  language == 'ne' ? 'सन्देश पठाउनुहोस्' : 'Send message'));
              await tester.pump();
              expect(tester.widget<TextField>(find.byType(TextField)).readOnly,
                  isFalse);
              expect(tester.testTextInput.isRegistered, isTrue);
              expect(
                  tester.testTextInput.log.where((call) => const {
                        'TextInput.clearClient',
                        'TextInput.setClient',
                        'TextInput.hide',
                      }.contains(call.method)),
                  isEmpty);
              final next = changedBeginning
                  ? 'Changed fictional words'
                  : 'Fictional sent next';
              await tester.enterText(find.byType(TextField), next);
              if (leave) {
                await leaveChat(tester);
              }
              gate.complete();
              await tester.pumpAndSettle();
              if (leave) {
                await openChat(tester, api, language, brightness);
              } else {
                expect(tester.testTextInput.isRegistered, isTrue);
                expect(
                    tester.testTextInput.log.where((call) => const {
                          'TextInput.clearClient',
                          'TextInput.setClient',
                          'TextInput.hide',
                        }.contains(call.method)),
                    isEmpty);
              }
              expect(
                  words(tester), success && !changedBeginning ? ' next' : next);
              final queued = await api.chatOutbox.list();
              expect(queued.length, success ? 1 : 0);
              if (success) {
                expect(queued.single.content, 'Fictional sent');
              }
              await leaveChat(tester);
              await openChat(tester, api, language, brightness);
              expect(
                  words(tester), success && !changedBeginning ? ' next' : next);
              expect(tester.takeException(), isNull);
              api.chatOutbox.stop();
              await leaveChat(tester);
            });
          }
        }
      }
      testWidgets(
          'WEEK-60-03 hanging or failing draft write does not hold up sending '
          '$language ${brightness.name}', (tester) async {
        addTearDown(tester.view.reset);
        final drafts = BlockingDraftStore()
          ..gate = Completer<void>()
          ..fail = true;
        var pumped = 0;
        final api = DraftChatApi(
          drafts,
          client: MockClient((request) async {
            if (request.method == 'POST' && request.url.path.endsWith('/messages')) {
              pumped++;
            }
            return http.Response('{}', 503);
          }),
        )..setAuthToken(token('fictional-member'));
        addTearDown(api.dispose);
        await openChat(tester, api, language, brightness);
        await tester.enterText(find.byType(TextField), 'Fictional sent');
        await tester.pump();
        await tester.tap(find.byTooltip(
            language == 'ne' ? 'सन्देश पठाउनुहोस्' : 'Send message'));
        await tester.pumpAndSettle();
        expect(words(tester), '');
        final queued = await api.chatOutbox.list();
        expect(queued.length, 1);
        expect(queued.single.content, 'Fictional sent');
        expect(pumped, greaterThanOrEqualTo(1));
        drafts.gate!.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        api.chatOutbox.stop();
        await leaveChat(tester);
      });
      testWidgets(
          'WEEK-60-03 reply and question stay with the waiting draft '
          '$language ${brightness.name}', (tester) async {
        addTearDown(tester.view.reset);
        final api = DraftChatApi(MemoryUnsentWordsStore())
          ..setAuthToken(token('fictional-member'));
        addTearDown(api.dispose);
        const question = '33333333-3333-4333-8333-333333333333';
        const parent = '44444444-4444-4444-8444-444444444444';
        await openChat(tester, api, language, brightness,
            initialDraft: 'Fictional question answer', questionId: question);
        api.connection!.events.add({
          'type': 'snapshot',
          'conversationId': chatA,
          'typingUserIds': <String>[],
          'messages': [
            {
              'id': parent,
              'senderUserId': 'fictional-other',
              'senderName': 'Fictional Relative',
              'sequence': 1,
              'content': 'Fictional older message',
              'isDeleted': false,
              'readByUserIds': <String>[],
              'deliveredToUserIds': <String>[]
            },
          ]
        });
        await tester.pumpAndSettle();
        final parentRow = find.byKey(const ValueKey('chat-message-$parent'));
        await tester.ensureVisible(parentRow);
        await tester.pumpAndSettle();
        await tester.longPress(parentRow);
        await tester.pumpAndSettle();
        await tester
            .tap(find.text(language == 'ne' ? 'जवाफ दिनुहोस्' : 'Reply'));
        await tester.pumpAndSettle();
        expect(words(tester), 'Fictional question answer');
        await leaveChat(tester);
        await openChat(tester, api, language, brightness, id: chatB);
        expect(words(tester), '');
        expect(find.byKey(const ValueKey('chat-reply-composer-bar')),
            findsNothing);
        await leaveChat(tester);
        await openChat(tester, api, language, brightness);
        expect(words(tester), 'Fictional question answer');
        expect(find.byKey(const ValueKey('chat-reply-composer-bar')),
            findsOneWidget);
        await tester.tap(find.byTooltip(
            language == 'ne' ? 'सन्देश पठाउनुहोस्' : 'Send message'));
        await tester.pumpAndSettle();
        final queued = await api.chatOutbox.list();
        expect(queued.single.replyToMessageId, parent);
        expect(queued.single.questionId, question);
        await leaveChat(tester);
        await openChat(tester, api, language, brightness);
        expect(words(tester), '');
        expect(find.byKey(const ValueKey('chat-reply-composer-bar')),
            findsNothing);
        expect(tester.takeException(), isNull);
        api.chatOutbox.stop();
        await leaveChat(tester);
      });
      testWidgets(
          'WEEK-60-03 isolates family account and clears at sign-out '
          '$language ${brightness.name}', (tester) async {
        addTearDown(tester.view.reset);
        final api = DraftChatApi(MemoryUnsentWordsStore())
          ..setAuthToken(token('fictional-member'));
        addTearDown(api.dispose);
        await api.familyPlaces.capability(true);
        await api.familyPlaces.acceptDirectory({
          'families': [
            {
              'familyId': 'fictional-family-a',
              'personId': 'fictional-person-a',
              'isActive': true
            },
            {
              'familyId': 'fictional-family-b',
              'personId': 'fictional-person-b'
            },
          ]
        });
        await openChat(tester, api, language, brightness);
        await tester.enterText(find.byType(TextField), 'Family A draft');
        await leaveChat(tester);
        await api.familyPlaces.choose('fictional-family-b');
        await openChat(tester, api, language, brightness);
        expect(words(tester), '');
        await tester.enterText(find.byType(TextField), 'Family B draft');
        await leaveChat(tester);
        await api.familyPlaces.choose('fictional-family-a');
        await openChat(tester, api, language, brightness);
        expect(words(tester), 'Family A draft');
        await leaveChat(tester);
        api.setAuthToken(token('fictional-other'));
        await openChat(tester, api, language, brightness);
        expect(words(tester), '');
        await tester.enterText(find.byType(TextField), 'Other account draft');
        await leaveChat(tester);
        // logout clears local drafts even when the fictional server refuses it.
        try {
          await api.logout();
        } catch (_) {}
        api.setAuthToken(token('fictional-other'));
        await openChat(tester, api, language, brightness);
        expect(words(tester), '');
        expect(tester.takeException(), isNull);
        await leaveChat(tester);
      });
      testWidgets(
          'WEEK-60-03 restores unsent chat only in its conversation '
          '$language ${brightness.name}', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final store = MemoryUnsentWordsStore();
        final api = DraftChatApi(store)
          ..setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({
                'sub': 'fictional-member'
              })))}.signature');
        addTearDown(api.dispose);

        Future<void> open(String id) async {
          await tester.pumpWidget(MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('en'), Locale('ne')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: AppTheme.forLanguage(brightness, nepali: language == 'ne'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: ChatConversationScreen(
              api: api,
              conversation: {
                'id': id,
                'title': 'Fictional chat',
                'type': 'GROUP',
                'isParticipant': true
              },
              userId: 'fictional-member',
            ),
          ));
          await tester.pumpAndSettle();
        }

        Future<void> leave() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }

        await open('fictional-chat-a');
        await tester.enterText(
            find.byType(TextField), 'Fictional unsent words');
        // Leave before the debounce: disposal must flush the draft.
        await leave();
        await open('fictional-chat-b');
        expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            '');
        await leave();
        await open('fictional-chat-a');
        // v59 loses these words when the controller is disposed.
        expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            'Fictional unsent words');
        expect(tester.takeException(), isNull);
        await leave();
      });
    }
  }
}
