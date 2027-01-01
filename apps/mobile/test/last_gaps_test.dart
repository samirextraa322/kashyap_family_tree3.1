// LAST-GAPS: the small gaps left in getting in, answering and finding one's
// way. Made-up family only.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/claim_profile_screen.dart';
import 'package:kashyap_mobile/screens/event_card_preview_sheet.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/services/event_card_image.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/event_share_card.dart';
import 'package:kashyap_mobile/widgets/newcomer_home.dart';

import 'chat_outbox_test.dart' show conversation, MemoryChatOutboxStore;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'start_right_test.dart' show Server, found, press, show;
import 'support/fake_voice_audio.dart';
import 'support/gallery_api.dart' show galleryToken;
import 'support/pictures.dart';

final _now = DateTime.utc(2026, 12, 24, 6);

Map<String, dynamic> _event({String? rsvp, String by = 'somebody-else'}) => {
      'id': 'e1',
      'title': 'Fictional gathering',
      'eventType': 'GENERAL_EVENT',
      'audienceScope': 'INVITED_ONLY',
      'lifecycleState': 'ACTIVE',
      'version': 1,
      'createdByUserId': by,
      'location': 'Fictional hall',
      'startsAt': '2026-12-25T04:15:00.000Z',
      if (rsvp != null) 'myRsvp': rsvp,
    };

const _person = {
  'id': 'p-me',
  'primaryNameEnglish': 'Maya Test',
  'primaryNameNepali': 'माया नमुना',
  'gender': 'FEMALE',
  'livingStatus': 'LIVING',
  'generation': 4,
};

class _Family {
  _Family({this.linked = true, this.capabilities = const {}, this.events});
  final bool linked;
  final Map<String, dynamic>? capabilities;
  final List<Map<String, dynamic>>? events;
  final writes = <(String, String)>[];

  GenealogyApiService api() {
    final api = GenealogyApiService(chatOutboxStore: MemoryChatOutboxStore(), client: MockClient((request) async {
      final path = request.url.path;
      if (request.method != 'GET') {
        writes.add((path, request.body));
        return jsonResponse({'myRsvp': 'GOING', 'version': 1});
      }
      return switch (path) {
        '/capabilities' => capabilities == null
            ? jsonResponse({}, 503)
            : jsonResponse(capabilities!),
        '/profile/me' => jsonResponse({
            'id': 'me',
            'personId': linked ? 'p-me' : null,
            'person': linked ? _person : null,
          }),
        '/genealogy/people/p-me' => jsonResponse(_person),
        '/calendar/events' => jsonResponse(events ?? []),
        '/life/birthdays/upcoming' =>
          jsonResponse({'enabled': false, 'items': []}),
        '/calendar/browse' =>
          jsonResponse({'items': [], 'nextBefore': null}),
        '/genealogy/family-codes/mine' => jsonResponse({'items': []}),
        _ => jsonResponse([]),
      };
    }))
      ..setAuthToken(galleryToken('me'));
    addTearDown(api.dispose);
    return api;
  }
}

Widget _home(GenealogyApiService api) => Scaffold(
    body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: HomeDashboard(
          api: api,
          now: () => _now,
          directory: const [],
          onPerson: (_) {},
          onTree: (_) {},
          onCalendar: () {},
          onNotices: () {},
          onCulture: () {},
          onProfile: () {},
          onViewVerification: () {},
        )));

AppGlyph _glyph(WidgetTester tester, Finder inside) => tester
    .widget<AppIcon>(
        find.descendant(of: inside, matching: find.byType(AppIcon)).first)
    .glyph;

Finder _row(String words) =>
    find.ancestor(of: find.text(words), matching: find.byType(ListTile));

