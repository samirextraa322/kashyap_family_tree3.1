// Events, messages, community, birthdays, notices, settings and leaving, sent the
// way the app's screens send them.
import 'dart:convert';
import 'dart:typed_data';

import 'family.dart';
import 'support.dart';

/// The six and the two outside them, for "who else can see it".
List<Phone> get _everyone => [...family, kamal, nabin];

Future<List<Map>> _events(Phone who) async =>
    (await who.api.getCalendarEvents()).cast<Map>();

Future<List<Map>> _conversations(Phone who) async =>
    (await who.get('/chat/conversations') as List).cast<Map>();

/// Opens a conversation as the chat list does: join only if not yet in it.
Future<void> _join(Phone who, String id) async {
  final row = (await _conversations(who)).where((c) => c['id'] == id);
  if (row.isEmpty || row.first['isParticipant'] != true) {
    await who.post('/chat/conversations/$id/join');
  }
}

Future<List<Map>> _messages(Phone who, String id) async =>
    (await who.get('/chat/conversations/$id/messages') as List).cast<Map>();

/// Sends through the app's outbox, which keeps a message until it is accepted.
Future<void> _send(Phone who, String id, String text,
    {Map<String, String>? attachment, String? replyTo}) async {
  await who.api.chatOutbox
      .enqueue(id, text, attachment: attachment, replyToMessageId: replyTo);
  await who.api.chatOutbox.pump();
  final left = await who.api.chatOutbox.list();
  check('${who.key}: "$text" left the outbox', left.isEmpty,
      left.map((m) => '${m.state} ${m.failureStatus}').toList());
  for (final row in left) {
    await who.api.chatOutbox.discard(row.id);
  }
}

/// A made-up sound file: only its header is ever looked at here.
Uint8List _sound() => Uint8List.fromList([
      0, 0, 0, 24, ...ascii.encode('ftypM4A '), 0, 0, 0, 0, //
      ...ascii.encode('M4A mp42'), ...List<int>.filled(400, 7),
    ]);

