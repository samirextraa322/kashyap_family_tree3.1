// REPORTS-100: an admin decides a reported event, event photo and chat messages
// on the phone. Everyone and the server are made up. Run with
// --dart-define=UI_SNAPSHOT_DIR=… for the pictures.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/gallery_api.dart';
import 'support/pictures.dart' show loadFonts, picture;

class _World {
  _World(this.nepali);
  final bool nepali;
  late final fixture = GalleryFixture(nepali: nepali);
  final writes = <String>[];
  final done = <String>{};
  bool cancelled = false;

  String _say(String ne, String en) => nepali ? ne : en;

  Map<String, dynamic> get _family => {
        'familyId': 'fam-1',
        'nameNepali': 'परीक्षण परिवार',
        'nameEnglish': 'Test Family',
        'role': 'ADMIN',
        'isActive': true,
        'personId': GalleryFixture.mePersonId,
        'memberCount': 60,
        'peopleCount': 84,
        'canEdit': true,
        'canManageAdmins': false,
        'admins': const [],
      };

  String _ago(int hours) => DateTime.now()
      .toUtc()
      .subtract(Duration(hours: hours))
      .toIso8601String();

  static const _cases = [
    ('EVENT', 'e1', 'r-event', 5),
    ('EVENT_PHOTO', 'p1', 'r-photo', 3),
    ('CHAT_MESSAGE', 'm1', 'r-chat', 2),
    ('CHAT_MESSAGE', 'm2', 'r-voice', 1),
  ];

  Map<String, dynamic> _content(String kind, String id, String report) => {
        'id': report,
        'targetType': kind,
        'targetId': id,
        'eventId': 'e1',
        'eventTitle': _say('पुरानो घरमा भेला', 'Gathering at the old house'),
        'reason': _say('यसले घरमा झगडा गराउँछ।',
            'This starts a quarrel in the family.'),
        'status': done.contains(report) ? 'DISMISSED' : 'OPEN',
        'createdAt': _ago(3),
        'ownContent': false,
      };

  Map<String, dynamic> _message(String id, String report) => {
        'id': report,
        'messageId': id,
        'reason': _say('कसैलाई होच्याइएको छ।', 'It insults somebody.'),
        'status': done.contains(report) ? 'DISMISSED' : 'OPEN',
        'createdAt': _ago(2),
        'content': id == 'm1'
            ? _say('यो कुरा सबै झुट हो, कसैले नपत्याउनू।',
                'All of this is a lie, nobody should believe it.')
            : '',
        'isDeleted': false,
        'ownMessage': false,
        'chatType': id == 'm1' ? 'GROUP' : 'DIRECT',
        'senderNameNepali': 'हरि परीक्षण',
        'senderNameEnglish': 'Hari Test',
        'attachment': id == 'm1'
            ? {'mimeType': 'image/webp'}
            : {'mimeType': 'audio/mp4', 'durationSeconds': 42},
      };

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final get = request.method == 'GET';
    if (!get) writes.add('$path ${request.body}');
    if (path == '/auth/mfa/status') {
      return jsonResponse(
          {'required': false, 'verified': false, 'enrolled': false});
    }
    if (path == '/capabilities') {
      return jsonResponse({'communityReels': false, 'chatCalls': false});
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'canStartFamily': false,
        'families': [_family]
      });
    }
    if (path == '/families/fam-1') return jsonResponse(_family);
    if (path == '/claims/to-decide' ||
        path == '/change-requests/to-decide' ||
        path == '/change-requests/to-confirm' ||
        path == '/claims/alone-decisions') {
      return jsonResponse([]);
    }
    if (path == '/me/open-reports') {
      final items = [
        for (final (kind, id, report, hours) in _cases)
          if (!done.contains(report))
            {
              'kind': kind,
              'id': id,
              'reviewId': report,
              'postId': null,
              'eventId': kind == 'CHAT_MESSAGE' ? null : 'e1',
              'reportedAt': _ago(hours),
              'reportCount': 1,
            }
      ];
      return jsonResponse({'total': items.length, 'items': items});
    }
    if (path == '/calendar/content-reports') {
      return jsonResponse({
        'items': [
          request.url.queryParameters['id'] == 'r-photo'
              ? _content('EVENT_PHOTO', 'p1', 'r-photo')
              : _content('EVENT', 'e1', 'r-event')
        ]
      });
    }
    if (path == '/chat/reports') {
      return jsonResponse([
        request.url.queryParameters['id'] == 'r-voice'
            ? _message('m2', 'r-voice')
            : _message('m1', 'r-chat')
      ]);
    }
    if (path.endsWith('/resolve')) {
      done.add(path.split('/')[path.split('/').length - 2]);
      return jsonResponse({'success': true}, 201);
    }
    if (path == '/calendar/events/e1') {
      return jsonResponse({
        'id': 'e1',
        'title': _say('पुरानो घरमा भेला', 'Gathering at the old house'),
        'startsAt': '2027-02-01T04:15:00.000Z',
        'location': _say('पुरानो घर, परीक्षण गाउँ', 'Old house, Test village'),
        'createdByUserId': 'other',
        'invitedBy': {
          'nameNepali': 'सीता परीक्षण',
          'nameEnglish': 'Sita Test'
        },
        'audienceScope': 'INVITED_ONLY',
        'lifecycleState': cancelled ? 'CANCELLED' : 'ACTIVE',
        'canManage': true,
        'noticeCount': 12,
        'version': 3,
      });
    }
    if (path == '/calendar/events/e1/cancel') {
      cancelled = true;
      return jsonResponse({'id': 'e1'}, 201);
    }
    if (path == '/calendar/events/e1/photos/p1' ||
        path == '/chat/reports/r-chat/attachment') {
      return http.Response.bytes(
          File('assets/heritage/village.webp').readAsBytesSync(), 200,
          headers: {'content-type': 'image/webp'});
    }
    return GalleryApi.answer(fixture, request);
  }
}

