// WORDS-85: what was typed stays, and what went wrong is seen.
// Every case runs on a 320x640 phone with text at twice the size.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/calendar_recurrence_screen.dart';
import 'package:kashyap_mobile/screens/chat_group_management_screen.dart';
import 'package:kashyap_mobile/screens/claim_profile_screen.dart';
import 'package:kashyap_mobile/screens/claim_status_screen.dart';
import 'package:kashyap_mobile/screens/comment_cases_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/household_map_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/member_disputes_screen.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_form.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/policy_acknowledgements_screen.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/services/family_connections.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/my_birth_date.dart';
import 'package:kashyap_mobile/widgets/my_gender.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'start_family_test.dart' show family;
import 'support/pictures.dart' show loadFonts, pumpSmall;

final _token =
    'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'owner'})))}.x';
const _uuid = '00000000-0000-4000-8000-000000000031';

/// A signed-in app whose server is [answer].
GenealogyApiService _api(
    Future<http.Response> Function(http.Request request) answer) {
  final api = GenealogyApiService(
      sessionStore: MemorySessionStore(), client: MockClient(answer))
    ..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

http.Response _down() => jsonResponse({'message': 'Raw server text'}, 500);

/// The page's own vertical list, not one inside a text box.
Finder _page() => find
    .byElementPredicate((e) =>
        e.widget is Scrollable &&
        axisDirectionToAxis((e.widget as Scrollable).axisDirection) ==
            Axis.vertical &&
        e.findAncestorWidgetOfExactType<EditableText>() == null)
    .last;

Future<void> _reveal(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  if (target.evaluate().isEmpty) {
    tester.state<ScrollableState>(_page()).position.jumpTo(0);
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
    final page = tester.state<ScrollableState>(_page()).position;
    page.jumpTo((page.pixels + 220).clamp(0, page.maxScrollExtent));
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 2; i++) {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _reveal(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, Finder box, String words) async {
  await _reveal(tester, box);
  await tester.enterText(box, words);
  await tester.pumpAndSettle();
}

/// On the screen now, without anybody scrolling.
void _seen(Finder target) => expect(target.hitTestable(), findsOneWidget);

Future<void> _pullDown(WidgetTester tester) async {
  await tester
      .widget<RefreshIndicator>(find.byType(RefreshIndicator))
      .onRefresh();
  await tester.pumpAndSettle();
}

Future<void> _phoneBack(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Widget page, String language) async {
  await pumpSmall(tester, page, language: language, dark: false);
  await tester.pumpAndSettle();
}

/// [page] opened over another, so back has somewhere to go.
Future<void> _open(WidgetTester tester, Widget page, String language) async {
  await _show(tester, const Scaffold(), language);
  tester
      .state<NavigatorState>(find.byType(Navigator))
      .push(MaterialPageRoute<void>(builder: (_) => page))
      .ignore();
  await tester.pumpAndSettle();
}

/// The leave question is up, and keeping on writing keeps the words.
Future<void> _asked(WidgetTester tester, String language, Type page) async {
  final question =
      language == 'ne' ? 'लेखेको कुरा हटाउने?' : 'Throw this away?';
  expect(find.text(question), findsOneWidget);
  await tester
      .tap(find.text(language == 'ne' ? 'लेख्दै गर्नुहोस्' : 'Keep writing'));
  await tester.pumpAndSettle();
  expect(find.byType(page), findsOneWidget);
}

void _picker(WidgetTester tester) {
  const channel = MethodChannel('kashyap/chat_attachments');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel, (_) async => {'mimeType': 'image/png', 'dataBase64': 'AAAA'});
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, null));
}

Map<String, dynamic> _group() => {
      'id': 'group-1',
      'title': 'Test group',
      'description': '',
      'version': 1,
      'myRole': 'OWNER',
      'canManage': true,
      'isOwner': true,
      'memberCount': 1,
      'members': [
        {'userId': 'owner', 'name': 'Test Owner', 'role': 'OWNER'}
      ],
    };

Map<String, dynamic> _policy() => {
      'id': 'test-policy',
      'kind': 'PRIVACY',
      'version': 1,
      'titleNe': 'परीक्षण नीति',
      'titleEn': 'Test policy',
      'bodyNe': 'परीक्षणका लागि मात्र लेखिएको लामो कुरा। ' * 8,
      'bodyEn': 'A long text written only for this test. ' * 8,
      'contentHash': 'a' * 64,
      'acceptedAt': null,
    };