void main() {
  setUpAll(loadFonts);

  group('2. a record somebody has joined', () {
    testWidgets('search says what to do and never who', (tester) async {
      var out = 0;
      await show(
          tester,
          PersonSearchScreen(
              apiService: Server(people: [found('p-1', 'Ram Test', claimed: true)])
                  .api(),
              findFamilyOnOpen: true,
              canFindFamily: true,
              onSignOut: () async => out++));
      await tester.enterText(
          find.byKey(const Key('family-search-query')), 'Ram Test');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await press(tester, find.byKey(const ValueKey('search-taken-p-1')));
      expect(find.textContaining('already joined to an account'), findsOneWidget);
      await press(tester, find.byKey(const Key('old-account-sign-in')));
      expect(out, 1);
    });

    testWidgets('a refused claim closes and leads to asking', (tester) async {
      final server = Server()
        ..on = (request) => request.method == 'POST' &&
                request.url.path.startsWith('/claims')
            ? jsonResponse({
                'errorCode': 'PERSON_ALREADY_CLAIMED',
                'message': 'Raw server text'
              }, 409)
            : null;
      await show(
          tester,
          ClaimProfileScreen(
              personId: 'person-1',
              personName: 'Sarita Test',
              apiService: server.api()));
      await tester.enterText(find.byType(TextField).first, 'I am the daughter');
      await tester.pumpAndSettle();
      await press(tester, find.byType(CheckboxListTile).first);
      await press(tester, find.byType(ElevatedButton).last);
      expect(find.text('This record is already joined'), findsOneWidget);
      expect(find.textContaining('Raw server'), findsNothing);
      await press(tester, find.byKey(const Key('claim-taken-ask')));
      expect(find.byType(AskToBeAddedScreen), findsOneWidget);
    });
  });

  group('3. a new account of somebody who had one', () {
    testWidgets('onboarding says so before anything is typed', (tester) async {
      var out = 0;
      await show(
          tester,
          PersonalProfileOnboarding(
              api: Server().api(),
              profile: const {},
              onCompleted: (_) {},
              onSignOut: () async => out++));
      await press(tester, find.byKey(const Key('onboarding-used-before')));
      expect(find.textContaining('This account is new'), findsOneWidget);
      expect(find.byKey(const Key('old-account-ask')), findsNothing);
      await press(tester, find.byKey(const Key('old-account-sign-in')));
      expect(out, 1);
    });

    testWidgets('Home says it and leads to asking the admin', (tester) async {
      await show(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: NewcomerHome(
                      api: Server().api(),
                      onCalendar: () {},
                      onProfile: () {},
                      onSignOut: () async {}))));
      await press(tester, find.byKey(const Key('newcomer-used-before')));
      await press(tester, find.byKey(const Key('old-account-ask')));
      expect(find.byType(AskToBeAddedScreen), findsOneWidget);
    });

    testWidgets('the admin is told only when they tick it', (tester) async {
      final server = Server();
      await show(tester, AskToBeAddedScreen(api: server.api()));
      await tester.enterText(find.byKey(const Key('ask-father')), 'Hari Test');
      await press(tester, find.byKey(const Key('ask-used-before')));
      await press(tester, find.byKey(const Key('ask-send')));
      expect(server.posts.single.$2,
          {'fatherName': 'Hari Test', 'usedBefore': true});
    });

    testWidgets('the old account is told that its place was moved',
        (tester) async {
      final server = Server()
        ..on = (request) => request.url.path == '/newcomers/waiting'
            ? jsonResponse(
                {'items': [], 'movedAt': '2026-12-20T06:00:00.000Z'})
            : null;
      await show(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: NewcomerHome(
                      api: server.api(), onCalendar: () {}, onProfile: () {}))));
      expect(find.byKey(const Key('newcomer-moved')), findsOneWidget);
      expect(find.textContaining('tell the family admin now'), findsOneWidget);
    });
  });

  group('4. the big Home card', () {
    testWidgets('takes the answer there', (tester) async {
      final family = _Family(events: [_event()]);
      await show(tester, _home(family.api()));
      final card = find.byKey(const ValueKey('home-next-card'));
      expect(card, findsOneWidget);
      final going = find.descendant(of: card, matching: find.text('Going'));
      await press(tester, going);
      expect(family.writes.single.$1, contains('/e1/'));
      expect(family.writes.single.$2, contains('GOING'));
      expect(find.descendant(of: card, matching: find.text('Your reply: Going')),
          findsOneWidget);
    });

    testWidgets('is not for an event whose time has passed', (tester) async {
      final early = _now.subtract(const Duration(hours: 1)).toIso8601String();
      final family = _Family(events: [_event(rsvp: 'GOING')..['startsAt'] = early]);
      await show(tester, _home(family.api()));
      expect(find.byKey(const ValueKey('home-next-card')), findsNothing);
      expect(find.text('Fictional gathering'), findsNothing);
      family.events!.single['endsAt'] =
          _now.add(const Duration(hours: 1)).toIso8601String();
      await tester.pumpWidget(const SizedBox());
      await show(tester, _home(family.api()));
      expect(find.byKey(const ValueKey('home-next-card')), findsOneWidget);
    });

    for (final entry in {
      'answered before': (_event(rsvp: 'GOING'), true),
      'my own event': (_event(by: 'me'), true),
      'not in the tree': (_event(), false),
    }.entries) {
      testWidgets('asks nothing: ${entry.key}', (tester) async {
        await show(
            tester,
            _home(_Family(
                linked: entry.value.$2, events: [entry.value.$1]).api()));
        expect(find.byKey(const ValueKey('home-next-reply-e1')), findsNothing);
      });
    }
  });

  testWidgets('9. large words on a small phone: the answers are on the first '
      'screen of Home', (tester) async {
    for (final look in looks.where((look) => !look.dark)) {
      await pumpSmall(tester, _home(_Family(events: [_event()]).api()),
          language: look.language, dark: false);
      await tester.pumpAndSettle();
      for (final answer in ['GOING', 'MAYBE', 'DECLINED']) {
        // 80 at the foot belongs to the tabs.
        expect(
            tester.getRect(find.byKey(ValueKey('home-rsvp-e1-$answer'))).bottom,
            lessThan(560),
            reason: '$answer ${look.name}');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('9. the chat box shows its whole hint', (tester) async {
    for (final look in looks) {
      final chat = FakeChatConnection();
      final api = ChatTestApi(chat, MockClient((_) async => jsonResponse({})))
        ..setAuthToken(galleryToken('me'));
      addTearDown(api.dispose);
      await pumpSmall(
          tester,
          ChatConversationScreen(
            api: api,
            conversation: const {
              'id': conversation,
              'type': 'DIRECT',
              'partnerName': 'Ram Test',
              'isParticipant': true
            },
            userId: 'me',
            voiceAudio: FakeVoiceAudio(),
          ),
          language: look.language,
          dark: look.dark);
      await tester.pump();
      chat.events.add({
        'type': 'snapshot',
        'conversationId': conversation,
        'typingUserIds': <String>[],
        'messages': <Object>[],
      });
      await tester.pumpAndSettle();
      final hint = find.text(
          look.language == 'ne' ? 'सन्देश लेख्नुहोस्' : 'Write a message');
      expect(tester.renderObject<RenderParagraph>(find.descendant(
              of: hint, matching: find.byType(RichText)))
          .didExceedMaxLines, isFalse, reason: look.name);
      expect(tester.takeException(), isNull);
      await picture(tester, 'chat-${look.name}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
  });

  testWidgets('5. no bare generation number under one\'s own name',
      (tester) async {
    await show(tester, MemberAccountScreen(api: _Family().api()));
    expect(find.text('Maya Test'), findsWidgets);
    expect(find.textContaining('Generation'), findsNothing);
  });

  testWidgets('6. both doors under the month say what is behind them',
      (tester) async {
    await show(tester, NepaliCalendarScreen(api: _Family().api()));
    await press(tester, find.text('Add or change events'));
    expect(find.byType(CalendarEventsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await press(tester, find.text('Find events by year and month'));
    expect(find.byType(CalendarBrowseScreen), findsOneWidget);
  });

  group('7. sharing', () {
    List<MethodCall> listen(WidgetTester tester) {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          inviteShareChannel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, null));
      return calls;
    }

    testWidgets('Invite opens the phone\'s share by itself, once',
        (tester) async {
      final calls = listen(tester);
      final family = _Family();
      await show(tester, AccessInviteScreen(api: family.api()));
      expect(calls.single.method, 'shareText');
      expect(family.writes, isEmpty);
    });

    for (final entry in {
      'a family code would be made': _Family(capabilities: {'familyCodes': true}),
      'an e-mail must be allowed first':
          _Family(capabilities: {'accessInvitesEnforced': true}),
      'the server did not answer': _Family(capabilities: null),
      'the inviter is not in the tree': _Family(linked: false),
    }.entries) {
      testWidgets('it waits for the button when ${entry.key}', (tester) async {
        final calls = listen(tester);
        await show(tester, AccessInviteScreen(api: entry.value.api()));
        expect(calls, isEmpty);
        expect(entry.value.writes, isEmpty);
        expect(find.byKey(const Key('access-invite-share')), findsOneWidget);
      });
    }

    testWidgets('the plain invitation is sent when the server did not answer',
        (tester) async {
      final calls = listen(tester);
      final family = _Family(capabilities: null);
      await show(tester, AccessInviteScreen(api: family.api()));
      expect(find.byKey(const Key('invite-code-load-retry')), findsOneWidget);
      await press(tester, find.byKey(const Key('access-invite-share')));
      expect(calls.single.method, 'shareText');
      expect(family.writes, isEmpty);
    });

    testWidgets('the woven strip is on the picture sent, not on the screen',
        (tester) async {
      Uint8List? sent;
      await show(
          tester,
          Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => showEventCardPreview(context,
                              event: _event(),
                              imageRenderer: (key, _) async {
                            sent = await captureBoundaryPng(key);
                            return null;
                          }),
                      child: const Text('Open')))));
      await press(tester, find.text('Open'));
      final card = tester.getRect(find.byType(EventShareCard));
      final cover =
          tester.getRect(find.byKey(const ValueKey('event-card-strip-cover')));
      expect(cover.topLeft, card.topLeft);
      expect(cover.width, card.width);
      expect(cover.height,
          greaterThan(card.height * EventShareCard.ribbonHeight / 450));

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('event-card-share-button')));
        for (var i = 0; i < 50 && sent == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      expect(sent, isNotNull);
      late ByteData pixels;
      late int width;
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(sent!);
        final image = (await codec.getNextFrame()).image;
        width = image.width;
        pixels = (await image.toByteData())!;
      });
      // A row through the middle of the strip is not white.
      var coloured = 0;
      final row = (EventShareCard.ribbonHeight / 2 * 3).round();
      for (var x = 0; x < width; x++) {
        if (pixels.getUint32((row * width + x) * 4) != 0xFFFFFFFF) coloured++;
      }
      expect(coloured, greaterThan(width ~/ 2));
      await tester.pumpAndSettle();
    });
  });

  testWidgets('8. Community, My family and Following do not share an icon',
      (tester) async {
    final community = appTabs
        .firstWhere((tab) => tab.tab == AppTab.community)
        .glyph;
    await show(tester, MemberAccountScreen(api: _Family().api()));
    final family =
        _glyph(tester, find.byKey(const ValueKey('profile-family')));
    await show(tester, SettingsScreen(api: _Family().api()));
    final following = _glyph(tester, _row('Following'));
    expect({community, family, following, AppGlyph.post}, hasLength(4));
  });

  for (final look in looks) {
    testWidgets('pictures, ${look.name}', (tester) async {
      Future<void> shoot(String name, Widget page,
          {double height = 640,
          double scale = 2,
          Future<void> Function()? then}) async {
        await pumpSmall(tester, page,
            language: look.language,
            dark: look.dark,
            height: height,
            scale: scale);
        await tester.pumpAndSettle();
        if (then != null) await then();
        expect(tester.takeException(), isNull, reason: name);
        await picture(tester, '$name-${look.name}');
        await tester.pumpWidget(const SizedBox());
      }

      await shoot('home-answer', _home(_Family(events: [_event()]).api()));
      await shoot('home-answer-whole', _home(_Family(events: [_event()]).api()),
          height: 1800);
      await shoot('profile', MemberAccountScreen(api: _Family().api()),
          height: 1500);
      await shoot('calendar', NepaliCalendarScreen(api: _Family().api()),
          height: 1500);
      // Usual text size, where the rows have their icons.
      await shoot('usual-profile', MemberAccountScreen(api: _Family().api()),
          scale: 1);
      await shoot('usual-calendar', NepaliCalendarScreen(api: _Family().api()),
          scale: 1, height: 800);
      await shoot('usual-settings', SettingsScreen(api: _Family().api()),
          scale: 1);
      await shoot('usual-home', _home(_Family(events: [_event()]).api()),
          scale: 1);
      await shoot(
          'icons',
          Scaffold(
              body: Wrap(spacing: 16, runSpacing: 16, children: [
            for (final glyph in [
              AppGlyph.people,
              AppGlyph.family,
              AppGlyph.follow,
              AppGlyph.post
            ]) ...[AppIcon(glyph, size: 24), AppIcon(glyph, size: 96)]
          ])),
          height: 420);
      await shoot('settings', SettingsScreen(api: _Family().api()),
          height: 1400);
      await shoot('my-family',
          MyFamilyScreen(api: _Family().api(), canInvite: true),
          height: 1200);
      await shoot(
          'invite',
          AccessInviteScreen(
              api: _Family(capabilities: {'familyCodes': true}).api()),
          height: 1100);
      await shoot('ask', AskToBeAddedScreen(api: Server().api()), height: 2000);
      await shoot(
          'newcomer-home',
          Scaffold(
              body: SingleChildScrollView(
                  child: NewcomerHome(
                      api: Server().api(),
                      onCalendar: () {},
                      onProfile: () {},
                      onSignOut: () async {}))),
          height: 1900);
      await shoot(
          'old-account',
          PersonalProfileOnboarding(
              api: Server().api(),
              profile: const {},
              onCompleted: (_) {},
              onSignOut: () async {}),
          height: 1300,
          then: () =>
              press(tester, find.byKey(const Key('onboarding-used-before'))));
      await shoot(
          'share-card',
          Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () =>
                          showEventCardPreview(context, event: _event()),
                      child: const Text('Open')))),
          height: 900,
          then: () async {
            await tester.tap(find.text('Open'));
            await tester.pumpAndSettle();
          });
    });
  }
}
