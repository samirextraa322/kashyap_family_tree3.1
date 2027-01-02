// EVERYDAY-93: a family admin's evening. Bishnu (52) looks after a family of 60.
// Nepali at 1.3; once more in English, dark, 2.0. Everyone and the server are
// made up. Taps are counted and printed. Run with
// --dart-define=UI_SNAPSHOT_DIR=… for the pictures.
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
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

const _sent = '2027-01-01T10:00:00.000Z';

Map<String, String> _n(String ne, String en) => {'ne': ne, 'en': en};

class _World {
  _World(this.nepali);
  final bool nepali;
  late final fixture = GalleryFixture(nepali: nepali);
  final writes = <String>[];
  bool weak = false;

  late final changes = <Map<String, dynamic>>[
    _change('child', 'ADD_CHILD', 'राम परीक्षण', 'Ram Test', [
      {'field': 'primaryNameNepali', 'new': 'अनु परीक्षण'},
      {'field': 'gender', 'new': 'FEMALE'},
      {'field': 'birthDateBs', 'new': '2078-04-12'},
    ], extra: {
      'addedName': _n('अनु परीक्षण', 'Anu Test'),
      'secondParentName': _n('गीता परीक्षण', 'Gita Test'),
    }),
    _change('name', 'EDIT_PERSON', 'हरी परीक्षण', 'Hari Test', [
      {
        'field': 'primaryNameNepali',
        'old': 'हरी परीक्षण',
        'new': 'हरि प्रसाद परीक्षण'
      },
    ]),
    _change('death', 'RECORD_DEATH', 'कान्छी परीक्षण', 'Kanchhi Test', [
      {'field': 'livingStatus', 'old': 'LIVING', 'new': 'DECEASED'},
      {'field': 'deathDateBs', 'old': null, 'new': '2083-09-10'},
    ]),
    _change('stale', 'EDIT_PERSON', 'मीना परीक्षण', 'Mina Test', [
      {'field': 'birthPlace', 'old': 'पोखरा', 'new': 'लमजुङ'},
    ]),
  ];

  static Map<String, dynamic> _change(String id, String type, String ne,
          String en, List<Map<String, dynamic>> changes,
          {Map<String, dynamic> extra = const {}}) =>
      {
        'id': id,
        'type': type,
        'status': 'PENDING',
        'createdAt': _sent,
        'requesterName': _n('सरिता परीक्षण', 'Sarita Test'),
        'personId': 'p-$id',
        'personName': _n(ne, en),
        'changes': changes,
        'block': null,
        'otherReviewer': true,
        'warnings': const [],
        ...extra,
      };

  Map<String, dynamic> _join(String id, String name,
          {required String kind, String? target, String? relative,
          String status = 'WAITING', String? account, String? undoUntil}) =>
      {
        'id': id,
        'familyId': 'fam-1',
        'codeId': 'code-1',
        'accountId': account ?? 'acc-$id',
        'applicantName': name,
        'kind': kind,
        'status': status,
        'targetPersonId': target == null ? null : 'p-$id',
        'targetPersonName': target,
        'relativePersonId': relative == null ? null : 'p-ram',
        'relativePersonName': relative,
        'relationToRelative': relative == null ? null : 'SIBLING',
        'proposedName': kind == 'ADD_SELF' ? name : null,
        'issuerFirstName': nepali ? 'विष्णु' : 'Bishnu',
        'createdAt': _sent,
        'undoUntil': undoUntil,
      };

