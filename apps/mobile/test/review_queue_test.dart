import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts;

/// "To review" on My family, against a made-up server. Every name is made up.
/// `--dart-define=ADMIN39_DIR=…` also writes pictures.
const _pictures = String.fromEnvironment('ADMIN39_DIR');
const _capture = Key('admin39-capture');

String _token(String account) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': account})))}.s';

Map<String, dynamic> _claim({
  String id = 'c1',
  String status = 'PENDING_TIER1',
  Map<String, dynamic>? firstYesBy,
  String? block,
  bool otherReviewer = true,
  List<String> warnings = const [],
}) =>
    {
      'id': id,
      'status': status,
      'createdAt': '2026-12-26T06:00:00.000Z',
      'claimantName': 'निरज काल्पनिक',
      'claimantEmail': 'niraj@example.invalid',
      'personId': 'p-niraj',
      'personName': {'ne': 'निरज तामाङ', 'en': 'Niraj Tamang'},
      'photoVersion': null,
      'said': 'म दावाको घरमा बस्छु',
      'firstYesBy': firstYesBy,
      'block': block,
      'otherReviewer': otherReviewer,
      'warnings': warnings,
    };

Map<String, dynamic> _change({
  String id = 'r1',
  String type = 'EDIT_PERSON',
  String? block,
  bool otherReviewer = true,
  List<String> warnings = const [],
  List<Map<String, dynamic>>? changes,
  bool linksExisting = false,
  Map<String, String>? relativeName,
}) =>
    {
      'id': id,
      'type': type,
      'createdAt': '2026-12-25T06:00:00.000Z',
      'requesterName': {'ne': 'मोहन तामाङ', 'en': 'Mohan Tamang'},
      'personId': 'p-dawa',
      'personName': {'ne': 'दावा तामाङ', 'en': 'Dawa Tamang'},
      'addedName': {'ne': 'किरण तामाङ', 'en': 'Kiran Tamang'},
      'relativeName': relativeName,
      'linksExisting': linksExisting,
      'photoVersion': null,
      'changes': changes ??
          [
            {'field': 'birthDateBs', 'old': '2040-01-05', 'new': '2041-01-05'},
            {'field': 'occupation', 'old': null, 'new': 'शिक्षक'},
          ],
      'block': block,
      'otherReviewer': otherReviewer,
      'warnings': warnings,
    };

class _Server {
  _Server({this.claims = const [], this.changes = const [], this.role = 'OWNER', this.reviewsRequests = false});

  List<Map<String, dynamic>> claims, changes;
  List<Map<String, dynamic>> decided = const [];
  final String role;
  final bool reviewsRequests;
  final posts = <(String, Map<String, dynamic>)>[];
  final gets = <String>[];

  /// What a POST does; by default it answers yes and takes the card away.
  Future<http.Response> Function(String path)? onPost;
  Future<http.Response> Function(String path)? onDetail;
  Future<http.Response> Function()? onList;

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    if (request.method == 'POST') {
      posts.add((path, jsonDecode(request.body) as Map<String, dynamic>));
      if (onPost != null) return onPost!(path);
      take(path);
      return jsonResponse({}, 201);
    }
    gets.add(path);
    if (path == '/capabilities') return jsonResponse({'familiesStart': true});
    if (path == '/claims/alone-decisions') return jsonResponse(decided);
    if (path == '/families/mine' || path == '/families/family-1') {
      final family = {
        'familyId': 'family-1',
        'nameNepali': 'तामाङ परिवार',
        'nameEnglish': 'Tamang Family',
        'role': role,
        if (reviewsRequests) 'reviewsRequests': true,
        'isActive': true,
        'personId': 'me',
        'memberCount': 60,
        'peopleCount': 74,
        'canEdit': role != 'MEMBER',
        'canManageAdmins': role == 'OWNER',
        'admins': [
          {'personId': 'me', 'nameNepali': 'लक्ष्मी तामाङ', 'nameEnglish': 'Laxmi Tamang', 'role': 'OWNER'}
        ],
      };
      return jsonResponse(path.endsWith('mine') ? {'families': [family], 'canStartFamily': false} : family);
    }
    if (path.endsWith('/to-decide')) {
      expect(request.url.queryParameters['familyId'], 'family-1');
      if (onList != null) return onList!();
      return jsonResponse(path.startsWith('/claims') ? claims : changes);
    }
    if (onDetail != null) return onDetail!(path);
    return jsonResponse({'message': 'Not found'}, 404);
  }

  void take(String path) {
    claims = [...claims.where((c) => !path.contains('/${c['id']}/'))];
    changes = [...changes.where((c) => !path.contains('/${c['id']}/'))];
  }
}

