import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/pull_to_refresh.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/screens/follow_manager_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/official_notices_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

void main() {
  for (final language in ['en', 'ne']) {
    for (final brightness in Brightness.values) {
      for (final success in [false, true]) {
        testWidgets('WEEK-60-06 return releases rows before read finishes without reloading '
            '$language ${brightness.name} success=$success', (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 640);
          addTearDown(tester.view.reset);
          final read = Completer<http.Response>();
          var loads = 0;
          Completer<http.Response>? listGate;
          final api = GenealogyApiService(client: MockClient((request) async {
            if (request.url.path == '/notifications') {
              loads++;
              final heldList = listGate;
              if (heldList != null) { return heldList.future; }
              return jsonResponse({'items': [
                {'id': 'fictional-notice', 'message': 'Fictional notification', 'destination': '/change-requests', 'readAt': null},
                for (var i = 0; i < 20; i++)
                  {'id': 'fictional-$i', 'message': 'Fictional row $i', 'settled': true, 'readAt': null},
              ], 'nextCursor': null});
            }
            if (request.url.path == '/notifications/fictional-notice/read') {
              return read.future;
            }
            if (request.url.path == '/change-requests') { return jsonResponse([]); }
            return jsonResponse({});
          }))..setAuthToken('fictional-notification-session');
          addTearDown(api.dispose);
          await tester.pumpWidget(MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('en'), Locale('ne')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: AppTheme.forLanguage(brightness, nepali: language == 'ne'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)), child: child!),
            home: NotificationInboxScreen(apiService: api),
          ));
          await tester.pumpAndSettle();
          final row = find.byKey(const ValueKey('notice-fictional-notice'));
          final y = tester.getTopLeft(row).dy;
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(find.byType(MyChangeRequestsScreen), findsOneWidget);
          Navigator.of(tester.element(find.byType(MyChangeRequestsScreen))).pop();
          await tester.pumpAndSettle();
          // v59 still holds _busy while waiting for this unrelated receipt.
          expect(tester.widget<InkWell>(row).onTap, isNotNull);
          expect(loads, 1);
          expect(tester.getTopLeft(row).dy, y);
          read.complete(jsonResponse(success ? {'readAt': '2026-12-27T00:00:00Z'} : {}, success ? 200 : 503));
          await tester.pumpAndSettle();
          expect(loads, 1);
          expect(tester.getTopLeft(row).dy, y);
          expect(find.byKey(const ValueKey('unread-dot-fictional-notice')), success ? findsNothing : findsOneWidget);
          if (!success) {
            expect(find.text(language == 'ne' ? 'परिवर्तन सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।'
                : 'The change was not saved. Please try again.'), findsNothing);
            expect(find.byType(SnackBar), findsNothing);
            expect(tester.widget<InkWell>(row).onTap, isNotNull);
          }
          final refreshGate = Completer<http.Response>();
          listGate = refreshGate;
          final refresh = tester.widget<PullToRefresh>(find.byType(PullToRefresh)).onRefresh;
          final firstRefresh = refresh();
          final secondRefresh = refresh();
          await tester.pump();
          expect(loads, 2);
          refreshGate.complete(jsonResponse({'items': [], 'nextCursor': null}));
          await Future.wait([firstRefresh, secondRefresh]);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        });
      }
    }
  }
  for(final denied in [false,true]) {
    testWidgets('Mocked calendar notice opens exact event with fresh authorization (denied=$denied)', (tester) async {
      const eventId='45d25f51-3d35-49f9-8c77-41e903753e9c';
      final paths=<String>[];
      final service=GenealogyApiService(client:MockClient((request) async {
        paths.add(request.url.path);
        expect(request.headers['Authorization'],'Bearer event-notice-session');
        if(request.url.path=='/notifications/preferences') {
          return jsonResponse({'inAppEnabled':true,'workflowEnabled':true,'chatEnabled':true,'familyEventsEnabled':true});
        }
        if(request.url.path=='/notifications') {
          return jsonResponse({'items':[{'id':'event-notice','message':'Attendance response available',
            'destination':'/calendar','calendarEventId':eventId,'createdAt':'2026-12-02T00:00:00Z','readAt':null}], 'nextCursor':null});
        }
        if(request.url.path=='/notifications/event-notice/read') { return jsonResponse({'id':'event-notice'}); }
        if(request.url.path=='/calendar/events/$eventId') {
          return denied?jsonResponse({'message':'Private server denial detail'},403)
            :jsonResponse({'id':eventId,'title':'Authorized exact ceremony','canManage':false,'lifecycleState':'ACTIVE'});
        }
        return jsonResponse({'message':'Unexpected request'},404);
      }))..setAuthToken('event-notice-session');
      addTearDown(service.dispose);
      addTearDown(() async {await tester.pumpWidget(const SizedBox.shrink());await tester.pump();});
      await tester.pumpWidget(MaterialApp(home:NotificationInboxScreen(apiService:service)));
      await tester.pumpAndSettle();
      final notice=find.text('Attendance response available');
      await tester.scrollUntilVisible(notice,200,scrollable:find.byType(Scrollable).first);
      await tester.pumpAndSettle();await tester.tap(notice.hitTestable());await tester.pumpAndSettle();
      expect(tester.widget<CalendarEventDetailScreen>(find.byType(CalendarEventDetailScreen)).eventId,eventId);
      expect(paths,contains('/calendar/events/$eventId'));
      expect(paths.indexOf('/notifications/event-notice/read'),lessThan(paths.indexOf('/calendar/events/$eventId')));
      expect(paths, isNot(contains('/calendar/events')));
      expect(find.text('Authorized exact ceremony'),denied?findsNothing:findsOneWidget);
      if(denied) {expect(find.textContaining('Event unavailable or access denied.'),findsOneWidget);}
      expect(find.textContaining('Private server denial detail'),findsNothing);
    });
  }
  testWidgets('Mocked inbox forwards authenticated broadcast locator to fresh detail request', (tester) async {
    const broadcastId = 'b273ab63-11f7-45da-bd31-dcdeef9d8e34';
    final paths = <String>[];
    final service = GenealogyApiService(client: MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/notifications/preferences') {
        return jsonResponse({'inAppEnabled':true,'workflowEnabled':true,'chatEnabled':true,'familyEventsEnabled':true});
      }
      if (request.url.path == '/notifications') {
        return jsonResponse({'items':[{'id':'notice-1','message':'Exact official notice is available',
          'destination':'/broadcasts','broadcastId':broadcastId,'createdAt':'2026-10-13T00:00:00Z','readAt':null}], 'nextCursor':null});
      }
      if (request.url.path == '/notifications/notice-1/read') { return jsonResponse({'id':'notice-1'}); }
      if (request.url.path == '/notifications/broadcasts') { return jsonResponse([]); }
      if (request.url.path == '/notifications/broadcasts/$broadcastId') {
        return jsonResponse({'id':broadcastId,'title':'Exact official title','body':'Authorized exact notice body',
          'createdAt':'2026-10-13T00:00:00Z'});
      }
      return jsonResponse({'message':'Unexpected request'},404);
    }))..setAuthToken('inbox-session');
    addTearDown(service.dispose);
    addTearDown(() async { await tester.pumpWidget(const SizedBox.shrink()); await tester.pump(); });
    await tester.pumpWidget(MaterialApp(home: NotificationInboxScreen(apiService:service)));
    await tester.pumpAndSettle();
    final notice = find.text('Exact official notice is available');
    await tester.scrollUntilVisible(notice, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(notice.hitTestable(), findsOneWidget);
    await tester.tap(notice.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<OfficialNoticesScreen>(find.byType(OfficialNoticesScreen)).initialNoticeId, broadcastId);
    expect(paths, contains('/notifications/broadcasts/$broadcastId'));
    expect(find.text('Authorized exact notice body'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Mocked bell page opens official notices independently of inbox preferences', (tester) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    final paths = <String>[];
    final service = GenealogyApiService(client: MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/genealogy/search') { return jsonResponse({'items':[], 'total':0,'page':1,'limit':20}); }
      if (request.url.path == '/notifications/broadcasts') { return jsonResponse([]); }
      return jsonResponse({'message':'Unexpected request'},404);
    }))..setAuthToken('drawer-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: PersonSearchScreen(apiService:service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('notification-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Official notices'));
    await tester.pumpAndSettle();
    expect(find.byType(OfficialNoticesScreen), findsOneWidget);
    expect(paths, ['/genealogy/search', '/chat/conversations', '/notifications', '/profile/me', '/capabilities', '/life/birthdays/upcoming', '/calendar/events', '/change-requests/to-confirm', '/genealogy/link-requests', '/chat/newly-joined', '/notifications', '/notifications/broadcasts']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('A visitor has no bell and no official notices', (tester) async {
    final service = GenealogyApiService(client: MockClient((request) async => jsonResponse({'items':[], 'total':0,'page':1,'limit':20})));
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: PersonSearchScreen(apiService:service)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications'), findsNothing);
    expect(find.text('Official notices'), findsNothing);
  });

  testWidgets('Mocked official inbox notice opens authorized notice destination after read', (tester) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    final paths = <String>[];
    final service = GenealogyApiService(client: MockClient((request) async {
      paths.add(request.url.path);
      expect(request.headers['Authorization'], 'Bearer inbox-session');
      if (request.url.path == '/notifications/preferences') {
        return jsonResponse({'inAppEnabled':true,'workflowEnabled':true,'chatEnabled':true,'familyEventsEnabled':true});
      }
      if (request.url.path == '/notifications') {
        return jsonResponse({'items':[{'id':'notice-1','message':'Official notice is available',
          'destination':'/broadcasts','createdAt':'2026-10-13T00:00:00Z','readAt':null}], 'nextCursor':null});
      }
      if (request.url.path == '/notifications/notice-1/read') { return jsonResponse({'id':'notice-1'}); }
      if (request.url.path == '/notifications/broadcasts') { return jsonResponse([]); }
      return jsonResponse({'message':'Unexpected request'},404);
    }))..setAuthToken('inbox-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: NotificationInboxScreen(apiService:service)));
    await tester.pumpAndSettle();
    final notice = find.text('Official notice is available');
    await tester.scrollUntilVisible(notice, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(notice.hitTestable(), findsOneWidget);
    await tester.tap(notice.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(OfficialNoticesScreen), findsOneWidget);
    expect(paths.indexOf('/notifications/notice-1/read'), lessThan(paths.indexOf('/notifications/broadcasts')));
    expect(find.textContaining('No official notices available'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Mocked inbox workflow opens own proposals after marking the notice read', (tester) async {
    var readRequests = 0;
    final inboxToken = 'fixture.${base64Url.encode(utf8.encode(jsonEncode({'sub':'inbox-owner'})))}.fixture';
    final service = GenealogyApiService(client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer $inboxToken');
      if (request.url.path == '/notifications/preferences') {
        return jsonResponse({'inAppEnabled':true,'workflowEnabled':true,'chatEnabled':true,'familyEventsEnabled':true});
      }
      if (request.url.path == '/notifications') {
        return jsonResponse({'items':[{'id':'notice-1','category':'WORKFLOW','action':'CHANGE_REQUEST_APPROVED_AND_MERGED',
          'message':'A change request has an update','destination':'/change-requests','createdAt':'2026-09-24T00:00:00Z','readAt':null}],
          'nextCursor':null,'unreadCount':1});
      }
      if (request.url.path == '/notifications/notice-1/read') {
        readRequests++;
        return jsonResponse({'id':'notice-1','readAt':'2026-09-24T00:01:00Z'});
      }
      if (request.url.path == '/change-requests') return jsonResponse([]);
      return jsonResponse({'message':'Unexpected request'},404);
    }))..setAuthToken(inboxToken);
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: NotificationInboxScreen(apiService:service)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A change request has an update'));
    await tester.pumpAndSettle();
    expect(readRequests,1);
    expect(find.byType(MyChangeRequestsScreen),findsOneWidget);
    expect(find.text('Additions and changes'),findsOneWidget);
  });

  testWidgets('Mocked follow manager saves an authorized branch choice and removes it', (tester) async {
    const branchId='ba7349c0-9394-4c41-983d-e03bdbf809a1';
    Map<String,dynamic>? saved;
    final service=GenealogyApiService(client:MockClient((request) async {
      expect(request.headers['Authorization'],'Bearer follows-session');
      if(request.url.path=='/genealogy/branches')return jsonResponse([{'id':branchId,'nameNepali':'काल्पनिक शाखा','code':'TEST'}]);
      if(request.url.path=='/notifications/follows'){
        if(request.method=='POST'){
          saved={'id':'follow-1','targetType':'BRANCH','branchId':branchId,'generation':null,
            'relationshipGroup':null,'personId':null};
          return jsonResponse(saved!);
        }
        return jsonResponse(saved==null?[]:[saved]);
      }
      if(request.method=='DELETE'&&request.url.path=='/notifications/follows/follow-1'){
        saved=null;return jsonResponse({'removed':true});
      }
      return jsonResponse({'message':'Unexpected request'},404);
    }))..setAuthToken('follows-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:FollowManagerScreen(apiService:service)));
    await tester.pumpAndSettle();
    final branch=find.widgetWithText(FilterChip,'काल्पनिक शाखा');
    expect(tester.widget<FilterChip>(branch).selected,isFalse);
    await tester.ensureVisible(branch);await tester.pumpAndSettle();
    await tester.tap(branch);await tester.pumpAndSettle();
    expect(saved?['branchId'],branchId);
    expect(tester.widget<FilterChip>(branch).selected,isTrue);
    final unfollow=find.byKey(const ValueKey('unfollow-follow-1'));
    await tester.scrollUntilVisible(unfollow,200,scrollable:find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(unfollow);await tester.pumpAndSettle();
    expect(saved,isNull);
  });
}
