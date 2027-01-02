// REPORTS-94 and 98. Fictional fixtures.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community/community_photo.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/open_reports.dart';
import 'package:kashyap_mobile/services/review_queue.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

GenealogyApiService apiFor({int status = 200, bool distant = true}) {
  final api = GenealogyApiService(sessionStore: MemorySessionStore(),
      client: MockClient((http.Request request) async {
    switch (request.url.path) {
      case '/capabilities':
        return jsonResponse({'familyDistantJoin': distant, 'familyCodeJoin': false});
      case '/me/open-reports':
        return jsonResponse({'total': 5, 'items': [
          for (final kind in ['COMMENT','POST','EVENT','EVENT_PHOTO','CHAT_MESSAGE'])
            {'kind': kind, 'id': kind, 'postId': 'post-1'}
        ]}, status);
      case '/distant-join/second-yes':
        return jsonResponse([
          {'id':'d1','familyId':'fam-1','targetPersonId':'p1','personNameEn':'Hari Test','inviterUserId':'other'},
          {'id':'foreign','familyId':'fam-2','targetPersonId':'p2','inviterUserId':'other'},
        ]);
      case '/claims/to-decide':
        return jsonResponse([]);
      case '/change-requests/to-decide':
        return jsonResponse([{'id':'r1','type':'EDIT_PERSON','status':'PENDING',
          'changes': [], 'warnings': [], 'otherReviewer': true}]);
      case '/community/posts/post-1/comment-reports':
        return jsonResponse({'items': []});
      case '/community/posts/post-1/reports':
        return jsonResponse({'version':1,'reports':{'items':[]},'escalations':{'items':[]}});
      default:
        return jsonResponse({'message':'Not found'},404);
    }
  }))..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({'sub':'me'})))}.s');
  addTearDown(api.dispose);
  return api;
}

/// A made-up server with one reported post.
class _Server {
  String status = 'PUBLISHED';
  String? only;
  int total = 1, listed = 1, version = 4, postReads = 0;
  bool refuse = false, decided = false;
  final writes = <String>[];

  GenealogyApiService api() {
    final api = GenealogyApiService(sessionStore: MemorySessionStore(),
        client: MockClient((http.Request request) async {
      final path = request.url.path;
      if (path == '/me/open-reports') {
        if (decided) return jsonResponse({'total':0,'items':[]});
        return jsonResponse({'total':total,'items':[
          for (var i = 0; i < listed; i++)
            {'kind': only ?? 'POST', 'id': only == null ? 'post-1' : 'item-$i',
              'postId': only == null ? 'post-1' : null,
              'reportedAt': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
              'reportCount': 2}
        ]});
      }
      if (path == '/claims/to-decide' || path == '/change-requests/to-decide') return jsonResponse([]);
      if (path == '/community/posts/post-1') {
        postReads++;
        return jsonResponse({'id':'post-1','title':'Made-up words of the reported post',
          'content':'Made-up words of the reported post','authorName':'Hari Test',
          'createdAt':'2027-01-01T10:00:00.000Z','moderationStatus':status,'reportsCount':2,
          'canModerate':true,'version':version,'photos':[{'assetId':'a1','mimeType':'image/png'}]});
      }
      if (path == '/community/posts/post-1/reports') {
        return jsonResponse({'version':version,'reports':{'items':[
          {'status':'OPEN','reason':'Made-up reason','reportedVersion':3,'createdAt':'2027-01-01T11:00:00.000Z'}
        ]},'escalations':{'items':[]}});
      }
      if (path == '/community/posts/post-1/moderate') {
        writes.add('$path ${request.body}');
        if (refuse) {
          refuse = false;
          version++;
          return jsonResponse({'message':'Post changed; reload before reviewing'}, 409);
        }
        decided = true;
        return jsonResponse({'success':true}, 201);
      }
      return jsonResponse({'message':'Not found'},404);
    }))..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({'sub':'me'})))}.s');
    addTearDown(api.dispose);
    return api;
  }
}

/// Scrolls the page in front until [target] is built and in view.
Future<void> reveal(WidgetTester tester, Finder target, {bool up = false}) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, up ? -120 : 120,
        scrollable: find.byWidgetPredicate((w) => w is Scrollable &&
            axisDirectionToAxis(w.axisDirection) == Axis.vertical).last);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target, findsOneWidget);
}