  late final joins = <Map<String, dynamic>>[
    _join('j1', nepali ? 'दीपक परीक्षण' : 'Deepak Test',
        kind: 'CLAIM_EXISTING',
        target: nepali ? 'दीपक परीक्षण' : 'Deepak Test'),
    _join('j2', nepali ? 'पूजा परीक्षण' : 'Puja Test',
        kind: 'ADD_SELF', relative: nepali ? 'राम परीक्षण' : 'Ram Test'),
    _join('j3', nepali ? 'नवीन परीक्षण' : 'Nabin Test',
        kind: 'ADD_SELF',
        relative: nepali ? 'राम परीक्षण' : 'Ram Test',
        account: 'acc-nabin'),
  ];
  late final refused = <Map<String, dynamic>>[
    _join('j0', nepali ? 'नवीन परीक्षण' : 'Nabin Test',
        kind: 'ADD_SELF',
        relative: nepali ? 'राम परीक्षण' : 'Ram Test',
        status: 'DECLINED',
        account: 'acc-nabin',
        undoUntil: '2099-01-01T00:00:00.000Z'),
  ];
  final decided = <Map<String, dynamic>>[];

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
        'admins': [
          {
            'personId': GalleryFixture.mePersonId,
            'nameNepali': 'विष्णु परीक्षण',
            'nameEnglish': 'Bishnu Test',
            'role': 'ADMIN'
          }
        ],
      };

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final get = request.method == 'GET';
    if (!get) writes.add('$path ${request.body}');
    if (weak && (path.contains('/change-requests/death'))) {
      throw http.ClientException('made-up weak connection');
    }
    if (path == '/auth/mfa/status') {
      return jsonResponse(
          {'required': false, 'verified': false, 'enrolled': false});
    }
    if (path == '/capabilities') {
      return jsonResponse({
        'familyCodes': true,
        'familiesStart': true,
        'familyCodeJoin': true,
        'communityReels': false,
        'chatCalls': false,
        'bsConversionApproved': true,
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'canStartFamily': false,
        'families': [_family]
      });
    }
    if (path == '/families/fam-1') return jsonResponse(_family);
    if (path == '/claims/to-decide') return jsonResponse([]);
    if (path == '/change-requests/to-decide') return jsonResponse(changes);
    if (path == '/change-requests/to-confirm' ||
        path == '/change-requests/my-waiting') {
      return jsonResponse(path.endsWith('confirm') ? [] : {'items': []});
    }
    if (path == '/claims/alone-decisions') return jsonResponse(decided);
    if (path == '/family-code-join/admin/families/fam-1/requests') {
      return jsonResponse({
        'items': request.url.queryParameters['refused'] == 'true'
            ? refused
            : joins
      });
    }
    if (path == '/family-code-join/tree') {
      return jsonResponse({
        'familyId': 'fam-1',
        'peopleCount': 84,
        'nodes': [
          {'id': 'p-ram', 'name': nepali ? 'राम परीक्षण' : 'Ram Test', 'state': 'JOINED'},
          {'id': 'p-free', 'name': nepali ? 'पुष्पा परीक्षण' : 'Pushpa Test', 'state': 'FREE'},
        ],
      });
    }
    if (path.startsWith('/family-code-join/admin/requests/')) {
      final id = path.split('/')[4];
      final row = [...joins, ...refused].firstWhere((j) => j['id'] == id);
      if (get) return jsonResponse(row);
      // Another admin answered the second one while Bishnu was looking.
      if (id == 'j2') {
        joins.remove(row);
        return jsonResponse({'errorCode': 'REQUEST_ALREADY_ANSWERED'}, 409);
      }
      final body = jsonDecode(request.body) as Map;
      joins.remove(row);
      if (body['decision'] == 'DECLINE') {
        final no = {
          ...row,
          'status': 'DECLINED',
          'undoUntil': '2099-01-01T00:00:00.000Z'
        };
        refused.insert(0, no);
        return jsonResponse(no);
      }
      decided.add({
        'id': 'd-$id',
        'personName': _n('दीपक परीक्षण', 'Deepak Test'),
        'undoUntil': '2027-01-09T10:00:00.000Z',
      });
      return jsonResponse({...row, 'status': 'APPROVED'});
    }
    if (path.startsWith('/change-requests/')) {
      final id = path.split('/')[2];
      if (get) {
        return jsonResponse({'status': 'PENDING'});
      }
      if (id == 'stale' && path.endsWith('/review') &&
          (jsonDecode(request.body) as Map)['status'] == 'APPROVED') {
        // The real server sets it aside and tells the sender.
        changes.removeWhere((c) => c['id'] == id);
        return jsonResponse({'errorCode': 'STALE_UPDATE_DETECTED'}, 409);
      }
      changes.removeWhere((c) => c['id'] == id);
      return jsonResponse({}, 201);
    }
    if (path == '/community/posts' && get) {
      return jsonResponse([
        for (final post in fixture.communityPosts)
          <String, dynamic>{...post, 'canViewReports': true}
      ]);
    }
    if (path.endsWith('/review') && path.contains('comment-reports')) {
      return jsonResponse({'success': true}, 201);
    }
    return GalleryApi.answer(fixture, request);
  }
}

class _Walk {
  _Walk(this.tester, this.tag);
  final WidgetTester tester;
  final String tag;
  int taps = 0, step = 0, _last = 0;

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> snap(String name) async {
    await settle();
    step++;
    final n = step.toString().padLeft(2, '0');
    await picture(tester, '$tag-$n-$name');
    final error = tester.takeException();
    if (error != null) debugPrint('E93 $tag $n $name EXCEPTION $error');
    debugPrint('E93 $tag $n $name taps=$taps (+${taps - _last})');
    _last = taps;
  }

