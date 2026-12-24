// H2: Home went on saying "add your parents" to someone who has them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/dev_preview/preview_repository.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';

import 'heritage_ui_test.dart' show shell;

class _Flaky extends PreviewRepository {
  _Flaky() : super('Regular Member');

  bool fail = true;
  int asked = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == '/genealogy/people/preview-member') {
      asked++;
      if (fail) {
        return http.StreamedResponse(Stream.value('{}'.codeUnits), 500);
      }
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

void main() {
  testWidgets('a family that did not load is never shown as no family',
      (tester) async {
    final data = _Flaky();
    final api = PreviewApiService(data);
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(shell(Scaffold(
        body: SingleChildScrollView(
            child: HomeDashboard(
      api: api,
      now: () => DateTime.utc(2026, 11, 1),
      directory: const [],
      onPerson: (_) {},
      onTree: (_) {},
      onCalendar: () {},
      onNotices: () {},
      onCulture: () {},
      onProfile: () {},
      onViewVerification: () {},
    )))));
    await tester.pumpAndSettle();
    expect(find.textContaining('parents, spouse or children'), findsNothing);
    expect(find.text('We could not load your family just now.'), findsOneWidget);

    // Coming back to the app asks again, without pulling down.
    data.fail = false;
    final before = data.asked;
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
    expect(data.asked, greaterThan(before));
    expect(find.text('We could not load your family just now.'), findsNothing);
  });
}
