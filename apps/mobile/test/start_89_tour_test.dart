// START-89: a newcomer's first ten minutes, from the very first page to their
// own family on the tree and a first answer. Sita (68, Nepali, 2.0) has a
// family code from a phone call. Hari (45, Nepali, 1.6) starts a family.
// Nisha (16, English, dark) opens a link from her mother. Everyone is made up
// and the server is made up. Taps and typed characters are counted and printed.
// Run with --dart-define=ENABLE_EMAIL_PILOT=true (email sign-in, as released).
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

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

const _emailPilot = bool.fromEnvironment('ENABLE_EMAIL_PILOT');
const _link =
    'https://join.example.test/join/#abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ';

class _World {
  _World({required this.nepali, required this.who});
  final bool nepali;
  final String who; // sita, hari or nisha
  bool onboarded = false, familyStarted = false, asked = false;
  bool approved = false, fatherAdded = false;
  String? codeJoinKind;
  final writes = <String>[];
  final unanswered = <String>{};
  late final fixture = GalleryFixture(nepali: nepali);

  bool get linked => approved || familyStarted;

  Map<String, dynamic> get _request => {
        'id': 'req-1', 'familyId': 'fam-test', 'codeId': 'code-test',
        'familyNameEnglish': 'Adhikari family',
        'familyNameNepali': 'अधिकारी परिवार',
        'accountId': GalleryFixture.meUserId,
        'applicantName': 'सीता परीक्षण', 'kind': codeJoinKind,
        'status': approved ? 'APPROVED' : 'WAITING',
        'targetPersonId': codeJoinKind == 'CLAIM_EXISTING' ? 'sita' : null,
        'targetPersonName': 'सीता परीक्षण', 'relativePersonId': 'ramesh',
        'relativePersonName': 'रमेश परीक्षण', 'relationToRelative': 'SIBLING',
        'proposedName': 'सीता परीक्षण', 'issuerFirstName': 'रमेश',
        'createdAt': '2026-12-28T10:00:00.000Z',
      };

  static const _invitedName = {
    'nameNe': 'निशा परीक्षण', 'nameEn': 'Nisha Test'};
  static const _mother = {'nameNe': 'माया परीक्षण', 'nameEn': 'Maya Test'};
  static const _progress = {
    'status': 'WAITING', 'person': _invitedName, 'inviter': _mother};

  Map<String, dynamic> get _names => {
        'familyId': 'fam-test', 'familyNameEnglish': 'Adhikari family',
        'familyNameNepali': 'अधिकारी परिवार', 'peopleCount': 3,
        'nodes': [
          {'id': 'father', 'name': 'हरि परीक्षण', 'state': 'FREE',
            'generation': 1, 'parentIds': [], 'spouseIds': []},
          {'id': 'sita', 'name': 'सीता परीक्षण',
            'state': codeJoinKind == null ? 'FREE' : 'WAITING',
            'generation': 2, 'parentIds': ['father'], 'spouseIds': []},
          {'id': 'ramesh', 'name': 'रमेश परीक्षण', 'state': 'JOINED',
            'generation': 2, 'parentIds': ['father'], 'spouseIds': []},
        ],
      };

  Map<String, dynamic> get _family => {
        'familyId': 'fam-hari', 'nameNepali': 'परीक्षण परिवार',
        'nameEnglish': null, 'originPlace': 'पोखरा', 'role': 'OWNER',
        'isActive': true, 'personId': 'me', 'memberCount': 1,
        'peopleCount': fatherAdded ? 2 : 1,
        'createdAt': '2026-12-20T06:00:00.000Z',
        'admins': [
          {'personId': 'me', 'nameNepali': 'हरि परीक्षण', 'role': 'OWNER'}
        ],
        'canManageAdmins': false, 'canEdit': false,
        'additionsCountAtOnce': true,
      };

  Map<String, dynamic> get _father => {
        'id': 'father', 'primaryNameNepali': 'गोपाल परीक्षण',
        'primaryNameEnglish': null, 'gender': 'MALE', 'livingStatus': 'LIVING',
      };

  Map<String, dynamic> get _hariMe => {
        'id': 'me', 'primaryNameNepali': 'हरि परीक्षण',
        'primaryNameEnglish': null, 'gender': 'MALE', 'livingStatus': 'LIVING',
        'names': [], 'spouses': [], 'children': [],
        'parents': [
          if (fatherAdded)
            {'id': 'rel-1', 'personId': 'father', 'parentType': 'BIOLOGICAL',
              'person': _father}
        ],
      };

