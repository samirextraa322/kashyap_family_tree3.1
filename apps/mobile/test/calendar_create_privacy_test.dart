// The in-memory preferences come with shared_preferences.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_audience_picker.dart';
import 'package:kashyap_mobile/screens/calendar_event_form_widgets.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'calendar_composition_test.dart' show tapButton, createDialog, chooseDate, chooseEveryone, titleKey;
import 'native_session_test.dart' show jsonResponse;

const audienceButton = 'Family or chosen people';
const clearButton = 'Remove this list';
const selection = {'type': 'BRANCH', 'branchId': 'branch-1'};

Future<void> selectAudience(WidgetTester tester) async {
  await tapButton(tester, audienceButton);
  await tester.tap(find.byKey(const Key('audience-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('audience-BRANCH')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Fictional branch'));
  await tester.tap(find.text('Fictional branch'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-check')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-use')));
  await tester.pumpAndSettle();
}

void main() {
  for (final hadAudience in [false, true]) {
    testWidgets('private create preserves organizer-only scope and clears invitation selection (prior audience=$hadAudience)', (tester) async {
      Map<String, dynamic>? submitted;
      final api = GenealogyApiService(client: MockClient((request) async {
        if (request.url.path == '/genealogy/branches') return jsonResponse([{'id':'branch-1','nameNepali':'शाखा','nameEnglish':'Fictional branch'}]);
        if (request.url.path == '/calendar/events/preview') return jsonResponse({'previewId':'preview-1','selection':selection,'recipientCount':1,'expiresAt':DateTime.now().add(const Duration(minutes:10)).toIso8601String(),'recipients':[{'name':'Fictional recipient'}]});
        if (request.method == 'POST') { submitted = jsonDecode(request.body); return jsonResponse({'id':'event-1'},201); }
        return jsonResponse([]);
      }))..setAuthToken('fixture');
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService:api)));
      await tester.pumpAndSettle(); await createDialog(tester);
      await tester.enterText(find.byKey(titleKey),'Private synthetic appointment');
      await chooseDate(tester);
      if (hadAudience) await selectAudience(tester);
      final toggle = find.byKey(const ValueKey('calendar-private-event'));
      await tester.ensureVisible(toggle); await tester.tap(toggle); await tester.pumpAndSettle();
      bool chosen(String key) => tester.widget<CalendarAudienceOption>(find.byKey(ValueKey(key))).selected;
      expect(chosen('calendar-private-event'), isTrue);
      expect(chosen('calendar-audience-invited'), isFalse);
      expect(chosen('calendar-audience-community'), isFalse);
      expect(find.text(clearButton), findsNothing);
      await tapButton(tester,calendarLabels()['save']!);
      expect(submitted!['audienceScope'],'PRIVATE');
      expect(submitted!.containsKey('audienceSelection'),isFalse);
      expect(submitted!.containsKey('audiencePreviewId'),isFalse);
    });
  }

  for (final failure in ['403', '409', 'network']) {
    testWidgets('create $failure retains invitation scope and hides raw server errors on explicit retry', (tester) async {
      final bodies = <Map<String, dynamic>>[];
      final api = GenealogyApiService(client: MockClient((request) async {
        if (request.url.path == '/genealogy/branches') { return jsonResponse([{'id':'branch-1','nameNepali':'शाखा','nameEnglish':'Fictional branch'}]); }
        if (request.url.path == '/calendar/events/preview') { return jsonResponse({
          'previewId':'preview-1','selection':selection,'recipientCount':1,
          'expiresAt':DateTime.now().add(const Duration(minutes:10)).toIso8601String(),
          'recipients':[{'name':'Fictional recipient'}],
        }); }
        if (request.method == 'POST') {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (failure == 'network') { throw StateError('sensitive diagnostic fixture'); }
          return jsonResponse({'message':'sensitive diagnostic fixture'}, int.parse(failure));
        }
        return jsonResponse([]);
      }))..setAuthToken('fixture');
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));
      await tester.pumpAndSettle(); await createDialog(tester);
      await tester.enterText(find.byKey(titleKey),'Private fictional event');
      await chooseDate(tester); await selectAudience(tester);
      await tapButton(tester,calendarLabels()['save']!);
      expect(find.text(calendarLabels()['createFailed']!),findsOneWidget);
      expect(find.textContaining('sensitive diagnostic fixture'),findsNothing);
      expect(find.text(clearButton),findsOneWidget);
      await tapButton(tester,calendarLabels()['save']!);
      expect(bodies.length,2);
      for (final body in bodies) {
        expect(body['audienceScope'],'INVITED_ONLY');
        expect(body['audienceSelection'],selection);
        expect(body['audiencePreviewId'],'preview-1');
      }
      expect(bodies[1],bodies[0]);
      expect(tester.takeException(),isNull);
    });
  }

  testWidgets('cancelling replacement audience selection retains the previous private preview', (tester) async {
    Map<String,dynamic>? submitted;
    final api=GenealogyApiService(client:MockClient((request) async {
      if(request.url.path=='/genealogy/branches') { return jsonResponse([{'id':'branch-1','nameNepali':'शाखा','nameEnglish':'Fictional branch'}]); }
      if(request.url.path=='/calendar/events/preview') { return jsonResponse({'previewId':'preview-1','selection':selection,'recipientCount':1,
        'expiresAt':DateTime.now().add(const Duration(minutes:10)).toIso8601String(),'recipients':[{'name':'Fictional recipient'}]}); }
      if(request.method=='POST'){submitted=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse({'id':'event-1'},201);}
      return jsonResponse([]);
    }))..setAuthToken('fixture');addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await createDialog(tester);
    await tester.enterText(find.byKey(titleKey),'Private fictional event');await chooseDate(tester);await selectAudience(tester);
    await tapButton(tester,audienceButton);await tester.pageBack();await tester.pumpAndSettle();
    expect(find.text(clearButton),findsOneWidget);await tapButton(tester,calendarLabels()['save']!);
    expect(submitted!['audienceScope'],'INVITED_ONLY');expect(submitted!['audiencePreviewId'],'preview-1');
  });

  testWidgets('expired audience stays selected and blocks repeated saves until explicitly cleared', (tester) async {
    final bodies=<Map<String,dynamic>>[];
    final api=GenealogyApiService(client:MockClient((request) async {
      if(request.method=='POST'){bodies.add(jsonDecode(request.body) as Map<String,dynamic>);return jsonResponse({'id':'event-1'},201);}
      return jsonResponse([]);
    }))..setAuthToken('fixture');addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await createDialog(tester);
    await tester.enterText(find.byKey(titleKey),'Expired invitation fixture');await chooseDate(tester);
    await tapButton(tester,audienceButton);
    // Model a preview which expires between picker return and submission.
    Navigator.of(tester.element(find.byType(CalendarAudiencePicker))).pop({'audienceSelection':selection,'audiencePreviewId':'expired-preview',
      'expiresAt':DateTime.now().subtract(const Duration(minutes:1)).toIso8601String(),'recipientCount':1});
    await tester.pumpAndSettle();await tapButton(tester,calendarLabels()['save']!);
    expect(find.text(calendarLabels()['audienceExpired']!),findsOneWidget);expect(find.text(clearButton),findsOneWidget);expect(bodies,isEmpty);
    await tapButton(tester,calendarLabels()['save']!);expect(bodies,isEmpty);
    // Removing the list goes back to "family", never silently to everyone.
    await tapButton(tester,clearButton);await tapButton(tester,calendarLabels()['save']!);expect(bodies,isEmpty);
    await chooseEveryone(tester);await tapButton(tester,calendarLabels()['save']!);
    expect(bodies.single['audienceScope'],'COMMUNITY');expect(bodies.single.containsKey('audienceSelection'),isFalse);
  });

  testWidgets('a new event starts at family and will not save to nobody', (tester) async {
    var writes = 0;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.method == 'POST') writes++;
      return jsonResponse([]);
    }))..setAuthToken('fixture');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService: api)));
    await tester.pumpAndSettle();
    await createDialog(tester);
    bool chosen(String key) => tester.widget<CalendarAudienceOption>(find.byKey(ValueKey(key))).selected;
    expect(chosen('calendar-audience-invited'), isTrue);
    expect(chosen('calendar-audience-community'), isFalse);
    await tester.enterText(find.byKey(titleKey), 'Fictional family meal');
    await chooseDate(tester);
    await tapButton(tester, calendarLabels()['save']!);
    expect(find.text('Choose the family or people who should see it.'), findsOneWidget);
    expect(writes, 0);
  });

  for (final (choice, next) in [
    ('calendar-private-event', 'calendar-private-event'),
    ('calendar-audience-community', 'calendar-audience-invited'),
  ]) {
    testWidgets('after $choice the next event starts at $next', (tester) async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = null);
      final api = GenealogyApiService(client: MockClient((request) async =>
          request.method == 'POST' ? jsonResponse({'id': 'event-1'}, 201) : jsonResponse([])))
        ..setAuthToken('fixture');
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(home: CalendarEventsScreen(apiService: api)));
      await tester.pumpAndSettle();
      await createDialog(tester);
      await tester.enterText(find.byKey(titleKey), 'Fictional first event');
      await chooseDate(tester);
      final option = find.byKey(ValueKey(choice));
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tapButton(tester, calendarLabels()['save']!);
      // A shared event first offers its card.
      final close = find.byKey(const ValueKey('event-card-close'));
      if (close.evaluate().isNotEmpty) {
        await tester.tap(close);
        await tester.pumpAndSettle();
      }
      await createDialog(tester);
      expect(tester.widget<CalendarAudienceOption>(find.byKey(ValueKey(next))).selected, isTrue);
    });
  }
}
