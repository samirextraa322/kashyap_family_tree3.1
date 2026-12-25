// What the phone tester still found, made for version 26.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/dev_preview/preview_repository.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'heritage_ui_test.dart' show shell;
import 'native_session_test.dart' show jsonResponse;

/// A linked member whose Home has a story from an elder.
class _Stories extends PreviewRepository {
  _Stories() : super('Regular Member');

  String? story = 'We walked to school for two hours.';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == '/elder-answers/home') {
      final response = jsonResponse({
        'answer': story == null
            ? null
            : {
                'id': 'story-$story',
                'questionId': 'q-1',
                'questionNepali': 'नमूना प्रश्न',
                'questionEnglish': 'Sample question',
                'elderPersonId': 'preview-parent',
                'elderNameEnglish': 'Synthetic Parent',
                'kind': 'TEXT',
                'text': story,
                'audience': 'RELATIVES',
                'keptAt': '2026-10-30T04:00:00Z',
              }
      });
      return http.StreamedResponse(
          Stream.value(response.bodyBytes), response.statusCode,
          headers: response.headers);
    }
    return super.send(request);
  }

  @override
  Map<String, dynamic> get profile => {
        ...super.profile,
        'personId': 'preview-member',
        'person': people[1],
        'personalProfile': {'fullName': 'Fictional member'},
      };
}

Future<void> comeBack(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Q6: a story taken back leaves Home on a pull and on coming back',
      (tester) async {
    final data = _Stories();
    final api = PreviewApiService(data);
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shell(Scaffold(
        body: HomeDashboard(
      api: api,
      useSliverList: true,
      now: () => DateTime.utc(2026, 11, 1),
      directory: const [],
      onPerson: (_) {},
      onTree: (_) {},
      onCalendar: () {},
      onNotices: () {},
      onCulture: () {},
      onProfile: () {},
      onViewVerification: () {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('We walked to school for two hours.'), findsOneWidget);

    data.story = null;
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('We walked to school for two hours.'), findsNothing);

    // A new one appears the same way, and goes when the app is opened again.
    data.story = 'My mother sang while she cooked.';
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('My mother sang while she cooked.'), findsOneWidget);
    data.story = null;
    await comeBack(tester);
    expect(find.text('My mother sang while she cooked.'), findsNothing);
  });

  testWidgets('E19: a cancelled event says so on its calendar day, also from the saved copy',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final today = BsDay.today(DateTime.utc(2026, 12, 28, 6))!;
    var offline = false;
    final api = GenealogyApiService(client: MockClient((request) async {
      if (offline) return http.Response('', 503);
      final query = request.url.queryParameters;
      return jsonResponse({
        'days': [],
        'items': [
          if (query['view'] == 'DAY' &&
              (query['date'] == '2026-12-28' || query['date'] == today.iso)) ...[
            {'id': 'e-1', 'title': 'Made-up puja', 'lifecycleState': 'CANCELLED'},
            {'id': 'e-2', 'title': 'Made-up meal', 'lifecycleState': 'ACTIVE'},
          ],
        ],
      });
    }))
      ..setAuthToken('h.eyJzdWIiOiJtZSJ9.s');
    addTearDown(api.dispose);
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
          home: NepaliCalendarScreen(
              api: api, now: () => DateTime.utc(2026, 12, 28, 6))));
      await tester.pumpAndSettle();
    }

    Finder tile(String title) => find.widgetWithText(ListTile, title);
    await open();
    expect(find.descendant(of: tile('Made-up puja'), matching: find.text('Cancelled')),
        findsOneWidget);
    expect(find.descendant(of: tile('Made-up meal'), matching: find.text('Cancelled')),
        findsNothing);

    offline = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    expect(find.descendant(of: tile('Made-up puja'), matching: find.text('Cancelled')),
        findsOneWidget);
  });
}
