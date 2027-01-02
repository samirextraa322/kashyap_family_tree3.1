// REPORTS-94. Fictional fixtures; manager runs Flutter.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/open_reports.dart';
import 'package:kashyap_mobile/services/review_queue.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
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

Future<void> show(WidgetTester tester, Widget child, String language) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320,640);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.theme,
    locale: Locale(language), supportedLocales: const [Locale('en'),Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),child:child!),
    home: Scaffold(body: SingleChildScrollView(child:child))));
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['en','ne']) {
    final ne = language == 'ne';
    testWidgets('REPORTS-94 reported kinds and navigation at 320 text 2 ($language)', (tester) async {
      await show(tester, ReviewSection(api:apiFor(),familyId:'fam-1'),language);
      expect(find.text(ne?'रिपोर्ट गरिएका':'Reported'),findsOneWidget);
      expect(find.text(ne?'हेर्न बाँकी (७)':'To review (7)'),findsOneWidget);
      expect(find.textContaining(ne?'एडमिन वेबसाइट':'admin website'),findsNWidgets(3));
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
