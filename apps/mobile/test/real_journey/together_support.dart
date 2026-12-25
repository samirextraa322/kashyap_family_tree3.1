// The real screens over real HTTP to the API on this computer, and the made-up
// people they need. Used by the *_together_test.dart files.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import '../support/gallery_api.dart';
import '../support/pictures.dart';
import 'family.dart' show uuid;
import 'support.dart';

/// Counts what is still on the wire, so a screen is read only once it is quiet.
class CountingClient extends http.BaseClient {
  final http.Client _inner = http.Client();
  int open = 0;
  final log = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    open++;
    try {
      final answer = await _inner.send(request);
      final bytes = await answer.stream.toBytes();
      log.add('${request.method} ${request.url.path} ${answer.statusCode}');
      return http.StreamedResponse(Stream.value(bytes), answer.statusCode,
          headers: answer.headers, request: request);
    } finally {
      open--;
    }
  }
}

/// One phone running the app.
class Device {
  Device(this.tester);

  final WidgetTester tester;
  final net = CountingClient();
  final session = GallerySessionStore();
  /// Built on first use, so that a phone signed in inside runAsync keeps its
  /// queues off the test's clock.
  late final GenealogyApiService api = GenealogyApiService(
      baseUrl: apiUrl,
      client: net,
      sessionStore: session,
      chatOutboxStore: GalleryChatOutboxStore(),
      lastSeenStore: MemoryLastSeenStore());

  Future<void> signIn(Phone who) async {
    await tester.runAsync(() =>
        api.signInWithPassword(who.email, who.password, platform: 'android'));
  }

  // Never await [api] inside runAsync once a screen has used it: its queues
  // belong to the test's clock and would wait for ever. Check what the server
  // says with the person's own client ([Phone.api]) instead.

  /// Lets the server answer and the screen draw.
  Future<void> settle() async {
    var quiet = 0;
    for (var i = 0; i < 200 && quiet < 6; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 120));
      quiet = net.open > 0 ? 0 : quiet + 1;
    }
    if (const bool.fromEnvironment('RJ_TRACE')) {
      // ignore: avoid_print
      print('TRACE ${DateTime.now().toIso8601String().substring(11, 19)} open=${net.open} ${net.log.isEmpty ? '' : net.log.last}');
    }
    Object? error;
    while ((error = tester.takeException()) != null) {
      check('draws without error', false,
          '$error'.split('\n').take(4).join(' / '));
    }
  }

  /// The whole app, as it starts on a phone.
  Future<void> openApp() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(KashyapApp(
        apiService: api,
        initialThemeMode: ThemeMode.light,
        loadSavedLanguage: () async => 'en',
        saveLanguage: (_) async {},
        saveTheme: (_) async {}));
    await settle();
  }

  /// One screen of the app.
  Future<void> open(Widget screen) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.theme,
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!),
      home: screen,
    ));
    await settle();
  }

  List<String> get texts => [
        for (final w in tester.widgetList<Text>(find.byType(Text)))
          w.data ?? w.textSpan?.toPlainText() ?? '',
      ];

  bool says(String part) => texts.any((t) => t.contains(part));

  /// Scrolls down a lazy page until [what] is built.
  Future<bool> reveal(Finder what) async {
    for (var i = 0; i < 25 && what.evaluate().isEmpty; i++) {
      final pages = find.byType(Scrollable);
      if (pages.evaluate().isEmpty) break;
      await tester.drag(pages.first, const Offset(0, -350),
          warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 200));
      await settle();
    }
    return what.evaluate().isNotEmpty;
  }

  Future<void> tap(Object what) async {
    final finder = what is Finder ? what : find.byKey(Key(what as String));
    if (const bool.fromEnvironment('RJ_TRACE')) print('TRACE tap $what'); // ignore: avoid_print
    if (!await reveal(finder)) {
      throw StateError('nothing to tap: $what. On screen: $texts');
    }
    await tester.ensureVisible(finder.first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(finder.first);
    await settle();
  }

  Future<void> write(Object where, String text) async {
    final finder = where is Finder ? where : find.byKey(Key(where as String));
    if (!await reveal(finder)) {
      throw StateError('nowhere to write: $where. On screen: $texts');
    }
    await tester.ensureVisible(finder.first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(finder.first, text);
    // Some fields search only after a pause in typing.
    await tester.pump(const Duration(milliseconds: 600));
    await settle();
  }

  /// Ends timers and sockets, so the test can finish.
  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump(const Duration(minutes: 3));
  }
}

