// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/screens/official_notices_screen.dart';
import 'package:kashyap_mobile/screens/our_roots_editor.dart';
import 'package:kashyap_mobile/services/our_roots.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/book_families.dart';
import 'support/gallery_api.dart';
import 'support/our_roots_api.dart';
import 'support/pictures.dart' show looks, loadFonts, pumpSmall;

const _noticeId = '11111111-1111-4111-8111-111111111170';

class _Api extends OurRootsApi {
  _Api(bool ne) : super(fixture: GalleryFixture(nepali: ne));
  bool cultureFails = false, detailFails = false;
  int cultureLoads = 0, detailLoads = 0;
  Completer<dynamic>? noticesGate;
  final searches = <String?>[];

  Map<String, Object> get notice => {
        'id': _noticeId,
        'title': fixture.nepali ? 'नमुना सूचना' : 'Sample notice',
        'createdAt': '2027-01-01T00:00:00Z',
      };

  @override
  Future<dynamic> requestJson(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    String? boundAccountId,
  }) async {
    final uri = Uri.parse(path);
    if (uri.path == '/cultural/content/published') {
      cultureLoads++;
      searches.add(uri.queryParameters['q']);
      if (cultureFails) throw http.ClientException('Fictional offline state');
      return super.requestJson(uri.path);
    }
    if (uri.path == '/notifications/broadcasts') {
      if (noticesGate != null) return noticesGate!.future;
      return [notice];
    }
    if (uri.path == '/notifications/broadcasts/$_noticeId') {
      detailLoads++;
      if (detailFails) throw http.ClientException('Fictional offline state');
      return {
        ...notice,
        'body': fixture.nepali ? 'नमुना विवरण।' : 'Sample notice body.'
      };
    }
    return super.requestJson(path,
        method: method, data: data, boundAccountId: boundAccountId);
  }
}

