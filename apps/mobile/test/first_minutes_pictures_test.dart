import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';

import 'support/gallery_api.dart';
import 'support/pictures.dart';

/// Changed pages on a 320 px phone with text at twice the size.
void main() {
  setUpAll(loadFonts);

  GalleryApi galleryApi(String language) {
    final api = GalleryApi(fixture: GalleryFixture(nepali: language == 'ne'));
    addTearDown(api.dispose);
    return api;
  }

  for (final look in looks) {
    testWidgets('new event: who can see it (${look.name})', (tester) async {
      await pumpSmall(
          tester, CalendarEventsScreen(apiService: galleryApi(look.language)),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calendar-add')));
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(
          find.byKey(const ValueKey('calendar-audience-invited'))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'new-event-${look.name}');
    });
  }
}
