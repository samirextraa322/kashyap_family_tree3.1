import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Screens and widgets take colours that change with the mode from
/// `context.colors`. A raw white or black, or the filled-button red, is only
/// right where it is the same in light and dark. Each file may use exactly as
/// many as listed; before raising a number, check the new one against dark.
const _allowed = <String, (int, String)>{
  // White words and icons on the red, and the red fill itself.
  'screens/calendar_events_screen.dart': (1, 'plus on the red button'),
  'screens/change_password_screen.dart': (2, 'red button'),
  'screens/change_request_screen.dart': (1, 'spinner on the red button'),
  'screens/chat_screen.dart': (8, 'red buttons and unread badges'),
  'screens/community/community_comments_screen.dart': (2, 'red send button'),
  'screens/family_events_screen.dart': (1, 'plus on the red button'),
  'screens/member_account_screen.dart': (6, 'red buttons and chosen tab'),
  'screens/person_search_screen.dart': (1, 'red dot on the bell'),
  'screens/personal_profile_onboarding.dart': (1, 'tick on the red button'),
  'screens/profile_privacy_screen.dart': (1, 'spinner on the red button'),
  'screens/sign_in_screen.dart': (2, 'red button'),
  'screens/start/family_step.dart': (2, 'red button'),
  'screens/event_card_preview_sheet.dart': (4, 'red share button'),
  'widgets/family_date_picker.dart': (7, 'chosen day, month and year'),
  'widgets/chat_parts.dart': (2, 'red badge with the number of new messages'),
  'widgets/messages_icon_button.dart': (1, 'red unread badge'),
  'widgets/voice_message.dart': (5, 'red play and record buttons'),
  // White on a photograph or on the black photo viewer.
  'screens/event_photo_viewer.dart': (13, 'black photo viewer'),
  'screens/community/community_photo.dart': (4, 'black photo viewer'),
  'widgets/profile_photo_editor.dart': (3, 'crop guides over a photo'),
  // Drawings that are the same in both modes, or forced light.
  'screens/household_map_screen.dart': (2, 'white dot inside a red pin'),
  'screens/tree_picture_sheet.dart': (2, 'light picture, red share button'),
  'widgets/family_book_painter.dart': (10, 'the printed book, always light'),
  'widgets/look/dhaka.dart': (1, 'the woven border'),
  'widgets/look/event_share_card.dart': (1, 'light invitation card'),
};

final _raw = RegExp(r'Colors\.(white|black)[0-9]*\b|AppTheme\.sindoor\b');

void main() {
  test('no screen or widget hard-codes a colour that depends on the mode', () {
    final found = <String, int>{};
    for (final folder in ['lib/screens', 'lib/widgets']) {
      for (final file in Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))) {
        final count = _raw.allMatches(file.readAsStringSync()).length;
        if (count > 0) found[file.path.substring('lib/'.length)] = count;
      }
    }
    expect(found, {
      for (final entry in _allowed.entries) entry.key: entry.value.$1,
    });
  });

  test('no woven strip across a screen; only pictures made to share have one',
      () {
    final screens = Directory('lib/screens')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) =>
            file.path.endsWith('.dart') &&
            file.readAsStringSync().contains('DhakaRibbon('))
        .map((file) => file.path);
    expect(screens, ['lib/screens/tree_picture_sheet.dart']);
  });

  // Fills say what belongs together. A line is only for a picture with a white
  // edge, the page list of the printed book, a tree line and the crop guides.
  test('no screen draws an outline around something at rest', () {
    final found = <String>{};
    for (final folder in ['lib/screens', 'lib/widgets']) {
      for (final file in Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))) {
        if (RegExp(r'Border\.all\(|side: BorderSide\(')
            .hasMatch(file.readAsStringSync())) {
          found.add(file.path.substring('lib/'.length));
        }
      }
    }
    expect(found, {
      'screens/family_book_screen.dart',
      'screens/tree_picture_sheet.dart',
      'widgets/profile_photo_editor.dart',
    });
  });

  test('no words under 13 on a screen', () {
    for (final folder in ['lib/screens', 'lib/widgets']) {
      for (final file in Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))) {
        for (final match in RegExp(r'fontSize: ([0-9.]+)')
            .allMatches(file.readAsStringSync())) {
          expect(double.parse(match[1]!), greaterThanOrEqualTo(13),
              reason: file.path);
        }
      }
    }
  });
}