  Map<String, dynamic> get _myProfile {
    if (!onboarded) {
      return {
        'onboarding': {'required': true, 'completed': false}
      };
    }
    if (familyStarted) {
      return {
        'userId': GalleryFixture.meUserId, 'personId': 'me', 'person': _hariMe,
        'personalProfile': {'fullName': 'हरि परीक्षण', 'nameLanguage': 'ne'},
        'onboarding': {'required': true, 'completed': true,
          'familyStatus': 'LINKED'},
      };
    }
    if (approved) return fixture.myProfile;
    return {
      'userId': GalleryFixture.meUserId, 'personId': null,
      'personalProfile': {
        'fullName': who == 'nisha' ? 'Nisha Test' : 'सीता परीक्षण',
        'nameLanguage': who == 'nisha' ? 'en' : 'ne',
      },
      'onboarding': {'required': true, 'completed': true,
        'familyStatus': 'UNLINKED'},
    };
  }

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final get = request.method == 'GET';
    final body = request.body.isEmpty || !request.body.startsWith('{')
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (!get) writes.add(path);
    switch (path) {
      case '/capabilities':
        return jsonResponse({'familyCodes': true, 'familiesStart': true,
          'familyCodeJoin': true, 'relativeInvites': true,
          'communityReels': false, 'chatCalls': false,
          'bsConversionApproved': false});
      case '/auth/email/request':
        return jsonResponse({'otpSessionId': 'made-up-session'});
      case '/auth/email/native/verify':
        return jsonResponse({
          'accessToken': galleryToken(GalleryFixture.meUserId),
          'refreshToken': 'made-up-refresh'});
      case '/auth/email/password':
        return jsonResponse(
            get ? {'available': true, 'set': false} : {'set': true});
      case '/auth/mfa/status':
        return jsonResponse(
            {'required': false, 'verified': false, 'enrolled': false});
      case '/profile/me':
        return jsonResponse(_myProfile);
      case '/profile/onboarding':
        onboarded = true;
        return jsonResponse({'onboarding': {'completed': true,
          'familyStatus': 'UNLINKED'}});
      case '/change-requests/family-sending':
        fatherAdded = true;
        return jsonResponse({'people': [
          for (final row in body['people'] as List)
            {'key': (row as Map)['key'], 'status': 'APPROVED', 'added': true}
        ]});
      case '/families/mine':
        return jsonResponse({
          'families': familyStarted ? [_family] : [],
          'canStartFamily': !linked});
      case '/families':
        familyStarted = true;
        return jsonResponse(_family, 201);
      case '/family-code-join/preview':
        return jsonResponse({'familyId': 'fam-test',
          'familyNameEnglish': 'Adhikari family',
          'familyNameNepali': 'अधिकारी परिवार', 'inviterFirstName': 'रमेश',
          'peopleCount': 3, 'stage': 'STAGE_0'});
      case '/family-code-join/tree':
        return jsonResponse(_names);
      case '/family-code-join/requests':
        codeJoinKind = body['kind'] as String? ?? 'CLAIM_EXISTING';
        return jsonResponse(_request);
      case '/family-code-join/me':
        return jsonResponse(
            {'items': codeJoinKind == null ? [] : [_request]});
      case '/newcomers/waiting':
        return jsonResponse({'items': [
          if (asked)
            {'id': 'invite-1', 'kind': 'INVITE', 'state': 'WAITING',
              'since': '2026-12-28T10:00:00.000Z', 'who': 'RELATIVE',
              'name': _mother}
        ], 'seesFamily': false, 'adminAfterDays': 2});
      case '/relative-invitations/open':
        return jsonResponse({'person': _invitedName, 'inviter': _mother});
      case '/relative-invitations/answer':
        asked = true;
        return jsonResponse(_progress);
      case '/relative-invitations/progress':
        return jsonResponse({'progress': asked ? _progress : null});
      case '/relative-invitations':
        return jsonResponse({'relatives': [], 'replies': []});
    }
    if (!linked && get) {
      if (path == '/calendar/events' || path == '/notifications' ||
          path == '/chat/conversations' || path == '/genealogy/search' ||
          path == '/life/birthdays/upcoming' || path == '/claims/mine' ||
          path == '/genealogy/link-requests') {
        return jsonResponse({'items': [], 'nextCursor': null});
      }
    }
    if (familyStarted) {
      if (path == '/families/fam-hari') return jsonResponse(_family);
      if (path == '/genealogy/people/me') return jsonResponse(_hariMe);
      if (path == '/genealogy/people/father') {
        return jsonResponse({..._father, 'names': [], 'parents': [],
          'spouses': [], 'children': []});
      }
      if (path.endsWith('/tree')) {
        return jsonResponse({
          'id': 'me', 'nameNepali': 'हरि परीक्षण',
          'gender': 'MALE', 'livingStatus': 'LIVING', 'spouses': [],
          'children': [], 'hasMoreAncestors': false,
          'hasMoreDescendants': false,
          'ancestors': [
            if (fatherAdded)
              {..._father, 'nameNepali': 'गोपाल परीक्षण', 'spouses': [], 'children': [], 'ancestors': [],
                'hasMoreAncestors': false, 'hasMoreDescendants': false}
          ]});
      }
      if (path == '/calendar/events') return jsonResponse([]);
      if (path == '/change-requests/my-waiting') {
        return jsonResponse({'items': []});
      }
      if (path == '/community/posts' || path == '/notifications' || path == '/chat/conversations' ||
          path == '/life/birthdays/upcoming') {
        return jsonResponse({'items': [], 'nextCursor': null});
      }
    }
    if (approved) return GalleryApi.answer(fixture, request);
    unanswered.add('${request.method} $path');
    return jsonResponse({'message': 'Not found'}, 404);
  }
}

