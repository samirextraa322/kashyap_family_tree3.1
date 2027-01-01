import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/branches/branch_detail_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/push_destination.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart' show loadFonts, pumpSmall, looks;

const _branchId = '11111111-1111-4111-8111-111111111111';
const _delivery = '22222222-2222-4222-8222-222222222222';
const _own = {'kind': 'branch', 'id': _branchId, 'familyId': 'family-b'};
final _token =
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u-1'})))}.s';

final _detail = {
  'branchId': _branchId,
  'familyId': 'family-b',
  'nameEnglish': 'Raju household',
  'nameNepali': 'राजुको घरपरिवार',
  'isPrivate': false,
  'peopleCount': 3,
  'isMember': true,
  'isAdmin': false,
  'canManage': false,
  'canOfferToLookAfter': false,
  'needsSecondAdmin': false,
  'version': 1,
  'admins': <Object>[],
  'members': <Object>[],
};

class _Story {
  _Story({this.answer = 'open', this.kind = 'family'});
  final String answer, kind;
  final asked = <http.Request>[];

  late final api = GenealogyApiService(client: MockClient((request) async {
    asked.add(request);
    final path = request.url.path;
    if (path == '/notifications') {
      return jsonResponse({
        'items': [
          {
            'id': 'n-1',
            'action': 'FAMILY_BRANCH_ADMIN_ADDED',
            'category': 'WORKFLOW',
            'destination': '/family',
            'message': 'A made-up notice',
            'readAt': null,
            'branch': _own,
          }
        ],
        'nextCursor': null,
      });
    }
    if (path == '/notifications/deliveries/$_delivery/target') {
      return jsonResponse({'kind': kind, 'branch': _own});
    }
    if (path == '/family-branches/$_branchId') {
      if (answer == 'lost') throw http.ClientException('no signal');
      if (answer == 'ended') {
        return jsonResponse({
          'statusCode': 404,
          'errorCode': 'FAMILY_BRANCH_NOT_FOUND',
          'message': 'Branch not found'
        }, 404);
      }
      return jsonResponse(_detail);
    }
    return jsonResponse({}, 404);
  }))
    ..setAuthToken(_token);
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  Future<void> tapNotice(WidgetTester tester, _Story story, String language,
      bool dark) async {
    await pumpSmall(tester, NotificationInboxScreen(apiService: story.api),
        language: language, dark: dark);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notice-n-1')));
    await tester.pumpAndSettle();
  }

  for (final look in looks) {
    final ne = look.language == 'ne';
    testWidgets('a branch notice opens that branch ${look.name}',
        (tester) async {
      final story = _Story();
      addTearDown(story.api.dispose);
      await tapNotice(tester, story, look.language, look.dark);
      expect(find.byType(BranchDetailScreen), findsOneWidget);
      expect(find.textContaining(ne ? 'राजुको घरपरिवार' : 'Raju household'),
          findsWidgets);
      expect(find.textContaining(ne ? 'Raju household' : 'राजुको घरपरिवार'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('access ended is said once, in one language ${look.name}',
        (tester) async {
      final story = _Story(answer: 'ended');
      addTearDown(story.api.dispose);
      await tapNotice(tester, story, look.language, look.dark);
      expect(
          find.text(ne
              ? 'यो शाखा अहिले उपलब्ध छैन।'
              : 'This branch is not available right now.'),
          findsOneWidget);
      expect(
          find.text(ne
              ? 'This branch is not available right now.'
              : 'यो शाखा अहिले उपलब्ध छैन।'),
          findsNothing);
      expect(find.textContaining('Raju'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lost internet leaves a retry on the branch page ${look.name}',
        (tester) async {
      final story = _Story(answer: 'lost');
      addTearDown(story.api.dispose);
      await tapNotice(tester, story, look.language, look.dark);
      expect(find.byType(BranchDetailScreen), findsOneWidget);
      expect(find.byKey(const Key('branch-detail-retry')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a phone notice takes the branch beside `family` only',
      (tester) async {
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    for (final (kind, opens) in [('family', true), ('somethingNew', false)]) {
      final story = _Story(kind: kind);
      addTearDown(story.api.dispose);
      final page = await pushDestination(story.api, PushKind.other,
          deliveryId: _delivery);
      if (opens) {
        expect((page!(context) as BranchDetailScreen).branchId, _branchId);
      } else {
        expect(page, isNull);
      }
    }
  });

  testWidgets('with two families the branch opens in its own', (tester) async {
    final story = _Story();
    addTearDown(story.api.dispose);
    await story.api.familyPlaces.capability(true);
    await story.api.familyPlaces.acceptDirectory({
      'families': [
        {'familyId': 'family-a', 'personId': 'p-a', 'isActive': true},
        {'familyId': 'family-b', 'personId': 'p-b', 'isActive': false},
      ]
    });
    await story.api.familyPlaces.choose('family-a');
    await tapNotice(tester, story, 'en', false);
    expect(story.api.familyPlaces.chosenFamilyId, 'family-b');
    final opened = story.asked
        .singleWhere((r) => r.url.path == '/family-branches/$_branchId');
    expect(opened.headers['x-family-id'], 'family-b');
    expect(find.byType(BranchDetailScreen), findsOneWidget);
  });
}