class _WaitingBook extends BookApi {
  _WaitingBook() : super(smallFamily());
  final gate = Completer<TreeNode>();
  @override
  Future<TreeNode> getTree(String id,
          {int ancestors = 2, int descendants = 2}) =>
      gate.future;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await tester.scrollUntilVisible(target, 180,
      scrollable: find.byType(Scrollable).first);
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in looks) {
    for (final scale in [1.6, 2.0]) {
      final ne = look.language == 'ne';
      final variant = '${look.name} $scale';
      Future<void> show(WidgetTester tester, Widget page) =>
          pumpSmall(tester, page,
              language: look.language, dark: look.dark, scale: scale);
      _Api api() {
        final value = _Api(ne);
        addTearDown(value.dispose);
        return value;
      }

      Future<void> close(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      }

      Future<void> book(WidgetTester tester) async {
        final value = BookApi(smallFamily());
        addTearDown(value.dispose);
        await show(
            tester,
            FamilyBookScreen(
                apiService: value, focusId: 'm', loaderPause: Duration.zero));
        await tester.pumpAndSettle();
      }

      Widget editor(_Api value) => RootsTextEditor(
          api: value,
          topic: RootsTopic.village,
          vansha: const Vansha(
              personId: 'fictional-person',
              branchEnglish: 'Sample branch',
              branchNepali: 'नमुना शाखा',
              people: 2,
              generations: 2));

      testWidgets('CULTURE-70-01 roots labels stay above typed words $variant',
          (tester) async {
        await show(tester, editor(api()));
        final field = find.byKey(const Key('roots-text'));
        await tester.enterText(
            field, ne ? 'नमुना सम्झना।' : 'A fictional memory.');
        await tester.pump();
        final label = find.text(ne ? 'यहाँ लेख्नुहोस्' : 'Write here');
        expect(label, findsOneWidget);
        expect(tester.getBottomLeft(label).dy,
            lessThan(tester.getTopLeft(field).dy));
        expect(tester.widget<TextField>(field).decoration?.labelText, isNull);
        final source = find.text(
            ne ? 'कसले सुनाउनुभयो? (ऐच्छिक)' : 'Who told you? (optional)');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.scrollUntilVisible(source, 180,
            scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(source);
        expect(
            tester.getBottomLeft(source).dy,
            lessThan(
                tester.getTopLeft(find.byKey(const Key('roots-told-by'))).dy));
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets(
          'CULTURE-70-02 roots names review without promising approval $variant',
          (tester) async {
        await show(tester, editor(api()));
        final send = find.byKey(const Key('roots-send'));
        await tester.scrollUntilVisible(send, 200,
            scrollable: find.byType(Scrollable).first);
        expect(
            find.descendant(
                of: send,
                matching: find
                    .text(ne ? 'जाँचका लागि पठाउनुहोस्' : 'Send for review')),
            findsOneWidget);
        expect(
            find.text(ne
                ? 'स्वीकृत भएपछि तपाईंको शाखाका सदस्यले मात्र पढ्न सक्छन्।'
                : 'If approved, only members of your branch can read it.'),
            findsOneWidget);
        expect(tester.getSize(send).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets(
          'CULTURE-70-03 culture search question wraps above field $variant',
          (tester) async {
        await show(tester, CulturalContentScreen(apiService: api()));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await tester.enterText(field, ne ? 'घर' : 'house');
        await tester.pump();
        final label = find.text(
            ne ? 'संस्कृति र इतिहास खोज्नुहोस्' : 'Search culture and history');
        expect(label, findsOneWidget);
        expect(tester.getBottomLeft(label).dy,
            lessThan(tester.getTopLeft(field).dy));
        expect(tester.widget<TextField>(field).decoration?.labelText, isNull);
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets(
          'CULTURE-70-04 culture retry keeps search and reloads $variant',
          (tester) async {
        final value = api();
        await show(tester, CulturalContentScreen(apiService: value));
        await tester.pumpAndSettle();
        final query = ne ? 'घर' : 'house';
        await tester.enterText(find.byType(TextField), query);
        value.cultureFails = true;
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final retry = find.byKey(const ValueKey('culture-retry'));
        expect(retry, findsOneWidget);
        value.cultureFails = false;
        await _tap(tester, retry);
        expect(value.cultureLoads, 3);
        expect(value.searches.last, query);
        expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            query);
        expect(retry, findsNothing);
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets('CULTURE-70-05 book waiting uses still words $variant',
          (tester) async {
        final value = _WaitingBook();
        addTearDown(value.dispose);
        await show(
            tester,
            FamilyBookScreen(
                apiService: value, focusId: 'm', loaderPause: Duration.zero));
        await tester.pump();
        expect(find.text(ne ? 'तपाईंको परिवार पढ्दै…' : 'Reading your family…'),
            findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await close(tester);
        value.gate.complete(smallFamily().tree('m', 2, 2));
        await tester.pump();
        final notices = api()..noticesGate = Completer<dynamic>();
        await show(tester, OfficialNoticesScreen(apiService: notices));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(ne ? 'आउँदै छ…' : 'Loading…'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await close(tester);
        notices.noticesGate!.complete([notices.notice]);
        await tester.pump();
      });

      testWidgets(
          'CULTURE-70-06 book pages have worded next and previous $variant',
          (tester) async {
        await book(tester);
        final next = find.byKey(const ValueKey('book-next-page'));
        final previous = find.byKey(const ValueKey('book-previous-page'));
        // Held here: the page itself may be scrolled away with large text.
        final pages = tester
            .widget<PageView>(find.byKey(const ValueKey('book-preview')))
            .controller!;
        await _tap(tester, next);
        expect(find.textContaining(ne ? 'पृष्ठ २ /' : 'Page 2 of'), findsOneWidget);
        expect(tester.getSize(next).height, greaterThanOrEqualTo(48));
        expect(tester.widget<TextButton>(previous).onPressed, isNotNull);
        await _tap(tester, previous);
        expect(find.textContaining(ne ? 'पृष्ठ १ /' : 'Page 1 of'), findsOneWidget);
        expect(pages.hasClients ? pages.page : 0, 0);
        expect(tester.widget<TextButton>(previous).onPressed, isNull);
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets('CULTURE-70-07 book page can be enlarged $variant',
          (tester) async {
        await book(tester);
        final bookApi = tester
            .widget<FamilyBookScreen>(find.byType(FamilyBookScreen))
            .apiService;
        await _tap(tester, find.byKey(const ValueKey('book-enlarge-page')));
        final zoom = find.byKey(const ValueKey('book-page-zoom'));
        expect(zoom, findsOneWidget);
        expect(tester.widget<InteractiveViewer>(zoom).maxScale,
            greaterThanOrEqualTo(4));
        expect(find.byType(AppBar), findsOneWidget);
        final centre = tester.getCenter(zoom);
        final left =
            await tester.startGesture(centre - const Offset(30, 0), pointer: 1);
        final right =
            await tester.startGesture(centre + const Offset(30, 0), pointer: 2);
        await tester.pump();
        await left.moveTo(centre - const Offset(90, 0));
        await right.moveTo(centre + const Offset(90, 0));
        await tester.pump();
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        final transforms = tester.widgetList<Transform>(
            find.descendant(of: zoom, matching: find.byType(Transform)));
        expect(
            transforms
                .any((widget) => widget.transform.getMaxScaleOnAxis() > 1),
            isTrue);
        bookApi.setAuthToken(null);
        await tester.pump();
        expect(zoom, findsNothing);
        expect(tester.takeException(), isNull);
        await close(tester);
      });

      testWidgets(
          'CULTURE-70-08 failed notice retries the requested notice $variant',
          (tester) async {
        final value = api()..detailFails = true;
        await show(tester, OfficialNoticesScreen(apiService: value));
        await tester.pumpAndSettle();
        await _tap(tester, find.text(value.notice['title']! as String));
        expect(value.detailLoads, 1);
        value.detailFails = false;
        await _tap(
            tester,
            find.widgetWithText(
                OutlinedButton, ne ? 'फेरि प्रयास गर्नुहोस्' : 'Try again'));
        expect(value.detailLoads, 2);
        expect(find.text(ne ? 'नमुना विवरण।' : 'Sample notice body.'),
            findsOneWidget);
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }
  }
}
