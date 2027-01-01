import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/comment_cases_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'native_session_test.dart' show MemorySessionStore;

Future<void> _openPostMenu(
  WidgetTester tester,
  String postId,
  String itemLabel,
) async {
  await tester.tap(find.byKey(ValueKey('post-menu-$postId')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(itemLabel));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Unverified membership hides feed actions and offers retry',
      (tester) async {
    var verified = false;
    final service = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((_) async => verified
          ? http.Response('[]', 200)
          : http.Response(
              '{"message":"Verified community membership is required"}', 403)),
    );
    service.setAuthToken('member-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService: service)));
    await tester.pumpAndSettle();
    expect(find.textContaining('must verify your membership'), findsOneWidget);
    expect(find.textContaining('Exception:'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('Moderation'), findsNothing);

    verified = true;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No posts yet'), findsOneWidget);
    expect(find.byTooltip('Write'), findsOneWidget);
  });

  for (final (role, shown) in [
    ('VERIFIED_FAMILY_MEMBER', false),
    ('COMMUNITY_MODERATOR', true),
  ]) {
    testWidgets('Moderation filter for $role: $shown', (tester) async {
      final service = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((request) async => http.Response(
            request.url.path.endsWith('/profile/me')
                ? '{"id":"fictional-member","roles":["$role"]}'
                : request.url.path.endsWith('/capabilities')
                    ? '{}'
                    : '[]',
            200)),
      );
      service.setAuthToken('member-session');
      addTearDown(service.dispose);
      await tester
          .pumpWidget(MaterialApp(home: CommunityScreen(apiService: service)));
      await tester.pumpAndSettle();
      expect(find.text('Feed'), shown ? findsOneWidget : findsNothing);
      expect(find.text('Moderation'), shown ? findsOneWidget : findsNothing);
    });
  }

  for (final serverOn in [true, false]) {
    testWidgets('Reels chip follows the server capability, not a build define (server ${serverOn ? 'on' : 'off'})',
        (tester) async {
      final paths = <String>[];
      final service = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/capabilities') {
            return http.Response(jsonEncode({'communityReels': serverOn, 'chatCalls': false}), 200);
          }
          return http.Response('[]', 200);
        }),
      );
      service.setAuthToken('community-session');
      addTearDown(service.dispose);
      await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService: service)));
      await tester.pumpAndSettle();
      expect(paths, contains('/capabilities'));
      expect(find.text('Reels'), serverOn ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('A failed capability lookup hides Reels and is retried next time', (tester) async {
    var lookups = 0;
    final service = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          lookups++;
          return lookups == 1
              ? http.Response('{"message":"Temporary failure"}', 503)
              : http.Response(jsonEncode({'communityReels': true, 'chatCalls': false}), 200);
        }
        return http.Response('[]', 200);
      }),
    );
    service.setAuthToken('community-session');
    addTearDown(service.dispose);
    expect((await service.capabilities()).communityReels, isFalse);
    expect((await service.capabilities()).communityReels, isTrue);
    expect((await service.capabilities()).communityReels, isTrue);
    expect(lookups, 2);
  });

  testWidgets('Disabled Reels is distinct from an empty admitted feed',
      (tester) async {
    var enabled = false;
    final service = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          return http.Response(jsonEncode({'communityReels': enabled, 'chatCalls': false}), 200);
        }
        expect(request.url.path, endsWith('/community/reels'));
        return enabled
            ? http.Response('[]', 200)
            : http.Response('{"message":"Reels unavailable"}', 404);
      }),
    );
    service.setAuthToken('reels-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(
      home: CommunityScreen(apiService: service, reelsOnly: true),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('currently turned off'), findsOneWidget);
    expect(find.text('Our community'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);

    enabled = true;
    await tester.tap(find.text('Retry reels'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No family reels to show yet'), findsOneWidget);
    expect(find.byTooltip('Upload reel'), findsOneWidget);
  });

  testWidgets('Replies carry the selected parent and cancellation restores a top-level comment', (tester) async {
    tester.view.physicalSize = const Size(1200,1800); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    Map<String,dynamic>? submitted;
    final rows = <Map<String,dynamic>>[{'id':'parent-id','content':'Fictional parent'}];
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      if (request.url.path.endsWith('/comments/browse')) {
        return http.Response(jsonEncode({'items':rows.map((c)=>{...c,if(c['parentCommentId']!=null)'parentContent':'Fictional parent'}).toList(),'nextBefore':null}),200);
      }
      if (request.url.path.endsWith('/comments')) {
        if (request.method == 'POST') {
          submitted = jsonDecode(request.body) as Map<String,dynamic>;
          rows.add({'id':'reply-id',...submitted!});
          return http.Response('{}',201);
        }
        return http.Response(jsonEncode(rows),200);
      }
      if(request.url.path=='/profile/me')return http.Response('{"roles":["COMMUNITY_MODERATOR"]}',200);
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional discussion','content':'Fictional body',
        'moderationStatus':'PUBLISHED','isLiked':false,'likesCount':0,'commentsCount':1,'canModerate':false,'canDelete':false}]),200);
    }));
    service.setAuthToken('reply-session'); addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService:service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-comments-post-id'))); await tester.pumpAndSettle();
    expect(find.text('Older comments'), findsNothing);
    expect(find.text('Latest comments'), findsNothing);
    await tester.tap(find.text('Reply')); await tester.pumpAndSettle();
    expect(find.text('Replying to: Fictional parent'),findsOneWidget);
    await tester.enterText(find.byType(TextField),'Fictional child'); await tester.pump();
    await tester.tap(find.byTooltip('Send comment')); await tester.pumpAndSettle();
    expect(submitted?['content'], 'Fictional child');
    expect(submitted?['parentCommentId'], 'parent-id');
    expect(submitted?['clientCommentId'], isA<String>());
    expect(find.text('Reply to: Fictional parent'),findsOneWidget);
    await tester.tap(find.text('Reply').first); await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel reply')); await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'Top-level comment'); await tester.pump();
    await tester.tap(find.byTooltip('Send comment')); await tester.pumpAndSettle();
    expect(submitted?['content'], 'Top-level comment');
    expect(submitted?.containsKey('parentCommentId'), isFalse);
    expect(submitted?['clientCommentId'], isA<String>());
  });
  testWidgets('Comment pages append older records and reset to latest with parent context', (tester) async {
    tester.view.physicalSize = const Size(1200,1800); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <String>[];
    final service = GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request) async {
      if(request.url.path.endsWith('/comments/browse')) {
        requests.add(request.url.query);
        final older=request.url.queryParameters['before']=='cursor-id';
        return http.Response(jsonEncode({'items':older?[{'id':'old-id','content':'Older parent'}]:[{'id':'new-id','content':'New reply','parentCommentId':'old-id','parentContent':'Older parent'}],'nextBefore':older?null:'cursor-id'}),200);
      }
      return http.Response(jsonEncode([{'id':'post-id','title':'Page fixture','content':'Fictional body','moderationStatus':'PUBLISHED','isLiked':false,'likesCount':0,'commentsCount':2,'canModerate':false,'canDelete':false}]),200);
    }));
    service.setAuthToken('page-session'); addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-comments-post-id'))); await tester.pumpAndSettle();
    expect(find.text('Reply to: Older parent'),findsOneWidget);
    expect(find.text('Latest comments'), findsNothing);
    await tester.tap(find.text('Older comments')); await tester.pumpAndSettle();
    expect(requests.last,'before=cursor-id'); expect(find.text('Older parent'),findsOneWidget);
    expect(find.text('Older comments'), findsNothing);
    await tester.tap(find.text('Latest comments')); await tester.pumpAndSettle();
    expect(requests.last,''); expect(find.text('Older parent'),findsNothing);
    expect(find.text('Latest comments'), findsNothing);
  });
  testWidgets('Removing somebody else\'s comment requires a reason and reloads retained child with unavailable parent', (tester) async {
    tester.view.physicalSize = const Size(1200,1800); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    var removed=false; Map<String,dynamic>? submitted;
    final service=GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request) async {
      if(request.method=='DELETE') {expect(request.url.path.endsWith('/comments/parent-id'),isTrue); submitted=jsonDecode(request.body) as Map<String,dynamic>;removed=true;return http.Response('{}',200);}
      if(request.url.path.endsWith('/comments/browse')) { return http.Response(jsonEncode({'items':[
        if(!removed){'id':'parent-id','content':'Fictional removal parent','canRemove':true},
        {'id':'child-id','content':'Fictional child remains','parentCommentId':'parent-id','parentContent':removed?null:'Fictional removal parent','canRemove':false},
      ],'nextBefore':null}),200); }
      return http.Response(jsonEncode([{'id':'post-id','title':'Removal fixture','content':'Fictional body','moderationStatus':'PUBLISHED','isLiked':false,'likesCount':0,'commentsCount':removed?1:2,'canModerate':false,'canDelete':false}]),200);
    }));
    service.setAuthToken('removal-session');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service)));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-comments-post-id')));await tester.pumpAndSettle();
    expect(find.byTooltip('Remove comment'),findsOneWidget);
    await tester.tap(find.byTooltip('Remove comment'));await tester.pumpAndSettle();
    final confirm=find.byKey(const Key('comment-remove-confirm'));
    expect(tester.widget<FilledButton>(confirm).onPressed,isNull);
    expect(find.text('Write at least 5 letters.'),findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField,'Why remove it?'),'Remove incorrect fictional comment');await tester.pump();
    await tester.tap(confirm);await tester.pumpAndSettle();
    expect(submitted,{'reason':'Remove incorrect fictional comment'});
    expect(find.text('Fictional removal parent'),findsNothing);expect(find.text('Fictional child remains'),findsOneWidget);
    expect(find.text('Reply to: Parent comment unavailable'),findsOneWidget);
  });
  testWidgets('Independent comment case review carries exact sequence and required notes', (tester) async {
    tester.view.physicalSize=const Size(1200,1800);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    Map<String,dynamic>? submitted;var status='OPEN';
    final service=GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request) async {
      if(request.method=='POST'){
        expect(request.url.path.endsWith('/9007199254740993/review'),isTrue);submitted=jsonDecode(request.body) as Map<String,dynamic>;status='KEPT';return http.Response('{}',201);
      }
      return http.Response(jsonEncode({'items':[{'sequence':'9007199254740993','commentId':'comment-id','content':'Fictional reported comment','category':'OTHER','reason':'Fictional report reason','status':status,'removed':false,'reviewNotes':status=='KEPT'?'Independent review notes':null}],'nextBefore':null}),200);
    }));
    service.setAuthToken('case-session');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommentCasesScreen(api:service,postId:'post-id')));await tester.pumpAndSettle();
    await tester.tap(find.text('Keep comment'));await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton,'Send review')).onPressed,isNull);
    await tester.enterText(find.byType(TextField),'Independent review notes');await tester.pump();
    await tester.tap(find.text('Send review'));await tester.pumpAndSettle();
    expect(submitted,{'decision':'KEEP','notes':'Independent review notes'});expect(find.text('Kept · Independent review notes'),findsOneWidget);
  });
  testWidgets('Restoration submits the viewed comment version and required reason', (tester) async {
    tester.view.physicalSize=const Size(1200,1800);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    var restored=false;Map<String,dynamic>? submitted;
    final service=GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request) async {
      if(request.method=='POST'){
        expect(request.url.path.endsWith('/comments/comment-id/restore'),isTrue);submitted=jsonDecode(request.body) as Map<String,dynamic>;restored=true;return http.Response('{}',201);
      }
      return http.Response(jsonEncode({'items':[{'sequence':'9007199254740993','commentId':'comment-id','content':'Fictional retained comment','category':'OTHER','reason':'Historical concern','status':'REMOVED','removed':!restored,'canRestore':!restored,'moderationVersion':restored?3:2,'removalKind':restored?null:'CASE'}],'nextBefore':null}),200);
    }));
    service.setAuthToken('restore-session');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommentCasesScreen(api:service,postId:'post-id')));await tester.pumpAndSettle();
    await tester.tap(find.text('Restore comment'));await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton,'Restore comment')).onPressed,isNull);
    await tester.enterText(find.byType(TextField),'Correct removal after independent review');await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton,'Restore comment'));await tester.pumpAndSettle();
    expect(submitted,{'version':2,'reason':'Correct removal after independent review'});
    expect(find.widgetWithText(OutlinedButton,'Restore comment'),findsNothing);expect(find.text('Fictional retained comment'),findsOneWidget);
  });
  testWidgets('Mocked community HTTP flow submits session-bound content and reloads reaction state', (tester) async {
    var liked = false;
    Map<String, dynamic>? submitted;
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer community-session');
      if (request.method == 'POST') {
        submitted = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"id":"new-post","moderationStatus":"PENDING"}', 201);
      }
      if (request.method == 'PUT') { liked = (jsonDecode(request.body) as Map)['liked'] as bool; return http.Response('{}', 200); }
      if(request.url.path=='/profile/me')return http.Response('{"roles":["COMMUNITY_MODERATOR"]}',200);
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional discussion','content':'A fictional message',
        'moderationStatus':'PUBLISHED','isLiked':liked,'likesCount':liked ? 1 : 0,'commentsCount':0,'canModerate':false,'canDelete':false}]), 200);
    }));
    service.setAuthToken('community-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-like-post-id')));await tester.pumpAndSettle();
    expect(find.text('Liked · 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('post-liked-post-id')), findsOneWidget);
    await tester.tap(find.byTooltip('Write'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-write-post')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Fictional body');
    await tester.ensureVisible(find.text('Post'));
    await tester.tap(find.text('Post'));await tester.pumpAndSettle();
    expect(submitted?['title'], 'Fictional body');
    expect(submitted?['content'], 'Fictional body');
    expect(submitted?['category'], 'DISCUSSION');
    expect(submitted?['clientPostId'], isA<String>());
    expect(submitted!.containsKey('authorUserId'), isFalse);
    expect(find.text('Sent for review. It will appear once approved.'), findsOneWidget);
  });
  testWidgets('Author edits carry the viewed version and reason; history retains both snapshots', (tester) async {
    Map<String,dynamic>? edited;
    var content = 'Original fictional message';
    var status = 'PUBLISHED';
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer revision-session');
      if (request.method == 'PUT') {
        edited = jsonDecode(request.body) as Map<String,dynamic>;
        content = edited!['content'] as String; status = 'PENDING';
        return http.Response('{"moderationStatus":"PENDING"}',200);
      }
      if (request.url.path.endsWith('/revisions')) {
        return http.Response(jsonEncode([
          {'version':3,'title':'Fictional discussion','content':content,'category':'DISCUSSION','reason':'Correct gathering details','createdAt':'2026-10-04T00:00:00Z'},
          {'version':1,'title':'Fictional discussion','content':'Original fictional message','category':'DISCUSSION','reason':'Initial submission','createdAt':'2026-10-03T00:00:00Z'},
        ]),200);
      }
      if(request.url.path=='/profile/me')return http.Response('{"roles":["COMMUNITY_MODERATOR"]}',200);
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional discussion','content':content,'category':'DISCUSSION','version':2,
        'moderationStatus':status,'isLiked':false,'likesCount':0,'commentsCount':0,'canModerate':false,'canDelete':false,'canEdit':true,'canViewRevisions':true}]),200);
    }));
    service.setAuthToken('revision-session');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service)));await tester.pumpAndSettle();
    await _openPostMenu(tester, 'post-id', 'Edit');
    expect(find.text('Original fictional message'),findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0),'Updated fictional message');
    await tester.enterText(find.byType(TextFormField).at(1),'Correct gathering details');
    await tester.ensureVisible(find.text('Send for review'));
    await tester.tap(find.text('Send for review'));await tester.pumpAndSettle();
    expect(edited,{'title':'Fictional discussion','content':'Updated fictional message','category':'DISCUSSION','version':2,'reason':'Correct gathering details'});
    expect(find.text('Waiting for review'),findsOneWidget);
    expect(find.text('PENDING'),findsNothing);
    expect(find.byKey(const ValueKey('post-like-post-id')),findsNothing);
    await _openPostMenu(tester, 'post-id', 'Revision history');
    expect(find.text('Original fictional message'),findsOneWidget);expect(find.text('Updated fictional message'),findsOneWidget);
    expect(find.text('Reason: Correct gathering details'),findsOneWidget);
  });

  testWidgets('Private moderation history renders resolved appeal outcomes', (tester) async {
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer history-session');
      if (request.url.path.endsWith('/moderation-history')) {
        return http.Response(jsonEncode({'items':[{'version':2,'decision':'REJECTED','notes':'Fictional review reason','createdAt':'2026-10-05T00:00:00Z','appeal':{'status':'RESOLVED','reason':'Fictional appeal explanation','createdAt':'2026-10-05T01:00:00Z','resolvedAt':'2026-10-05T02:00:00Z'}}],'nextBeforeVersion':null}),200);
      }
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional history','content':'Fictional content','moderationStatus':'PENDING','canViewRevisions':true}]),200);
    }));
    service.setAuthToken('history-session');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service)));await tester.pumpAndSettle();
    await _openPostMenu(tester, 'post-id', 'Moderation history');
    expect(find.text('Fictional review reason'),findsOneWidget);
    expect(find.text('Appeal: Reviewed'),findsOneWidget);
    expect(find.text('Fictional appeal explanation'),findsOneWidget);
    expect(find.textContaining('2026-10-05T'),findsNothing);expect(find.textContaining('REJECTED'),findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Older decisions')).onPressed,isNull);
  });

  testWidgets('Image upload retry preserves its file, request ID and viewed version', (tester) async {
    const channel=MethodChannel('kashyap/chat_attachments');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,(call) async => call.method=='pickPhotos'?['one']:{'mimeType':'image/png','dataBase64':'aW1hZ2U='});
    addTearDown(()=>TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,null));
    final bodies=<Map>[];
    final service=GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request) async {
      if(request.method=='POST'){
        bodies.add(jsonDecode(request.body) as Map);return http.Response(bodies.length==1?'{}':'{"assetId":"fictional"}',bodies.length==1?500:201);
      }
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional image','content':'Fictional content','moderationStatus':'PENDING','version':4,'canEdit':true}]),200);
    }));
    service.setAuthToken('header.${base64Url.encode(utf8.encode('{"sub":"image-owner"}'))}.signature');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service)));await tester.pumpAndSettle();
    await _openPostMenu(tester, 'post-id', 'Add photo');
    await tester.tap(find.text('Choose photos'));await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'Fictional image reason');await tester.pump();
    await tester.tap(find.text('Submit image for review'));await tester.pumpAndSettle();
    expect(bodies,hasLength(1));expect(find.textContaining('Something went wrong on our side.'),findsOneWidget);
    await tester.tap(find.text('Retry image upload'));await tester.pumpAndSettle();
    expect(bodies.length,2);expect(bodies[1],bodies[0]);expect(bodies[0]['version'],4);expect(bodies[0]['dataBase64'],'aW1hZ2U=');
  });

  testWidgets('Locality sharing carries explicit consent and the viewed version without a phone payload', (tester) async {
    Map? submitted;
    final service=GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request) async {
      if(request.method=='PUT'){submitted=jsonDecode(request.body) as Map;return http.Response('{"version":6,"moderationStatus":"PENDING"}',200);}
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional sharing','content':'Fictional content','moderationStatus':'PUBLISHED','version':5,'canEdit':true,'locality':{'district':'','municipality':''},'sharing':{'localityVisibility':'PRIVATE','contactVisibility':'PRIVATE','contactConsent':false}}]),200);
    }));
    service.setAuthToken('header.${base64Url.encode(utf8.encode('{"sub":"sharing-owner"}'))}.signature');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service)));await tester.pumpAndSettle();
    await _openPostMenu(tester, 'post-id', 'Location/contact sharing');
    expect(tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).every((tile)=>!tile.value),isTrue);
    await tester.enterText(find.byType(TextField).at(0),'Kaski');await tester.enterText(find.byType(TextField).at(1),'Pokhara');
    await tester.tap(find.text('Share approximate locality with verified post readers'));await tester.pump();
    await tester.enterText(find.byType(TextField).at(2),'Share approximate locality');await tester.pump();
    await tester.ensureVisible(find.text('Save sharing'));await tester.pumpAndSettle();await tester.tap(find.text('Save sharing'));await tester.pumpAndSettle();
    expect(submitted,{'version':5,'reason':'Share approximate locality','locality':{'district':'Kaski','municipality':'Pokhara'},'localityVisibility':'VERIFIED_COMMUNITY','contactVisibility':'PRIVATE','contactConsent':false});
    expect(submitted!.containsKey('phoneNumber'),isFalse);
    expect(find.text('Sent for review. It will appear once approved.'), findsOneWidget);
  });

  testWidgets('Moderator sees private report evidence and escalation sends viewed version', (tester) async {
    Map<String,dynamic>? submitted;
    var escalated=false;
    final service=GenealogyApiService(sessionStore:MemorySessionStore(),client:MockClient((request)async{
      if(request.method=='POST'){submitted=jsonDecode(request.body) as Map<String,dynamic>;escalated=true;return http.Response('{}',201);}
      if(request.url.path.endsWith('/reports')){return http.Response(jsonEncode({'version':7,'reports':{'items':[{'sequence':'9007199254740993','reason':'Fictional private report concern','status':'OPEN','reportedVersion':5,'createdAt':'2026-10-06T00:00:00Z'}],'nextBefore':null},'escalations':{'items':[],'nextBefore':null}}),200);}
      return http.Response(jsonEncode([{'id':'post-id','title':'Fictional case','content':'Fictional content','moderationStatus':'PENDING','version':7,'canViewReports':true,'canEscalate':!escalated,'canModerate':!escalated,'escalated':escalated}]),200);
    }));
    service.setAuthToken('case-session');addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home:CommunityScreen(apiService:service)));await tester.pumpAndSettle();
    await _openPostMenu(tester, 'post-id', 'Report evidence');
    expect(find.text('Fictional private report concern'),findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Older reports')).onPressed,isNull);
    await tester.pageBack();await tester.pumpAndSettle();
    await _openPostMenu(tester, 'post-id', 'Escalate to central');
    await tester.enterText(find.byType(TextField),'Fictional central review request');await tester.pump();
    await tester.tap(find.text('Submit escalation'));await tester.pumpAndSettle();
    expect(submitted,{'version':7,'reason':'Fictional central review request'});
    expect(find.text('Escalated: awaiting independent central review.'),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('post-menu-post-id')));await tester.pumpAndSettle();
    expect(find.text('Review'),findsNothing);
  });

  testWidgets('Owner sees PROCESSING and FAILED reel states without play button while READY is playable',
      (tester) async {
    final service = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          return http.Response(jsonEncode({'communityReels': true, 'chatCalls': false}), 200);
        }
        return http.Response(jsonEncode([
          {
            'id': 'reel-processing',
            'title': 'Processing reel',
            'content': 'Processing reel',
            'moderationStatus': 'PENDING',
            'isLiked': false,
            'likesCount': 0,
            'commentsCount': 0,
            'reel': {'status': 'PROCESSING'},
          },
          {
            'id': 'reel-failed',
            'title': 'Failed reel',
            'content': 'Failed reel',
            'moderationStatus': 'PENDING',
            'isLiked': false,
            'likesCount': 0,
            'commentsCount': 0,
            'reel': {'status': 'FAILED', 'errorCode': 'REEL_TRANSCODE_FAILED'},
          },
          {
            'id': 'reel-ready',
            'title': 'Ready reel',
            'content': 'Ready reel',
            'moderationStatus': 'PUBLISHED',
            'isLiked': false,
            'likesCount': 0,
            'commentsCount': 0,
            'reel': {'status': 'READY', 'durationSeconds': 24},
          },
        ]), 200);
      }),
    );
    service.setAuthToken('reels-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(
      home: CommunityScreen(apiService: service, reelsOnly: true),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Processing'), findsOneWidget);
    expect(find.text('Processing failed'),
        findsOneWidget);
    expect(find.text('Play reel · 24 s'), findsOneWidget);
  });

  testWidgets('A new post needs only words and a photo, and a failed photo can be sent again', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    const channel = MethodChannel('kashyap/chat_attachments');
    const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWpBAAAAAABJRU5ErkJggg==';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async => switch (call.method) {'pickPhotos' => ['one'], 'readPhoto' => {'mimeType': 'image/png', 'dataBase64': png}, _ => null});
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    const text = 'We are all gathering at the old house this Saturday for lunch and tea, please come early';
    Map<String, dynamic>? posted;
    final uploads = <Map>[];
    var posts = 0;
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      if (request.url.path.endsWith('/capabilities')) return http.Response('{}', 200);
      if (request.url.path.endsWith('/media')) {
        uploads.add(jsonDecode(request.body) as Map);
        return uploads.length == 1 ? http.Response('{}', 500) : http.Response('{"assetId":"asset-1","version":2}', 201);
      }
      if (request.method == 'POST') {
        posts++;
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"id":"new-post","version":1,"moderationStatus":"PUBLISHED"}', 201);
      }
      if (posted == null) return http.Response('[]', 200);
      return http.Response(jsonEncode([{'id': 'new-post', ...posted!, 'version': 1, 'moderationStatus': 'PUBLISHED',
        'canEdit': true, 'media': uploads.length > 1 ? {'assetId': 'asset-1'} : null}]), 200);
    }));
    service.setAuthToken('header.${base64Url.encode(utf8.encode('{"sub":"post-owner"}'))}.signature');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Write'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-write-post')));
    await tester.pumpAndSettle();
    expect(find.text('Share with your family'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    await tester.enterText(find.byType(TextFormField), text);
    await tester.tap(find.text('Add photos')); await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-post-preview')), findsOneWidget);
    await tester.tap(find.text('Post')); await tester.pumpAndSettle();
    expect(posted!['title'], 'We are all gathering at the old house this Saturday for');
    expect(posted!.containsKey('photo'), isFalse);
    expect(find.textContaining('the photo was not sent'), findsOneWidget);
    // The words are shown by the post itself, and never repeated as a title.
    expect(find.text(posted!['title'] as String), findsNothing);
    await tester.tap(find.text('Try again')); await tester.pumpAndSettle();
    expect(posts, 1);
    expect(uploads, hasLength(2));
    expect(uploads[1], uploads[0]);
    expect(uploads[0]['version'], 1);
    expect(find.textContaining('the photo was not sent'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('post-photo-new-post'))); await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('A post that could not be sent is kept and sent once on Try again', (tester) async {
    Map<String, dynamic>? posted;
    var fail = true;
    var posts = 0;
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      if (request.url.path.endsWith('/capabilities')) return http.Response('{}', 200);
      if (request.method == 'POST') {
        posts++;
        if (fail) return http.Response('{}', 500);
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"id":"new-post","version":1,"moderationStatus":"PUBLISHED"}', 201);
      }
      return http.Response('[]', 200);
    }));
    service.setAuthToken('community-session');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Write'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-write-post')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Kept words');
    await tester.tap(find.text('Post')); await tester.pumpAndSettle();
    expect(find.text('Kept words'), findsOneWidget);
    expect(find.textContaining('Your post was not sent.'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Try again')); await tester.pumpAndSettle();
    expect(posts, 2);
    expect(posted!['content'], 'Kept words');
    expect(find.textContaining('Your post was not sent.'), findsNothing);
  });

  testWidgets('My own comment has no report button and the list has no counting line', (tester) async {
    final service = GenealogyApiService(sessionStore: MemorySessionStore(), client: MockClient((request) async {
      return http.Response(jsonEncode({'items': [
        {'id': 'mine', 'authorUserId': 'me', 'content': 'My words'},
        {'id': 'theirs', 'authorUserId': 'other', 'content': 'Their words'},
      ], 'nextBefore': null}), 200);
    }));
    service.setAuthToken('header.${base64Url.encode(utf8.encode('{"sub":"me"}'))}.signature');
    addTearDown(service.dispose);
    await tester.pumpWidget(MaterialApp(home: CommunityCommentsScreen(api: service, post: const {'id': 'post-id'})));
    await tester.pumpAndSettle();
    expect(find.text('Their words'), findsOneWidget);
    expect(find.byTooltip('Report comment'), findsOneWidget);
    expect(find.textContaining('Newest comments first'), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('ne')]) {
    testWidgets(
        'Community screen renders cleanly at 360px with 1.5x text scale in ${locale.languageCode}',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((request) async {
          if (request.url.path == '/capabilities') {
            return http.Response(
                '{"communityReels":false,"chatCalls":false}', 200);
          }
          return http.Response(
            jsonEncode([
              {
                'id': 'p1',
                'authorName': 'Krishna Bahadur Adhikari Fictional',
                'title': 'Morning walk to the temple before the family arrives',
                'content':
                    'Does anyone have old photos from the Bhaktapur house? Please bring them on the second.',
                'createdAt': '2026-12-23T18:00:00Z',
                'moderationStatus': 'PUBLISHED',
                'isLiked': true,
                'likesCount': 24,
                'commentsCount': 6,
                'canEdit': true,
              },
              {
                'id': 'p2',
                'authorName': 'Sita Devi Adhikari Fictional',
                'title': 'Bringing fruit and sel roti for the gathering',
                'content': 'Looking forward to seeing everyone together.',
                'createdAt': '2026-12-22T18:00:00Z',
                'moderationStatus': 'PUBLISHED',
                'isLiked': false,
                'likesCount': 11,
                'commentsCount': 9,
              },
            ]),
            200,
          );
        }),
      );
      service.setAuthToken('community-session');
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: CommunityScreen(apiService: service),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
