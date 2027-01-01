// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/account_copy_screen.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/branches/branch_done_screen.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/family_branches.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/look/quiet_loading.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const channel = MethodChannel('kashyap/chat_attachments');
void signIn(GenealogyApiService api, [String id = 'fictional-sita']) {
  api.setAuthToken(
      'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': id})))}.y');
}

GenealogyApiService apiFor(
    Future<http.Response> Function(http.Request) answer) {
  final api = GenealogyApiService(client: MockClient(answer));
  signIn(api);
  addTearDown(api.dispose);
  return api;
}

Future<void> press(WidgetTester tester, String key) async {
  // The cursor scrolls the page by itself while a field is focused.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 400));
  final target = find.byKey(Key(key));
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 200,
        scrollable: find.byType(Scrollable).last);
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

final branch = <String, dynamic>{
  'branchId': 'b-new',
  'familyId': 'family-1',
  'nameEnglish': 'Fictional household',
  'nameNepali': 'परीक्षण घरपरिवार',
  'isPrivate': false,
  'peopleCount': 2,
  'isMember': true,
  'isAdmin': false,
  'canManage': true,
  'needsSecondAdmin': true,
  'canOfferToLookAfter': false,
  'version': 1,
  'members': [],
  'admins': [],
};
Map<String, dynamic> change(
        {String id = 'c-exact',
        String branchId = 'b-new',
        bool canUndo = true}) =>
    {
      'changeId': id,
      'branchId': branchId,
      'kind': 'CREATE',
      'canUndo': canUndo,
      'madeAt': '2027-01-01T00:00:00Z',
      'undoUntil': '2027-01-08T00:00:00Z',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  for (final language in ['en', 'ne']) {
    final ne = language == 'ne';
    for (final outcome in [
      'saved',
      'closed',
      'false',
      'channel-error',
      'limit',
      'timed-limit',
      'offline',
      'failed'
    ]) {
      testWidgets('COPY-76 save $outcome $language dark 320 text 2',
          (tester) async {
        var reads = 0, saves = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'save') return null;
          saves++;
          final args = call.arguments as Map;
          expect(args['fileName'],
              matches(r'^bansaj-my-copy-\d{4}-\d{2}-\d{2}\.json$'));
          expect(args['mimeType'], 'application/json');
          expect(
              jsonDecode(
                  utf8.decode(base64Decode(args['dataBase64'] as String))),
              containsPair('format', 'kashyap-account-export'));
          if (outcome == 'channel-error') throw PlatformException(code: 'SAVE');
          return outcome == 'closed' ? null : outcome != 'false';
        });
        final api = apiFor((request) async {
          expect(request.url.path, '/profile/export');
          reads++;
          if (outcome == 'offline') {
            throw http.ClientException('Fictional offline');
          }
          if (outcome == 'limit' || outcome == 'timed-limit') {
            return http.Response(
                '{"errorCode":"DATA_EXPORT_RATE_LIMITED"}', 429,
                headers: outcome == 'timed-limit' ? {'retry-after': '81'} : {});
          }
          if (outcome == 'failed') return http.Response('{}', 500);
          return jsonResponse({
            'format': 'kashyap-account-export',
            'account': {'id': 'fictional-sita'}
          });
        });
        await pumpSmall(tester, AccountCopyScreen(api: api),
            language: language, dark: true);
        await tester.pumpAndSettle();
        expect(reads, 0);
        expect(saves, 0);
        await picture(tester, 'copy-top-$outcome-$language');
        await press(tester, 'account-copy-save');
        final expected = switch (outcome) {
          'saved' => ne ? 'फाइल राखियो।' : 'The file was saved.',
          'closed' => ne
              ? 'फोनको फाइल राख्ने झ्याल बन्द भएकाले फाइल राखिएन।'
              : 'The file was not saved because the phone’s save window was closed.',
          'limit' => ne
              ? 'प्रति दस मिनेटमा एक पटक मात्र बनाउन मिल्छ; केही बेरपछि फेरि प्रयास गर्नुहोस्।'
              : 'A copy can be made once every ten minutes; try again later.',
          'timed-limit' => ne
              ? '२ मिनेटपछि अर्को प्रति बनाउन मिल्छ।'
              : 'You can make another copy in 2 minutes.',
          'offline' => ne
              ? 'इन्टरनेट नभएकाले प्रति बनाउन सकिएन।'
              : 'The copy could not be made because there is no internet connection.',
          _ => ne
              ? 'फाइल तयार गरेर राख्न सकिएन।'
              : 'The file could not be prepared and saved.',
        };
        // Seen without scrolling, even at large text.
        expect(find.byKey(const Key('account-copy-result')).hitTestable(),
            findsOneWidget);
        await picture(tester, 'copy-after-$outcome-$language');
        expect(find.text(expected), findsOneWidget);
        expect(reads, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
    testWidgets(
        'COPY-76 drops late account answer and cancels pending phone save $language',
        (tester) async {
      final reply = Completer<http.Response>();
      var saves = 0, cancels = 0;
      final phoneReply = Completer<bool?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'save') {
          saves++;
          return phoneReply.future;
        }
        if (call.method == 'cancelSave') cancels++;
        return null;
      });
      final api = apiFor((_) => reply.future);
      await pumpSmall(tester, AccountCopyScreen(api: api),
          language: language, dark: true);
      await press(tester, 'account-copy-save');
      expect(find.byType(BusyLine), findsOneWidget);
      signIn(api, 'fictional-other');
      reply.complete(jsonResponse({'format': 'kashyap-account-export'}));
      await tester.pumpAndSettle();
      expect(saves, 0);
      expect(cancels, greaterThan(0));
      expect(find.byKey(const Key('account-copy-result')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final second = apiFor(
          (_) async => jsonResponse({'format': 'kashyap-account-export'}));
      await pumpSmall(tester, AccountCopyScreen(api: second),
          language: language, dark: true);
      await press(tester, 'account-copy-save');
      expect(saves, 1);
      signIn(second, 'fictional-next');
      phoneReply.complete(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account-copy-result')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    for (final pendingPhone in [false, true]) {
      testWidgets('COPY-76 closing drops pending copy $pendingPhone $language',
          (tester) async {
        final reply = Completer<http.Response>();
        final phone = Completer<bool?>();
        var saves = 0, cancels = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'save') {
            saves++;
            return phone.future;
          }
          if (call.method == 'cancelSave') cancels++;
          return null;
        });
        final api = apiFor((_) => pendingPhone
            ? Future.value(jsonResponse({'format': 'kashyap-account-export'}))
            : reply.future);
        await pumpSmall(tester, AccountCopyScreen(api: api),
            language: language, dark: true);
        await press(tester, 'account-copy-save');
        await tester.pumpWidget(const SizedBox());
        reply.complete(jsonResponse({'format': 'kashyap-account-export'}));
        phone.complete(true);
        await tester.pump();
        expect(saves, pendingPhone ? 1 : 0);
        expect(cancels, greaterThan(0));
        expect(tester.takeException(), isNull);
      });
    }

    for (final outcome in ['happy', 'refused', 'lost', 'gateway']) {
      testWidgets('COPY-76 exact undo $outcome $language dark 320 text 2',
          (tester) async {
        var writes = 0, lists = 0;
        final api = apiFor((request) async {
          if (request.method == 'POST') {
            expect(request.url.path, '/family-branch-changes/c-exact/undo');
            writes++;
            if (outcome == 'gateway') {
              return http.Response('{}', 502,
                  headers: {'x-render-routing': 'no-deploy'});
            }
            if (outcome == 'lost') {
              throw http.ClientException('Fictional lost reply');
            }
            if (outcome == 'refused') {
              return jsonResponse({'errorCode': 'BRANCH_CHANGED_SINCE'}, 409);
            }
            return jsonResponse({'success': true});
          }
          lists++;
          return jsonResponse(
              {'familyId': 'family-1', 'branches': [], 'canCreate': true});
        });
        await pumpSmall(
            tester,
            BranchDoneScreen(
                api: api,
                branch: FamilyBranchDetail.fromJson(branch),
                createChange: FamilyBranchChange.fromJson(change())),
            language: language,
            dark: true);
        await press(tester, 'branch-done-undo-button');
        for (final target in [
          find.byKey(const Key('branch-done-undo-yes')),
          find.ancestor(
              of: find.text(ne ? 'रद्द गर्नुहोस्' : 'Cancel'),
              matching: find.byType(TextButton))
        ]) {
          final rect = tester.getRect(target);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(640));
          expect(rect.height, greaterThanOrEqualTo(48));
        }
        await tester.tap(find.byKey(const Key('branch-done-undo-yes')));
        await tester.pumpAndSettle();
        expect(writes, 1);
        if (outcome == 'happy') {
          expect(
              find.text(ne
                  ? 'यो शाखा बनाउने काम फिर्ता लिइयो।'
                  : 'Making this branch was undone.'),
              findsOneWidget);
          expect(lists, 1);
        } else {
          expect(
              find.byKey(const Key('branch-done-undo-error')), findsOneWidget);
          if (outcome == 'lost' || outcome == 'gateway') {
            expect(lists, 1);
            expect(
                find.byKey(const Key('branch-done-undo-retry')), findsNothing);
            await tester.pump(const Duration(seconds: 10));
            expect(writes, 1);
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final receipt in [
      'old-server',
      'allowed',
      'refused',
      'different-branch'
    ]) {
      final withId = receipt != 'old-server';
      testWidgets(
          'COPY-76 creation uses only returned exact ID $receipt $language',
          (tester) async {
        var histories = 0;
        NewBranchResult? made;
        final api = apiFor((request) async {
          if (request.url.path.endsWith('/branch-changes')) {
            histories++;
            return jsonResponse({
              'changes': [
                change(id: 'c-wrong', branchId: 'b-other'),
                change(
                    canUndo: receipt != 'refused',
                    branchId:
                        receipt == 'different-branch' ? 'b-other' : 'b-new')
              ]
            });
          }
          if (request.url.path.endsWith('/preview')) {
            return jsonResponse({'peopleCount': 2, 'byChild': []});
          }
          if (request.method == 'POST') {
            return jsonResponse({...branch, if (withId) 'changeId': 'c-exact'});
          }
          return jsonResponse(
              {'familyId': 'family-1', 'branches': [], 'canCreate': true});
        });
        await pumpSmall(
            tester,
            NewBranchScreen(
                api: api,
                family: Family.fromJson(family(role: 'OWNER')),
                initialAncestor: PersonSummary(
                    id: 'p-start',
                    primaryNameNepali: 'परीक्षण',
                    primaryNameEnglish: 'Fictional',
                    gender: Gender.other,
                    livingStatus: LivingStatus.living,
                    isClaimed: true,
                    isArchived: false),
                onCreated: (result) async {
                  made = result;
                }),
            language: language,
            dark: true);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('new-branch-name-en')));
        await tester.enterText(
            find.byKey(const Key('new-branch-name-en')), 'Fictional household');
        await press(tester, 'new-branch-confirm');
        expect(made, isNotNull);
        expect(made!.createChange?.changeId,
            receipt == 'allowed' ? 'c-exact' : null);
        expect(histories, withId ? 1 : 0);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