Future<void> press(WidgetTester tester, Finder target) async {
  await reveal(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> write(WidgetTester tester, String words) async {
  await reveal(tester, find.byType(TextField));
  await tester.enterText(find.byType(TextField), words);
  await tester.pumpAndSettle();
}

Future<void> show(WidgetTester tester, Widget child, String language, {bool scroll = true}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320,640);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: AppTheme.theme,
    locale: Locale(language), supportedLocales: const [Locale('en'),Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),child:child!),
    home: scroll ? Scaffold(body: SingleChildScrollView(child:child)) : child));
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['en','ne']) {
    final ne = language == 'ne';
    testWidgets('REPORTS-94 reported kinds and navigation at 320 text 2 ($language)', (tester) async {
      await show(tester, ReviewSection(api:apiFor(),familyId:'fam-1'),language);
      expect(find.text(ne?'रिपोर्ट गरिएका':'Reported'),findsOneWidget);
      expect(find.text(ne?'हेर्न बाँकी (७)':'To review (7)'),findsOneWidget);
      // One card for the three that the website decides, not a line each.
      expect(find.textContaining(ne?'एडमिन वेबसाइट':'admin website'),findsOneWidget);
      expect(find.text(ne
          ? 'अरू ३ वटाको निर्णय एडमिन वेबसाइटमा हुन्छ: कार्यक्रम, कार्यक्रमको फोटो, च्याटको सन्देश।'
          : '3 more are decided on the admin website: an event, a photo of an event, a chat message.'),findsOneWidget);
      await tester.ensureVisible(find.text(ne?'पोस्टमा गरिएको टिप्पणी':'A comment on a post'));
      await tester.tap(find.text(ne?'पोस्टमा गरिएको टिप्पणी':'A comment on a post'));
      await tester.pumpAndSettle();
      expect(find.text(ne?'रिपोर्ट गरिएका टिप्पणी':'Reported comments'),findsOneWidget);
      expect(tester.takeException(),isNull);
    });
    testWidgets('REPORTS-94 Home counts reports and distant confirmations ($language)', (tester) async {
      await show(tester,HomeToReviewCard(items:[ReviewItem.change({'id':'r1'})],
        reported:5,distantRelatives:1,onTap:(){}),language);
      expect(find.text(ne?'७ हेर्न बाँकी':'7 to review'),findsOneWidget);
      expect(tester.takeException(),isNull);
    });
    for (final status in [404,500]) {
      testWidgets('REPORTS-94 $status leaves other counts correct ($language)', (tester) async {
        await show(tester,ReviewSection(api:apiFor(status:status),familyId:'fam-1'),language);
        expect(find.text(ne?'रिपोर्ट गरिएका':'Reported'),findsNothing);
        expect(find.text(ne?'हेर्न बाँकी (२)':'To review (2)'),findsOneWidget);
        expect(tester.takeException(),isNull);
      });
    }
  }
  for (final language in ['en','ne']) {
    final ne = language == 'ne';
    testWidgets('REPORTS-98 rows say how long ago and how many ($language)', (tester) async {
      await show(tester, ReviewSection(api:_Server().api(),familyId:'fam-1'),language);
      final row = find.byKey(const Key('review-report-POST-post-1'));
      expect(find.descendant(of: row, matching: find.byType(RowArrow)), findsOneWidget);
      expect(find.descendant(of: row, matching: find.textContaining(ne?'२ रिपोर्ट':'2 reports')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.textContaining(ne?'अघि':'ago')), findsOneWidget);
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(),isNull);
    });

    for (final (status, hidden) in [('PUBLISHED', false), ('PENDING', true)]) {
      for (final keep in [true, false]) {
        testWidgets('REPORTS-98 decides a ${status.toLowerCase()} post from the list, ${keep ? 'keep' : 'hide'} ($language)', (tester) async {
          final server = _Server()..status = status;
          await show(tester, ReviewSection(api:server.api(),familyId:'fam-1'),language);
          await press(tester, find.byKey(const Key('review-report-POST-post-1')));
          // The post itself, above why it was reported.
          expect(find.text('Made-up words of the reported post'), findsOneWidget);
          expect(find.byType(CommunityPostPhotos), findsOneWidget);
          await reveal(tester, find.text('Made-up reason'));
          await press(tester, find.byKey(Key(keep ? 'post-review-keep' : 'post-review-hide')));
          final sentence = !keep
              ? (ne ? 'यो पोस्ट लुकाइन्छ।' : 'The post is hidden.')
              : hidden
                  ? (ne ? 'पोस्ट फेरि देख्न सक्नुहुन्छ' : 'see the post again')
                  : (ne ? 'पोस्ट जस्ताको तस्तै रहन्छ' : 'The post stays');
          expect(find.textContaining(sentence), findsOneWidget);
          expect(server.writes, isEmpty);
          await write(tester, 'Made-up note');
          await press(tester, find.byKey(const Key('post-review-send')));
          expect(server.writes, [
            '/community/posts/post-1/moderate ${jsonEncode({'decision': keep ? 'PUBLISHED' : 'REJECTED', 'notes': 'Made-up note', 'version': 4})}'
          ]);
          // Back on the list, read again, with what was decided.
          expect(find.byKey(const Key('review-report-POST-post-1')), findsNothing);
          final said = tester.widget<Text>(find.byKey(const Key('review-said'))).data;
          expect(said, keep
              ? (ne ? 'पोस्ट राखियो। रिपोर्ट बन्द भयो।' : 'The post stays. The reports are closed.')
              : (ne ? 'पोस्ट लुकाइयो। रिपोर्ट बन्द भयो।' : 'The post is hidden. The reports are closed.'));
          expect(tester.takeException(),isNull);
        });
      }
    }

    testWidgets('REPORTS-98 a refused decision is said and the post read again ($language)', (tester) async {
      final server = _Server()..refuse = true;
      await show(tester, ReviewSection(api:server.api(),familyId:'fam-1'),language);
      await press(tester, find.byKey(const Key('review-report-POST-post-1')));
      await press(tester, find.byKey(const Key('post-review-keep')));
      await write(tester, 'Made-up note');
      await press(tester, find.byKey(const Key('post-review-send')));
      await reveal(tester, find.byKey(const Key('post-review-refused')), up: true);
      expect(server.postReads, 2);
      // The next try is about the version the server has now.
      await press(tester, find.byKey(const Key('post-review-keep')));
      await write(tester, 'Made-up note');
      await press(tester, find.byKey(const Key('post-review-send')));
      expect(server.writes.last, contains('"version":5'));
      expect(tester.takeException(),isNull);
    });

    testWidgets('REPORTS-98 from the post\'s own menu the evidence page is as before ($language)', (tester) async {
      final server = _Server();
      await show(tester, CommunityReportEvidenceScreen(api: server.api(), post: const {'id':'post-1'}), language, scroll: false);
      expect(find.text(ne?'रिपोर्ट प्रमाण':'Report evidence'),findsOneWidget);
      expect(find.byKey(const Key('post-review-keep')),findsNothing);
      expect(server.postReads, 0);
    });

    testWidgets('REPORTS-98 Home and the list count the same past 50 and with only website items ($language)', (tester) async {
      final server = _Server()..only = 'CHAT_MESSAGE'..total = 63..listed = 50;
      await show(tester, ReviewSection(api:server.api(),familyId:'fam-1'),language);
      expect(find.text(ne?'हेर्न बाँकी (६३)':'To review (63)'),findsOneWidget);
      // The other 13 are said too, so 50 and 13 make the number above.
      expect(find.textContaining(ne?'अरू १३ वटा':'13 more reported'),findsOneWidget);
      expect(find.textContaining(ne?'अरू ५० वटाको':'50 more are decided'),findsOneWidget);
      final reports = await loadOpenReports(server.api());
      await show(tester, HomeToReviewCard(items: const [], reported: reports.total, onTap:(){}),language);
      expect(find.text(ne?'६३ हेर्न बाँकी':'63 to review'),findsOneWidget);
    });

    testWidgets('REPORTS-98 one website item alone ($language)', (tester) async {
      final server = _Server()..only = 'EVENT'..total = 1..listed = 1;
      await show(tester, ReviewSection(api:server.api(),familyId:'fam-1'),language);
      expect(find.text(ne
          ? '१ वटाको निर्णय एडमिन वेबसाइटमा हुन्छ: कार्यक्रम।'
          : '1 reported thing is decided on the admin website: an event.'),findsOneWidget);
    });
  }
  test('REPORTS-94 old/error server preserves the optional count and family scope',() async {
    final api=apiFor(status:404);
    expect((await loadOpenReports(api)).total,0);
    expect((await loadReviewSecondYes(api,'fam-1')).map((item)=>item.id),['d1']);
    expect(reviewWaitingCount(2,3,1,5),11);
  });
  test('REPORTS-94 already answered uses only supplied visible facts',() {
    expect(alreadyAnsweredText({'name':{'en':'Hari Test'},'answer':'YES'},nepali:false),'Hari Test already said yes.');
    expect(alreadyAnsweredText({'name':{'ne':'काल्पनिक हरि'},'answer':'NO'},nepali:true),'काल्पनिक हरिले पहिले नै ‘होइन’ भन्नुभएको छ।');
    expect(alreadyAnsweredText(null,nepali:false),isNull);
    expect(alreadyAnsweredText({'name':{'en':'Hari Test'},'answer':'UNKNOWN'},nepali:false),isNull);
  });
}