Future<void> _walk(WidgetTester tester,
    {required String tag,
    required String language,
    required Size size,
    required double scale,
    bool dark = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  // Real shadows: the test's stand-in draws a hard grey outline round cards.
  debugDisableShadows = false;
  final world = _World(language == 'ne');
  final api = GenealogyApiService(
      sessionStore: GallerySessionStore(),
      chatOutboxStore: GalleryChatOutboxStore(),
      client: MockClient(world.answer))
    ..setAuthToken(galleryToken(GalleryFixture.meUserId));
  addTearDown(api.dispose);
  await tester.pumpWidget(RepaintBoundary(
      key: const Key('picture-capture'),
      child: KashyapApp(
          apiService: api,
          initialLocale: Locale(language),
          initialThemeMode: dark ? ThemeMode.dark : ThemeMode.light,
          saveLanguage: (_) async {},
          saveTheme: (_) async {})));

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  var step = 0;
  Future<void> snap(String name) async {
    await settle();
    // The made-up picture is read outside the test's clock.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await settle();
    step++;
    await picture(tester, '$tag-${'$step'.padLeft(2, '0')}-$name');
    expect(tester.takeException(), isNull, reason: '$tag $name');
  }

  Future<void> show(Finder target, [double alignment = 0.5]) async {
    for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
      await tester.drag(
          find
              .byWidgetPredicate((w) =>
                  w is Scrollable &&
                  axisDirectionToAxis(w.axisDirection) == Axis.vertical)
              .last,
          const Offset(0, -220),
          warnIfMissed: false);
      await settle();
    }
    await Scrollable.ensureVisible(tester.element(target.first),
        alignment: alignment);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> tap(Finder target) async {
    await show(target);
    await tester.tap(target.first);
    await settle();
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await settle();
  }

  Future<void> send() async {
    await show(find.byType(TextField), 0);
    await tester.enterText(find.byType(TextField),
        language == 'ne' ? 'परिवारमा झगडा हुने कुरा' : 'It starts a quarrel');
    await settle();
    await tap(find.byKey(const Key('post-review-send')));
  }

  await settle();
  await snap('home');
  await tap(find.byKey(const Key('home-to-review')));
  await show(find.byKey(const Key('review-title')), 0);
  await snap('list');

  // The event.
  await tap(find.byKey(const Key('review-report-EVENT-e1')));
  await snap('event');
  await show(find.byKey(const Key('thing-remove')), 1);
  await snap('event-answers');
  await tap(find.byKey(const Key('thing-keep')));
  await snap('event-keep');
  await back();
  await tap(find.byKey(const Key('thing-remove')));
  await snap('event-cancel');
  await send();
  await snap('list-after-event');

  // The photo.
  await tap(find.byKey(const Key('review-report-EVENT_PHOTO-p1')));
  await snap('photo');
  await show(find.byKey(const Key('thing-remove')), 1);
  await snap('photo-answers');
  await tap(find.byKey(const Key('thing-keep')));
  await snap('photo-keep');
  await send();
  await snap('list-after-photo');

  // A message with words and a picture.
  await tap(find.byKey(const Key('review-report-CHAT_MESSAGE-m1')));
  await snap('message');
  await show(find.byKey(const Key('thing-remove')), 1);
  await snap('message-answers');
  await tap(find.byKey(const Key('thing-remove')));
  await snap('message-remove');
  await send();
  await snap('list-after-message');

  // A voice message, not heard yet.
  await tap(find.byKey(const Key('review-report-CHAT_MESSAGE-m2')));
  await snap('voice');
  await show(find.byKey(const Key('thing-remove')), 1);
  await snap('voice-answers');
  await back();
  await back();
  await snap('home-after');

  expect(world.writes.where((w) => w.contains('/resolve')), hasLength(3));
  debugDisableShadows = true;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final (size, scale, width) in [
    (const Size(412, 915), 1.0, '412'),
    (const Size(320, 640), 2.0, '320'),
  ]) {
    for (final (language, dark) in [('ne', false), ('en', true)]) {
      testWidgets('REPORTS-100 walk: $language at $width', (tester) async {
        await _walk(tester,
            tag: '$language-$width',
            language: language,
            size: size,
            scale: scale,
            dark: dark);
      });
    }
  }
}