class _Walk {
  _Walk(this.tester, this.world, this.tag);
  final WidgetTester tester;
  final _World world;
  final String tag;
  int taps = 0, typed = 0, words = 0, step = 0;

  Future<void> settle() async {
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> snap(String name) async {
    await settle();
    step++;
    final n = step.toString().padLeft(2, '0');
    await picture(tester, '$tag-$n-$name');
    final error = tester.takeException();
    if (error != null) debugPrint('START89 $tag $n $name EXCEPTION $error');
    debugPrint('START89 $tag $n $name taps=$taps words=$words chars=$typed');
  }

  /// The page as it is with the phone's keyboard up.
  Future<void> withKeyboard(String name) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 270);
    await settle();
    await picture(tester, '$tag-${step.toString().padLeft(2, '0')}-$name-kb');
    final error = tester.takeException();
    if (error != null) debugPrint('START89 $tag $name-kb EXCEPTION $error');
    tester.view.resetViewInsets();
    await settle();
  }

  bool _inView(Finder target) {
    if (target.evaluate().isEmpty) return false;
    final box = tester.getRect(target.first);
    return box.top >= 0 && box.bottom <= 640.5 && box.left >= 0 &&
        box.right <= 320.5;
  }

  Future<void> tap(Finder target, [String? said]) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await settle();
    if (!_inView(target)) {
      debugPrint('START89 $tag SCROLL needed for ${said ?? target}');
    }
    for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
      await tester.drag(
          find.byWidgetPredicate((w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.vertical).last,
          const Offset(0, -220),
          warnIfMissed: false);
      await settle();
    }
    await Scrollable.ensureVisible(tester.element(target.first),
        alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(target.first);
    taps++;
    await settle();
  }

  Future<void> key(String value) => tap(find.byKey(Key(value)), value);

  Future<void> type(String field, String text) async {
    await tester.enterText(find.byKey(Key(field)), text);
    typed += text.length;
    words += text.trim().split(RegExp(r'\s+')).length;
    await settle();
  }

  bool has(String value) => find.byKey(Key(value)).evaluate().isNotEmpty;

  void dump() {
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .where((t) => t.isNotEmpty)
        .take(60)
        .join(' | ');
    debugPrint('START89 $tag TEXTS $texts');
  }
}

Future<_Walk> _open(WidgetTester tester,
    {required String who,
    required String language,
    required double scale,
    bool dark = false,
    String? link}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final world = _World(nepali: language == 'ne', who: who);
  final api = GenealogyApiService(
      sessionStore: GallerySessionStore(),
      chatOutboxStore: GalleryChatOutboxStore(),
      client: MockClient(world.answer));
  addTearDown(api.dispose);
  if (link != null) api.joinInvitation.accept(link);
  await tester.pumpWidget(RepaintBoundary(
      key: const Key('picture-capture'),
      child: KashyapApp(
          apiService: api,
          initialLocale: Locale(language),
          initialThemeMode: dark ? ThemeMode.dark : ThemeMode.light,
          saveLanguage: (_) async {},
          saveTheme: (_) async {})));
  final walk = _Walk(tester, world, who);
  await walk.settle();
  return walk;
}

/// The sign-up that all three share: email, code, password, name, birth date.
Future<void> _signUp(_Walk w, {required String name, required String born,
    required String email}) async {
  await w.snap('first-page');
  if (w.has('sign-in-create')) {
    await w.key('sign-in-create');
    await w.snap('create-account');
  }
  await w.type('sign-in-email', email);
  await w.withKeyboard('email');
  await w.key('sign-in-submit');
  await w.snap('email-code');
  await w.withKeyboard('code');
  await w.type('sign-in-code', '123456');
  await w.snap('choose-password');
  await w.type('new-password', 'MadeUpPass89');
  await w.withKeyboard('password');
  await w.key('new-password-save');
  await w.snap('name');
  await w.type('onboarding-name', name);
  await w.withKeyboard('name');
  await w.key('onboarding-next');
  await w.snap('birth');
  await w.type('onboarding-birth', born);
  await w.snap('birth-typed');
  await w.withKeyboard('birth');
  await w.key('onboarding-save');
  await w.snap('after-sign-up');
}

