import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_audience_picker.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

void main(){
 testWidgets('someone not in the tree yet is told how to join it, never a code',(tester)async{
  final api=GenealogyApiService(client:MockClient((_)async=>jsonResponse(
   {'code':'ORGANIZER_NOT_LINKED','errorCode':'ORGANIZER_NOT_LINKED','message':'Link to the family tree to invite relatives'},422)))
   ..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarAudiencePicker(api:api)));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-check')));await tester.pumpAndSettle();
  expect(find.textContaining('First add yourself to the family tree'),findsOneWidget);
  expect(find.textContaining('Something here'),findsNothing);
 });

 testWidgets('generation criteria invalidate the old roster and return the exact confirmed preview to the event form',(tester)async{
  final sent=<Map<String,dynamic>>[];Map<String,dynamic>? selected;
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='GET')return jsonResponse([{'id':'branch-1','nameNepali':'शाखा','nameEnglish':'Fictional branch'}]);
   final body=jsonDecode(request.body) as Map<String,dynamic>;sent.add(body);
   return jsonResponse({'previewId':'preview-${sent.length}','expiresAt':DateTime.now().add(const Duration(minutes:10)).toIso8601String(),
    'selection':body['audienceSelection'],'recipientCount':1,'recipients':[{'userId':'u1','personId':'p1','name':'Fictional recipient'}]},201);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>TextButton(onPressed:()async{
   selected=await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>CalendarAudiencePicker(api:api)));
  },child:const Text('Open audience')))));await tester.tap(find.text('Open audience'));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-more')));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('audience-GENERATION')));await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Fictional branch'));await tester.tap(find.text('Fictional branch'));await tester.pumpAndSettle();
  final generation=find.byKey(const Key('audience-generation')),check=find.byKey(const Key('audience-check')),use=find.byKey(const Key('audience-use'));
  await tester.enterText(generation,'2');await tester.pump();await tester.tap(check);await tester.pumpAndSettle();
  expect(find.text('Fictional recipient'),findsOneWidget);expect(sent.last,{'audienceScope':'INVITED_ONLY','audienceSelection':{'type':'GENERATION','branchId':'branch-1','generation':2}});
  await tester.ensureVisible(generation);await tester.pumpAndSettle();
  await tester.enterText(generation,'3');await tester.pump();expect(find.text('Fictional recipient'),findsNothing);expect(use,findsNothing);
  await tester.tap(check);await tester.pumpAndSettle();
  await tester.tap(use);await tester.pumpAndSettle();
  expect(selected!['audiencePreviewId'],'preview-2');expect(selected!['audienceSelection'],{'type':'GENERATION','branchId':'branch-1','generation':3});
 });
 testWidgets('a response from an earlier login cannot populate a recipient preview',(tester)async{
  final pending=Completer<http.Response>();
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.method=='GET')return jsonResponse([{'id':'branch-1','nameNepali':'शाखा','nameEnglish':'Fictional branch'}]);return pending.future;
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarAudiencePicker(api:api)));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-check')));await tester.pump();api.setAuthToken('new-login');
  pending.complete(jsonResponse({'previewId':'old-preview','selection':{'type':'BRANCH','branchId':'branch-1'},'expiresAt':DateTime.now().add(const Duration(minutes:10)).toIso8601String(),
   'recipientCount':1,'recipients':[{'name':'Old account recipient'}]},201));await tester.pumpAndSettle();
  expect(find.text('Old account recipient'),findsNothing);expect(find.byKey(const Key('audience-use')),findsNothing);expect(find.textContaining('Your sign-in changed'),findsOneWidget);
 });

 Future<GenealogyApiService> open(WidgetTester tester,List<Map<String,dynamic>> sent,http.Response Function() answer,void Function(Map<String,dynamic>?) done)async{
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.url.path=='/genealogy/search'){return jsonResponse({'items':[for(final id in ['a','b'])
    {'id':id,'primaryNameNepali':'Person $id','primaryNameEnglish':'Person $id','gender':'OTHER','livingStatus':'LIVING','generation':3}]});}
   sent.add(jsonDecode(request.body) as Map<String,dynamic>);return answer();
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:Builder(builder:(context)=>TextButton(onPressed:()async{
   done(await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>CalendarAudiencePicker(api:api))));
  },child:const Text('open')))));await tester.tap(find.text('open'));await tester.pumpAndSettle();return api;
 }
 Map<String,dynamic> preview(Object selection,List<String> names,int waiting)=>{'previewId':'p','selection':selection,'expiresAt':DateTime.now().add(const Duration(minutes:10)).toIso8601String(),
  'recipientCount':names.length,'unclaimedPersonCount':waiting,'recipients':[for(final n in names){'userId':n,'personId':n,'name':n}]};

 testWidgets('close family is ready without choosing anything, and relatives without the app are explained',(tester)async{
  final sent=<Map<String,dynamic>>[];Map<String,dynamic>? result;
  await open(tester,sent,()=>jsonResponse(preview({'type':'DEFAULT'},['Hari'],2),201),(value)=>result=value);
  await tester.tap(find.byKey(const Key('audience-check')));await tester.pumpAndSettle();
  expect(sent.single['audienceSelection'],{'type':'DEFAULT'});
  expect(find.text('1 person will be invited in the app'),findsOneWidget);expect(find.textContaining('2 relatives do not have the app'),findsOneWidget);
  await tester.tap(find.byKey(const Key('audience-use')));await tester.pumpAndSettle();
  expect(result!['unclaimedPersonCount'],2);expect(result!['audienceSelection'],{'type':'DEFAULT'});
 });
 testWidgets('people are picked by name; an empty choice and a refused person are explained',(tester)async{
  final sent=<Map<String,dynamic>>[];
  await open(tester,sent,()=>http.Response('{"message":"One or more selected persons are unavailable"}',403),(_){});
  await tester.tap(find.byKey(const ValueKey('audience-PEOPLE')));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-check')));await tester.pumpAndSettle();
  expect(find.text('Choose at least one person.'),findsOneWidget);expect(sent,isEmpty);
  await tester.enterText(find.byKey(const Key('person-finder')),'Person');await tester.pump(const Duration(milliseconds:400));await tester.pumpAndSettle();
  for(final id in ['a','b']){final row=find.byKey(Key('person-finder-$id'));await tester.ensureVisible(row);await tester.pumpAndSettle();await tester.tap(row);await tester.pumpAndSettle();}
  await tester.tap(find.byKey(const Key('audience-check')));await tester.pumpAndSettle();
  expect(sent.single['audienceSelection'],{'type':'PEOPLE','personIds':['a','b']});
  expect(find.textContaining('Someone you chose cannot be invited'),findsOneWidget);expect(find.textContaining('unavailable'),findsNothing);
 });
 testWidgets('Change on chosen guests opens with the earlier people selected',(tester)async{
  final api=GenealogyApiService(client:MockClient((request)async{
   if(request.url.path=='/genealogy/search'){return jsonResponse({'items':[for(final id in ['a','b'])
    {'id':id,'primaryNameNepali':'Person $id','primaryNameEnglish':'Person $id','gender':'OTHER','livingStatus':'LIVING','generation':3}]});}
   if(request.method=='POST'){return jsonResponse(preview({'type':'PEOPLE','personIds':['a','b']},['Person a','Person b'],0),201);}
   return jsonResponse([]);
  }))..setAuthToken('mock-access');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:CalendarEventsScreen(apiService:api)));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('calendar-add')));await tester.pumpAndSettle();
  final choose=find.byKey(const ValueKey('calendar-choose-people'));
  await tester.ensureVisible(choose);await tester.tap(choose);await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('audience-PEOPLE')));await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('person-finder')),'Person');await tester.pump(const Duration(milliseconds:400));await tester.pumpAndSettle();
  for(final id in ['a','b']){final row=find.byKey(Key('person-finder-$id'));await tester.ensureVisible(row);await tester.pumpAndSettle();await tester.tap(row);await tester.pumpAndSettle();}
  await tester.tap(find.byKey(const Key('audience-check')));await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('audience-use')));await tester.pumpAndSettle();
  await tester.ensureVisible(choose);await tester.tap(choose);await tester.pumpAndSettle();
  expect(find.widgetWithText(InputChip,'Person a'),findsOneWidget);expect(find.widgetWithText(InputChip,'Person b'),findsOneWidget);
 });

}
