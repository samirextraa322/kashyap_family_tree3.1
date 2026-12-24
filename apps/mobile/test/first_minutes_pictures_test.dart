import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/new_message_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';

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
  
    testWidgets('messages list (${look.name})', (tester) async {
      await pumpSmall(tester, ChatScreen(apiService: galleryApi(look.language)),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'messages-${look.name}');
      // The whole name is shown: nothing sits to its right and squeezes it.
      final name = find.text(
          look.language == 'ne' ? 'हरि अधिकारी' : 'Hari Adhikari');
      expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
          isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('events list (${look.name})', (tester) async {
      await pumpSmall(
          tester, CalendarEventsScreen(apiService: galleryApi(look.language)),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'events-${look.name}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('member search (${look.name})', (tester) async {
      await pumpSmall(
          tester,
          PersonSearchScreen(
              apiService: galleryApi(look.language),
              findFamilyOnOpen: true,
              canFindFamily: true),
          language: look.language, dark: look.dark, height: 1800);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('family-search-query')), 'Adhikari');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await picture(tester, 'search-${look.name}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('new message (${look.name})', (tester) async {
      await pumpSmall(
          tester, NewMessageScreen(api: galleryApi(look.language)),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'newmsg-${look.name}');
      expect(tester.takeException(), isNull);
    });
  }
}
