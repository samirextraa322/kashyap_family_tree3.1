// Journeys 4 to 7: an event answered from Home, the weekly question, a culture
// article with a picture, and an admin's hour running out. With journey 8's
// outsiders. Skipped unless scripts/real-journey.sh starts it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/write_article_screen.dart';
import 'package:kashyap_mobile/services/elder_answers.dart';

import 'support.dart';
import 'together_support.dart';

final world = World('ts');
Phone person(String key, String en, String born, {String gender = 'MALE'}) =>
    Phone('ts-$key', en, en, born, gender: gender);

final elder = person('elder', 'Hari Socialline', '1955-01-01');
final child = person('child', 'Ramesh Socialline', '1985-01-01');
final quiet = person('quiet', 'Kopila Socialline', '1988-01-01', gender: 'FEMALE');
final stranger = person('stranger', 'Sagar Faraway', '1991-01-01');
final newcomer = person('newcomer', 'Nisha Faraway', '1998-01-01');
final editor = person('editor', 'Indira Editor', '1975-01-01', gender: 'FEMALE');
final second = person('second', 'Dhruba Editor', '1972-01-01');
late String eventId, chatId, questionId;

Future<List<Map>> notices(Phone who, String action) async {
  var items = <Map>[];
  for (var i = 0; i < 40; i++) {
    items = ((await who.get('/notifications') as Map)['items'] as List)
        .cast<Map>();
    if (items.any((n) => n['action'] == action)) break;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return items;
}

/// Outsiders: the stranger, the unconfirmed newcomer, and (where the thing was
/// not for them) the member who chose "Only me".
Future<void> hidden(String what, Iterable<String> paths, String word,
    [List<Phone>? who]) async {
  for (final viewer in who ?? [stranger, newcomer]) {
    for (final path in paths) {
      try {
        final got = await viewer.api.requestJson(path);
        check('${viewer.key} sees no $what in $path', !dump(got).contains(word),
            dump(got));
      } catch (_) {}
    }
  }
}

void main() {
  test('the family and the outsiders', () async {
    HttpOverrides.global = null;
    await step('social setup', () async {
      await world.start();
      final father = await world.adds(elder.nameEn, elder.nameEn, elder.born);
      final son = await world.adds(child.nameEn, child.nameEn, child.born,
          parents: [father]);
      final daughter = await world.adds(quiet.nameEn, quiet.nameEn, quiet.born,
          gender: 'FEMALE', parents: [father]);
      for (final (who, id) in [(elder, father), (child, son), (quiet, daughter)]) {
        await world.account(who);
        await world.joins(who, id);
      }
      await quiet.api
          .updateProfileDetails(privacy: {'profileVisibility': 'PRIVATE'});
      await world.account(stranger);
      await world.account(newcomer);
      await newcomer.post('/newcomers/ask',
          {'fatherName': 'Unknown Faraway', 'motherName': 'Unknown Two'});
    });
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, skip: apiUrl.isEmpty);

  journey('an event: invited, answered from Home, moved and cancelled',
      (tester) async {
    await tester.runAsync(() async {
      final preview = await child.post('/calendar/events/preview', {
        'audienceScope': 'INVITED_ONLY',
        'audienceSelection': {
          'type': 'PEOPLE',
          'personIds': [elder.personId]
        },
      }) as Map;
      final day = DateTime.now().toUtc().add(const Duration(days: 5));
      final made = await child.api.createCalendarEvent({
        'title': 'Socialline gathering',
        'location': 'Pokhara',
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'INVITED_ONLY',
        'audienceSelection': preview['selection'],
        'audiencePreviewId': preview['previewId'],
        'startsAt':
            DateTime.utc(day.year, day.month, day.day, 9).toIso8601String(),
        'reminderOffsets': <int>[60],
      }) as Map;
      eventId = made['id'] as String;
      final told = await notices(elder, 'CALENDAR_EVENT_PUBLISHED');
      // ignore: avoid_print
      print('NOTE elder notices: ${[for (final n in told) n['action']]}');
      check('the guest is told', told.isNotEmpty);
    });

    final phone = Device(tester);
    await phone.signIn(elder);
    await phone.openApp();
    final going = find.byKey(Key('home-rsvp-$eventId-GOING'));
    check('Home asks the guest for an answer', await phone.reveal(going),
        phone.texts);
    if (going.evaluate().isNotEmpty) await phone.tap(going);
    check('the answer is taken',
        phone.net.log.any((l) => RegExp(r'/rsvp 20\d').hasMatch(l)),
        phone.net.log.where((l) => l.contains('rsvp')).toList());
    check('Home shows no failure', !phone.says('could not'), phone.texts);

    await tester.runAsync(() async {
      final roster = await child.api.getCalendarEventRoster(eventId);
      check('the organizer sees who is coming',
          dump(roster).contains('Hari Socialline') && dump(roster).contains('GOING'),
          dump(roster));
      // The edit form: a new time.
      final before = await child.api.getCalendarEvent(eventId);
      final day = DateTime.now().toUtc().add(const Duration(days: 9));
      await child.api.requestJson('/calendar/events/$eventId',
          method: 'PATCH',
          data: {
            'version': before['version'],
            'title': before['title'],
            'location': 'Pokhara',
            'startsAt': DateTime.utc(day.year, day.month, day.day, 11)
                .toIso8601String(),
          });
      final told = await notices(elder, 'CALENDAR_EVENT_UPDATED');
      check('the guest is told of the new time',
          told.any((n) => n['action'] == 'CALENDAR_EVENT_UPDATED'),
          [for (final n in told) n['action']]);
      final mine = (await elder.api.getCalendarEvents()).cast<Map>();
      final row = mine.where((e) => e['id'] == eventId).toList();
      check('the guest\'s calendar has the event once', row.length == 1, row);
      // ignore: avoid_print
      print('NOTE guest row after the time change: ${dump(row)}');
    });
    await phone.openApp();
    final again = find.byKey(Key('home-rsvp-$eventId-GOING'));
    // ignore: avoid_print
    print('NOTE Home asks again after the time change: ${await phone.reveal(again)}');
    await phone.open(
        CalendarEventDetailScreen(api: phone.api, eventId: eventId));
    check('the event page draws', phone.says('Socialline gathering'),
        phone.texts);
    // ignore: avoid_print
    print('NOTE event page: ${phone.texts}');

    await tester.runAsync(() async {
      final before = await child.api.getCalendarEvent(eventId);
      await child.api.requestJson('/calendar/events/$eventId/cancel',
          method: 'POST', data: {'version': before['version']});
      final told = await notices(elder, 'CALENDAR_EVENT_CANCELLED');
      check('the guest is told it is cancelled',
          told.any((n) => n['action'] == 'CALENDAR_EVENT_CANCELLED'),
          [for (final n in told) n['action']]);
    });
    await phone.openApp();
    check('Home asks no answer for a cancelled event',
        !await phone.reveal(find.byKey(Key('home-rsvp-$eventId-GOING'))),
        phone.texts);
    await phone.open(
        CalendarEventDetailScreen(api: phone.api, eventId: eventId));
    check('the page says it is cancelled',
        phone.texts.any((t) => t.toLowerCase().contains('cancel')), phone.texts);
    await tester.runAsync(() async {
      for (final viewer in [stranger, newcomer, quiet]) {
        final got = await statusOf(() => viewer.api.getCalendarEvent(eventId));
        check('${viewer.key} cannot open the event', got == 404, got);
      }
      await hidden('event', ['/calendar/events', '/notifications'],
          'Socialline gathering', [stranger, newcomer, quiet]);
    });
    await phone.close();
  });

  journey('the weekly question: answer, keep, take back', (tester) async {
    const answer = 'We lit lamps by the old well.';
    await tester.runAsync(() async {
      final made = await world.adminPost('/cultural/content/questions', {
        'textNepali': 'तपाईंको बाल्यकालको चाड कस्तो थियो?',
        'textEnglish': 'What was a festival like when you were small?',
      }) as Map;
      questionId = made['id'] as String;
      final week = await child.get('/cultural/content/questions/this-week') as Map;
      check('this week has a question', week['question'] != null, week);
      questionId = (week['question'] as Map)['id'] as String;
      final choices = await fetchElderChoices(child.api);
      check('the father is offered to ask',
          choices.elders.any((e) => e.personId == elder.personId),
          [for (final e in choices.elders) e.nameEnglish]);
      chatId = (await child.post('/chat/conversations',
          {'type': 'DIRECT', 'personId': elder.personId}) as Map)['id'] as String;
      await child.api.chatOutbox.enqueue(
          chatId, 'What was a festival like when you were small?',
          questionId: questionId);
      await child.api.chatOutbox.pump();
      check('the question left the phone',
          (await child.api.chatOutbox.list()).isEmpty);
    });

    final phone = Device(tester);
    await phone.signIn(elder);
    final conversation = await tester.runAsync(() async =>
        (await elder.api.requestJson('/chat/conversations') as List)
            .cast<Map>()
            .firstWhere((c) => c['id'] == chatId));
    await phone.open(ChatConversationScreen(
        api: phone.api,
        userId: phone.api.chatAccountId!,
        conversation: Map<String, dynamic>.from(conversation!)));
    final write = find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('elder-answer-write-'));
    check('the elder sees the question as a question',
        await phone.reveal(write), phone.texts);
    await phone.tap(write);
    await phone.write(find.byType(TextField).last, answer);
    await phone.tap(find.byTooltip('Send message'));
    final keep = find.byKey(const Key('elder-keep-close'));
    check('the elder is asked whether to keep it', await phone.reveal(keep),
        phone.texts);
    if (keep.evaluate().isNotEmpty) await phone.tap(keep);
    check('it is kept', find.byKey(const Key('elder-kept')).evaluate().isNotEmpty,
        phone.texts);

    late String id;
    await tester.runAsync(() async {
      final kept = await fetchPersonElderAnswers(child.api, elder.personId);
      check('the asker reads the answer',
          kept.items.any((a) => a.text == answer), kept.items.length);
      if (kept.items.isEmpty) return;
      id = kept.items.first.id;
      final home = await fetchHomeElderAnswer(child.api);
      check('it reaches the asker\'s Home', home?.text == answer, home?.text);
      await hidden(
          'story',
          ['/elder-answers/person/${elder.personId}', '/elder-answers/home'],
          answer);
      // ignore: avoid_print
      print('NOTE the Only-me sibling, close family, reads: '
          '${(await fetchPersonElderAnswers(quiet.api, elder.personId)).items.length}');
      await withdrawElderAnswer(elder.api, id);
      final after = await fetchPersonElderAnswers(child.api, elder.personId);
      check('taken back, it is gone from the person', after.items.isEmpty,
          after.items.length);
      check('and from Home', (await fetchHomeElderAnswer(child.api)) == null);
      final audio = await statusOf(
          () => child.api.requestJson('/elder-answers/$id/audio-url'));
      check('and cannot be opened by its id', audio == 404, audio);
    });
    await phone.close();
  });

  journey('a culture article with a picture: write, approve, read',
      (tester) async {
    await tester.runAsync(() async {
      await world.account(editor, role: 'CULTURAL_HISTORIAN');
      await world.account(second, role: 'CULTURAL_HISTORIAN');
    });
    final picture = base64Encode(png(600, 70));
    const channel = MethodChannel('kashyap/chat_attachments');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'pickPhoto'
            ? {'mimeType': 'image/png', 'dataBase64': picture}
            : null);
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final phone = Device(tester);
    await phone.signIn(editor);
    await phone.open(WriteArticleScreen(api: phone.api));
    await phone.write('article-title', 'नमुना दीपावली');
    await phone.write('article-text', 'हाम्रो गाउँको दीपावली यसरी मनाइन्छ।');
    await phone.tap('article-add-photo');
    await phone.write('article-photo-about', 'A made-up lamp');
    await phone.write('article-photo-by', 'Indira Editor');
    await phone.tap('article-category');
    await phone.tap(find.text('Story').last);
    await phone.write('article-source', 'Told at home');
    await phone.tap('article-send');
    check('the article is sent',
        phone.net.log.any((l) => RegExp(r'/documents 20\d').hasMatch(l)),
        [phone.texts, phone.net.log]);

    late String id;
    await tester.runAsync(() async {
      final list = await second.get('/cultural/content/documents?tab=waiting')
          as Map;
      final row = (list['items'] as List).cast<Map>().firstWhere(
          (d) => dump(d).contains('नमुना दीपावली'),
          orElse: () => const {});
      check('the other editor finds it waiting', row.isNotEmpty, dump(list));
      id = row['id'] as String;
      final detail = await second.get('/cultural/content/documents/$id') as Map;
      final revision = detail['revision'] is Map
          ? (detail['revision'] as Map)['revision']
          : detail['revision'];
      await second.post('/cultural/content/documents/$id/transition',
          {'version': detail['version'], 'revision': revision, 'action': 'APPROVE'});
      final told = await notices(editor, 'CULTURE_ARTICLE_PUBLISHED');
      check('the writer is told',
          told.any((n) => n['action'] == 'CULTURE_ARTICLE_PUBLISHED'),
          [for (final n in told) n['action']]);
    });

    // The server makes the small copies every five seconds; a person checking
    // an article takes longer than that.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 7)));
    final reader = Device(tester);
    await reader.signIn(child);
    await reader.open(CulturalContentScreen(apiService: reader.api));
    final row = find.byKey(ValueKey('culture-$id'));
    check('the member finds the article', await reader.reveal(row),
        reader.texts);
    if (row.evaluate().isNotEmpty) {
      await reader.tap(row);
      check(
          'the member reads it',
          find
              .textContaining('हाम्रो गाउँको दीपावली',
                  findRichText: true)
              .evaluate()
              .isNotEmpty,
          reader.texts);
      for (var i = 0;
          i < 40 && !reader.net.log.any((l) => l.endsWith('/picture 200'));
          i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump(const Duration(seconds: 1));
      }
      check('the picture arrives',
          reader.net.log.any((l) => l.endsWith('/picture 200')),
          reader.net.log.where((l) => l.contains('picture')).toList());
      check('the picture is drawn', find.byType(Image).evaluate().isNotEmpty);
      for (final variant in ['thumbnail', 'display']) {
        final got = await tester.runAsync(
            () => child.api.downloadArticlePicture(id, '1', child.api.chatAccountId!,
                variant: variant));
        // ignore: avoid_print
        print('NOTE picture $variant: ${got?.statusCode} ${got?.bodyBytes.length}');
      }
    }
    await phone.close();
  });

  test('an admin\'s hour runs out on one phone', () async {
    HttpOverrides.global = null;
    final before = problems.length;
    await step('journey 7', () async {
      // The same admin on the phone and, signed in later, on the website.
      final other = Phone(world.checker.key, '', '', '1981-01-01')
        ..password = world.checker.password;
      await world.checker.signIn();
      await control('/sign-in-old?email=${world.checker.email}&which=all');
      await other.signIn();
      var refused = false;
      try {
        await world.checker.get('/auth/me');
      } catch (_) {
        refused = true;
      }
      check('the old sign-in is refused', refused);
      check('and the app is told the reason',
          world.checker.api.sessionEndReason == 'ADMIN_LIMIT',
          world.checker.api.sessionEndReason);
      var still = true;
      try {
        await other.get('/auth/me');
      } catch (_) {
        still = false;
      }
      check('the admin stays signed in on the website, signed in just now',
          still, 'signed out, told ${other.api.sessionEndReason}');
    });
    expect(problems.sublist(before), isEmpty,
        reason: problems.sublist(before).join('\n'));
  }, skip: apiUrl.isEmpty);

  journey('the sign-in page gives the admin the reason', (tester) async {
    final phone = Device(tester);
    await phone.signIn(world.admin);
    await phone.openApp();
    await tester.runAsync(() async {
      await control('/sign-in-old?email=${world.admin.email}&which=all');
    });
    // The app's next request, as when a page is opened.
    phone.api.getMyProfile().then((_) {}, onError: (Object _) {});
    await phone.settle();
    check('the sign-in page gives the reason',
        phone.says('you sign in again every hour'), phone.texts);
    await phone.close();
  });
}
