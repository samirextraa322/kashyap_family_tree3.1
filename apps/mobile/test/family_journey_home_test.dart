import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/dev_preview/preview_repository.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';

import 'heritage_ui_test.dart' show capture, shell, snapshots;

class _FamilyFixture extends PreviewRepository {
  _FamilyFixture() : super('Regular Member');

  bool linked = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path == '/claims/mine') {
      expect(request.url.queryParameters['paged'], 'true');
    }
    return super.send(request);
  }

  @override
  Map<String, dynamic> get profile => {
        ...super.profile,
        'personId': linked ? 'preview-member' : null,
        'person': linked ? people[1] : null,
        'personalProfile': {'fullName': 'Fictional member'},
      };
}

void main() {
  setUpAll(() async {
    if (snapshots.isEmpty) return;
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    for (final family in ['Mukta', 'NotoSansDevanagari']) {
      await (FontLoader(family)
            ..addFont(rootBundle.load('assets/fonts/${family == 'Mukta' ? 'Mukta-Regular' : family}.ttf')))
          .load();
    }
  });

  testWidgets('Home uses the actual claim response and reloads verified family',
      (tester) async {
    final data = _FamilyFixture();
    final gathering = data.events.single;
    data.events.clear();
    final api = PreviewApiService(data);
    addTearDown(api.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    String? action;
    Widget screen(Key key) => shell(Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: HomeDashboard(
                key: key,
                api: api,
                // The fixture gathering is on 10 Nov 2026.
                now: () => DateTime.utc(2026, 11, 1),
                directory: const [],
                onPerson: (_) {},
                onTree: (id) => action = id,
                onCalendar: () {},
                onNotices: () {},
                onCulture: () {},
                onProfile: () {},
                onFindFamily: () => action = 'find',
                onViewVerification: () => action = 'review',
              ),
            ),
          ),
        ));

    await tester.pumpWidget(screen(const ValueKey('unlinked')));
    await tester.pumpAndSettle();
    final findFamily = find.text('Find my family');
    expect(findFamily, findsOneWidget);
    await tester.tap(findFamily);
    expect(action, 'find');
    await capture(tester, '07-home-unlinked');

    data.claims.add({'id': 'fictional-claim', 'status': 'PENDING_TIER1'});
    await tester.pumpWidget(screen(const ValueKey('pending')));
    await tester.pumpAndSettle();
    final review = find.text('View review status');
    expect(review, findsOneWidget);
    expect(findFamily, findsNothing);
    await tester.tap(review);
    expect(action, 'review');
    await capture(tester, '07-home-pending');

    data.linked = true;
    data.events.add({...gathering, 'audienceScope': 'COMMUNITY'});
    await tester.tap(find.text('Refresh status'));
    await tester.pumpAndSettle();
    expect(review, findsNothing);
    // Linked members no longer get the guidance card; My family opens the tree.
    expect(find.text('My family'), findsOneWidget);
    final tree = find.text('View tree');
    expect(tree, findsOneWidget);
    await tester.ensureVisible(tree);
    await tester.tap(tree);
    expect(action, 'preview-member');
    expect(find.text('Synthetic family gathering'), findsOneWidget);
    // The parent and the member, each by first name.
    expect(find.text('Synthetic'), findsWidgets);
    expect(find.text('नमूना अभिभावक'), findsNothing);
    await capture(tester, '07-home-verified');
  });
}
