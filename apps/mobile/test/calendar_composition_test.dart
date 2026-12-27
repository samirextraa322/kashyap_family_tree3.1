import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/calendar_session_guard.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

const titleKey = ValueKey('calendar-title');
const descriptionKey = ValueKey('calendar-description');
const locationKey = ValueKey('calendar-location');
Map<String,dynamic> ordinaryEvent({bool canManage=true}) => {
  'id':'event-1', 'title':'Fictional meeting', 'description':'Approved private details', 'location':'Approved venue',
  'eventType':'COMMUNITY_MEETING', 'audienceScope':'INVITED_ONLY', 'canManage':canManage,
  'version':4, 'lifecycleState':'ACTIVE', 'startsAt':'2027-01-02T04:15:00Z', 'reminderOffsets':[60],
  'audienceSelection':{'type':'BRANCH','branchId':'branch-1'},
};
/// A text, outlined or filled button by label; otherwise a labelled choice row.
Future<void> tapButton(WidgetTester tester, String label) async {
  var finder=find.ancestor(of:find.text(label),matching:find.bySubtype<ButtonStyleButton>());
  if(finder.evaluate().isEmpty) finder=find.text(label);
  await tester.ensureVisible(finder); await tester.tap(finder); await tester.pumpAndSettle();
}
Finder saveButton()=>find.widgetWithText(FilledButton,calendarLabels()['save']!);
Future<void> openEventActions(WidgetTester tester,[String id='event-1']) async {
  final menu=find.byKey(ValueKey('event-actions-$id'));
  await tester.ensureVisible(menu); await tester.tap(menu); await tester.pumpAndSettle();
}
/// Organizer actions live in the card's "more" menu.
Future<void> tapEventAction(WidgetTester tester,String label,[String id='event-1']) async {
  await openEventActions(tester,id);
  await tester.tap(find.text(label).last); await tester.pumpAndSettle();
}
bool eventActionEnabled(WidgetTester tester,String label)=>tester.widget<PopupMenuItem<dynamic>>(
    find.ancestor(of:find.text(label),matching:find.bySubtype<PopupMenuItem<dynamic>>())).enabled;
Future<void> refreshCalendar(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('calendar-more'))); await tester.pumpAndSettle();
  await tester.tap(find.text('Refresh')); await tester.pumpAndSettle();
}
Future<void> createDialog(WidgetTester tester) async {
  await tester.tap(find.byTooltip(calendarLabels()['create']!)); await tester.pumpAndSettle();
  await openMoreOptions(tester);
}
/// A new event starts at family; these tests share with everyone.
Future<void> chooseEveryone(WidgetTester tester) async {
  final option=find.byKey(const ValueKey('calendar-audience-community'));
  await tester.ensureVisible(option); await tester.tap(option); await tester.pumpAndSettle();
}
Future<void> openMoreOptions(WidgetTester tester) async {
  final more=find.byKey(const ValueKey('calendar-more-options'));
  await tester.ensureVisible(more); await tester.tap(more); await tester.pumpAndSettle();
}
Future<void> chooseDate(WidgetTester tester) async {
  final field=find.byKey(const ValueKey('calendar-datetime'));
  await tester.ensureVisible(field); await tester.tap(field); await tester.pumpAndSettle();
  final choose=find.byKey(const ValueKey('family-date-choose'));
  await tester.ensureVisible(choose); await tester.tap(choose); await tester.pumpAndSettle();
  await tester.tap(find.text('OK').last); await tester.pumpAndSettle();
}

