import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/gallery_api.dart';
import 'support/pictures.dart';
import 'tree_cards_test.dart' show Family;

const _outDir = String.fromEnvironment(
  'TREE49_DIR',
  defaultValue: '',
);

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

class _NoSocketApi extends GenealogyApiService {
  _NoSocketApi({super.sessionStore, super.chatOutboxStore, super.client});

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat socket in tests');
}

Family _normalFamily() => Family('bina')
  ..add('dhan', 'धन गुरुङ', 'Dhan Gurung', gender: 'MALE', memory: true)
  ..add('maiti', 'माइती गुरुङ', 'Maiti Gurung', gender: 'FEMALE', memory: true)
  ..add('karna', 'कर्ण गुरुङ', 'Karna Gurung', gender: 'MALE')
  ..add('hari', 'हरि गुरुङ', 'Hari Gurung', gender: 'MALE')
  ..add('kamala', 'कमला गुरुङ', 'Kamala Gurung', gender: 'FEMALE')
  ..add('prakash', 'प्रकाश गुरुङ', 'Prakash Gurung', gender: 'MALE')
  ..add('bina', 'बिना गुरुङ', 'Bina Gurung', gender: 'FEMALE')
  ..add('suresh', 'सुरेश थापा', 'Suresh Thapa', gender: 'MALE')
  ..add('rina', 'रिना थापा', 'Rina Thapa', gender: 'FEMALE')
  ..add('nabin', 'नबिन थापा', 'Nabin Thapa', gender: 'MALE')
  ..add('p1', 'रवि', 'Ravi')
  ..add('p2', 'सीता', 'Sita')
  ..add('p3', 'अमन', 'Aman')
  ..marry('dhan', 'maiti')
  ..marry('hari', 'kamala')
  ..marry('bina', 'suresh')
  ..child('hari', ['dhan', 'maiti'])
  ..child('kamala', ['karna'])
  ..child('bina', ['hari', 'kamala'])
  ..child('prakash', ['hari', 'kamala'])
  ..child('rina', ['bina', 'suresh'])
  ..child('nabin', ['bina', 'suresh'])
  ..child('p1', ['prakash'])
  ..child('p2', ['prakash'])
  ..child('p3', ['prakash']);

Family _newUserFamily() => Family('rina')
  ..add('mohan', 'मोहन राई', 'Mohan Rai', gender: 'MALE')
  ..add('rina', 'रिना राई', 'Rina Rai', gender: 'FEMALE')
  ..child('rina', ['mohan']);

Family _largeFamily() {
  final f = Family('bina')
    ..add('gg1', 'धन', 'Dhan', gender: 'MALE')
    ..add('gg2', 'माइती', 'Maiti', gender: 'FEMALE')
    ..add('gg3', 'कर्ण', 'Karna', gender: 'MALE')
    ..add('gg4', 'सीता', 'Sita', gender: 'FEMALE')
    ..add('g1', 'गोपाल', 'Gopal', gender: 'MALE')
    ..add('g2', 'लक्ष्मी', 'Laxmi', gender: 'FEMALE')
    ..add('g3', 'बीर', 'Bir', gender: 'MALE')
    ..add('g4', 'तारा', 'Tara', gender: 'FEMALE')
    ..add('hari', 'हरि', 'Hari', gender: 'MALE')
    ..add('kamala', 'कमला', 'Kamala', gender: 'FEMALE')
    ..add('shyam', 'श्याम', 'Shyam', gender: 'MALE')
    ..add('rita', 'रिता', 'Rita', gender: 'FEMALE')
    ..add('bina', 'बिना', 'Bina', gender: 'FEMALE')
    ..add('suresh', 'सुरेश', 'Suresh', gender: 'MALE')
    ..add('prakash', 'प्रकाश', 'Prakash', gender: 'MALE')
    ..add('mina', 'मिना', 'Mina', gender: 'FEMALE')
    ..marry('gg1', 'gg2')
    ..marry('gg3', 'gg4')
    ..marry('g1', 'g2')
    ..marry('g3', 'g4')
    ..marry('hari', 'kamala')
    ..marry('shyam', 'rita')
    ..marry('bina', 'suresh')
    ..marry('prakash', 'mina')
    ..child('g1', ['gg1', 'gg2'])
    ..child('g3', ['gg3', 'gg4'])
    ..child('hari', ['g1', 'g2'])
    ..child('kamala', ['g3', 'g4'])
    ..child('shyam', ['g1', 'g2'])
    ..child('bina', ['hari', 'kamala'])
    ..child('prakash', ['hari', 'kamala']);
  for (var i = 0; i < 8; i++) {
    f
      ..add('k$i', 'सन्तान$i', 'Kid$i')
      ..child('k$i', ['bina', 'suresh']);
    f
      ..add('c$i', 'नाति$i', 'Cousin$i')
      ..child('c$i', ['prakash', 'mina']);
  }
  return f;
}

