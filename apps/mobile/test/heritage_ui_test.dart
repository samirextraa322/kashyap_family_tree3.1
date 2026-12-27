import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show jsonResponse, MemorySessionStore;
import 'tree_navigation_test.dart' show TreeApi;
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';

const snapshots = String.fromEnvironment('UI_SNAPSHOT_DIR');
const emailPilot = bool.fromEnvironment('ENABLE_EMAIL_PILOT');
Future<void> capture(WidgetTester tester, String name) async {
  if (snapshots.isEmpty) return;
  await tester.pumpAndSettle();
  final boundary = tester
      .renderObject<RenderRepaintBoundary>(find.byKey(const Key('capture')));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(snapshots).create(recursive: true);
    await File('$snapshots/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Widget shell(Widget screen) => RepaintBoundary(
    key: const Key('capture'),
    child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        home: screen));

Future<void> loadHeritageFonts() async {
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
  for (final family in ['Mukta', 'NotoSansDevanagari']) {
    await (FontLoader(family)
          ..addFont(rootBundle.load('assets/fonts/${family == 'Mukta' ? 'Mukta-Regular' : family}.ttf')))
        .load();
  }
}

void main() {
  testWidgets('a name in the bottom bar stays on one line at large text',
      (tester) async {
    await tester.runAsync(loadHeritageFonts);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.theme,
        home: Scaffold(
            bottomNavigationBar: HeritageNavigation(
                selected: AppTab.home, onSelect: (_) {}))));
    await tester.pumpAndSettle();
    // The app's own letters, so the widths are the real ones.
    final line = tester.getSize(find.text('Home')).height;
    // A long name may be a little smaller in its equal tab, never two lines.
    for (final name in ['Events', 'Community', 'Profile']) {
      expect(tester.getSize(find.text(name)).height, lessThanOrEqualTo(line),
          reason: name);
      expect(tester.widget<Text>(find.text(name)).maxLines, 1, reason: name);
    }
  });

  setUpAll(loadHeritageFonts);
  testWidgets('heritage sign-in fits narrow screens and enlarged text',
      (tester) async {
    final api =
        GenealogyApiService(client: MockClient((_) async => jsonResponse({})));
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shell(SignInScreen(
        apiService: api, onSignedIn: () {})));
    await tester.pumpAndSettle();
    await capture(tester, 'sign-in');
    expect(tester.takeException(), isNull);
    if (!emailPilot) {
      await tester.tap(find.byKey(const Key('sign-in-email-method')));
      await tester.pumpAndSettle();
    }
    await capture(tester, 'email-login');
    await tester.binding.setSurfaceSize(const Size(320, 568));
    await tester.pumpWidget(shell(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: SignInScreen(
            apiService: api, onSignedIn: () {}))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    expect(
        find.byKey(const Key('sign-in-submit')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'email sign-in can edit the address immediately and resend without losing the challenge',
      (tester) async {
    var requests = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      expect(request.url.path, '/auth/email/request');
      requests++;
      return requests == 2
          ? jsonResponse({'message': 'provider diagnostic'}, 503)
          : jsonResponse({'otpSessionId': 'fictional-challenge'});
    }));
    addTearDown(api.dispose);
    await tester.pumpWidget(shell(SignInScreen(
        apiService: api, onSignedIn: () {})));
    if (emailPilot) {
      expect(find.byKey(const Key('sign-in-phone')), findsNothing);
      expect(find.text('Never miss a family day'), findsOneWidget);
      expect(find.textContaining('pilot'), findsNothing);
    } else {
      await tester.tap(find.byKey(const Key('sign-in-email-method')));
      await tester.pumpAndSettle();
    }
    final email = find.byKey(const Key('sign-in-email'));
    final submit = find.byKey(const Key('sign-in-submit'));
    final resend = find.byKey(const Key('sign-in-resend'));
    final changeAddress = find.byKey(const Key('sign-in-change-destination'));
    await tester.enterText(email, 'fictional@example.com');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sign-in-code')), findsOneWidget);
    await capture(tester, 'first-run-email-code');
    expect(tester.widget<TextButton>(resend).onPressed, isNull);
    expect(tester.widget<TextButton>(changeAddress).onPressed, isNotNull);
    await tester.pump(const Duration(seconds: 60));
    await tester.ensureVisible(resend);
    await tester.tap(resend);
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.byKey(const Key('sign-in-code')), findsOneWidget);
    expect(find.textContaining('send a new code'), findsOneWidget);
    expect(find.textContaining('provider diagnostic'), findsNothing);
    await tester.ensureVisible(changeAddress);
    await tester.tap(changeAddress);
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(email).controller!.text,
        'fictional@example.com');
    expect(find.byKey(const Key('sign-in-code')), findsNothing);
    expect(requests, 2);
  });

  testWidgets(
      'dashboard uses API records and bottom navigation opens governed destinations',
      (tester) async {
    final paths = <String>[];
    final api = GenealogyApiService(client: MockClient((request) async {
      paths.add(request.url.path);
      return switch (request.url.path) {
        '/genealogy/search' => jsonResponse({
            'items': [
              {
                'id': 'synthetic-1',
                'primaryNameNepali': 'परीक्षण सदस्य',
                'primaryNameEnglish': 'Synthetic member',
                'gender': 'OTHER',
                'livingStatus': 'LIVING',
                'generation': 3
              },
              {
                'id': 'synthetic-2',
                'primaryNameNepali': 'परीक्षण परिवार',
                'primaryNameEnglish': 'Synthetic relative',
                'gender': 'OTHER',
                'livingStatus': 'LIVING',
                'generation': 2
              }
            ],
            'total': 2,
            'page': 1,
            'limit': 20
          }),
        '/profile/me' => jsonResponse({
            'personId': null,
            'person': {'primaryNameEnglish': 'Synthetic member'}
          }),
        '/calendar/events' => jsonResponse([
            {
              'id': 'event',
              'title': 'Synthetic family gathering',
              'startsAt': '2026-11-15T09:00:00Z',
              'lifecycleState': 'ACTIVE'
            }
          ]),
        '/notifications/broadcasts' => jsonResponse([
            {'id': 'notice', 'title': 'Synthetic community notice'}
          ]),
        '/community/posts' => jsonResponse([]),
        '/chat/conversations' => jsonResponse([]),
        _ => jsonResponse({}),
      };
    }))
      ..setAuthToken('synthetic-ui-test');
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shell(PersonSearchScreen(apiService: api)));
    await tester.pumpAndSettle();
    await capture(tester, 'dashboard');
    expect(find.text('Bansaj'), findsOneWidget);
    expect(paths.where((p) => p == '/profile/me'), hasLength(1));
    expect(
        find.descendant(
            of: find.byType(HeritageNavigation), matching: find.text('Reels')),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(HeritageNavigation),
            matching: find.text('Messages')),
        findsNothing);
    await tester.tap(find.byTooltip('Messages'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(paths, contains('/chat/conversations'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Calendar'), findsNothing);
    await tester.tap(find.descendant(
        of: find.byType(HeritageNavigation), matching: find.text('Events')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Family calendar'), findsOneWidget);
    await capture(tester, 'calendar');
    await tester.tap(find.descendant(
        of: find.byType(HeritageNavigation), matching: find.text('Profile')));
    await tester.pumpAndSettle();
    await capture(tester, 'profile');
    await tester.tap(find.descendant(
        of: find.byType(HeritageNavigation), matching: find.text('Tree')));
    await tester.pumpAndSettle();
    expect(find.text('Explore your family tree'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'language selector updates sign-in copy even at 320dp and large text',
      (tester) async {
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((_) async => jsonResponse({})),
    );
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(KashyapApp(apiService: api));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Change language'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('नेपाली').last);
    await tester.pumpAndSettle();
    expect(find.text('परिवारको कुनै दिन नछुटाउनुहोस्'), findsOneWidget);
    expect(find.text('Never miss a family day'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    expect(
        find.byKey(const Key('sign-in-submit')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('dashboard rejects late private data after session replacement',
      (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    final api = _PendingProfileApi(pending.future)..setAuthToken('member-a');
    addTearDown(api.dispose);
    await tester.pumpWidget(shell(SingleChildScrollView(
        child: HomeDashboard(
            api: api,
            directory: const <PersonSummary>[],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {}))));
    await tester.pump();
    api.setAuthToken('member-b');
    pending.complete({
      'personId': null,
      'person': {'primaryNameEnglish': 'Private A'}
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Private A'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('tree controls render on the heritage canvas', (tester) async {
    final api = TreeApi();
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        shell(ReadOnlyTreeScreen(rootPersonId: 'root', apiService: api)));
    await tester.pumpAndSettle();
    await capture(tester, 'tree');
    final viewer =
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    viewer.transformationController!.value = Matrix4.identity()
      ..translateByDouble(-600, -600, 0, 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-find-me')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _PendingProfileApi extends GenealogyApiService {
  final Future<Map<String, dynamic>> profile;
  _PendingProfileApi(this.profile)
      : super(client: MockClient((_) async => jsonResponse([])));
  @override
  Future<Map<String, dynamic>> getMyProfile() => profile;
}