/// Waits for a notice to reach [who]; they are written in the background.
Future<List<Map>> _notices(Phone who, bool Function(List<Map>) ready) async {
  var items = <Map>[];
  for (var i = 0; i < 40; i++) {
    items = ((await who.get('/notifications') as Map)['items'] as List)
        .cast<Map>();
    if (ready(items)) break;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return items;
}

late String eventId;

Future<void> eventSteps() async {
  await step('an event for the family only', () async {
    final selection = {
      'type': 'PEOPLE',
      'personIds': [for (final p in family) if (p != ram) p.personId],
    };
    final preview = await ram.post('/calendar/events/preview', {
      'audienceScope': 'INVITED_ONLY',
      'audienceSelection': selection,
    }) as Map;
    check('the preview counts five relatives', preview['recipientCount'] == 5,
        preview);
    // The form sends a whole minute, as picked.
    final day = DateTime.now().toUtc().add(const Duration(days: 6));
    final start = DateTime.utc(day.year, day.month, day.day, 9);
    final made = await ram.api.createCalendarEvent({
      'title': 'पारिवारिक भेला Family gathering',
      'description': 'A made-up gathering',
      'location': 'Pokhara',
      'eventType': 'GENERAL_EVENT',
      'audienceScope': 'INVITED_ONLY',
      'audienceSelection': preview['selection'],
      'audiencePreviewId': preview['previewId'],
      'startsAt': start.toIso8601String(),
      'reminderOffsets': <int>[60],
    }) as Map;
    eventId = made['id'] as String;
    for (final guest in family) {
      final list = await _events(guest);
      check('${guest.key} has the event in the list',
          list.any((e) => e['id'] == eventId), list.length);
      final event = await guest.api.getCalendarEvent(eventId);
      check('${guest.key} reads it whole',
          event['location'] == 'Pokhara', event['location']);
    }
    for (final other in [kamal, nabin]) {
      final list = await _events(other);
      check('${other.key} does not list it',
          !list.any((e) => e['id'] == eventId));
      final got = await statusOf(() => other.api.getCalendarEvent(eventId));
      check('${other.key} cannot open it', got == 404, got);
      final rsvp = await statusOf(
          () => other.post('/calendar/events/$eventId/rsvp', {'response': 'GOING'}));
      // 403 here and 404 above; deliberate on the server (reported).
      check('${other.key} cannot answer it', rsvp == 403, rsvp);
    }
  });

  await step('replies, a change and cancelling', () async {
    await sita.api.rsvpEvent(eventId, 'GOING');
    await hari.api.rsvpEvent(eventId, 'MAYBE');
    await gita.api.rsvpEvent(eventId, 'DECLINED');
    await gita.api.rsvpEvent(eventId, 'GOING');
    final roster = await ram.api.getCalendarEventRoster(eventId);
    final answers = {
      for (final row in roster['people'] as List)
        (row as Map)['displayName']: row['response'],
    };
    check(
        'the organizer sees each answer',
        answers.values.where((v) => v == 'GOING').length == 2 &&
            answers.values.where((v) => v == 'MAYBE').length == 1,
        answers);
    check('the roster names have no blanks',
        answers.keys.every((n) => '$n'.trim().isNotEmpty), answers);
    final guest =
        await statusOf(() => hari.api.getCalendarEventRoster(eventId));
    check('a guest cannot read the roster', guest == 403 || guest == 404, guest);
    check('a guest sees their own answer',
        (await hari.api.getCalendarEvent(eventId))['myRsvp'] == 'MAYBE');

    final before = await ram.api.getCalendarEvent(eventId);
    await ram.api.requestJson('/calendar/events/$eventId',
        method: 'PATCH',
        data: {
          'version': before['version'],
          'title': 'भेला सारियो Gathering moved',
          'description': 'A made-up gathering',
          'location': 'Kaski',
        });
    for (final guest in family) {
      final event = await guest.api.getCalendarEvent(eventId);
      check('${guest.key} sees the change', event['location'] == 'Kaski',
          event['location']);
    }
    final history = await ram.api.getCalendarEventHistory(eventId);
    check('the history has the change', history.length >= 2, history.length);
    final notices = await _notices(
        sita, (n) => n.any((i) => i['action'] == 'CALENDAR_EVENT_UPDATED'));
    check('sita is told about the change',
        notices.any((i) => i['action'] == 'CALENDAR_EVENT_UPDATED'),
        notices.map((n) => n['action']).toList());
  });

  await step('the event group chat', () async {
    final group = await ram.post('/chat/event-groups/$eventId') as Map;
    final id = group['id'] as String;
    await _join(ram, id);
    for (final guest in [hari, gita]) {
      final rows = await _conversations(guest);
      check('${guest.key}, coming, has the group',
          rows.any((c) => c['id'] == id), rows.length);
    }
    // Sita joined by invitation and her tree record has no birth date, so she
    // is treated as of unknown age and left out (privacy rule: reported).
    // ignore: avoid_print
    print('NOTE sita, coming but with no birth date on the record, has the group: '
        '${(await _conversations(sita)).any((c) => c['id'] == id)}');
    await _send(ram, id, 'भेलामा भेटौँला');
    await _join(hari, id);
    final seen = await _messages(hari, id);
    check('hari reads the organizer', seen.any((m) => m['content'] == 'भेलामा भेटौँला'),
        seen.map((m) => m['content']).toList());
    for (final other in [kamal, nabin]) {
      final got = await statusOf(() => _messages(other, id));
      check('${other.key} cannot read the group', got == 403 || got == 404, got);
      final join = await statusOf(() => _join(other, id));
      check('${other.key} cannot join the group', join == 403 || join == 404,
          join);
    }
  });

  await step('cancelling the event', () async {
    final before = await ram.api.getCalendarEvent(eventId);
    final guest = await statusOf(() => hari.post(
        '/calendar/events/$eventId/cancel',
        {'version': before['version'], 'reason': 'Not mine to cancel'}));
    check('a guest cannot cancel', guest == 403 || guest == 404, guest);
    await ram.post('/calendar/events/$eventId/cancel',
        {'version': before['version'], 'reason': 'Made-up reason: rain'});
    for (final guest in family) {
      final list = await _events(guest);
      final found = list.where((e) => e['id'] == eventId);
      // ignore: avoid_print
      if (guest == sita) {
        print('NOTE cancelled event in the list: '
            '${found.map((e) => e['status']).toList()}');
      }
      final late = await statusOf(() => guest.post(
          '/calendar/events/$eventId/rsvp', {'response': 'GOING'}));
      if (guest != ram) {
        check('${guest.key} cannot answer a cancelled event', late >= 400, late);
      }
    }
  });
}

Future<void> chatSteps() async {
  late String chat;
  await step('a message, a reply, mute and search', () async {
    final made = await ram.post(
        '/chat/conversations', {'type': 'DIRECT', 'personId': hari.personId}) as Map;
    chat = made['id'] as String;
    await _join(ram, chat);
    await _send(ram, chat, 'नमस्ते बाबु, खाना खायौ?');
    final rows = await _conversations(hari);
    final row = rows.where((c) => c['id'] == chat);
    check('hari has the conversation with one unread',
        row.length == 1 && row.single['unreadCount'] == 1,
        row.map((c) => c['unreadCount']).toList());
    await _join(hari, chat);
    final first = (await _messages(hari, chat)).single;
    await _send(hari, chat, 'Yes, I ate.', replyTo: first['id'] as String);
    final seen = await _messages(ram, chat);
    check('ram sees the reply quoting his message',
        seen.length == 2 && '${seen.last['replyTo']}'.contains('खाना'),
        seen.map((m) => m['replyTo']).toList());
    await hari.post('/chat/conversations/$chat/read',
        {'sequence': seen.last['sequence']});

    for (final choice in ['8h', '1w', 'forever', 'off']) {
      final result = await hari.post(
          '/chat/conversations/$chat/mute', {'duration': choice}) as Map;
      check('mute $choice', result['isMuted'] == (choice != 'off'), result);
    }
    for (final word in ['खाना', 'ate']) {
      final found = await ram.get(
          '/chat/conversations/$chat/messages/search?q=${Uri.encodeQueryComponent(word)}');
      check('search finds "$word"', '$found'.contains(word), found);
    }
    for (final other in [sita, nabin]) {
      final got = await statusOf(() => _messages(other, chat));
      check('${other.key} cannot read it', got == 403 || got == 404, got);
      final search = await statusOf(() =>
          other.get('/chat/conversations/$chat/messages/search?q=ate'));
      check('${other.key} cannot search it', search == 403 || search == 404,
          search);
    }
    final stranger = await statusOf(() => nabin.post(
        '/chat/conversations', {'type': 'DIRECT', 'personId': hari.personId}));
    check('a stranger cannot start a chat with hari',
        stranger == 403 || stranger == 404, stranger);
  });

  await step('a photo, a voice message and deleting', () async {
    final picture = png(64, 40);
    await _send(ram, chat, 'Attachment', attachment: {
      'mimeType': 'image/png',
      'dataBase64': base64Encode(picture),
    });
    await _send(hari, chat, 'आवाज सन्देश', attachment: {
      'mimeType': 'audio/mp4',
      'dataBase64': base64Encode(_sound()),
      'durationSeconds': '3',
    });
    var seen = await _messages(hari, chat);
    final photo = seen.where((m) => m['attachment']?['mimeType'] == 'image/png');
    check('hari sees the photo', photo.length == 1,
        seen.map((m) => m['attachment']).toList());
    if (photo.length == 1) {
      var status = 0;
      // Pictures are made ready in the background.
      for (var i = 0; i < 40 && status != 200; i++) {
        status = await statusOf(() => hari.api.downloadChatAttachment(
            chat, photo.single['id'] as String, hari.userId));
        if (status != 200) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      check('hari downloads it', status == 200, status);
    }
    seen = await _messages(ram, chat);
    final voice = seen.where((m) => m['attachment']?['mimeType'] == 'audio/mp4');
    check('ram sees the voice message and its length',
        voice.length == 1 && voice.single['attachment']['durationSeconds'] == 3,
        seen.map((m) => m['attachment']).toList());
    if (voice.length == 1) {
      final got = await ram.api.downloadChatAttachment(
          chat, voice.single['id'] as String, ram.userId);
      check('ram plays the same sound', got.bodyBytes.length == _sound().length,
          got.bodyBytes.length);
    }
    final mine = seen.first['id'] as String;
    final others = await statusOf(() => hari.api.requestJson(
        '/chat/conversations/$chat/messages/$mine', method: 'DELETE'));
    check('hari cannot delete ram\'s message', others == 403 || others == 404,
        others);
    await ram.api.requestJson('/chat/conversations/$chat/messages/$mine',
        method: 'DELETE');
    for (final reader in [ram, hari]) {
      final after = await _messages(reader, chat);
      check('${reader.key} no longer reads the deleted words',
          !'$after'.contains('खाना'), after.map((m) => m['content']).toList());
    }
    final found =
        await ram.get('/chat/conversations/$chat/messages/search?q=${Uri.encodeQueryComponent('खाना')}');
    check('search no longer finds them', !'$found'.contains('खाना'), found);
  });

  await step('block and report', () async {
    final seen = await _messages(ram, chat);
    final theirs = seen.lastWhere((m) => m['attachment']?['mimeType'] == 'audio/mp4');
    await ram.post('/chat/conversations/$chat/messages/${theirs['id']}/report',
        {'reason': 'Made-up report'});
    final reports = await admin.get('/chat/reports');
    check('the admin receives the report', '$reports'.contains('Made-up report'),
        reports);
    await ram.post('/chat/conversations/$chat/block');
    for (final who in [hari, ram]) {
      final sent = await statusOf(() => who.post(
          '/chat/conversations/$chat/messages',
          {'content': 'after block', 'clientMessageId': uuid()}));
      check('${who.key} cannot send while blocked', sent == 403, sent);
    }
    final unblockByOther = await statusOf(
        () => hari.post('/chat/conversations/$chat/unblock'));
    final still = await statusOf(() => hari.post(
        '/chat/conversations/$chat/messages',
        {'content': 'still blocked', 'clientMessageId': uuid()}));
    check('only the one who blocked can undo it', still == 403,
        '$unblockByOther then $still');
    await ram.post('/chat/conversations/$chat/unblock');
    await _send(hari, chat, 'after unblock');
  });
}

Future<void> communitySteps() async {
  await step('a community post, comment, like and report', () async {
    final made = await ram.post('/community/posts', {
      'title': 'नमुना समाचार',
      'content': 'नमुना समाचार: A made-up family notice',
      'category': 'DISCUSSION',
    }) as Map;
    final id = made['id'] as String;
    // ignore: avoid_print
    print('NOTE a new post: ${made.keys.toList()}');
    Future<List<Map>> feed(Phone who) async =>
        (await who.get('/community/posts?limit=10') as Map)['items'] is List
            ? ((await who.get('/community/posts?limit=10') as Map)['items']
                    as List)
                .cast<Map>()
            : <Map>[];
    for (final reader in [sita, hari]) {
      final rows = await feed(reader);
      check('${reader.key} sees the post with its writer',
          rows.any((p) => p['id'] == id), rows.map((p) => p['title']).toList());
    }
    await sita.api.requestJson('/community/posts/$id/like',
        method: 'PUT', data: {'liked': true});
    await hari.post('/community/posts/$id/comments', {'content': 'राम्रो'});
    final post = (await feed(ram)).where((p) => p['id'] == id);
    check(
        'ram sees one like and one comment',
        post.length == 1 &&
            post.single['likesCount'] == 1 &&
            post.single['commentsCount'] == 1,
        post.map((p) => '${p['likesCount']} ${p['commentsCount']}').toList());
    final comments =
        await ram.get('/community/posts/$id/comments/browse') as Map;
    check('ram reads the comment and who wrote it',
        '$comments'.contains('राम्रो') && '$comments'.contains('Haribahadur'),
        comments);
    final comment = ((comments['items'] ?? comments['comments']) as List).single
        as Map;
    await sita.post('/community/posts/$id/comments/${comment['id']}/flag',
        {'category': 'SPAM', 'reason': 'Made-up comment report'});
    await gita.post('/community/posts/$id/flag',
        {'reason': 'Made-up post report'});
    // What the other family line and a stranger see is recorded, not judged:
    // the community is for all members.
    for (final other in [kamal, nabin]) {
      final status =
          await statusOf(() => other.get('/community/posts?limit=10'));
      final rows = status == 200 ? await feed(other) : <Map>[];
      // ignore: avoid_print
      print('NOTE ${other.key} community: $status, '
          'post shown: ${rows.any((p) => p['id'] == id)}');
    }
  });
}

Future<void> homeSteps() async {
  await step('birthdays', () async {
    final soon = DateTime.now().add(const Duration(days: 5));
    final day =
        '1990-${soon.month.toString().padLeft(2, '0')}-${soon.day.toString().padLeft(2, '0')}';
    final jamuna = await adminAdds('जमुना नमुना', 'Jamuna Namuna', day,
        gender: 'FEMALE', parents: [ram.personId]);
    for (final who in [ram, hari, gita]) {
      final result = await who.get('/life/birthdays/upcoming?days=30');
      check('${who.key} is told of the sister\'s birthday, in both languages',
          (result['items'] as List).any((b) =>
              b['personId'] == jamuna &&
              b['displayNameNepali'] == 'जमुना नमुना' &&
              b['displayNameEnglish'] == 'Jamuna Namuna'),
          result);
    }
    final stranger = await statusOf(
        () => nabin.get('/life/birthdays/upcoming?days=30'));
    check('a stranger is refused', stranger == 403, stranger);
    final found = await dorje.api.searchPersons(query: 'Jamuna');
    // ignore: avoid_print
    print('NOTE refused dorje, who used the family code, finds jamuna: '
        '${found.any((p) => p.id == jamuna)}');
  });

  await step('notifications: each one opens somewhere', () async {
    // The places NotificationInboxScreen knows how to open.
    const opens = {
      '/community',
      '/chat',
      '/calendar',
      '/broadcasts',
      '/change-requests',
      '/link-requests',
      '/claims',
    };
    for (final who in [...family, dorje]) {
      final items = await _notices(who, (n) => n.isNotEmpty);
      // ignore: avoid_print
      print('NOTE ${who.key} notices: '
          '${items.map((n) => '${n['action']}>${n['destination']}').toList()}');
      for (final item in items) {
        check('${who.key}: ${item['action']} opens a screen',
            opens.contains(item['destination']), item['destination']);
        check(
            '${who.key}: ${item['action']} has words',
            '${item['message']}'.trim().isNotEmpty &&
                !'${item['message']}'.contains('_'),
            item['message']);
      }
    }
    final mine = await _notices(sita, (n) => n.isNotEmpty);
    if (mine.isNotEmpty) {
      await sita.post('/notifications/${mine.first['id']}/read');
      await sita.post('/notifications/${mine.first['id']}/unread');
      await sita.post('/notifications/read-all');
      final after = await _notices(sita, (_) => true);
      check('all are read', after.every((n) => n['readAt'] != null),
          after.where((n) => n['readAt'] == null).length);
      final theirs = await statusOf(
          () => nabin.post('/notifications/${mine.first['id']}/read'));
      check('another\'s notice cannot be marked', theirs == 404, theirs);
    }
  });

  await step('notification and privacy settings', () async {
    final prefs = await hari.get('/notifications/preferences') as Map;
    final key = prefs.keys.firstWhere((k) => prefs[k] is bool) as String;
    final changed = await hari.api.requestJson('/notifications/preferences',
        method: 'PATCH', data: {key: !(prefs[key] as bool)}) as Map;
    check('the preference $key is saved', changed[key] != prefs[key], changed);

    await hari.api.updateProfileDetails(
        occupation: 'Teacher', currentAddress: 'Pokhara');
    for (final viewer in [ram, gita, prakash]) {
      final page = await viewer.api.getPerson(hari.personId);
      // ignore: avoid_print
      print('NOTE default privacy, ${viewer.key} sees of hari: '
          'address ${page.currentAddress}, born ${page.birthDateAd ?? page.birthYearAd}');
    }
    await hari.api.updateProfilePrivacy(
        profileVisibility: 'IMMEDIATE_FAMILY',
        contactVisibility: 'PRIVATE',
        addressVisibility: 'PRIVATE');
    final brother = await statusOf(
        () => ram.get('/genealogy/people/${hari.personId}'));
    check('a parent still sees hari', brother == 200, brother);
    final cousin = await statusOf(
        () => prakash.get('/genealogy/people/${hari.personId}'));
    check('a cousin no longer does', cousin == 404, cousin);
    final parent = await ram.api.getPerson(hari.personId);
    check('and a private address is shown to nobody else',
        parent.currentAddress == null, parent.currentAddress);
    final own = await hari.api.getMyProfile();
    check('hari still has it', '$own'.contains('Pokhara'), own.keys.toList());
    await hari.api.updateProfilePrivacy(
        profileVisibility: 'VERIFIED_COMMUNITY',
        contactVisibility: 'PRIVATE',
        addressVisibility: 'PRIVATE');
  });
}

Future<void> leavingSteps() async {
  await step('leaving: sign out everywhere and delete the account', () async {
    await control('/waited');
    final challenge =
        await gita.api.requestJson('/me/delete-challenge', method: 'POST', data: {})
            as Map;
    await gita.api.deleteOwnAccount(
        challengeId: challenge['challengeId'] as String,
        otp: await mailedCode(gita.email));
    check('gita is signed out', gita.api.authToken == null);
    // Thirty days of grace: signing in again calls it off.
    await gita.signIn();
    check('signing in keeps the account',
        (await gita.api.getMyProfile())['personId'] == gita.personId);
    await control('/waited');
    final second =
        await gita.api.requestJson('/me/delete-challenge', method: 'POST', data: {})
            as Map;
    await gita.api.deleteOwnAccount(
        challengeId: second['challengeId'] as String,
        otp: await mailedCode(gita.email));
    // As if the thirty days had passed.
    await control('/grace-over?email=${gita.email}');
    final again = await statusOf(() => gita.signIn());
    check('the account is gone', again == 401, again);
    final page = await statusOf(
        () => ram.get('/genealogy/people/${gita.personId}'));
    // ignore: avoid_print
    print('NOTE after deletion ram opens gita: $page');
    if (page == 200) {
      final detail = await ram.api.getPerson(gita.personId);
      // ignore: avoid_print
      print('NOTE her page now reads ${describe(detail)}');
      check('no photo is left', detail.photoVersion == null);
    }
    final tree = people(await ram.api.getTree(ram.personId));
    check('the tree still loads for ram', tree.containsKey(hari.personId));
    final rows = await _conversations(ram);
    check('ram\'s messages still load', rows.isNotEmpty, rows.length);
    final posts = await statusOf(() => ram.get('/community/posts?limit=10'));
    check('the community still loads', posts == 200, posts);
  });
}