Future<void> _finish(_Walk w, WidgetTester tester) async {
  debugPrint('START89 ${w.tag} TOTAL taps=${w.taps} words=${w.words} '
      'chars=${w.typed}');
  debugPrint('START89 ${w.tag} unanswered=${w.world.unanswered}');
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2));
}

Finder _tab(String label) => find.text(label).last;

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  testWidgets('START-89 Sita: a family code', (tester) async {
    final w = await _open(tester, who: 'sita', language: 'ne', scale: 2.0);
    await _signUp(w,
        name: 'सीता परीक्षण', born: '1958-03-04', email: 'sita@example.test');
    await w.key('start-choice-invited');
    await w.snap('invited');
    await w.key('family-step-have-code');
    await w.snap('code-empty');
    await w.withKeyboard('code-empty');
    await w.type('fcjoin-code-input', 'BNS4K7QX');
    await w.snap('code-found');
    await w.key('fcjoin-see-tree');
    await w.snap('find-myself');
    // Her own name is shown without dragging when the tree marks it.
    if (!w.has('fcjoin-suggested')) {
      await tester.drag(find.byKey(const Key('fcjoin-tree-viewer')),
          const Offset(0, -260), warnIfMissed: false);
      await w.settle();
      await w.snap('find-myself-panned');
    }
    await w.tap(find.byKey(const Key('fcjoin-node-sita')), 'her own name');
    await w.snap('this-is-me');
    await w.key('fcjoin-confirm-me');
    await w.snap('waiting');
    // The admin says yes while Sita waits.
    w.world.approved = true;
    await tester.pump(const Duration(seconds: 61));
    await w.snap('approved');
    if (w.has('fcjoin-open-full-app')) await w.key('fcjoin-open-full-app');
    await w.snap('first-home');
    await w.tap(_tab('वंशवृक्ष'), 'tree tab');
    await w.snap('tree');
    await w.tap(_tab('होम'), 'home tab');
    await w.snap('home-again');
    final rsvp = find.byWidgetPredicate((widget) =>
        widget.key is ValueKey &&
        '${(widget.key as ValueKey).value}'.startsWith('home-rsvp-'));
    if (rsvp.evaluate().isNotEmpty) {
      await Scrollable.ensureVisible(tester.element(rsvp.first),
          alignment: 0.5);
      await w.snap('event-on-home');
    }
    w.dump();
    await _finish(w, tester);
  }, skip: !_emailPilot);

  testWidgets('START-89 Hari: a new family', (tester) async {
    final w = await _open(tester, who: 'hari', language: 'ne', scale: 1.6);
    await _signUp(w,
        name: 'हरि परीक्षण', born: '1981-05-06', email: 'hari@example.test');
    await w.key('start-choice-new');
    await w.snap('family-name');
    await w.type('family-name-input', 'परीक्षण परिवार');
    await w.withKeyboard('family-name');
    await w.key('family-name-continue');
    await w.snap('home-place');
    await w.type('photo-place-input', 'पोखरा');
    await w.withKeyboard('home-place');
    await w.key('photo-place-continue');
    await w.snap('first-people');
    await w.key('first-people-slot-father');
    await w.snap('father-form');
    await w.type('family-name-f', 'गोपाल परीक्षण');
    await w.withKeyboard('father-form');
    await w.snap('father-typed');
    await w.key('family-living-f-LIVING');
    await w.key('family-check');
    await w.snap('father-check');
    await w.key('family-send');
    await w.snap('father-sent');
    if (w.has('family-done')) await w.key('family-done');
    await w.snap('first-people-after');
    await w.key('first-people-finish');
    await w.snap('tree');
    await w.tap(_tab('होम'), 'home tab');
    await w.snap('first-home');
    await w.tap(_tab('समुदाय'), 'community tab');
    await w.snap('community');
    w.dump();
    await _finish(w, tester);
  }, skip: !_emailPilot);

  testWidgets('START-89 Nisha: a link from her mother', (tester) async {
    final w = await _open(tester,
        who: 'nisha', language: 'en', scale: 1.0, dark: true, link: _link);
    await _signUp(w,
        name: 'Nisha Test', born: '2010-08-09', email: 'nisha@example.test');
    await w.snap('invitation');
    await w.key('join-yes');
    await w.snap('asked-mother');
    w.dump();
    await w.tap(find.byType(FilledButton).last, 'leave waiting page');
    await w.snap('first-home');
    w.dump();
    await w.tap(_tab('Tree'), 'tree tab');
    await w.snap('tree-while-waiting');
    await _finish(w, tester);
  }, skip: !_emailPilot);
}
