// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

Finder key(String value) => find.byKey(ValueKey(value));
Future<void> reach(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 160,
        scrollable: find.byType(Scrollable).first);
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
}
Finder _pick(String choice) => find.descendant(
    of: key('addition-birth'),
    matching: find.byWidgetPredicate((w) =>
        w is ChoiceChip &&
        const {
          'date': ['I know the date', 'मिति थाहा छ'],
          'year': ['Only the year', 'साल मात्र थाहा छ'],
          'unknown': ['Not sure', 'थाहा छैन'],
        }[choice]!.contains((w.label as Text).data)));

Future<void> tap(WidgetTester tester, Finder target) async {
  await reach(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final language in ['en', 'ne']) {
    for (final dark in [false, true]) {
      for (final form in ['child', 'sibling', 'spouse', 'parent']) {
        for (final choice in ['untouched', 'unknown', 'year', 'date-bs', 'date-ad']) {
          testWidgets('BIRTH-66 $form $choice $language dark=$dark at 320 text 2', (tester) async {
            final writes = <Map<String, dynamic>>[];
            final api = GenealogyApiService(
              sessionStore: MemorySessionStore(),
              chatOutboxStore: MemoryChatOutboxStore(),
              client: MockClient((request) async {
                if (request.method == 'POST' && request.url.path == '/change-requests') {
                  writes.add(jsonDecode(request.body) as Map<String, dynamic>);
                  return jsonResponse({'id': 'birth-test', 'status': 'PENDING', 'confirmation': 'ADMIN'}, 201);
                }
                if (request.url.path == '/change-requests/my-waiting') return jsonResponse([]);
                if (request.url.path == '/genealogy/people/relative') {
                  return jsonResponse({
                  'id': 'relative', 'primaryNameNepali': 'परीक्षण',
                  'gender': 'MALE', 'livingStatus': 'LIVING',
                  'parents': [], 'children': [], 'spouses': [], 'siblings': [],
                  });
                }
                return jsonResponse({}, 404);
              }),
            );
            addTearDown(api.dispose);
            final child = form == 'child' || form == 'sibling';
            await pumpSmall(tester, ChangeRequestScreen(
              personId: 'relative', personName: 'Test Relative', apiService: api,
              initialType: child ? 'ADD_CHILD' : form == 'parent' ? 'ADD_PARENT' : 'ADD_SPOUSE',
              siblingOfName: form == 'sibling' ? 'Test Sibling' : null,
            ), language: language, dark: dark, scale: 2);
            await tester.pumpAndSettle();
            await reach(tester, key('$form-nepali-name'));
            await tester.enterText(key('$form-nepali-name'), 'नवीन परीक्षण');
            for (final (suffix, en, ne) in [('gender', 'Male', 'पुरुष'), ('living-status', 'Living', 'जीवित')]) {
              await tap(tester, find.descendant(of: key('$form-$suffix'),
                  matching: find.widgetWithText(ChoiceChip, language == 'ne' ? ne : en)));
            }
            // This assertion makes untouched an old-code regression too.
            await reach(tester, _pick('year'));
            expect(tester.getSize(_pick('year')).height, greaterThanOrEqualTo(48));
            if (choice != 'untouched') {
              await tap(tester, _pick(choice.startsWith('date') ? 'date' : choice));
            }
            if (choice == 'year') {
              await reach(tester, key('addition-birth-year-input'));
              for (final bad in ['12', 'abcd', '${BsDay.first.year - 1}', '${BsDay.today()!.year + 1}']) {
                await reach(tester, key('addition-birth-year-input'));
                await tester.enterText(key('addition-birth-year-input'), bad);
                await tester.pumpAndSettle();
                expect(tester.widget<Text>(key('addition-year-error')).data, isNotEmpty);
                await tap(tester, key('new-proposal-submit'));
                expect(writes, isEmpty, reason: 'BIRTH-66 refuses year $bad');
              }
              await reach(tester, key('addition-birth-year-input'));
              await tester.enterText(key('addition-birth-year-input'), language == 'ne' ? '२०४०' : '2040');
              await tester.pumpAndSettle();
              // An adult: nothing about children is said.
              expect(key('addition-under-18'), findsNothing);
              if (form == 'child') {
                await tester.enterText(key('addition-birth-year-input'), '${BsDay.today()!.year - 5}');
                await tester.pumpAndSettle();
                expect(key('addition-under-18'), findsOneWidget);
                await picture(tester, 'birth66-$language-${dark ? 'dark' : 'light'}');
                await tester.enterText(key('addition-birth-year-input'), '2040');
              }
            }
            if (choice.startsWith('date')) {
              if (choice == 'date-ad') {
                await tap(tester, find.descendant(of: key('edit-calendar'),
                    matching: find.widgetWithText(ChoiceChip, language == 'ne' ? 'ई.सं.' : 'English (AD)')));
              }
              await reach(tester, key('edit-birth-date'));
              await tester.enterText(key('edit-birth-date'), choice == 'date-bs' ? '2040-05-14' : '1983-08-30');
            }
            await tap(tester, key('new-proposal-submit'));
            expect(writes, hasLength(1));
            final facts = Map<String, dynamic>.from(writes.single['proposedChanges'] as Map)
              ..removeWhere((k, v) => !k.startsWith('birth'));
            expect(facts, switch (choice) {
              'year' => {'birthYearBs': 2040},
              'date-bs' => {'birthDateBs': '2040-05-14'},
              'date-ad' => {'birthDateAd': '1983-08-30'},
              _ => <String, dynamic>{},
            });
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  }
}