void main(){
 testWidgets('ordinary community meeting create posts trimmed details and explicit date without source inference',(tester) async {
  Map<String,dynamic>? submitted;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='POST'){expect(request.url.path,'/calendar/events');submitted=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse(ordinaryEvent(),201);}
   return jsonResponse(submitted==null?[]:[{...ordinaryEvent(),...submitted!}]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await createDialog(tester);
  await tester.enterText(find.byKey(titleKey),'  Fictional community meeting  ');
  await tester.enterText(find.byKey(descriptionKey),'  Organizers approved these details.  ');
  await tester.enterText(find.byKey(locationKey),'  Fictional hall  ');
  await tester.ensureVisible(find.byKey(const ValueKey('calendar-event-type')));await tester.tap(find.byKey(const ValueKey('calendar-event-type')));await tester.pumpAndSettle();
  await tester.tap(find.text(calendarLabels()['communityMeeting']!).last);await tester.pumpAndSettle();
  expect(find.text('SHRADDHA'),findsNothing);await chooseDate(tester);
  await chooseEveryone(tester);
  await tapButton(tester,calendarLabels()['save']!);
  expect(submitted,containsPair('title','Fictional community meeting'));expect(submitted,containsPair('eventType','COMMUNITY_MEETING'));
  expect(submitted,containsPair('description','Organizers approved these details.'));expect(submitted,containsPair('location','Fictional hall'));
  expect(DateTime.parse(submitted!['startsAt'] as String).hour,4);
  expect(DateTime.parse(submitted!['startsAt'] as String).minute,15);
  expect(submitted!['audienceScope'],'COMMUNITY');expect(submitted!['reminderOffsets'],isEmpty);expect(DateTime.parse(submitted!['startsAt'] as String).isUtc,isTrue);
  expect(submitted!.keys.toSet(),{'title','description','location','eventType','audienceScope','startsAt','reminderOffsets','creationKey'});
  expect(find.byType(AlertDialog),findsNothing);expect(find.text('Organizers approved these details.'),findsOneWidget);
  expect(find.text('${calendarLabels()['location']}: Fictional hall'),findsOneWidget);
 });

 testWidgets('default general event normalizes empty optional fields',(tester)async{
  Map<String,dynamic>? submitted;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='POST'){submitted=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse({'id':'event-1'},201);}return jsonResponse([]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await createDialog(tester);
  await tester.enterText(find.byKey(titleKey),'General fixture');await tester.enterText(find.byKey(descriptionKey),'   ');await tester.enterText(find.byKey(locationKey),'  ');
  await chooseDate(tester);await chooseEveryone(tester);
  await tapButton(tester,calendarLabels()['save']!);
  expect(submitted!['eventType'],'GENERAL_EVENT');expect(submitted!['description'],'');expect(submitted!['location'],'');
 });

 testWidgets('create validates title, details and venue UTF16 bounds before any request',(tester)async{
  var writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{if(request.method=='POST')writes++;return jsonResponse([]);}))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await createDialog(tester);
  await tester.enterText(find.byKey(titleKey),List.filled(128,'😀').join());await tapButton(tester,calendarLabels()['save']!);
  expect(find.text(calendarLabels()['titleLimit']!),findsOneWidget);
  await tester.enterText(find.byKey(titleKey),'Valid title');await tester.enterText(find.byKey(descriptionKey),List.filled(10001,'a').join());await tapButton(tester,calendarLabels()['save']!);
  expect(find.text(calendarLabels()['descriptionLimit']!),findsOneWidget);
  await tester.enterText(find.byKey(descriptionKey),'Valid details');await tester.enterText(find.byKey(locationKey),List.filled(256,'a').join());await tapButton(tester,calendarLabels()['save']!);
  expect(find.text(calendarLabels()['locationLimit']!),findsOneWidget);expect(writes,0);
  await tester.enterText(find.byKey(locationKey),'Valid venue');await tapButton(tester,calendarLabels()['save']!);
  expect(find.text(calendarLabels()['required']!),findsOneWidget);expect(writes,0);
 });

 testWidgets('ordinary edit preserves date type and audience by sending only content plus exact version',(tester)async{
  var current={...ordinaryEvent(),'startsAt':'2027-01-02T04:15:23.456Z'};Map<String,dynamic>? patched;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){expect(request.url.path,'/calendar/events/event-1');patched=jsonDecode(request.body) as Map<String,dynamic>;current={...current,...patched!,'version':5};return jsonResponse(current);}
   return jsonResponse([current]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  expect(tester.widget<TextField>(find.byKey(descriptionKey)).controller!.text,'Approved private details');expect(tester.widget<TextField>(find.byKey(locationKey)).controller!.text,'Approved venue');
  await tester.enterText(find.byKey(titleKey),' Updated meeting ');await tester.enterText(find.byKey(descriptionKey),' Updated details ');await tester.enterText(find.byKey(locationKey),' New venue ');
  await tapButton(tester,calendarLabels()['save']!);
  expect(patched,{'version':4,'title':'Updated meeting','description':'Updated details','location':'New venue'});
  expect(current['startsAt'],'2027-01-02T04:15:23.456Z');expect(current['eventType'],'COMMUNITY_MEETING');expect(current['audienceScope'],'INVITED_ONLY');
  expect(current['audienceSelection'],{'type':'BRANCH','branchId':'branch-1'});expect(current['reminderOffsets'],[60]);
  expect(find.text('Updated details'),findsOneWidget);expect(find.text('${calendarLabels()['location']}: New venue'),findsOneWidget);
 });

 testWidgets('ordinary edit clears optional content explicitly with current version',(tester)async{
  Map<String,dynamic>? patched;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){patched=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse({});}return jsonResponse([ordinaryEvent()]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  await tester.enterText(find.byKey(descriptionKey),'  ');await tester.enterText(find.byKey(locationKey),'');await tapButton(tester,calendarLabels()['save']!);
  expect(patched,{'version':4,'title':'Fictional meeting','description':'','location':''});
 });

 testWidgets('ordinary edit validates content bounds without changing server state',(tester)async{
  var writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{if(request.method=='PATCH')writes++;return jsonResponse([ordinaryEvent()]);}))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  await tester.enterText(find.byKey(titleKey),'   ');await tapButton(tester,calendarLabels()['save']!);expect(find.text(calendarLabels()['titleLimit']!),findsOneWidget);
  await tester.enterText(find.byKey(titleKey),'Valid title');await tester.enterText(find.byKey(descriptionKey),List.filled(5001,'😀').join());await tapButton(tester,calendarLabels()['save']!);
  expect(find.text(calendarLabels()['descriptionLimit']!),findsOneWidget);expect(writes,0);expect(find.byType(AlertDialog),findsOneWidget);
 });

 for(final status in [409,403]){
  testWidgets('server $status retains edit draft and requires explicit reload before another edit',(tester)async{
   var writes=0,reads=0;
   final api=GenealogyApiService(client:MockClient((request)async{
    if(request.method=='PATCH'){writes++;expect(jsonDecode(request.body)['version'],4);return jsonResponse({'message':'Private server details'},status);}
    reads++;return jsonResponse([{...ordinaryEvent(),if(reads>1)'title':'New server revision',if(reads>1)'version':5}]);
   }))..setAuthToken('mock-access');addTearDown(api.dispose);
   await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
   await tester.enterText(find.byKey(titleKey),'Retained draft');await tester.enterText(find.byKey(descriptionKey),'Retained private details');await tapButton(tester,calendarLabels()['save']!);
   expect(find.byType(AlertDialog),findsOneWidget);expect(tester.widget<TextField>(find.byKey(titleKey)).controller!.text,'Retained draft');
   expect(tester.widget<TextField>(find.byKey(descriptionKey)).controller!.text,'Retained private details');expect(find.text('Private server details'),findsNothing);
   expect(tester.widget<FilledButton>(saveButton()).onPressed,isNull);expect(writes,1);expect(reads,1);
   await tapButton(tester,calendarLabels()['closeReload']!);expect(reads,2);expect(find.byType(AlertDialog),findsNothing);expect(find.text('New server revision'),findsOneWidget);
   await tapEventAction(tester,calendarLabels()['edit']!);expect(tester.widget<TextField>(find.byKey(titleKey)).controller!.text,'New server revision');
  });
 }

 for(final failure in ['offline','500','400']){
  testWidgets('a failed save ($failure) keeps what was typed and Try again sends it',(tester)async{
   var writes=0;Map<String,dynamic>? patched;
   final api=GenealogyApiService(client:MockClient((request)async{
    if(request.method=='PATCH'){writes++;if(writes==1){if(failure=='offline')throw http.ClientException('offline');return jsonResponse({},int.parse(failure));}
     patched=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse({});}
    return jsonResponse([ordinaryEvent()]);
   }))..setAuthToken('mock-access');addTearDown(api.dispose);
   await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
   await tester.enterText(find.byKey(titleKey),'Kept title');await tapButton(tester,calendarLabels()['save']!);
   expect(tester.widget<TextField>(find.byKey(titleKey)).controller!.text,'Kept title');
   expect(tester.widget<TextField>(find.byKey(titleKey)).enabled,isTrue);
   expect(find.text(calendarLabels()['closeReload']!),findsNothing);
   await tapButton(tester,'Try again');
   expect(patched!['title'],'Kept title');expect(patched!['version'],4);expect(find.byType(AlertDialog),findsNothing);
  });
 }

 testWidgets('invitee sees approved details and venue without organizer edit controls',(tester)async{
  final api=GenealogyApiService(client:MockClient((_)async=>jsonResponse([ordinaryEvent(canManage:false)])))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();
  expect(find.text('Approved private details'),findsOneWidget);expect(find.text('${calendarLabels()['location']}: Approved venue'),findsOneWidget);
  expect(find.text(calendarLabels()['communityMeeting']!),findsOneWidget);
  expect(find.byKey(const ValueKey('event-actions-event-1')),findsNothing);
  expect(find.text(calendarLabels()['edit']!),findsNothing);expect(find.text(calendarLabels()['cancel']!),findsNothing);
 });

 testWidgets('other event categories retain legacy title-only edits',(tester)async{
  Map<String,dynamic>? patched;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){patched=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse({});}return jsonResponse([{...ordinaryEvent(),'eventType':'MARRIAGE'}]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  expect(find.byKey(descriptionKey),findsNothing);expect(find.byKey(locationKey),findsNothing);await tester.enterText(find.byKey(titleKey),'Revised existing title');await tapButton(tester,calendarLabels()['save']!);
  expect(patched,{'version':4,'title':'Revised existing title'});
 });

 testWidgets('session replacement clears ordinary edit controllers and prevents stale save',(tester)async{
  var writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{if(request.method=='PATCH')writes++;return jsonResponse([ordinaryEvent()]);}))..setAuthToken('old');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  await tester.enterText(find.byKey(descriptionKey),'Unsubmitted private edit');
  final controller=tester.widget<TextField>(find.byKey(descriptionKey)).controller!;
  final save=tester.widget<FilledButton>(saveButton()).onPressed!;
  api.setAuthToken('new');expect(controller.text,'');save();await tester.pumpAndSettle();
  expect(writes,0);expect(find.byType(AlertDialog),findsNothing);expect(find.text('Approved private details'),findsNothing);expect(find.text(calendarSessionChangedMessage()),findsOneWidget);expect(tester.takeException(),isNull);
 });


 testWidgets('ordinary edit submits once while busy even if the old save callback is retained',(tester)async{
  final pending=Completer<http.Response>();var writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){writes++;return pending.future;}return jsonResponse([ordinaryEvent()]);
  }))..setAuthToken('old');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  final save=tester.widget<FilledButton>(saveButton()).onPressed!;
  save();save();await tester.pump();expect(writes,1);
  expect(tester.widget<FilledButton>(saveButton()).onPressed,isNull);
  expect(tester.widget<TextField>(find.byKey(descriptionKey)).enabled,isFalse);
  pending.complete(jsonResponse(ordinaryEvent()));await tester.pumpAndSettle();expect(writes,1);expect(find.byType(AlertDialog),findsNothing);
 });

 testWidgets('closing a failed edit blocks another mutation until an explicit calendar refresh',(tester)async{
  var writes=0,reads=0;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){writes++;return jsonResponse({},409);}reads++;return jsonResponse([ordinaryEvent()]);
  }))..setAuthToken('old');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  await tapButton(tester,calendarLabels()['save']!);await tapButton(tester,calendarLabels()['close']!);
  await openEventActions(tester);
  expect(eventActionEnabled(tester,calendarLabels()['edit']!),isFalse);
  expect(eventActionEnabled(tester,calendarLabels()['cancel']!),isFalse);expect(writes,1);expect(reads,1);
  await tester.tapAt(const Offset(5,300));await tester.pumpAndSettle();
  await refreshCalendar(tester);expect(reads,2);
  await openEventActions(tester);
  expect(eventActionEnabled(tester,calendarLabels()['edit']!),isTrue);
 });


 testWidgets('ordinary create submits once for retained same-frame save callbacks',(tester)async{
  final pending=Completer<http.Response>();var writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='POST'){writes++;return pending.future;}return jsonResponse([]);
  }))..setAuthToken('old');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await createDialog(tester);
  await tester.enterText(find.byKey(titleKey),'Single create fixture');await chooseDate(tester);await chooseEveryone(tester);
  final save=tester.widget<FilledButton>(saveButton()).onPressed!;
  save();save();await tester.pump();expect(writes,1);
  expect(tester.widget<TextField>(find.byKey(descriptionKey)).enabled,isFalse);
  pending.complete(jsonResponse({'id':'event-1'},201));await tester.pumpAndSettle();expect(writes,1);expect(find.byType(AlertDialog),findsNothing);
 });

 testWidgets('dismissed ordinary edit save callback cannot submit or pop another route',(tester)async{
  var writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{if(request.method=='PATCH')writes++;return jsonResponse([ordinaryEvent()]);}))..setAuthToken('old');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  final oldSave=tester.widget<FilledButton>(saveButton()).onPressed!;
  await tapButton(tester,calendarLabels()['close']!);oldSave();await tester.pumpAndSettle();
  expect(writes,0);expect(find.byType(AlertDialog),findsNothing);expect(find.text('Fictional meeting'),findsOneWidget);expect(tester.takeException(),isNull);
 });

 testWidgets('late ordinary edit success cannot reload or restore data in replacement session',(tester)async{
  final pending=Completer<http.Response>();var reads=0,writes=0;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){writes++;return pending.future;}reads++;return jsonResponse([ordinaryEvent()]);
  }))..setAuthToken('old');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  await tester.enterText(find.byKey(descriptionKey),'Pending private draft');
  await tester.ensureVisible(saveButton());await tester.tap(saveButton());await tester.pump();
  api.setAuthToken('new');pending.complete(jsonResponse(ordinaryEvent()));await tester.pumpAndSettle();
  expect(writes,1);expect(reads,1);expect(find.byType(AlertDialog),findsNothing);expect(find.text('Approved private details'),findsNothing);expect(find.text(calendarSessionChangedMessage()),findsOneWidget);expect(tester.takeException(),isNull);
 });
 testWidgets('ordinary reschedule sends only explicit new instant with current version',(tester)async{
  final today=DateTime.now().toUtc();
  final original=DateTime.utc(today.year,today.month+1,2,4,15);
  final replacement=DateTime.utc(today.year,today.month+1,20,4,15);
  final originalIso=original.toIso8601String();
  final replacementIso=replacement.toIso8601String();
  Map<String,dynamic>? patch;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='PATCH'){patch=jsonDecode(request.body) as Map<String,dynamic>;return jsonResponse({});}
   return jsonResponse([{...ordinaryEvent(),'startsAt':originalIso}]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();await tapEventAction(tester,calendarLabels()['edit']!);
  expect(find.textContaining(originalIso.substring(0,10)),findsNothing);
  final pick=find.byKey(const ValueKey('calendar-edit-pick'));await tester.ensureVisible(pick);await tester.tap(pick);await tester.pumpAndSettle();
  final day=find.byKey(ValueKey('family-date-day-${replacementIso.substring(0,10)}'));await tester.ensureVisible(day);await tester.tap(day);await tester.pumpAndSettle();
  final choose=find.byKey(const ValueKey('family-date-choose'));await tester.ensureVisible(choose);await tester.tap(choose);await tester.pumpAndSettle();
  await tester.tap(find.text('OK').last);await tester.pumpAndSettle();
  await tapButton(tester,calendarLabels()['save']!);
  expect(patch,{'version':4,'title':'Fictional meeting','description':'Approved private details','location':'Approved venue','startsAt':replacementIso});
 });

}