  Future<void> show(Finder target, [double alignment = 0.5]) async {
    for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
      await tester.drag(
          find.byWidgetPredicate((w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.vertical).last,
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
    taps++;
    await settle();
  }

  Future<void> key(String value) => tap(find.byKey(Key(value)));

  bool has(String value) => find.byKey(Key(value)).evaluate().isNotEmpty;

  void dump(String at) {
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .where((t) => t.isNotEmpty)
        .join(' | ');
    debugPrint('E93 $tag TEXTS $at: $texts');
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    taps++;
    await settle();
  }
}

Future<void> _evening(WidgetTester tester,
    {required String tag,
    required String language,
    required double scale,
    bool dark = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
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
  final w = _Walk(tester, tag);
  await w.settle();

  await w.snap('home');
  w.dump('home');
  await w.key('home-to-review');
  await w.snap('my-family-top');
  await w.show(find.byKey(const Key('review-title')), 0);
  await w.snap('to-review');
  w.dump('my family');

  // 1. The child with both parents.
  await w.show(find.byKey(const Key('review-change-child')), 0);
  await w.snap('child-card');
  await w.show(find.byKey(const Key('review-yes-change-child')));
  await w.snap('child-buttons');
  await w.key('review-yes-change-child');
  await w.snap('child-confirm');
  await w.key('review-confirm-yes');
  await w.snap('child-after');

  // 2. The name correction.
  await w.show(find.byKey(const Key('review-change-name')), 0);
  await w.snap('name-card');
  await w.key('review-yes-change-name');
  await w.snap('name-confirm');
  await w.key('review-confirm-yes');
  await w.snap('name-after');

  // 3. The passing, on a weak connection.
  await w.show(find.byKey(const Key('review-change-death')), 0);
  await w.snap('death-card');
  await w.key('review-yes-change-death');
  await w.snap('death-confirm');
  world.weak = true;
  await w.key('review-confirm-yes');
  await w.snap('death-weak');
  await w.show(find.byKey(const Key('review-check-change-death')));
  await w.snap('death-check');
  world.weak = false;
  await w.key('review-check-change-death');
  await w.snap('death-checked');
  await w.key('review-yes-change-death');
  await w.key('review-confirm-yes');
  await w.snap('death-after');

  // 4. The one that changed meanwhile.
  await w.show(find.byKey(const Key('review-change-stale')), 0);
  await w.snap('stale-card');
  await w.key('review-yes-change-stale');
  await w.key('review-confirm-yes');
  await w.snap('stale-after');
  w.dump('stale');
  if (w.has('review-said')) {
    await w.show(find.byKey(const Key('review-said')), 0);
    await w.snap('stale-said');
  }

  // 5. "This is me".
  await w.show(find.byKey(const Key('review-fcjoin-j1')));
  await w.snap('join-cards');
  await w.key('review-fcjoin-j1');
  await w.snap('j1-page');
  w.dump('j1');
  await w.show(find.byKey(const Key('fcjoin-admin-decline')));
  await w.snap('j1-lower');
  await w.key('fcjoin-admin-approve');
  await w.snap('j1-approved');
  w.dump('after j1');

  // 6. A new place; another admin answers meanwhile.
  await w.show(find.byKey(const Key('review-fcjoin-j2')));
  await w.key('review-fcjoin-j2');
  await w.snap('j2-page');
  await w.key('fcjoin-admin-other-place');
  await w.snap('j2-other-place');
  await w.back();
  await w.key('fcjoin-admin-approve');
  await w.snap('j2-answered');
  await w.back();
  await w.snap('after-j2');

  // 7. Refused before, asking again.
  await w.show(find.byKey(const Key('review-fcjoin-j3')), 0.2);
  await w.snap('asks-again-cards');
  w.dump('asks again');
  await w.key('review-fcjoin-j3');
  await w.snap('j3-page');
  await w.key('fcjoin-admin-decline');
  await w.snap('j3-decline');
  await w.key('fcjoin-admin-decline-confirm');
  await w.snap('j3-declined');
  await w.back();
  await w.snap('after-j3');
  if (w.has('review-decided-d-j1')) {
    await w.show(find.byKey(const Key('review-decided-d-j1')));
    await w.snap('decided');
  }
  w.dump('end of list');
  await w.back();
  await w.snap('home-after');
  w.dump('home after');

  // 8. The reported comment.
  await w.tap(find.text(language == 'ne' ? 'समुदाय' : 'Community').last);
  await w.snap('community');
  final comments = find.byWidgetPredicate((widget) =>
      widget is AppIcon && widget.glyph == AppGlyph.chat);
  final commentKey = find.byWidgetPredicate((widget) =>
      widget.key is ValueKey &&
      '${(widget.key as ValueKey).value}'.contains('comment'));
  await w.tap(commentKey.evaluate().isNotEmpty ? commentKey : comments);
  await w.snap('comments');
  await w.tap(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.requests));
  await w.snap('reported');
  w.dump('reported');
  await w.tap(find.text(language == 'ne' ? 'हटाउनुहोस्' : 'Remove comment'));
  await w.snap('remove-editor');

  debugPrint('E93 $tag TOTAL taps=${w.taps}');
  for (final write in world.writes) {
    debugPrint('E93 $tag WRITE $write');
  }
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2));
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  testWidgets('EVERYDAY-93: Nepali, 1.3', (tester) async {
    await _evening(tester, tag: 'ne', language: 'ne', scale: 1.3);
  });

  testWidgets('EVERYDAY-93: English, dark, 2.0', (tester) async {
    await _evening(tester, tag: 'en', language: 'en', scale: 2.0, dark: true);
  });
}
