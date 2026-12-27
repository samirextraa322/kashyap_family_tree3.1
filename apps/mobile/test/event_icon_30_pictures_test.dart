import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

// Pictures of the Events button and of the Tree tab after Home. Made only with
// --dart-define=UI_SNAPSHOT_DIR=…

void main() {
  setUpAll(loadFonts);

  for (final look in looks) {
    for (final width in [320.0, 390.0]) {
      testWidgets('pictures ${look.name} $width', (tester) async {
        final api = GalleryApi(
            fixture: GalleryFixture(nepali: look.language == 'ne'),
            signedIn: true);
        addTearDown(api.dispose);
        await pumpSmall(
            tester, PersonSearchScreen(apiService: api, canFindFamily: true),
            language: look.language,
            dark: look.dark,
            width: width,
            height: width == 320 ? 640 : 844,
            scale: 1);
        await tester.pumpAndSettle();
        final name = '${look.name}-${width.round()}';
        Future<void> shot(String what) async {
          await tester.pumpAndSettle();
          await picture(tester, '$what-$name');
        }

        ScrollPosition page() => tester
            .state<ScrollableState>(find
                .byWidgetPredicate((w) =>
                    w is Scrollable && w.axisDirection == AxisDirection.down)
                .first)
            .position;
        Future<void> tap(Finder what) async {
          await tester.tap(what);
          await tester.pumpAndSettle();
        }

        await tap(find.byKey(const ValueKey('tab-events')));
        await shot('1-events-top');
        await tester.drag(find.byType(ListView).first, const Offset(0, -150));
        await shot('2-events-scrolled');
        for (var i = 0; i < 8; i++) {
          page().jumpTo(page().maxScrollExtent);
          await tester.pumpAndSettle();
        }
        await shot('3-events-end');
        page().jumpTo(0);
        await tester.pumpAndSettle();
        await tap(find.byKey(const ValueKey('events-calendar')));
        await shot('4-calendar-top');
        for (var i = 0; i < 8; i++) {
          page().jumpTo(page().maxScrollExtent);
          await tester.pumpAndSettle();
        }
        await shot('5-calendar-end');

        await tap(find.byKey(const ValueKey('tab-home')));
        await tap(find.byKey(const ValueKey('home-search-button')));
        final list = find
            .byWidgetPredicate((w) =>
                w is Scrollable && w.axisDirection == AxisDirection.down)
            .first;
        Future<void> reach(Finder what) async {
          await tester.scrollUntilVisible(what, 150, scrollable: list);
          await Scrollable.ensureVisible(tester.element(what), alignment: .3);
          await tester.pumpAndSettle();
        }

        final field = find.byKey(const Key('family-search-query'));
        await reach(field);
        await tester.enterText(field, 'Hari');
        await tester.pumpAndSettle();
        final show = find.byKey(const ValueKey('search-tree-p-hari'));
        await reach(show);
        await tap(show);
        await shot('6-tree-from-home');
      });
    }
  }
}
