import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';
import 'package:kashyap_mobile/widgets/newcomer_home.dart';

import 'close_family_test.dart' as close;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/gallery_api.dart';

// The faults a tester found with version 27 on a phone. Made-up people only.

const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';

GenealogyApiService _api(
    [FutureOr<http.Response> Function(http.Request)? handle]) {
  final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((request) async =>
          await handle?.call(request) ?? jsonResponse({})))
    ..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

/// A page with one button that opens [open], so there is somewhere to go back to.
Widget _from(Future<void> Function(BuildContext) open) => MaterialApp(
    home: Builder(
        builder: (context) => Scaffold(
            body: Center(
                child: TextButton(
                    onPressed: () => open(context),
                    child: const Text('open'))))));

Future<void> _push(BuildContext context, Widget page) => Navigator.push<void>(
    context, MaterialPageRoute<void>(builder: (_) => page));

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

/// As the phone says it when the app is put away and brought back.
Future<void> _awayAndBack(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

void _phone(WidgetTester tester, {double width = 407, double height = 904}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
}

// The tree.

TreeNode _node(String id,
        {List<TreeNode> parents = const [],
        List<TreeNode> children = const []}) =>
    TreeNode(
        id: id,
        nameNepali: id,
        nameEnglish: id,
        gender: Gender.other,
        livingStatus: LivingStatus.living,
        ancestors: parents,
        children: children);

Map<String, dynamic> _json(TreeNode node) => {
      'id': node.id,
      'nameNepali': node.nameNepali,
      'nameEnglish': node.nameEnglish,
      'children': [for (final child in node.children) _json(child)],
      'ancestors': [for (final parent in node.ancestors) _json(parent)],
    };

class _Tree extends GenealogyApiService {
  _Tree({this.waitingAfter = Duration.zero, this.waiting = const []})
      : super(
            sessionStore: MemorySessionStore(),
            client: MockClient((request) async {
              if (!request.url.path.endsWith('my-waiting')) {
                return jsonResponse([]);
              }
              await Future<void>.delayed(waitingAfter);
              return jsonResponse(waiting);
            })) {
    setAuthToken(_token);
    addTearDown(dispose);
  }

  final Duration waitingAfter;
  final List<Map<String, dynamic>> waiting;
  Duration after = const Duration(milliseconds: 50);

  static TreeNode of(String id) => id == 'father'
      ? _node('father',
          parents: [
            _node('grandfather', parents: [_node('elder')])
          ],
          children: [_node('me')])
      : _node('me', parents: [
          _node('father', parents: [_node('grandfather')])
        ]);

  @override
  Future<TreeNode> getTree(String id,
      {int ancestors = 2, int descendants = 2}) async {
    await Future<void>.delayed(after);
    return of(id);
  }
}

Widget _tree(GenealogyApiService api) => MaterialApp(
    home: ReadOnlyTreeScreen(
        rootPersonId: 'me', apiService: api, myPersonId: 'me', asTab: true));

Finder _card(String id) => find.byKey(ValueKey('tree-node-$id'));

/// The card is whole inside the drawing, and near its middle across.
void _expectWholeAndMiddle(WidgetTester tester, String id) {
  final view = tester.getRect(find.byType(InteractiveViewer));
  final card = tester.getRect(_card(id));
  expect(card.left, greaterThanOrEqualTo(view.left), reason: '$card in $view');
  expect(card.right, lessThanOrEqualTo(view.right), reason: '$card in $view');
  expect(card.top, greaterThanOrEqualTo(view.top), reason: '$card in $view');
  expect(card.bottom, lessThanOrEqualTo(view.bottom),
      reason: '$card in $view');
  expect((card.center.dx - view.center.dx).abs(), lessThan(view.width / 6),
      reason: '$card in $view');
}

Future<void> _showFrom(WidgetTester tester, String id) async {
  await tester.tap(_card(id));
  // A single tap waits to see that it is not a double one.
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  await _press(tester, find.byKey(ValueKey('tree-focus-$id')));
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

Future<void> _openTree(WidgetTester tester, _Tree api) async {
  await tester.pumpWidget(_tree(api));
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

void main() {
  group('1. words typed and not sent', () {
    testWidgets('a new post is still there after Back, until thrown away',
        (tester) async {
      _phone(tester);
      final api = _api();
      await tester.pumpWidget(_from(
          (context) => _push(context, CommunityPostEditor(api: api))));
      await _press(tester, find.text('open'));
      await tester.enterText(find.byKey(const ValueKey('new-post-content')),
          'Fictional news for the family');
      await _back(tester);
      expect(find.byType(CommunityPostEditor), findsNothing);
      await _press(tester, find.text('open'));
      expect(find.text('Fictional news for the family'), findsOneWidget);
      await _press(tester, find.byKey(const ValueKey('new-post-discard')));
      await _back(tester);
      await _press(tester, find.text('open'));
      expect(find.text('Fictional news for the family'), findsNothing);
    });

    testWidgets('sending or signing out removes the kept post', (tester) async {
      _phone(tester);
      final api = _api();
      await tester.pumpWidget(_from(
          (context) => _push(context, CommunityPostEditor(api: api))));
      await _press(tester, find.text('open'));
      final box = find.byKey(const ValueKey('new-post-content'));
      await tester.enterText(box, 'Sent words');
      await tester.pump(const Duration(seconds: 1));
      await _press(tester, find.byKey(const ValueKey('new-post-send')));
      await _press(tester, find.text('open'));
      expect(find.text('Sent words'), findsNothing);
      await tester.enterText(box, 'Words before signing out');
      await _back(tester);
      unawaited(api.logout());
      await tester.pumpAndSettle();
      expect(api.authToken, isNull);
      api.setAuthToken(_token);
      await _press(tester, find.text('open'));
      expect(find.text('Words before signing out'), findsNothing);
    });

    testWidgets('the keyboard is ready on a new post', (tester) async {
      await tester.pumpWidget(MaterialApp(home: CommunityPostEditor(api: _api())));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('a comment is still there after Back', (tester) async {
      _phone(tester);
      final api = _api((request) => request.url.path.endsWith('/browse')
          ? jsonResponse({'items': [], 'nextBefore': null})
          : jsonResponse({}));
      await tester.pumpWidget(_from((context) => _push(
          context,
          CommunityCommentsScreen(api: api, post: const {
            'id': 'post-1',
            'title': 'Fictional',
            'content': 'Fictional'
          }))));
      await _press(tester, find.text('open'));
      await tester.enterText(find.byType(TextField), 'A fictional reply');
      await _back(tester);
      await _press(tester, find.text('open'));
      expect(find.text('A fictional reply'), findsOneWidget);
    });

    testWidgets('the event form asks before Back loses what was typed',
        (tester) async {
      _phone(tester);
      final api = _api((request) => jsonResponse([]));
      await tester.pumpWidget(_from((context) => addCalendarEvent(context, api)));
      await _press(tester, find.text('open'));
      await tester.enterText(
          find.byKey(const ValueKey('calendar-title')), 'Fictional picnic');
      await _back(tester);
      expect(find.text('Close without saving?'), findsOneWidget);
      await _press(tester, find.byKey(const ValueKey('calendar-stay')));
      expect(find.text('Fictional picnic'), findsOneWidget);
      await _back(tester);
      await _press(tester, find.byKey(const ValueKey('calendar-leave')));
      expect(find.byKey(const ValueKey('calendar-create-form')), findsNothing);
    });

    testWidgets('an untouched event form closes at once', (tester) async {
      _phone(tester);
      final api = _api((request) => jsonResponse([]));
      await tester.pumpWidget(_from((context) => addCalendarEvent(context, api)));
      await _press(tester, find.text('open'));
      await _back(tester);
      expect(find.byKey(const ValueKey('calendar-create-form')), findsNothing);
      expect(find.text('Close without saving?'), findsNothing);
    });

    // Was already so: the close family form keeps its own draft.
    testWidgets('"Add my close family" keeps a name after Back, and says that '
        'the grey date is an example', (tester) async {
      _phone(tester, height: 1600);
      final api = close.Family().api();
      await tester.pumpWidget(_from((context) =>
          _push(context, AddCloseFamilyScreen(api: api))));
      await _press(tester, find.text('open'));
      final name = find.byKey(const Key('family-name-f'));
      await tester.enterText(name, 'Fictional Name');
      await tester.pump(const Duration(seconds: 1));
      await _back(tester);
      await _press(tester, find.text('open'));
      expect(find.text('Fictional Name'), findsOneWidget);
      await _press(tester, find.byKey(const Key('family-more-f')));
      expect(
          tester
              .widget<TextField>(find.byKey(const Key('family-born-f')))
              .decoration!
              .hintText,
          startsWith('Example: '));
    });
  });

  group('the tree', () {
    testWidgets('2. "Show the tree from here" shows that person whole and in '
        'the middle, also over an older saved copy', (tester) async {
      _phone(tester);
      final api = _Tree();
      await api.lastSeen.put(
          '/genealogy/people/father/tree?ancestorGenerations=2&descendantGenerations=2',
          _json(_node('father', children: [_node('me')])));
      await _openTree(tester, api);
      api.after = const Duration(milliseconds: 600);
      await _showFrom(tester, 'father');
      _expectWholeAndMiddle(tester, 'father');
    });

    testWidgets('3. the phone\'s Back returns to the tree before', (tester) async {
      _phone(tester);
      await _openTree(tester, _Tree());
      await _showFrom(tester, 'father');
      expect(find.byKey(const ValueKey('tree-seen-from')), findsOneWidget);
      // The target button stays with the person shown.
      await _press(tester, find.byKey(const ValueKey('tree-find-me')));
      expect(find.byKey(const ValueKey('tree-seen-from')), findsOneWidget);
      _expectWholeAndMiddle(tester, 'father');
      await _back(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tree-seen-from')), findsNothing);
      expect(_card('me'), findsOneWidget);
    });

    testWidgets('3. in the app, Back on the Tree tab does not jump to Home',
        (tester) async {
      _phone(tester);
      final api = GalleryApi(fixture: GalleryFixture(nepali: false), signedIn: true);
      addTearDown(api.dispose);
      await tester.pumpWidget(
          MaterialApp(home: PersonSearchScreen(apiService: api)));
      await tester.pumpAndSettle();
      await _press(tester, find.byKey(const ValueKey('tab-tree')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('tree-menu'));
      await _press(tester, menu);
      await _press(tester, find.byKey(const ValueKey('tree-list')));
      // The first person in the list who can be chosen.
      final cards = find.byWidgetPredicate((widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('tree-node-'));
      final focus = find.byWidgetPredicate((widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('tree-focus-'));
      for (var i = 0; i < cards.evaluate().length; i++) {
        await _press(tester, cards.at(i));
        if (focus.evaluate().isNotEmpty) break;
        await _back(tester);
      }
      await _press(tester, focus);
      expect(find.byKey(const ValueKey('tree-seen-from')), findsOneWidget);
      await _back(tester);
      expect(find.byType(ReadOnlyTreeScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('tree-seen-from')), findsNothing);
      await _back(tester);
      expect(find.byType(ReadOnlyTreeScreen), findsNothing);
    });

    testWidgets('4. waiting relatives who arrive late are not left cut off',
        (tester) async {
      // Just wide enough for two cards side by side.
      _phone(tester, width: 370);
      await tester.pumpWidget(_tree(_Tree(
              waitingAfter: const Duration(milliseconds: 1500),
              waiting: [
                {
                  'id': 'w1',
                  'type': 'ADD_SPOUSE',
                  'personId': 'me',
                  'name': {'en': 'Waiting Spouse'},
                  'waitingFor': 'ADMIN',
                }
              ])));
      // The tree is drawn and placed before the waiting ones are heard of.
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      final view = tester.getRect(find.byType(InteractiveViewer));
      for (final card in [
        _card('me'),
        find.byKey(const ValueKey('tree-waiting-w1'))
      ]) {
        final rect = tester.getRect(card);
        expect(rect.left, greaterThanOrEqualTo(view.left), reason: '$rect');
        expect(rect.right, lessThanOrEqualTo(view.right), reason: '$rect');
      }
    });
  });

  testWidgets('5. the open calendar reads again on return, without emptying or '
      'leaving the chosen day', (tester) async {
    _phone(tester, height: 1200);
    var cancelled = false;
    Completer<void>? hold;
    final today = BsDay.today()!;
    final other = BsDay(today.year, today.month, today.day == 1 ? 2 : 1);
    final api = _api((request) async {
      await hold?.future;
      final date = request.url.queryParameters['date'];
      return jsonResponse({
        'days': [],
        'items': [
          if (date == other.iso)
            {
              'id': 'e1',
              'title': 'Fictional gathering',
              if (cancelled) 'lifecycleState': 'CANCELLED'
            }
        ],
      });
    });
    await tester.pumpWidget(MaterialApp(home: NepaliCalendarScreen(api: api)));
    await tester.pumpAndSettle();
    await _press(
        tester, find.byKey(ValueKey('bs-calendar-day-${other.iso}')));
    expect(find.textContaining('Cancelled'), findsNothing);
    cancelled = true;
    hold = Completer<void>();
    await _awayAndBack(tester);
    // Nothing is taken off the screen while the answer is on its way.
    expect(find.text('Fictional gathering'), findsOneWidget);
    expect(find.byType(LoadingRows), findsNothing);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Cancelled'), findsOneWidget);
  });

  testWidgets('6. nothing below "Ask to be added" moves when it arrives',
      (tester) async {
    _phone(tester);
    final answer = Completer<http.Response>();
    final api = _api((request) =>
        request.url.path == '/newcomers/waiting'
        ? answer.future
        : Future.value(jsonResponse({})));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: NewcomerHome(
                    api: api, onCalendar: () {}, onProfile: () {})))));
    // Everything but the answer about requests has arrived.
    await tester.pumpAndSettle();
    final calendar = find.byKey(const Key('newcomer-calendar'));
    final before = tester.getTopLeft(calendar).dy;
    expect(find.byKey(const Key('invited-question')).hitTestable(),
        findsNothing);
    answer.complete(jsonResponse({'items': []}));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invited-question')), findsOneWidget);
    expect(tester.getTopLeft(calendar).dy, before);
  });

  group('7. opening', () {
    String colour(String folder) => RegExp(r'launch_background">#FF(\w{6})<')
        .firstMatch(File('android/app/src/main/res/$folder/colors.xml')
            .readAsStringSync())!
        .group(1)!;
    String hex(Color color) => (color.toARGB32() & 0xFFFFFF)
        .toRadixString(16)
        .padLeft(6, '0')
        .toUpperCase();

    testWidgets('the phone\'s first screen, the app\'s first frame and the '
        'first page are one colour', (tester) async {
      for (final (theme, folder) in [
        (AppTheme.light, 'values'),
        (AppTheme.dark, 'values-night'),
      ]) {
        final page = AppTheme.tabLook(theme).scaffoldBackgroundColor;
        expect(colour(folder), hex(page));
        await tester.pumpWidget(
            MaterialApp(theme: theme, home: const StartPage()));
        await tester.pumpAndSettle();
        expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            page);
      }
    });

    testWidgets('the chosen look is told to Android', (tester) async {
      final told = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('kashyap/appearance'), (call) async {
        told.add(call.arguments);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('kashyap/appearance'), null));
      await tester.pumpWidget(KashyapApp(
          apiService: _api(),
          initialToken: _token,
          initialThemeMode: ThemeMode.light,
          loadSavedLanguage: () async => 'en',
          saveTheme: (_) async {}));
      await tester.pump();
      AppearanceScope.maybeOf(tester.element(find.byType(Scaffold).first))!
          .onSelected(ThemeMode.dark);
      await tester.pump();
      expect(told, ['dark']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  testWidgets('8. several left-over requests about one relative are said once',
      (tester) async {
    _phone(tester, height: 1600);
    Map<String, dynamic> request(String id, String status) => {
          'id': id,
          'kind': 'parent_child',
          'parentPersonId': 'parent-1',
          'childPersonId': 'me',
          'viewerSide': 'child',
          'parentRole': 'BIOLOGICAL',
          'status': status,
        };
    final api = _api((r) => switch (r.url.path) {
          '/profile/me' => jsonResponse({'personId': 'me'}),
          '/genealogy/link-requests' => jsonResponse({
              'incoming': [],
              'outgoing': [
                request('a', 'proposed'),
                request('b', 'needs_review')
              ],
            }),
          '/genealogy/people/me' => jsonResponse({
              'id': 'me',
              'parents': [
                {'personId': 'parent-1'}
              ],
              'spouses': [],
              'children': [],
            }),
          _ => jsonResponse([]),
        });
    await tester.pumpWidget(MaterialApp(home: LinkRequestsScreen(api: api)));
    await tester.pumpAndSettle();
    // One line for the two; neither is open, and there is nothing to withdraw.
    expect(find.textContaining('is already connected with you'),
        findsOneWidget);
    expect(find.text('Withdraw'), findsNothing);
  });

  testWidgets('10. an organizer is not offered to report their own event',
      (tester) async {
    _phone(tester);
    final api = _api((r) => r.url.path.endsWith('/events/e1')
        ? jsonResponse({
            'id': 'e1',
            'title': 'Fictional gathering',
            'canManage': true,
            'createdByUserId': 'u-1',
            'startsAt': '2026-12-30T04:15:00Z',
            'lifecycleState': 'ACTIVE',
          })
        : jsonResponse([]));
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(api: api, eventId: 'e1')));
    await tester.pumpAndSettle();
    await _press(tester, find.byKey(const ValueKey('detail-menu')));
    expect(find.text('Edit event'), findsOneWidget);
    expect(find.text('Report event'), findsNothing);
  });
}
