import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/family_code_join/add_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/find_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

const _outDir = String.fromEnvironment(
  'CODE50_DIR',
  defaultValue: '',
);

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

GenealogyApiService _api() {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient((_) async => jsonResponse({}, 404)),
  );
  api.setAuthToken(_jwt('u-kiran'));
  return api;
}

FamilyCodeNamesTree _tree({bool waiting = false}) => FamilyCodeNamesTree(
      familyId: 'fam-1',
      familyNameNepali: 'गुरुङ परिवार',
      familyNameEnglish: 'Gurung family',
      peopleCount: waiting ? 10 : 9,
      nodes: [
        const FamilyCodeTreeNode(
          id: 'dhan',
          name: 'Dhan Gurung',
          state: FamilyCodeTreeNodeState.joined,
          generation: 1,
          spouseIds: ['maiti'],
        ),
        const FamilyCodeTreeNode(
          id: 'maiti',
          name: 'Maiti Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 1,
          spouseIds: ['dhan'],
        ),
        const FamilyCodeTreeNode(
          id: 'hari',
          name: 'Hari Gurung',
          state: FamilyCodeTreeNodeState.joined,
          generation: 2,
          parentIds: ['dhan', 'maiti'],
          spouseIds: ['kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'kamala',
          name: 'Kamala Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 2,
          spouseIds: ['hari'],
        ),
        const FamilyCodeTreeNode(
          id: 'suman',
          name: 'Suman Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 2,
          parentIds: ['dhan', 'maiti'],
        ),
        const FamilyCodeTreeNode(
          id: 'bina',
          name: 'Bina Gurung',
          state: FamilyCodeTreeNodeState.joined,
          generation: 3,
          parentIds: ['hari', 'kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'prakash',
          name: 'Prakash Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 3,
          parentIds: ['hari', 'kamala'],
        ),
        const FamilyCodeTreeNode(
          id: 'rina',
          name: 'Rina Gurung',
          state: FamilyCodeTreeNodeState.free,
          generation: 3,
          parentIds: ['hari', 'kamala'],
        ),
        if (waiting)
          const FamilyCodeTreeNode(
            id: 'waiting:req-1',
            requestId: 'req-1',
            name: 'Kiran Gurung',
            state: FamilyCodeTreeNodeState.waiting,
            generation: 3,
            parentIds: ['hari', 'kamala'],
            relationToRelative: FamilyCodeJoinRelation.child,
          ),
      ],
    );

FamilyCodeJoinRequest _request() => FamilyCodeJoinRequest(
      id: 'req-1',
      familyId: 'fam-1',
      familyNameNepali: 'गुरुङ परिवार',
      familyNameEnglish: 'Gurung family',
      codeId: 'code-1',
      accountId: 'u-kiran',
      kind: 'ADD_SELF',
      status: FamilyCodeJoinStatus.waiting,
      relativePersonId: 'hari',
      relativePersonName: 'Hari Gurung',
      relationToRelative: FamilyCodeJoinRelation.child,
      proposedName: 'Kiran Gurung',
      issuerFirstName: 'Hari',
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );

Future<void> _snap(
  WidgetTester tester,
  String name,
  Widget child, {
  Size size = const Size(390, 844),
  String locale = 'en',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) async {
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = size * 2.0;
  addTearDown(tester.view.reset);

  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.forLanguage(brightness, nepali: locale == 'ne'),
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 250));
  await tester.runAsync(() async {
    final ctx = key.currentContext!;
    await precacheImage(const AssetImage('assets/heritage/app_icon.png'), ctx);
    for (final w in const [80, 92, 112, 128]) {
      await precacheImage(
        ResizeImage(const AssetImage('assets/heritage/app_icon.png'), width: w),
        ctx,
      );
    }
    await precacheImage(
        const AssetImage('assets/heritage/header_morning.webp'), ctx);
    await precacheImage(
        const AssetImage('assets/heritage/header_evening.webp'), ctx);
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }

  if (_outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(_outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(loadFonts);

  testWidgets('render code-50 approved widget screenshots', (tester) async {
    final prevShadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      await _renderAll(tester);
    } finally {
      debugDisableShadows = prevShadows;
    }
  });
}

Future<void> _renderAll(WidgetTester tester) async {

    final api = _api();
    addTearDown(api.dispose);

    // 1. Enter code (EN light)
    await _snap(
      tester,
      'code-1-enter-en-light',
      EnterFamilyCodeScreen(
        api: api,
        initialCode: 'BNS4K7QX',
        initialPreview: const FamilyCodePreview(
          familyId: 'fam-1',
          familyNameNepali: 'गुरुङ परिवार',
          familyNameEnglish: 'Gurung family',
          inviterFirstName: 'Hari',
          peopleCount: 9,
          stage: 'STAGE_0',
        ),
      ),
    );

    // 2. Find yourself tree (EN light & NE dark)
    await _snap(
      tester,
      'code-2-tree-en-light',
      FindYourselfScreen(
        api: api,
        familyId: 'fam-1',
        initialTree: _tree(),
      ),
    );
    await _snap(
      tester,
      'code-2-tree-ne-dark',
      FindYourselfScreen(
        api: api,
        familyId: 'fam-1',
        initialTree: _tree(),
      ),
      locale: 'ne',
      brightness: Brightness.dark,
    );

    // 3. This is me sheet (EN light)
    await _snap(
      tester,
      'code-3-me-en-light',
      FindYourselfScreen(
        api: api,
        familyId: 'fam-1',
        initialTree: _tree(),
        initialSelectedId: 'prakash',
      ),
    );

    // 4. Add yourself (EN light)
    await _snap(
      tester,
      'code-4-add-en-light',
      AddYourselfScreen(
        api: api,
        relatives: _tree().nodes,
        initialRelativeId: 'hari',
        initialName: 'Kiran Gurung',
      ),
    );

    // 5. Waiting tree shell (EN light, collapsed, child review, NE dark, 320px 2x)
    final childWaiting = FamilyCodeJoinRequest(
      id: 'req-1',
      familyId: 'fam-1',
      familyNameNepali: 'गुरुङ परिवार',
      familyNameEnglish: 'Gurung family',
      codeId: 'code-1',
      accountId: 'u-kiran',
      kind: 'ADD_SELF',
      status: FamilyCodeJoinStatus.waiting,
      reviewState: FamilyCodeJoinReviewState.oneMoreAdminNeeded,
      firstApprovalAt: DateTime.now().toUtc().toIso8601String(),
      relativePersonId: 'hari',
      relativePersonName: 'Hari Gurung',
      relationToRelative: FamilyCodeJoinRelation.child,
      proposedName: 'Kiran Gurung',
      issuerFirstName: 'Hari',
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    await _snap(
      tester,
      'code-5-waiting-en-light',
      HalfApprovedShell(
        api: api,
        initialRequest: _request(),
        initialTab: AppTab.tree,
        initialTree: _tree(waiting: true),
        initialPosts: const [],
        initialEvents: const [],
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
    );
    await _snap(
      tester,
      'code-5-waiting-collapsed-en-light',
      HalfApprovedShell(
        api: api,
        initialRequest: _request(),
        initialTab: AppTab.tree,
        initialTree: _tree(waiting: true),
        initialPosts: const [],
        initialEvents: const [],
        initialSheetCollapsed: true,
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
    );
    await _snap(
      tester,
      'code-5-waiting-child-en-light',
      HalfApprovedShell(
        api: api,
        initialRequest: childWaiting,
        initialTab: AppTab.tree,
        initialTree: _tree(waiting: true),
        initialPosts: const [],
        initialEvents: const [],
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
    );
    await _snap(
      tester,
      'code-5-waiting-ne-dark',
      HalfApprovedShell(
        api: api,
        initialRequest: _request(),
        initialTab: AppTab.tree,
        initialTree: _tree(waiting: true),
        initialPosts: const [],
        initialEvents: const [],
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
      locale: 'ne',
      brightness: Brightness.dark,
    );
    await _snap(
      tester,
      'code-5-waiting-320-2x',
      HalfApprovedShell(
        api: api,
        initialRequest: _request(),
        initialTab: AppTab.tree,
        initialTree: _tree(waiting: true),
        initialPosts: const [],
        initialEvents: const [],
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
      size: const Size(320, 740),
      textScale: 2.0,
    );
    await _snap(
      tester,
      'code-5-ended-en-light',
      HalfApprovedShell(
        api: api,
        initialRequest: FamilyCodeJoinRequest(
          id: 'req-1',
          familyId: 'fam-1',
          codeId: 'code-1',
          accountId: 'u-kiran',
          kind: 'ADD_SELF',
          status: FamilyCodeJoinStatus.declined,
          proposedName: 'Kiran Gurung',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
    );
    await _snap(
      tester,
      'code-5-ended-ne-dark',
      HalfApprovedShell(
        api: api,
        initialRequest: FamilyCodeJoinRequest(
          id: 'req-1',
          familyId: 'fam-1',
          codeId: 'code-1',
          accountId: 'u-kiran',
          kind: 'ADD_SELF',
          status: FamilyCodeJoinStatus.declined,
          proposedName: 'Kiran Gurung',
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ),
        enablePolling: false,
        onApproved: () {},
        onEnded: (_) {},
        onSignOut: () async {},
      ),
      locale: 'ne',
      brightness: Brightness.dark,
    );

    // 6. Admin review (EN light, NE dark, child one more admin needed)
    await _snap(
      tester,
      'code-6-admin-en-light',
      AdminJoinReviewScreen(
        api: api,
        requestId: 'req-1',
        initialRequest: _request(),
        initialTree: _tree(waiting: true),
      ),
    );
    await _snap(
      tester,
      'code-6-admin-child-en-light',
      AdminJoinReviewScreen(
        api: api,
        requestId: 'req-1',
        initialRequest: childWaiting,
        initialTree: _tree(waiting: true),
      ),
    );
    await _snap(
      tester,
      'code-6-admin-ne-dark',
      AdminJoinReviewScreen(
        api: api,
        requestId: 'req-1',
        initialRequest: _request(),
        initialTree: _tree(waiting: true),
      ),
      locale: 'ne',
      brightness: Brightness.dark,
    );

    // 320px 2x text for 1, 2, 4, and 5
    await _snap(
      tester,
      'code-2-tree-320-2x',
      FindYourselfScreen(
        api: api,
        familyId: 'fam-1',
        initialTree: _tree(),
      ),
      size: const Size(320, 740),
      textScale: 2.0,
    );
    await _snap(
      tester,
      'code-1-enter-320-2x',
      EnterFamilyCodeScreen(
        api: api,
        initialCode: 'BNS4K7QX',
        initialPreview: const FamilyCodePreview(
          familyId: 'fam-1',
          familyNameNepali: 'गुरुङ परिवार',
          familyNameEnglish: 'Gurung family',
          inviterFirstName: 'Hari',
          peopleCount: 9,
          stage: 'STAGE_0',
        ),
      ),
      size: const Size(320, 740),
      textScale: 2.0,
    );
    await _snap(
      tester,
      'code-4-add-320-2x',
      AddYourselfScreen(
        api: api,
        relatives: _tree().nodes,
        initialRelativeId: 'hari',
        initialName: 'Kiran Gurung',
      ),
      size: const Size(320, 740),
      textScale: 2.0,
    );
}