/// One journey on real screens. Every fault is collected and reported at the end.
void journey(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    HttpOverrides.global = null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.runAsync(loadFonts);
    final before = problems.length;
    await step(name, () => body(tester));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump(const Duration(minutes: 3));
    while (tester.takeException() != null) {}
    expect(problems.sublist(before), isEmpty,
        reason: problems.sublist(before).join('\n'));
  }, skip: apiUrl.isEmpty, timeout: const Timeout(Duration(minutes: 6)));
}

/// The people of one test file: its own two admins and whoever it adds.
class World {
  World(this.tag)
      : admin = Phone('$tag-admin', 'परीक्षण प्रशासक', 'Test Admin', '1980-01-01'),
        checker = Phone(
            '$tag-checker', 'परीक्षण जाँचकर्ता', 'Test Checker', '1981-01-01');

  final String tag;
  final Phone admin, checker;
  late final String branchId;

  Future<void> start() async {
    await control('/limits-over');
    branchId = (await control('/branch'))['id'] as String;
    await account(admin, role: 'SUPER_ADMIN', profile: false);
    await account(checker, role: 'BRANCH_ADMIN', profile: false);
  }

  Future<Phone> account(Phone who, {String? role, bool profile = true}) async {
    await control('/limits-over');
    await who.signUp();
    if (profile) await who.onboard();
    if (role != null) {
      await control('/role?email=${who.email}&role=$role');
      await who.signIn();
    }
    return who;
  }

  /// A fresh sign-in: admins must sign in again every hour.
  Future<dynamic> adminGet(String path) => admin.get(path);
  Future<dynamic> adminPost(String path,
          [Map<String, dynamic> data = const {}]) =>
      admin.post(path, data);

  /// The admin website's "add a person".
  Future<String> adds(String ne, String en, String born,
      {String gender = 'MALE',
      String living = 'LIVING',
      List<String> parents = const []}) async {
    final made = await adminPost('/genealogy/people', {
      'names': [
        for (final (language, full) in [('ne', ne), ('en', en)])
          {
            'language': language,
            'firstName': full.split(' ').first,
            'lastName': full.split(' ').last,
            'fullName': full,
            'isPrimary': language == 'ne'
          },
      ],
      'gender': gender,
      'livingStatus': living,
      'branchId': branchId,
      'generation': 3,
      'birthDateAd': born,
      'parentPersonIds': [
        for (final id in parents) {'personId': id, 'parentType': 'BIOLOGICAL'}
      ],
      'justificationReason': 'Made-up person for the journey test',
    }) as Map;
    return made['id'] as String;
  }

  /// The admin website invites [who] to be [personId], and they accept.
  Future<void> joins(Phone who, String personId) async {
    who.personId = personId;
    final made = await adminPost('/person-invitations', {
      'creationKey': uuid(),
      'personId': personId,
      'recipient': {'channel': 'EMAIL', 'value': who.email},
      'reason': 'Made-up invitation for the journey test',
    }) as Map;
    final done = await who
        .post('/person-invitations/redeem', {'token': made['token']}) as Map;
    check('${who.key} is linked', done['status'] == 'LINKED', done);
  }

  /// The admin website's list of requests that wait.
  Future<List<Map>> waiting() async {
    final raw = await adminGet('/change-requests?status=PENDING');
    final rows = raw is List ? raw : (raw as Map)['items'] as List;
    return rows.cast<Map>();
  }

  /// The admin website's "Approve all" on one sending, as often as it takes:
  /// grandparents wait until the parent above the member is in.
  Future<int> approveFamily(String requesterUserId) async {
    var rounds = 0;
    for (; rounds < 4; rounds++) {
      final rows = (await waiting())
          .where((r) => r['requesterUserId'] == requesterUserId)
          .toList();
      if (rows.isEmpty) break;
      final grouped = rows.where((r) => r['familySendingId'] != null).toList();
      if (grouped.length > 1) {
        final answer = await adminPost('/change-requests/family-sending/approve', {
          'requesterUserId': requesterUserId,
          'sendingId': grouped.first['familySendingId'],
          'ids': [for (final r in grouped) r['id']],
        }) as Map;
        check('approve all', answer['approved'] == true, jsonEncode(answer));
        if (answer['approved'] != true) break;
      } else {
        for (final r in rows) {
          await adminPost('/change-requests/${r['id']}/review',
              {'status': 'APPROVED', 'reviewNotes': 'Made-up approval'});
        }
      }
    }
    return rounds;
  }
}

/// Every name and id under [value], as one string to search.
String dump(Object? value) => jsonEncode(value, toEncodable: (o) => '$o');