GenealogyApiService _api(_Server server) {
  final api = GenealogyApiService(
      sessionStore: MemorySessionStore(), client: MockClient(server.answer))
    ..setAuthToken(_token('me'));
  addTearDown(api.dispose);
  return api;
}

Future<void> _show(WidgetTester tester, GenealogyApiService api,
    {String language = 'en',
    bool dark = false,
    double scale = 1,
    Size size = const Size(360, 3000)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(
    key: _capture,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      darkTheme: AppTheme.dark,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: Locale(language),
      supportedLocales: const [Locale('ne'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: true),
          child: child!),
      home: FamilyGroupScreen(api: api),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _picture(WidgetTester tester, String name) async {
  if (_pictures.isEmpty) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_capture));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ImageByteFormat.png);
    await Directory(_pictures).create(recursive: true);
    await File('$_pictures/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

Future<void> _yes(WidgetTester tester, String card) async {
  await _tap(tester, 'review-yes-$card');
  await _tap(tester, 'review-confirm-yes');
}

String _said(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('review-said'))).data!;

void main() {
  testWidgets('nobody waiting: nothing is shown', (tester) async {
    final server = _Server();
    await _show(tester, _api(server));
    expect(find.byKey(const Key('review-section')), findsNothing);
    expect(find.text('To review'), findsNothing);
    expect(server.gets, contains('/claims/to-decide'));
  });

  testWidgets('a plain member is shown nothing and nothing is asked for',
      (tester) async {
    final server = _Server(claims: [_claim()], role: 'MEMBER');
    await _show(tester, _api(server));
    expect(find.byKey(const Key('review-section')), findsNothing);
    expect(server.gets.where((p) => p.endsWith('/to-decide')), isEmpty);
  });

  testWidgets('a member who looks after a private branch gets the list',
      (tester) async {
    final server = _Server(
        claims: [_claim()], role: 'MEMBER', reviewsRequests: true);
    await _show(tester, _api(server));
    expect(server.gets, contains('/claims/to-decide'));
    expect(find.textContaining('निरज काल्पनिक'), findsWidgets);
  });

  testWidgets('a server without the lists, or refusing them, shows nothing',
      (tester) async {
    for (final status in [400, 403, 404]) {
      final server = _Server()
        ..onList = () async => jsonResponse({'message': 'x'}, status);
      await _show(tester, _api(server));
      expect(find.byKey(const Key('review-section')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('several: the number, who, about whom, what differs, and when',
      (tester) async {
    final server = _Server(claims: [_claim()], changes: [_change()]);
    await _show(tester, _api(server));
    expect(find.text('To review (2)'), findsOneWidget);
    expect(find.text('निरज काल्पनिक says: “I am Niraj Tamang in the tree.”'),
        findsOneWidget);
    expect(find.text('niraj@example.invalid'), findsOneWidget);
    expect(find.text('They join only after two admins say yes.'), findsOneWidget);
    expect(find.text('Mohan Tamang asks to correct the details of Dawa Tamang.'),
        findsOneWidget);
    expect(find.text('Before: 5 Baisakh 2040'), findsOneWidget);
    expect(find.text('New: 5 Baisakh 2041'), findsOneWidget);
    expect(find.text('Before: Empty'), findsOneWidget);
    expect(find.text('Sent: 11 Poush 2083 BS · 26 Dec 2026 AD'), findsOneWidget);
    expect(find.text('Sent: 10 Poush 2083 BS · 25 Dec 2026 AD'), findsOneWidget);
  });

  testWidgets('a first yes on a claim is sent once and read as half done',
      (tester) async {
    final server = _Server(claims: [_claim()]);
    await _show(tester, _api(server));
    await _yes(tester, 'claim-c1');
    expect(server.posts.single.$1, '/claims/c1/tier1-review');
    expect(server.posts.single.$2['decision'], 'VOUCHED');
    expect(_said(tester),
        'Your yes is saved. Now another admin has to say yes.');
  });

  testWidgets('the second yes names who said the first, and joins them',
      (tester) async {
    final server = _Server(claims: [
      _claim(status: 'PENDING_TIER2', firstYesBy: {'name': 'Dawa', 'you': false})
    ]);
    await _show(tester, _api(server));
    expect(find.text('Dawa has said yes.'), findsOneWidget);
    await _yes(tester, 'claim-c1');
    expect(server.posts.single.$1, '/claims/c1/tier2-review');
    expect(server.posts.single.$2['decision'], 'APPROVED');
    expect(_said(tester), 'They have joined the family.');
  });

  testWidgets('with nobody else to confirm, one yes is said plainly and joins',
      (tester) async {
    final server = _Server(claims: [
      {..._claim(otherReviewer: false), 'alone': true}
    ]);
    await _show(tester, _api(server));
    const notice =
        'Nobody else can confirm yet, so your yes is enough. You can undo it for 7 days.';
    expect(find.text(notice), findsOneWidget);
    expect(find.text('They join only after two admins say yes.'), findsNothing);
    expect(find.textContaining('There is no other admin'), findsNothing);
    await _tap(tester, 'review-yes-claim-c1');
    expect(find.text(notice), findsNWidgets(2));
    await _tap(tester, 'review-confirm-yes');
    expect(server.posts.single.$1, '/claims/c1/tier2-review');
    expect(server.posts.single.$2['decision'], 'APPROVED');
    expect(_said(tester), 'They have joined the family.');
  });

  testWidgets('what was decided alone can be undone, after asking',
      (tester) async {
    final server = _Server()
      ..decided = [
        {
          'id': 'd1',
          'personName': {'ne': 'निरज तामाङ', 'en': 'Niraj Tamang'},
        }
      ];
    await _show(tester, _api(server), size: const Size(320, 2000), scale: 2);
    expect(find.text('Joined on one admin’s yes: Niraj Tamang'), findsOneWidget);
    await _tap(tester, 'review-undo-d1');
    expect(server.posts, isEmpty);
    server.decided = const [];
    await _tap(tester, 'review-confirm-undo');
    expect(server.posts.single.$1, '/claims/alone-decisions/d1/undo');
    expect(_said(tester), 'Undone.');
    expect(find.byKey(const Key('review-undo-d1')), findsNothing);
  });

  testWidgets('cancelling the question sends nothing', (tester) async {
    final server = _Server(claims: [_claim()]);
    await _show(tester, _api(server));
    await _tap(tester, 'review-yes-claim-c1');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(server.posts, isEmpty);
    expect(find.byKey(const Key('review-yes-claim-c1')), findsOneWidget);
  });

  testWidgets('no needs a reason: a plain sentence, or own words',
      (tester) async {
    final server = _Server(changes: [_change(), _change(id: 'r2')]);
    await _show(tester, _api(server));
    await _tap(tester, 'review-no-change-r1');
    expect(
        tester.widget<FilledButton>(find.byKey(const Key('review-send'))).onPressed,
        isNull);
    await _tap(tester, 'review-sentence-0');
    await _tap(tester, 'review-send');
    expect(server.posts.single.$1, '/change-requests/r1/review');
    expect(server.posts.single.$2,
        {'status': 'REJECTED', 'reviewNotes': 'This detail is not right.'});

    await _tap(tester, 'review-ask-change-r2');
    await tester.enterText(
        find.byKey(const Key('review-own-words')), 'Which year?');
    await tester.pump();
    await _tap(tester, 'review-send');
    expect(server.posts.last.$1, '/change-requests/r2/correction-request');
    expect(server.posts.last.$2, {'notes': 'Which year?'});
  });

  testWidgets('unusual or unshowable requests offer no quick yes',
      (tester) async {
    final server = _Server(claims: [
      _claim(warnings: ['PROTECTED_CHILD']),
      _claim(id: 'c2', status: 'DISPUTED', warnings: ['DISPUTED']),
    ], changes: [
      _change(warnings: ['POSSIBLE_DUPLICATE']),
      _change(id: 'r2', type: 'MERGE_PERSON', changes: []),
      _change(id: 'r3', changes: [
        {'field': 'branchId', 'old': 'a', 'new': 'b'}
      ]),
      _change(id: 'r4', type: 'ADD_PARENT_LINK', changes: [], linksExisting: true),
    ]);
    await _show(tester, _api(server), size: const Size(360, 6000));
    for (final card in ['claim-c1', 'claim-c2', 'change-r1', 'change-r2', 'change-r3', 'change-r4']) {
      expect(find.byKey(Key('review-warning-$card')), findsOneWidget, reason: card);
      expect(find.byKey(Key('review-yes-$card')), findsNothing, reason: card);
      expect(find.byKey(Key('review-no-$card')), findsNothing, reason: card);
    }
    expect(find.textContaining('This is decided on the admin website.'),
        findsNWidgets(6));
  });

  testWidgets('close family and a first yes of one’s own leave no buttons, and say what helps',
      (tester) async {
    final server = _Server(claims: [
      _claim(status: 'PENDING_TIER2', block: 'FIRST_REVIEWER', otherReviewer: false,
          firstYesBy: {'name': 'Laxmi', 'you': true}),
    ], changes: [
      _change(block: 'CLOSE_FAMILY', changes: []),
    ]);
    await _show(tester, _api(server));
    expect(find.byKey(const Key('review-yes-claim-c1')), findsNothing);
    expect(find.byKey(const Key('review-yes-change-r1')), findsNothing);
    expect(find.textContaining('You said yes.'), findsOneWidget);
    expect(find.textContaining('about your close family'), findsOneWidget);
    expect(find.textContaining('There is no other admin'), findsOneWidget);
  });

  testWidgets('slow internet: progress in the button, and never sent twice',
      (tester) async {
    final answer = Completer<http.Response>();
    final server = _Server(claims: [_claim()], changes: [_change()]);
    server.onPost = (path) => answer.future;
    await _show(tester, _api(server));
    await _tap(tester, 'review-yes-claim-c1');
    await tester.tap(find.byKey(const Key('review-confirm-yes')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Sending…'), findsOneWidget);
    for (final key in ['review-yes-claim-c1', 'review-yes-change-r1']) {
      await tester.tap(find.byKey(Key(key)), warnIfMissed: false);
      await tester.pump();
    }
    expect(find.byKey(const Key('review-confirm-yes')), findsNothing);
    server.take('/claims/c1/');
    answer.complete(jsonResponse({}, 201));
    await tester.pumpAndSettle();
    expect(server.posts, hasLength(1));
    expect(find.text('To review (1)'), findsOneWidget);
  });

  testWidgets('somebody was quicker: said kindly, and the list is read again',
      (tester) async {
    final server = _Server(changes: [_change()]);
    server.onPost = (path) async {
      server.take(path);
      return jsonResponse({'errorCode': 'CANNOT_MODIFY_PROCESSED_REQUEST', 'message': 'Cannot review'}, 400);
    };
    server.onDetail = (path) async => jsonResponse(
        {'id': 'r1', 'status': 'REJECTED', 'reviewedByUserId': 'somebody-else'});
    await _show(tester, _api(server));
    await _yes(tester, 'change-r1');
    expect(_said(tester), contains('already been decided or taken back'));
    expect(find.byKey(const Key('review-change-r1')), findsNothing);
    expect(find.textContaining('Cannot review'), findsNothing);
  });

  testWidgets('the server’s refusals become plain sentences', (tester) async {
    for (final (code, status, words) in [
      ('SELF_VERIFICATION_PROHIBITED', 403, 'Another admin has to decide'),
      ('SEPARATION_OF_DUTIES_VIOLATION', 403, 'You already gave the first yes'),
      ('PERSON_ALREADY_CLAIMED', 409, 'already connected'),
      ('STALE_UPDATE_DETECTED', 409, 'changed in the meantime'),
      ('DUPLICATE_CANDIDATE_DETECTED', 409, 'may already be in the tree'),
      ('BRANCH_MISMATCH', 403, 'not allowed to decide'),
    ]) {
      final server = _Server(changes: [_change()]);
      server.onPost = (path) async => jsonResponse(
          {'errorCode': code, 'message': 'Technical English $code'}, status);
      await _show(tester, _api(server));
      await _yes(tester, 'change-r1');
      expect(_said(tester), contains(words), reason: code);
      expect(find.textContaining('Technical'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a lost answer is checked on the server before anything is said',
      (tester) async {
    // It did arrive.
    final server = _Server(claims: [_claim()]);
    server.onPost = (path) async {
      server.take(path);
      throw const SocketException('lost');
    };
    server.onDetail = (path) async => jsonResponse(
        {'id': 'c1', 'status': 'PENDING_TIER2', 'tier1ReviewedBy': 'me'});
    await _show(tester, _api(server));
    await _yes(tester, 'claim-c1');
    expect(server.gets, contains('/claims/c1'));
    expect(_said(tester), startsWith('Your yes is saved.'));
    expect(server.posts, hasLength(1));
  });

  testWidgets('it did not arrive: said so, and may be pressed again',
      (tester) async {
    final server = _Server(changes: [_change()]);
    server.onPost = (path) async => throw const SocketException('lost');
    server.onDetail =
        (path) async => jsonResponse({'id': 'r1', 'status': 'PENDING'});
    // The card as the server lists it has no status; it was PENDING.
    server.changes = [_change()..['status'] = 'PENDING'];
    await _show(tester, _api(server));
    await _yes(tester, 'change-r1');
    expect(_said(tester), contains('has not arrived'));
    expect(_said(tester), contains('No connection'));
    expect(tester.widget<FilledButton>(find.byKey(const Key('review-yes-change-r1'))).onPressed,
        isNotNull);
  });

  testWidgets('offline: nothing is claimed, only “Check again” is offered',
      (tester) async {
    var online = false;
    final server = _Server(changes: [_change()]);
    server.onPost = (path) async => throw const SocketException('lost');
    server.onDetail = (path) async {
      if (!online) throw const SocketException('lost');
      server.take('/change-requests/r1/');
      return jsonResponse({'id': 'r1', 'status': 'APPROVED', 'reviewedByUserId': 'me'});
    };
    await _show(tester, _api(server));
    await _yes(tester, 'change-r1');
    expect(find.byKey(const Key('review-said')), findsNothing);
    expect(find.byKey(const Key('review-yes-change-r1')), findsNothing);
    await _tap(tester, 'review-check-change-r1');
    expect(find.textContaining('could not tell'), findsOneWidget);
    online = true;
    await _tap(tester, 'review-check-change-r1');
    expect(_said(tester), 'The tree is updated.');
    expect(server.posts, hasLength(1));
  });

  testWidgets('offline from the start: a line and “Try again”', (tester) async {
    var online = false;
    final server = _Server(claims: [_claim()]);
    server.onList = () async {
      if (!online) throw const SocketException('lost');
      return jsonResponse(<Object>[]);
    };
    await _show(tester, _api(server));
    expect(find.textContaining('No connection'), findsOneWidget);
    online = true;
    await _tap(tester, 'review-retry');
    expect(find.byKey(const Key('review-section')), findsNothing);
  });

  testWidgets('another account signs in: the cards go and nothing is sent',
      (tester) async {
    final server = _Server(claims: [_claim()]);
    final api = _api(server);
    await _show(tester, api);
    await _tap(tester, 'review-yes-claim-c1');
    api.setAuthToken(_token('somebody-else'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('review-confirm-yes')));
    await tester.pumpAndSettle();
    expect(server.posts, isEmpty);
    expect(find.textContaining('Niraj'), findsNothing);
    expect(find.text('Your sign-in changed.'), findsOneWidget);
  });

  for (final (name, language, dark, scale) in [
    ('ne-light-1.0', 'ne', false, 1.0),
    ('ne-light-1.6', 'ne', false, 1.6),
    ('en-dark-1.0', 'en', true, 1.0),
  ]) {
    testWidgets('fits and reads: $name', (tester) async {
      await loadFonts();
      final server = _Server(claims: [
        _claim(),
        _claim(id: 'c2', warnings: ['PROTECTED_CHILD']),
      ], changes: [
        _change(),
        _change(id: 'r2', type: 'ADD_CHILD', block: 'CLOSE_FAMILY', changes: []),
      ]);
      final api = _api(server);
      await _show(tester, api,
          language: language,
          dark: dark,
          scale: scale,
          size: Size(360, scale > 1 ? 4200 : 3000));
      expect(tester.takeException(), isNull);
      await _picture(tester, name);
      await tester.ensureVisible(find.byKey(const Key('review-no-claim-c1')));
      await tester.tap(find.byKey(const Key('review-no-claim-c1')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // The sheet on an ordinary phone.
      tester.view.physicalSize = const Size(360, 760);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _picture(tester, '$name-reason');
    });
  }

  testWidgets('fits 320 wide with text 1.6, and sideways', (tester) async {
    await loadFonts();
    for (final size in const [Size(320, 640), Size(760, 360)]) {
      final server = _Server(claims: [_claim()], changes: [_change()]);
      await _show(tester, _api(server), language: 'ne', scale: 1.6, size: size);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
          find.byKey(const Key('review-ask-change-r1')), 200,
          scrollable: list);
      expect(tester.takeException(), isNull, reason: '$size');
      await _tap(tester, 'review-ask-change-r1');
      expect(tester.takeException(), isNull, reason: '$size');
      await _picture(tester, 'reason-${size.width.toInt()}');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