Map<String, dynamic> _event({bool canManage = true}) => {
      'id': 'event-1',
      'title': 'Fictional gathering',
      'eventType': 'GENERAL_EVENT',
      'audienceScope': 'COMMUNITY',
      'version': 2,
      'canManage': canManage,
      'lifecycleState': 'ACTIVE',
    };

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final language in ['en', 'ne']) {
    String t(String ne, String en) => language == 'ne' ? ne : en;

    group('$language:', () {
      GenealogyApiService groupApi() => _api((r) async =>
          r.method == 'GET' ? jsonResponse(_group()) : _down());
      final save = find.byType(FilledButton);

      testWidgets('chat group: pulling down keeps a new name', (tester) async {
        await _show(
            tester,
            ChatGroupManagementScreen(
                api: groupApi(), conversationId: 'group-1'),
            language);
        await _type(tester, find.byType(TextField).first, 'New test name');
        await _pullDown(tester);
        await _reveal(tester, find.byType(TextField).first);
        expect(find.text('New test name'), findsOneWidget);
      });

      testWidgets('chat group: a failed save is seen', (tester) async {
        await _show(
            tester,
            ChatGroupManagementScreen(
                api: groupApi(), conversationId: 'group-1'),
            language);
        await _tap(tester, save);
        _seen(find.byIcon(Icons.error_outline));
      });

      testWidgets('chat group: back asks first', (tester) async {
        await _open(
            tester,
            ChatGroupManagementScreen(
                api: groupApi(), conversationId: 'group-1'),
            language);
        await _type(tester, find.byType(TextField).first, 'New test name');
        await _phoneBack(tester);
        await _asked(tester, language, ChatGroupManagementScreen);
      });

      testWidgets('policy: pulling down keeps the tick', (tester) async {
        final api = _api((r) async => jsonResponse({
              'documents': [_policy()]
            }));
        await _show(tester, PolicyAcknowledgementsScreen(api: api), language);
        await _tap(tester, find.byType(CheckboxListTile));
        await _pullDown(tester);
        await _reveal(tester, find.byType(CheckboxListTile));
        expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .value,
            isTrue);
      });

      testWidgets('policy: a failed confirmation is seen', (tester) async {
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({
                'documents': [_policy()]
              })
            : _down());
        await _show(tester, PolicyAcknowledgementsScreen(api: api), language);
        await _tap(tester, find.byType(CheckboxListTile));
        await _tap(tester, find.byType(FilledButton));
        _seen(find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true));
      });

      Future<void> household(WidgetTester tester, {bool open = false}) async {
        final api = _api((r) async {
          if (r.method != 'GET') return _down();
          return r.url.path == '/map/mine'
              ? http.Response('null', 200)
              : jsonResponse({'success': true, 'data': []});
        });
        if (open) {
          await _open(tester, HouseholdMapScreen(apiService: api), language);
        } else {
          await _show(tester, HouseholdMapScreen(apiService: api), language);
        }
        await _tap(tester,
            find.text(t('आफ्नो ठाउँ राख्नुहोस्', 'Choose my area')));
      }

      final saveArea = find.widgetWithText(FilledButton,
          t('स्थान सुरक्षित गर्नुहोस्', 'Save household locality'));

      testWidgets('household: a failed save is seen', (tester) async {
        await household(tester);
        for (var i = 0; i < 3; i++) {
          await _type(tester, find.byType(TextFormField).at(i), 'Test place');
        }
        await _tap(tester, saveArea);
        _seen(find.textContaining(RegExp(t('सकिएन|भएन|फेरि', 'try|Try'))));
      });

      testWidgets('household: an empty box is brought into view',
          (tester) async {
        await household(tester);
        await _tap(tester, saveArea);
        expect(find.text(t('आवश्यक छ', 'Required')).hitTestable(),
            findsWidgets);
      });

      testWidgets('household: back asks first', (tester) async {
        await household(tester, open: true);
        await _type(tester, find.byType(TextFormField).first, 'Test home');
        await _phoneBack(tester);
        expect(find.text(t('लेखेको कुरा हटाउने?', 'Throw this away?')),
            findsOneWidget);
      });

      testWidgets('dispute: a photo that did not go is seen', (tester) async {
        _picker(tester);
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({'items': [], 'nextCursor': null})
            : _down());
        await _show(
            tester, MemberDisputesScreen(api: api, personId: _uuid), language);
        await _tap(tester,
            find.byKey(const ValueKey('dispute-evidence-notice')));
        await _tap(tester, find.byType(OutlinedButton));
        _seen(find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true));
      });

      testWidgets('dispute: back asks first', (tester) async {
        final api = _api(
            (r) async => jsonResponse({'items': [], 'nextCursor': null}));
        await _open(
            tester, MemberDisputesScreen(api: api, personId: _uuid), language);
        await _type(tester, find.byKey(const ValueKey('dispute-reason')),
            'A test reason');
        await _phoneBack(tester);
        await _asked(tester, language, MemberDisputesScreen);
      });

      GenealogyApiService claimApi() => _api((r) async => r.method == 'GET'
          ? jsonResponse({
              'id': 'claim',
              'claimantUserId': 'owner',
              'status': 'CORRECTION_REQUESTED',
              'version': 1,
              'relationshipDescription': 'Old test words',
            })
          : _down());
      const words = ValueKey('claim-correction-description');
      const claimPage = ClaimStatusScreen.new;

      testWidgets('claim status: refresh keeps the new words', (tester) async {
        await _show(
            tester, claimPage(claimId: 'claim', api: claimApi()), language);
        await _type(tester, find.byKey(words), 'New test words');
        await _tap(tester, find.byIcon(Icons.refresh));
        await _reveal(tester, find.byKey(words));
        expect(find.text('New test words'), findsOneWidget);
      });

      testWidgets('claim status: a missing tick is said by the button',
          (tester) async {
        await _show(
            tester, claimPage(claimId: 'claim', api: claimApi()), language);
        await _tap(tester, find.byType(FilledButton));
        _seen(find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true));
      });

      testWidgets('claim status: back asks first', (tester) async {
        await _open(
            tester, claimPage(claimId: 'claim', api: claimApi()), language);
        await _type(tester, find.byKey(words), 'New test words');
        await _phoneBack(tester);
        await _asked(tester, language, ClaimStatusScreen);
      });

      testWidgets('claim: an unconfirmed request is said by the button',
          (tester) async {
        final api = _api((r) async =>
            r.method == 'GET' ? jsonResponse({}) : _down());
        await _show(
            tester,
            ClaimProfileScreen(
                personId: _uuid, personName: 'Test Person', apiService: api),
            language);
        await _type(tester,
            find.byKey(const ValueKey('claim-description')), 'Test relative');
        await _tap(tester, find.byType(CheckboxListTile));
        await _tap(tester, find.byType(ElevatedButton));
        // The button now sends the same request again.
        await _reveal(tester, find.byType(ElevatedButton));
        _seen(find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true));
      });

      testWidgets('account deletion: a failed deletion is seen',
          (tester) async {
        final api = _api((r) async {
          if (r.url.path.endsWith('delete-challenge')) {
            return jsonResponse({
              'challengeId': 'test-challenge',
              'expiresAt': '2999-01-01T00:00:00.000Z'
            });
          }
          return r.method == 'GET' ? jsonResponse({}) : _down();
        });
        await _show(tester, AccountDeletionScreen(api: api), language);
        await _tap(tester, find.byKey(const Key('deletion-request')));
        await _type(
            tester, find.byKey(const Key('deletion-code')), '123456');
        await _tap(tester, find.byKey(const Key('deletion-confirm')));
        await _tap(tester, find.byKey(const Key('deletion-submit')));
        _seen(find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true));
      });

      testWidgets('yearly reminder: a short reason is said by the button',
          (tester) async {
        final api = _api((r) async => jsonResponse({
              'items': [
                {
                  'id': 'rule-1',
                  'version': 1,
                  'source_version': 1,
                  'source_date': '2020-03-01',
                  'local_time': '09:00',
                  'leap_policy': 'MARCH_01',
                  'source_ref': 'Test date evidence',
                  'state': 'PENDING'
                }
              ],
              'nextAfter': null
            }));
        await _show(tester, CalendarRecurrenceScreen(api: api), language);
        await _tap(tester, find.text(t('सहमति फिर्ता', 'Withdraw')));
        _seen(find.byKey(const ValueKey('recurrence-error')));
      });

      testWidgets('reported comments: a failed review is seen',
          (tester) async {
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({
                'items': [
                  for (var i = 1; i <= 4; i++)
                    {
                      'sequence': '$i',
                      'commentId': 'c$i',
                      'content': 'Test comment $i',
                      'category': 'OTHER',
                      'reason': 'A test reason',
                      'status': 'OPEN'
                    }
                ]
              })
            : _down());
        await _show(
            tester, CommentCasesScreen(api: api, postId: 'post'), language);
        final keep = find.text(t('टिप्पणी राख्नुहोस्', 'Keep comment')).last;
        final page = tester.state<ScrollableState>(_page()).position;
        for (var i = 0; i < 6; i++) {
          page.jumpTo(page.maxScrollExtent);
          await tester.pumpAndSettle();
        }
        await tester.tap(keep);
        await tester.pumpAndSettle();
        await _type(tester, find.byType(TextField), 'Test review notes');
        await _tap(tester,
            find.text(t('समीक्षा पठाउनुहोस्', 'Send review')));
        expect(
            find
                .textContaining(RegExp(t('सकिएन|भएन|फेरि', 'try|Try')))
                .hitTestable(),
            findsOneWidget);
      });

      testWidgets('family connections: a refusal is brought into view',
          (tester) async {
        final api = _api((r) async {
          if (r.method != 'GET') return _down();
          return switch (r.url.path) {
            '/profile/me' => jsonResponse({'personId': 'me'}),
            '/genealogy/link-requests' => jsonResponse({
                'incoming': [],
                'outgoing': [
                  for (var i = 1; i <= 3; i++)
                    {
                      'id': 'request-$i',
                      'kind': 'parent_child',
                      'parentPersonId': 'me',
                      'childPersonId': 'child-$i',
                      'childName': 'Test Child $i',
                      'viewerSide': 'parent',
                      'parentRole': 'BIOLOGICAL',
                      'status': 'proposed'
                    }
                ]
              }),
            _ => jsonResponse({'message': 'No'}, 403),
          };
        });
        await _show(tester, LinkRequestsScreen(api: api), language);
        await _tap(
            tester, find.byKey(const Key('link-withdraw-request-3')));
        await tester.tap(find.byKey(const Key('link-dialog-yes')));
        await tester.pumpAndSettle();
        expect(
            find
                .byWidgetPredicate((w) =>
                    w is Semantics && w.properties.liveRegion == true)
                .hitTestable(),
            findsWidgets);
      });

      testWidgets('new branch: a missing name is said by the button',
          (tester) async {
        final api = _api(
            (r) async => jsonResponse({'peopleCount': 2, 'byChild': []}));
        await _show(
            tester,
            NewBranchScreen(
              api: api,
              family: Family.fromJson(family()),
              initialAncestor: PersonSummary(
                  id: 'p1',
                  primaryNameNepali: 'हरि परीक्षण',
                  primaryNameEnglish: 'Hari Test',
                  gender: Gender.other,
                  livingStatus: LivingStatus.living,
                  isClaimed: true,
                  isArchived: false),
            ),
            language);
        await _tap(tester, find.byKey(const Key('new-branch-confirm')));
        _seen(find.byKey(const Key('new-branch-name-error')));
      });

      testWidgets('my family: a refused setting is seen', (tester) async {
        final json = {
          ...family(),
          'canEditCodeSharing': true,
          'codeSharing': 'EVERYBODY'
        };
        final api = _api((r) async {
          if (r.method != 'GET') return _down();
          if (r.url.path == '/families/mine') {
            return jsonResponse({
              'families': [json]
            });
          }
          if (r.url.path.startsWith('/families/')) return jsonResponse(json);
          return jsonResponse({});
        });
        await _show(tester, FamilyGroupScreen(api: api), language);
        await _tap(
            tester, find.byKey(const Key('family-code-sharing-ADMINS')));
        _seen(find.byKey(const Key('family-group-problem')));
      });

      testWidgets('connected families: a refusal is brought into view',
          (tester) async {
        final connection = {
          'connectionId': 'conn-1',
          'state': 'WAITING_PERIOD',
          'familyId': 'family-1',
          'otherFamilyNameNepali': 'परीक्षण परिवार',
          'otherFamilyNameEnglish': 'Test Family',
          'askedAt': '2026-12-20T06:00:00.000Z',
          'expiresAt': '2026-12-23T06:00:00.000Z',
          'opensAt': '2027-01-03T06:00:00.000Z',
          'canObject': true,
          'people': const [],
        };
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({
                'connections': [connection]
              })
            : _down());
        await _show(
            tester,
            ConnectDetailScreen(
                api: api, initial: FamilyConnection.fromJson(connection)),
            language);
        await _tap(tester, find.byKey(const Key('connect-object')));
        await tester.tap(find.byKey(const Key('connect-dialog-yes')));
        await tester.pumpAndSettle();
        _seen(find.byKey(const Key('connect-detail-error')));
      });

      testWidgets('memorial: back asks first', (tester) async {
        final api = _api((r) async => jsonResponse({}));
        await _open(
            tester,
            MemorialForm(
                api: api, personId: _uuid, personName: 'Test Person'),
            language);
        await _tap(tester, find.byKey(const Key('memorial-form-next')));
        await _type(tester, find.byType(TextField).first, 'Test tithi');
        // The first back goes a step back; the second would leave.
        await _phoneBack(tester);
        expect(find.byType(MemorialForm), findsOneWidget);
        await _phoneBack(tester);
        await _asked(tester, language, MemorialForm);
      });

      testWidgets('invites: a failed cancel is seen', (tester) async {
        final api = _api((r) async {
          if (r.url.path == '/capabilities') {
            return jsonResponse({'accessInvitesEnforced': true});
          }
          return r.method == 'GET'
              ? jsonResponse({
                  'items': [
                    {
                      'id': 'one',
                      'channel': 'email',
                      'destinationHint': 'te***@example.org',
                      'status': 'issued',
                      'expiresAt': '2999-01-01T00:00:00.000Z',
                      'createdAt': '2026-12-01T00:00:00.000Z'
                    }
                  ],
                  'nextCursor': null
                })
              : _down();
        });
        await _show(tester, AccessInviteScreen(api: api), language);
        await _tap(
            tester, find.byKey(const Key('access-invite-revoke-one')));
        await tester.tap(
            find.byKey(const Key('access-invite-revoke-confirm')));
        await tester.pumpAndSettle();
        _seen(find.textContaining(RegExp(t('सकिएन|भएन|फेरि', 'try|Try'))));
      });

      testWidgets('ask to be added: trying again keeps the typed name',
          (tester) async {
        var down = true;
        final api = _api((r) async {
          if (r.url.path != '/profile/me' || down) return _down();
          return jsonResponse({
            'personId': null,
            'personalProfile': {'fullName': 'Sarita Test'}
          });
        });
        await _show(tester, AskToBeAddedScreen(api: api), language);
        await _type(tester, find.byKey(const Key('ask-name')), 'Typed Test Name');
        down = false;
        await _tap(tester,
            find.text(t('फेरि प्रयास गर्नुहोस्', 'Try again')));
        await _reveal(tester, find.byKey(const Key('ask-name')));
        expect(find.text('Typed Test Name'), findsOneWidget);
      });

      testWidgets('sign-up: a missing birth date is brought into view',
          (tester) async {
        final api = _api((r) async => jsonResponse({
              'id': 'test-member',
              'onboarding': {
                'required': true,
                'completed': false,
                'familyStatus': 'UNLINKED'
              },
            }));
        await _show(
            tester,
            PersonalProfileGate(
                api: api,
                onSignOut: () async {},
                content: (_, __) => const Scaffold()),
            language);
        await _type(tester, find.byKey(const Key('onboarding-name')),
            'Test Member');
        await _tap(tester, find.byKey(const Key('onboarding-next')));
        await _tap(tester, find.byKey(const Key('onboarding-save')));
        final field = tester.widget<TextFormField>(find.descendant(
            of: find.byType(Form),
            matching: find.byType(TextFormField),
            skipOffstage: false));
        final message = field.validator!('');
        expect(find.text(message!).hitTestable(), findsOneWidget);
      });

      testWidgets('event change: a failed save is seen', (tester) async {
        final api = _api((r) async {
          if (r.method != 'GET') return _down();
          return jsonResponse(
              r.url.path == '/calendar/events' ? [_event()] : _event());
        });
        await _show(
            tester, CalendarEventsScreen(apiService: api), language);
        await _tap(tester,
            find.byKey(const ValueKey('event-actions-event-1')));
        await tester
            .tap(find.text(calendarLabels(nepali: language == 'ne')['edit']!));
        await tester.pumpAndSettle();
        final send = find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(FilledButton));
        await tester.tap(send);
        await tester.pumpAndSettle();
        _seen(find.byKey(const ValueKey('calendar-edit-failure')));
      });

      testWidgets('event page: a failed reply is said by the buttons',
          (tester) async {
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse(_event(canManage: false))
            : _down());
        await _show(
            tester,
            CalendarEventDetailScreen(api: api, eventId: 'event-1'),
            language);
        await _tap(
            tester, find.byKey(const ValueKey('detail-rsvp-GOING')));
        expect(
            find
                .textContaining(
                    RegExp(t('सकिएन|भएन|फेरि', 'try|Try|may not')))
                .hitTestable(),
            findsWidgets);
      });

      testWidgets('birth date: a failed save is said by the button',
          (tester) async {
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({'personId': 'me', 'person': {}})
            : _down());
        await _show(tester, MyBirthDateScreen(api: api), language);
        await _type(tester,
            find.byKey(const Key('my-birth-date-field')), '2040');
        await _tap(tester, find.byKey(const Key('my-birth-date-save')));
        _seen(find.byKey(const Key('my-birth-date-message')));
      });

      testWidgets('man or woman: a failed save is said by the button',
          (tester) async {
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({'personId': 'me', 'person': {}})
            : _down());
        await _show(
            tester,
            Scaffold(
                body: SingleChildScrollView(child: MyGenderCard(
                    api: api, profile: const {'personId': 'me', 'person': {}}))),
            language);
        await _tap(tester, find.byKey(const Key('gender-FEMALE')));
        await _tap(tester, find.byKey(const Key('my-gender-save')));
        _seen(find.textContaining(
            RegExp(t('राख्न सकिएन', 'Could not save'))));
      });

      testWidgets('add image: a failed upload is said by the button',
          (tester) async {
        final api = _api((r) async => _down());
        await _show(
            tester,
            CommunityImageEditor(api: api, post: const {
              'id': 'post',
              'version': 1,
              'status': 'PUBLISHED',
              'category': 'GENERAL'
            }),
            language);
        _picker(tester);
        await _tap(
            tester, find.text(t('फोटो छान्नुहोस्', 'Choose photos')));
        await _tap(tester, find.byType(FilledButton));
        _seen(find.textContaining(RegExp(t('सकिएन|भएन|फेरि', 'try|Try'))));
      });

      testWidgets('comments: a comment that did not go is seen',
          (tester) async {
        final api = _api((r) async => r.method == 'GET'
            ? jsonResponse({
                'items': [
                  for (var i = 0; i < 8; i++)
                    {
                      'id': 'c$i',
                      'content': 'Test comment $i',
                      'authorName': 'Test Person',
                      'createdAt': '2026-12-20T06:00:00.000Z'
                    }
                ]
              })
            : _down());
        await _show(
            tester,
            CommunityCommentsScreen(api: api, post: const {'id': 'p1'}),
            language);
        final page = tester.state<ScrollableState>(_page()).position;
        for (var i = 0; i < 6; i++) {
          page.jumpTo(page.maxScrollExtent);
          await tester.pumpAndSettle();
        }
        await tester.enterText(find.byType(TextField), 'A test comment');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(t('पठाउनुहोस्', 'Send comment')));
        await tester.pumpAndSettle();
        _seen(find.textContaining(RegExp(t('सकिएन|भएन|फेरि', 'try|Try'))));
      });

      testWidgets('new video: back asks first', (tester) async {
        final api = _api((r) async => jsonResponse({}));
        await _open(tester, CommunityReelEditor(api: api), language);
        await _type(tester, find.byType(TextField), 'A test caption');
        await _phoneBack(tester);
        await _asked(tester, language, CommunityReelEditor);
      });
    });
  }
}