Family _realTabFamily() => Family('bina')
  ..add('hari', 'हरि गुरुङ', 'Hari Gurung', gender: 'MALE')
  ..add('kamala', 'कमला गुरुङ', 'Kamala Gurung', gender: 'FEMALE')
  ..add('sita', 'सीता गुरुङ', 'Sita Gurung', gender: 'FEMALE')
  ..add('bina', 'बिना गुरुङ', 'Bina Gurung', gender: 'FEMALE')
  ..add('suresh', 'सुरेश थापा', 'Suresh Thapa', gender: 'MALE')
  ..add('rina', 'रिना थापा', 'Rina Thapa', gender: 'FEMALE')
  ..add('nabin', 'नबिन थापा', 'Nabin Thapa', gender: 'MALE')
  ..marry('hari', 'kamala')
  ..marry('bina', 'suresh')
  ..child('bina', ['hari', 'kamala'])
  ..child('sita', ['hari', 'kamala'])
  ..child('rina', ['bina', 'suresh'])
  ..child('nabin', ['bina', 'suresh']);

class _RealTabApi extends GalleryApi {
  _RealTabApi(this.family, {required super.fixture}) : super(signedIn: true);

  final Family family;

  @override
  Future<Map<String, dynamic>> getMyProfile() async {
    final base = Map<String, dynamic>.from(await super.getMyProfile());
    base['personId'] = family.me;
    return base;
  }

  @override
  Future<TreeNode> getTree(String personId,
      {int ancestors = 2, int descendants = 2}) async {
    final uri = Uri.parse(
        'http://test/genealogy/people/$personId/tree?ancestorGenerations=$ancestors&descendantGenerations=$descendants');
    final resp = await family.answer(http.Request('GET', uri));
    return TreeNode.fromJson(
        Map<String, dynamic>.from(jsonDecode(resp.body) as Map));
  }

  @override
  Future<PersonDetail> getPerson(String personId) async {
    final p = family.people[personId];
    if (p == null) return super.getPerson(personId);
    return PersonDetail.fromJson({
      ...p,
      'spouses': [
        for (final (a, b) in family.couples)
          if (a == personId)
            {'spousePersonId': b}
          else if (b == personId)
            {'spousePersonId': a}
      ],
      'parents': <Object>[],
      'children': <Object>[],
      'siblings': <Object>[],
    });
  }

  @override
  Future<Set<String>> recordedChildren(String personId) async => {
        for (final (parent, child) in family.parents)
          if (parent == personId) child,
      };

  @override
  Future<dynamic> requestJson(String path,
      {String method = 'GET',
      Map<String, dynamic>? data,
      String? boundAccountId}) async {
    if (path == '/families/mine') {
      return {
        'canStartFamily': false,
        'families': [
          {
            'familyId': 'f1',
            'nameEnglish': 'Gurung family',
            'nameNepali': 'गुरुङ परिवार',
            'role': 'OWNER',
            'isActive': true,
            'peopleCount': family.people.length,
          }
        ],
      };
    }
    return super.requestJson(path,
        method: method, data: data, boundAccountId: boundAccountId);
  }
}

GenealogyApiService _treeApi(Family family,
    {required String familyEn,
    required String familyNe,
    required int peopleCount}) {
  return _NoSocketApi(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient((req) async {
      final path = req.url.path;
      if (path == '/families/mine') {
        return jsonResponse({
          'canStartFamily': false,
          'families': [
            {
              'familyId': 'f1',
              'nameEnglish': familyEn,
              'nameNepali': familyNe,
              'role': 'OWNER',
              'isActive': true,
              'peopleCount': peopleCount,
            }
          ],
        });
      }
      if (path.startsWith('/genealogy/people/') && !path.endsWith('/tree')) {
        final id = req.url.pathSegments.last;
        final p = family.people[id];
        if (p != null) {
          return jsonResponse({
            ...p,
            'spouses': [
              for (final (a, b) in family.couples)
                if (a == id)
                  {'spousePersonId': b}
                else if (b == id)
                  {'spousePersonId': a}
            ],
            'parents': [],
            'children': [],
            'siblings': [],
          });
        }
      }
      return family.answer(req);
    }),
  )..setAuthToken(_jwt('u1'));
}

