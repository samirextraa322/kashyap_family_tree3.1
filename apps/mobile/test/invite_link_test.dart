import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/member_disputes_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/screens/start/join_invitation_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/join_invitation.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

final token = 'Ab_-${'x' * 39}';
final link = 'https://join.example.test/join#$token';
const names = {'nameNe': 'सीता काल्पनिक', 'nameEn': 'Sita Fictional'};
const hari = {'nameNe': 'हरि काल्पनिक', 'nameEn': 'Hari Fictional'};

/// A made-up server with one relative, Sita, who has not joined.
class Server {
  Server({this.on = true, this.personId, this.onboarded = true});

  bool on;
  String? personId;
  bool onboarded;
  final requests = <http.Request>[];
  Map<String, Object?>? invitation;
  List<Object> replies = [];
  Map<String, Object?>? progress;
  http.Response? Function(http.Request request)? override;

  List<http.Request> to(String path) =>
      requests.where((r) => r.url.path == path).toList();

  Map<String, Object?> _person(String id, Map<String, String> name) => {
        'id': id,
        'primaryNameNepali': name['nameNe'],
        'primaryNameEnglish': name['nameEn'],
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'isClaimed': false,
        'parents': [],
        'spouses': [],
        'children': [],
      };

  late final MemoryJoinInvitationStore kept = MemoryJoinInvitationStore();
  late final GenealogyApiService api = () {
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        joinInvitationStore: kept,
        client: MockClient((request) async {
          requests.add(request);
          final special = override?.call(request);
          if (special != null) return special;
          switch (request.url.path) {
            case '/capabilities':
              return jsonResponse({'relativeInvites': on, 'familyCodes': true});
            case '/profile/me':
              return jsonResponse({
                'personId': personId,
                'person': personId == null ? null : _person(personId!, hari),
                'avatarAssetId': 'fictional-photo',
                'personalProfile': {'fullName': 'Asha Fictional'},
                'onboarding': {
                  'required': true,
                  'completed': onboarded,
                  'familyStatus': personId == null ? 'UNLINKED' : 'LINKED',
                },
              });
            case '/genealogy/people/hari':
              return jsonResponse({
                ..._person('hari', hari),
                'isClaimed': true,
                'parents': [
                  {'targetPersonId': 'ram', 'relationshipType': 'PARENT', 'person': _person('ram', const {'nameNe': 'राम', 'nameEn': 'Ram'})}
                ],
                'children': [
                  {'targetPersonId': 'sita', 'relationshipType': 'CHILD', 'person': _person('sita', names)}
                ],
              });
            case '/genealogy/people/sita':
              return jsonResponse(_person('sita', names));
            case '/genealogy/link-requests':
              return jsonResponse({'incoming': [], 'outgoing': []});
            case '/change-requests/to-confirm':
              return jsonResponse([]);
            case '/claims/mine':
              return jsonResponse({'items': [], 'nextCursor': null});
            case '/relative-invitations' when request.method == 'GET':
              return jsonResponse({
                'relatives': [
                  {'personId': 'sita', 'relation': 'CHILD', ...names, if (invitation != null) 'invitation': invitation}
                ],
                'replies': replies,
              });
            case '/relative-invitations':
              invitation = {'id': 'inv', 'status': 'OPEN', 'createdAt': '2020-01-01T00:00:00.000Z', 'expiresAt': '2099-01-01T00:00:00.000Z'};
              return jsonResponse({'id': 'inv', 'personId': 'sita', ...names, 'createdAt': '2020-01-01T00:00:00.000Z', 'expiresAt': '2099-01-01T00:00:00.000Z', 'link': link}, 201);
            case '/relative-invitations/open':
              return jsonResponse({'person': names, 'inviter': {...hari, 'photo': null}});
            case '/relative-invitations/answer':
              return jsonResponse({'status': jsonDecode(request.body)['isMe'] == true ? 'WAITING' : 'CLOSED', 'person': names, 'inviter': hari});
            case '/relative-invitations/progress':
              return jsonResponse({'progress': progress});
            case '/relative-invitations/inv/cancel':
              invitation = null;
              return jsonResponse({'id': 'inv', 'cancelled': true});
            case '/relative-invitations/inv/confirm':
              replies = [];
              return jsonResponse({'status': 'JOINED'});
            case '/relative-invitations/withdraw':
              progress = null;
              return jsonResponse({'withdrawn': true});
            case '/notifications':
              return jsonResponse({'items': [
                {'id': 'n1', 'action': 'RELATIVE_JOINED', 'personId': 'sita', 'createdAt': '2026-12-20T00:00:00.000Z', 'readAt': null, 'destination': null,
                  'messageEn': 'Sita Fictional joined the family. Invited by Hari Fictional.', 'messageNe': 'सीता काल्पनिक परिवारमा जोडिनुभयो।'},
                {'id': 'n2', 'action': 'OTHER', 'createdAt': '2026-12-20T00:00:00.000Z', 'readAt': null, 'messageEn': 'Something else', 'messageNe': 'अर्को'},
              ], 'nextCursor': null});
          }
          return jsonResponse({'message': 'Raw server text'}, 404);
        }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    return api;
  }();
}

const reply = {
  'id': 'inv', 'personId': 'sita', ...names,
  'account': {'name': 'Asha Fictional', 'contact': 's…@e…test'},
  'openedAt': '2026-12-20T00:00:00.000Z', 'expiresAt': '2099-01-01T00:00:00.000Z',
};
const waiting = {'id': 'inv', 'status': 'WAITING', 'createdAt': '2026-12-20T00:00:00.000Z', 'expiresAt': '2099-01-01T00:00:00.000Z'};

Future<void> show(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(400, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, Object key) async {
  final button = find.byKey(key is Key ? key : Key(key as String));
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Widget gate(Server server) => PersonalProfileGate(
    api: server.api,
    onSignOut: () async {},
    content: (_, unlinked) => Scaffold(body: Text('Home, unlinked $unlinked')));

Widget page(Server server) =>
    PersonDetailScreen(personId: 'sita', apiService: server.api, viewerPersonId: 'hari');

Widget home(Server server, {TreeGapDismissalStore? store, DateTime Function()? now}) => Scaffold(
    body: HomeDashboard(
        api: server.api, directory: const <PersonSummary>[], onPerson: (_) {}, onTree: (_) {},
        onCalendar: () {}, onNotices: () {}, onCulture: () {}, onProfile: () {}, onFindFamily: () {},
        treeGapStore: store ?? MemoryTreeGapDismissalStore(), now: now, useSliverList: true));

void main() {
  setUpAll(loadFonts);

  /// What was given to the phone's share sheet or clipboard.
  List<String> outgoing(WidgetTester tester) {
    final sent = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(inviteShareChannel, (call) async {
      sent.add((call.arguments as Map)['text'] as String);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') sent.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(inviteShareChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    return sent;
  }

  group('the kept link', () {
    test('is found in a whole message, a web link or the app button, and nowhere else', () {
      expect(joinTokenIn('Namaste!\n$link\nHari'), token);
      expect(joinTokenIn('kashyapfamily://join#$token'), token);
      for (final other in [null, '', 'ABCD-2345', 'http://a.test/join#$token', 'https://a.test/other#$token',
        'https://a.test/join?token=$token', 'https://a.test/join#short', '${link}x']) {
        expect(joinTokenIn(other), isNull, reason: '$other');
      }
    });

    test('lives through a restart and ends after 7 days', () async {
      final store = MemoryJoinInvitationStore();
      var now = DateTime(2026, 12, 25);
      final first = JoinInvitation(store, now: () => now);
      expect(first.accept(link), isTrue);
      expect(first.accept('no link'), isFalse);
      now = now.add(const Duration(days: 6));
      final second = JoinInvitation(store, now: () => now);
      await second.restore();
      expect(second.token, token);
      now = now.add(const Duration(days: 1));
      expect(second.token, isNull);
      final third = JoinInvitation(store, now: () => now);
      await third.restore();
      expect(third.token, isNull);
      expect(store.value, isNull);
    });

    test('is forgotten when signing out', () async {
      final server = Server();
      server.api.joinInvitation.accept(link);
      await Future<void>.delayed(Duration.zero);
      expect(server.kept.value, isNotNull);
      await server.api.logout().catchError((Object _) {});
      expect(server.api.joinInvitation.token, isNull);
      expect(server.kept.value, isNull);
    });
  });

  group('joining', () {
    testWidgets('before signing in, the first page says an invitation waits', (tester) async {
      final server = Server();
      server.api.setAuthToken(null);
      await show(tester, SignInScreen(apiService: server.api, onSignedIn: () {}));
      expect(find.byKey(const Key('sign-in-invited')), findsNothing);
      server.api.joinInvitation.accept(link);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign-in-invited')), findsOneWidget);
      expect(find.textContaining('public tree'), findsNothing);
    });

    testWidgets('one tap on yes asks the inviter, and the link is forgotten', (tester) async {
      final server = Server();
      server.api.joinInvitation.accept(link);
      await show(tester, gate(server));
      expect(find.text('Hari Fictional invited you to the family'), findsOneWidget);
      expect(find.text('Sita Fictional'), findsOneWidget);
      final opened = server.to('/relative-invitations/open').single;
      expect(jsonDecode(opened.body), {'token': token});
      await press(tester, 'join-yes');
      expect(jsonDecode(server.to('/relative-invitations/answer').single.body), {'token': token, 'isMe': true});
      expect(find.text('We asked Hari Fictional'), findsOneWidget);
      expect(server.api.joinInvitation.token, isNull);
      expect(server.kept.value, isNull);
      for (final request in server.requests) {
        expect(request.url.toString(), isNot(contains(token)));
      }
      await press(tester, 'join-continue');
      expect(find.text('Home, unlinked true'), findsOneWidget);
    });

    testWidgets('"This is not me" joins nobody', (tester) async {
      final server = Server();
      server.api.joinInvitation.accept(link);
      await show(tester, gate(server));
      await press(tester, 'join-no');
      expect(jsonDecode(server.to('/relative-invitations/answer').single.body)['isMe'], false);
      expect(find.textContaining('This invitation is for Sita Fictional.'), findsOneWidget);
      expect(server.api.joinInvitation.token, isNull);
    });

    testWidgets('a link that no longer works gets kind words and is forgotten', (tester) async {
      final server = Server()
        ..override = (r) => r.url.path == '/relative-invitations/open'
            ? jsonResponse({'errorCode': 'RELATIVE_INVITE_UNAVAILABLE', 'message': 'Raw server text'}, 404)
            : null;
      server.api.joinInvitation.accept(link);
      await show(tester, gate(server));
      expect(find.text('This invitation no longer works'), findsOneWidget);
      expect(find.textContaining('Raw server'), findsNothing);
      expect(server.api.joinInvitation.token, isNull);
    });

    testWidgets('without internet the link stays and can be tried again', (tester) async {
      var broken = true;
      final server = Server()
        ..override = (r) => broken && r.url.path == '/relative-invitations/open' ? jsonResponse({'message': 'x'}, 500) : null;
      server.api.joinInvitation.accept(link);
      await show(tester, gate(server));
      expect(find.text('Could not open the invitation'), findsOneWidget);
      expect(server.api.joinInvitation.token, token);
      broken = false;
      await press(tester, 'join-retry');
      expect(find.byKey(const Key('join-yes')), findsOneWidget);
    });

    testWidgets('a link tapped while the app is open is shown at once', (tester) async {
      final server = Server();
      await show(tester, gate(server));
      expect(find.byType(JoinInvitationScreen), findsNothing);
      server.api.joinInvitation.accept(link);
      await tester.pumpAndSettle();
      expect(find.byType(JoinInvitationScreen), findsOneWidget);
    });

    testWidgets('own details come first, and nothing opens while switched off', (tester) async {
      final server = Server(onboarded: false);
      server.api.joinInvitation.accept(link);
      await show(tester, gate(server));
      expect(find.byType(PersonalProfileOnboarding), findsOneWidget);
      expect(find.byType(JoinInvitationScreen), findsNothing);

      final off = Server(on: false);
      off.api.joinInvitation.accept(link);
      await tester.pumpWidget(const SizedBox());
      await show(tester, gate(off));
      expect(find.byType(JoinInvitationScreen), findsNothing);
      expect(off.requests.where((r) => r.url.path.startsWith('/relative')), isEmpty);
    });

    testWidgets('a link can be pasted where a code can be typed', (tester) async {
      final server = Server();
      await show(tester, FamilyStep(api: server.api, canAddChild: false, onDone: () {}));
      expect(find.text('Yes: paste the link or type the family code they sent.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('family-code-input')), 'Namaste! $link');
      await press(tester, 'family-code-use');
      expect(server.api.joinInvitation.token, token);
      expect(server.to('/genealogy/family-codes/redeem'), isEmpty);
    });

    testWidgets('Home says who was asked, and the newcomer can take it back', (tester) async {
      final server = Server()..progress = {'status': 'WAITING', 'person': names, 'inviter': hari};
      await show(tester, home(server));
      expect(find.text('We asked Hari Fictional'), findsOneWidget);
      expect(find.text('Find my family'), findsNothing);
      await press(tester, 'home-stop-waiting');
      expect(server.to('/relative-invitations/withdraw'), hasLength(1));
      expect(find.text('Find my family'), findsOneWidget);
    });

    testWidgets('a no is told kindly, once', (tester) async {
      final server = Server()..progress = {'status': 'DECLINED'};
      await show(tester, home(server));
      expect(find.byKey(const Key('home-join-declined')), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home-join-declined')), findsNothing);
    });

    testWidgets('an invitation that ran out while waiting is told once, like a no', (tester) async {
      final server = Server()..progress = {'status': 'EXPIRED'};
      await show(tester, home(server));
      expect(find.byKey(const Key('home-join-declined')), findsNothing);
      expect(find.byKey(const Key('home-join-expired')), findsOneWidget);
      expect(find.textContaining('did not answer in time'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home-join-expired')), findsNothing);
    });

    testWidgets('while waiting, "Tell Hari" hands over a ready line without the link', (tester) async {
      final sent = outgoing(tester);
      final server = Server();
      await show(tester, JoinInvitationScreen(api: server.api, token: token));
      expect(find.byKey(const Key('join-tell')), findsNothing);
      await press(tester, 'join-yes');
      expect(find.text('Tell Hari Fictional'), findsOneWidget);
      await press(tester, 'join-tell');
      expect('$sent', contains('confirm that it is me'));
      expect('$sent', isNot(contains(token)));
    });
  });

  group('inviting', () {
    testWidgets('looking makes no link; Share and Copy send one link with the member’s own words', (tester) async {
      final sent = outgoing(tester);
      final server = Server(personId: 'hari');
      await show(tester, page(server));
      expect(find.text('Invite Sita Fictional to the app'), findsOneWidget);
      expect(find.byKey(const Key('person-action-invite')), findsNothing);
      await press(tester, 'person-invite-app');
      expect(find.text('When Sita Fictional opens the link, we ask you if it is really them.'), findsOneWidget);
      expect(find.textContaining('record'), findsNothing);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path != '/genealogy/relations'), isEmpty);
      await tester.enterText(find.byKey(const Key('invite-message')), 'Come in, dear.');
      await press(tester, 'invite-copy');
      await press(tester, 'invite-share');
      expect(sent, ['Come in, dear.\n$link', 'Come in, dear.\n$link']);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path != '/genealogy/relations'), hasLength(1));
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('person-invited')), findsOneWidget);
      expect(find.byKey(const Key('person-invite-app')), findsNothing);
    });

    testWidgets('the invite button keeps clear of the buttons above it', (tester) async {
      await show(tester, page(Server(personId: 'hari')));
      final invite = tester.getRect(find.byKey(const Key('person-invite-app')));
      for (final above in ['person-action-tree', 'person-action-relationship']) {
        expect(invite.top - tester.getRect(find.byKey(Key(above))).bottom, greaterThanOrEqualTo(8), reason: above);
      }
    });

    testWidgets('an open invitation can be cancelled', (tester) async {
      final server = Server(personId: 'hari')..invitation = {...waiting, 'status': 'OPEN'};
      await show(tester, page(server));
      expect(find.textContaining('Invited '), findsOneWidget);
      expect(find.byKey(const Key('invite-again')), findsOneWidget);
      await press(tester, 'invite-cancel');
      await press(tester, 'invite-cancel-yes');
      expect(server.to('/relative-invitations/inv/cancel'), hasLength(1));
      expect(find.byKey(const Key('person-invite-app')), findsOneWidget);
    });

    testWidgets('limits are told in plain words', (tester) async {
      final server = Server(personId: 'hari')
        ..override = (r) => r.method == 'POST' ? jsonResponse({'errorCode': 'RELATIVE_INVITE_LIMIT', 'message': 'Raw server text'}, 409) : null;
      await show(tester, page(server));
      await press(tester, 'person-invite-app');
      await press(tester, 'invite-copy');
      expect(find.text('You have too many open invitations. Cancel one first.'), findsOneWidget);
    });

    testWidgets('while switched off nothing new shows and nothing is asked', (tester) async {
      final server = Server(on: false, personId: 'hari');
      await show(tester, page(server));
      expect(find.byKey(const Key('person-action-invite')), findsOneWidget);
      expect(find.byKey(const Key('person-invite-app')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await show(tester, home(server));
      expect(find.text('Invite'), findsNothing);
      expect(server.requests.where((r) => r.url.path.startsWith('/relative')), isEmpty);
    });

    testWidgets('Home keeps My family clean and suggests inviting at most once a week', (tester) async {
      final server = Server(personId: 'hari');
      final store = MemoryTreeGapDismissalStore();
      var now = DateTime.utc(2026, 12, 25, 6);
      await show(tester, home(server, store: store, now: () => now));
      // Repeated Invite buttons under My family avatars were removed by HOME-46.
      expect(find.byKey(const ValueKey('home-invite-sita')), findsNothing);
      expect(find.byKey(const ValueKey('home-invite-ram')), findsNothing);
      expect(find.byKey(const ValueKey('home-grow-invite')), findsOneWidget);
      await press(tester, const ValueKey('home-grow-invite-not-now'));
      expect(find.byKey(const ValueKey('home-grow-invite')), findsNothing);
      for (final (days, shown) in [(6, findsNothing), (7, findsOneWidget)]) {
        now = DateTime.utc(2026, 12, 25 + days, 6, 1);
        await tester.pumpWidget(const SizedBox());
        await show(tester, home(server, store: store, now: () => now));
        expect(find.byKey(const ValueKey('home-grow-invite')), shown, reason: '$days days');
      }
    });
  });

  group('is this Sita?', () {
    for (final (answer, isThem) in [('yes', true), ('no', false)]) {
      testWidgets('Home asks first, with $answer', (tester) async {
        final server = Server(personId: 'hari')
          ..invitation = waiting
          ..replies = [reply];
        await show(tester, home(server));
        expect(find.text('Needs your reply'), findsOneWidget);
        expect(find.text('Someone opened the invitation for Sita Fictional'), findsOneWidget);
        expect(find.text('Signed in as Asha Fictional\ns…@e…test'), findsOneWidget);
        expect(find.text('Is this Sita Fictional?'), findsOneWidget);
        await press(tester, 'join-reply-$answer-inv');
        expect(jsonDecode(server.to('/relative-invitations/inv/confirm').single.body), {'isThem': isThem});
        expect(find.byKey(const ValueKey('join-reply-inv')), findsNothing);
      });
    }

    testWidgets('the page a notice opens asks too', (tester) async {
      final server = Server(personId: 'hari')
        ..invitation = waiting
        ..replies = [reply];
      await show(tester, LinkRequestsScreen(api: server.api));
      expect(find.byKey(const ValueKey('join-reply-inv')), findsOneWidget);
    });

    testWidgets('a finished invitation says nobody joined', (tester) async {
      final server = Server(personId: 'hari')
        ..invitation = waiting
        ..replies = [reply]
        ..override = (r) => r.url.path.endsWith('/confirm') ? jsonResponse({'errorCode': 'RELATIVE_INVITE_CLOSED'}, 409) : null;
      await show(tester, LinkRequestsScreen(api: server.api));
      await press(tester, 'join-reply-yes-inv');
      expect(find.text('This invitation is finished. Nobody joined with it.'), findsOneWidget);
    });
  });

  testWidgets('the quiet family line leads to the report', (tester) async {
    final server = Server(personId: 'ram');
    await show(tester, NotificationInboxScreen(apiService: server.api));
    expect(find.text('Sita Fictional joined the family. Invited by Hari Fictional.'), findsOneWidget);
    expect(find.text('Not right?'), findsOneWidget);
    await press(tester, const ValueKey('notice-not-right-n1'));
    expect(find.byType(MemberDisputesScreen), findsOneWidget);
  });

  group('without a link', () {
    const ram = {'id': 'ram', ...{'primaryNameNepali': 'राम काल्पनिक', 'primaryNameEnglish': 'Ram Fictional'}, 'livingStatus': 'LIVING'};
    Map<String, Object?> asked(String kind, {String side = 'child', String status = 'proposed'}) => {
          'id': 'ask', 'kind': kind, 'parentPersonId': 'ram', 'childPersonId': null,
          'childName': 'Asha Fictional', 'viewerSide': side, 'parentRole': 'BIOLOGICAL', 'status': status,
          'parentAcceptedAt': null, 'childAcceptedAt': side == 'parent' ? '2026-12-20T00:00:00.000Z' : null,
          if (kind == 'sibling' && side == 'parent')
            'commonParentNames': [{'ne': 'हरि काल्पनिक', 'en': 'Hari Fictional'}, {'en': 'Gita Fictional'}],
        };

    testWidgets('a newcomer may ask as a spouse, brother or sister', (tester) async {
      final server = Server();
      server.override = (r) => switch (r.url.path) {
            '/genealogy/search' => jsonResponse({'items': [ram]}),
            '/genealogy/link-requests' when r.method == 'POST' => jsonResponse(asked('sibling'), 201),
            '/genealogy/link-requests/ask/accept' => jsonResponse({'errorCode': 'COMMON_PARENT_MISSING'}, 422),
            _ => null,
          };
      await show(tester, LinkRequestCreateScreen(api: server.api, ownPersonId: null));
      expect(find.byKey(const Key('link-relation-child')), findsNothing);
      await press(tester, 'link-relation-sibling');
      expect(find.byKey(const Key('link-role-biological')), findsNothing);
      await tester.enterText(find.byKey(const Key('link-search')), 'Ram');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await press(tester, 'link-person-ram');
      expect(find.text('Ram Fictional is your brother or sister'), findsOneWidget);
      await press(tester, 'link-relation-spouse');
      expect(find.text('Ram Fictional is your spouse'), findsOneWidget);
      server.override = (r) => r.method == 'POST' ? jsonResponse({'errorCode': 'COMMON_PARENT_MISSING'}, 422) : null;
      await press(tester, 'link-relation-sibling');
      await press(tester, 'link-send');
      expect(jsonDecode(server.requests.last.body), {'targetPersonId': 'ram', 'relation': 'SIBLING_OF_ME'});
      expect(find.text('Your common parent is not in the family tree yet. Ask your relative to add them first.'), findsOneWidget);
    });

    testWidgets('while switched off, or for a member, the choices are as before', (tester) async {
      for (final (server, own) in [(Server(on: false), null), (Server(personId: 'hari'), 'hari')]) {
        await show(tester, LinkRequestCreateScreen(key: UniqueKey(), api: server.api, ownPersonId: own));
        expect(find.byKey(const Key('link-relation-parent')), findsOneWidget);
        expect(find.byKey(const Key('link-relation-spouse')), findsNothing);
        expect(find.byKey(const Key('link-relation-sibling')), findsNothing);
      }
    });

    testWidgets('the member sees whose child a brother or sister would become', (tester) async {
      final server = Server(personId: 'hari');
      server.override = (r) => r.url.path == '/genealogy/link-requests'
          ? jsonResponse({'incoming': [asked('sibling', side: 'parent', status: 'half_accepted')], 'outgoing': []})
          : null;
      await show(tester, LinkRequestsScreen(api: server.api));
      expect(server.to('/genealogy/link-requests').single.url.queryParameters, {'relations': 'all'});
      expect(find.text('Asha Fictional is your brother or sister'), findsOneWidget);
      const under = 'They will be added as a child of Hari Fictional and Gita Fictional. Do not confirm if that is not right.';
      expect(find.text(under), findsOneWidget);
      await press(tester, 'link-confirm-ask');
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(under)), findsOneWidget);
    });
  });

  for (final look in looks) {
    Future<void> shoot(WidgetTester tester, String name, Widget page, {double height = 1100}) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, height: height);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, '$name-${look.name}');
    }

    testWidgets('pictures (${look.name})', (tester) async {
      final newcomer = Server();
      await shoot(tester, 'invite-1-join', JoinInvitationScreen(api: newcomer.api, token: token), height: 1300);
      await press(tester, 'join-yes');
      expect(tester.takeException(), isNull);
      await picture(tester, 'invite-2-asked-${look.name}');
      newcomer.progress = {'status': 'WAITING', 'person': names, 'inviter': hari};
      await shoot(tester, 'invite-3-newcomer-home', home(newcomer), height: 1400);
      newcomer.api.setAuthToken(null);
      newcomer.api.joinInvitation.accept(link);
      await shoot(tester, 'invite-4-sign-in', SignInScreen(apiService: newcomer.api, onSignedIn: () {}));

      final inviter = Server(personId: 'hari');
      await shoot(tester, 'invite-5-home-suggestion', home(inviter), height: 1900);
      await tester.pumpWidget(const SizedBox());
      await shoot(tester, 'invite-6-person', page(inviter), height: 1700);
      await press(tester, 'person-invite-app');
      expect(tester.takeException(), isNull);
      await picture(tester, 'invite-7-sheet-${look.name}');
      inviter
        ..invitation = waiting
        ..replies = [reply];
      await tester.pumpWidget(const SizedBox());
      await shoot(tester, 'invite-8-person-invited', page(inviter), height: 2300);
      await tester.pumpWidget(const SizedBox());
      await shoot(tester, 'invite-9-home-question', home(inviter), height: 1900);
      await tester.pumpWidget(const SizedBox());
      await shoot(tester, 'invite-10-inbox', NotificationInboxScreen(apiService: inviter.api));
      await tester.pumpWidget(const SizedBox());
      final other = Server();
      await shoot(tester, 'invite-11-no-link', LinkRequestCreateScreen(api: other.api, ownPersonId: null));
      await tester.pumpWidget(const SizedBox());
      final member = Server(personId: 'hari');
      member.override = (r) => r.url.path == '/genealogy/link-requests'
          ? jsonResponse({'incoming': [{
              'id': 'ask', 'kind': 'sibling', 'parentPersonId': 'hari', 'childPersonId': null, 'childName': 'Asha Fictional',
              'viewerSide': 'parent', 'parentRole': 'BIOLOGICAL', 'status': 'half_accepted', 'parentAcceptedAt': null,
              'childAcceptedAt': '2026-12-20T00:00:00.000Z',
              'commonParentNames': [{'ne': 'राम काल्पनिक', 'en': 'Ram Fictional'}],
            }], 'outgoing': []})
          : null;
      await shoot(tester, 'invite-12-brother-or-sister', LinkRequestsScreen(api: member.api), height: 1500);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