Future<void> _savePic(WidgetTester tester, String name) async {
  if (_outDir.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_outDir).create(recursive: true);
    await File('$_outDir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _decodeImages(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate().toList()) {
      await precacheImage((element.widget as Image).image, element,
          onError: (_, __) {});
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  Future<void> runTreePic(
    WidgetTester tester,
    String name,
    Family family, {
    required String familyEn,
    required String familyNe,
    required int peopleCount,
    String lang = 'en',
    bool dark = false,
    double width = 390,
    double height = 844,
    double scale = 1,
    bool sideways = false,
    double? zoom,
  }) async {
    debugDisableShadows = false;
    try {
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
      tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);

      final api = _treeApi(family,
          familyEn: familyEn, familyNe: familyNe, peopleCount: peopleCount);
      addTearDown(api.dispose);
      await pumpSmall(
        tester,
        ReadOnlyTreeScreen(
          asTab: true,
          rootPersonId: family.me,
          myPersonId: family.me,
          apiService: api,
        ),
        language: lang,
        dark: dark,
        width: width,
        height: height,
        scale: scale,
      );
      await tester.pumpAndSettle();
      if (sideways) {
        await tester.tap(find.byKey(const ValueKey('tree-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tree-layout')));
        await tester.pumpAndSettle();
      }
      if (zoom != null) {
        final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
        final controller = viewer.transformationController!;
        final size = tester.getSize(find.byType(InteractiveViewer));
        final centre = size.center(Offset.zero);
        final scene = controller.toScene(centre);
        controller.value = Matrix4.identity()
          ..translateByDouble(
              centre.dx - scene.dx * zoom, centre.dy - scene.dy * zoom, 0, 1)
          ..scaleByDouble(zoom, zoom, zoom, 1);
        await tester.pumpAndSettle();
      }
      await _decodeImages(tester);
      await _savePic(tester, name);
      expect(tester.takeException(), isNull);
    } finally {
      debugDisableShadows = true;
    }
  }

  testWidgets('TREE-49 picture: normal', (tester) => runTreePic(
        tester,
        'normal',
        _normalFamily(),
        familyEn: 'Gurung family',
        familyNe: 'गुरुङ परिवार',
        peopleCount: 14,
      ));

  testWidgets('TREE-49 picture: new-user', (tester) => runTreePic(
        tester,
        'new-user',
        _newUserFamily(),
        familyEn: 'Rai family',
        familyNe: 'राई परिवार',
        peopleCount: 2,
      ));

  testWidgets('TREE-49 picture: large', (tester) => runTreePic(
        tester,
        'large',
        _largeFamily(),
        familyEn: 'Gurung family',
        familyNe: 'गुरुङ परिवार',
        peopleCount: 312,
        zoom: 0.45,
      ));

  testWidgets('TREE-49 picture: nepali-dark', (tester) => runTreePic(
        tester,
        'nepali-dark',
        _normalFamily(),
        familyEn: 'Gurung family',
        familyNe: 'गुरुङ परिवार',
        peopleCount: 14,
        lang: 'ne',
        dark: true,
      ));

  testWidgets('TREE-49 picture: narrow-2x', (tester) => runTreePic(
        tester,
        'narrow-2x',
        _normalFamily(),
        familyEn: 'Gurung family',
        familyNe: 'गुरुङ परिवार',
        peopleCount: 14,
        width: 320,
        height: 640,
        scale: 2,
      ));

  testWidgets('TREE-49 picture: sideways', (tester) => runTreePic(
        tester,
        'sideways',
        _normalFamily(),
        familyEn: 'Gurung family',
        familyNe: 'गुरुङ परिवार',
        peopleCount: 14,
        sideways: true,
      ));

  testWidgets('TREE-49 pictures: five tabs headers', (tester) async {
    debugDisableShadows = false;
    try {
      tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
      tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);

      final api = GalleryApi(fixture: GalleryFixture(nepali: false), signedIn: true);
      addTearDown(api.dispose);
      await pumpSmall(
        tester,
        PersonSearchScreen(apiService: api),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();
      for (final tab in AppTab.values) {
        if (tab != AppTab.home) {
          await tester.tap(find.byKey(ValueKey('tab-${tab.name}')));
          await tester.pumpAndSettle();
        }
        await _decodeImages(tester);
        await _savePic(tester, 'tab-${tab.name}');
        expect(tester.takeException(), isNull);
      }
    } finally {
      debugDisableShadows = true;
    }
  });

  for (final (name, lang, dark) in [
    ('real-tab', 'en', false),
    ('real-tab-ne-dark', 'ne', true),
  ]) {
    testWidgets('TREE-49 picture: $name', (tester) async {
      debugDisableShadows = false;
      try {
        tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
        tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        final api = _RealTabApi(
          _realTabFamily(),
          fixture: GalleryFixture(nepali: lang == 'ne'),
        );
        addTearDown(api.dispose);
        await pumpSmall(
          tester,
          PersonSearchScreen(apiService: api),
          language: lang,
          dark: dark,
          width: 390,
          height: 844,
          scale: 1,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tab-tree')));
        await tester.pumpAndSettle();
        await _decodeImages(tester);
        await _savePic(tester, name);
        expect(tester.takeException(), isNull);
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}
