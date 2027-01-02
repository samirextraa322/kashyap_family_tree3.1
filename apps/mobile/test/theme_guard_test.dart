import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Screens and widgets take colours that change with the mode from
/// `context.colors`. A raw white or black, or the filled-button red, is only
/// right where it is the same in light and dark. Each file may use exactly as
/// many as listed; before raising a number, check the new one against dark.
const _allowed = <String, (int, String)>{
  // White words and icons on the red, and the red fill itself.
  'screens/change_password_screen.dart': (2, 'red button'),
  'screens/chat_screen.dart': (8, 'red buttons and unread badges'),
  'screens/community/community_comments_screen.dart': (2, 'red send button'),
  'screens/events/event_summary.dart': (1, 'the answer given, on Home'),
  'screens/person_search_screen.dart': (1, 'red dot on the bell'),
  'screens/read_only_tree_screen.dart': (1, 'round red add button, phone held sideways'),
  'screens/personal_profile_onboarding.dart': (1, 'tick on the red button'),
  'screens/profile_privacy_screen.dart': (1, 'spinner on the red button'),
  'screens/sign_in_screen.dart': (2, 'red button'),
  'widgets/heritage.dart': (1, 'red pill of the chosen tab'),
  'screens/event_card_preview_sheet.dart': (4, 'red share button'),
  'widgets/family_date_picker.dart': (4, 'chosen month and year'),
  'widgets/look/calendar_day.dart': (4, 'chosen day'),
  'widgets/chat_parts.dart': (2, 'red badge with the number of new messages'),
  'widgets/messages_icon_button.dart': (1, 'red unread badge'),
  'widgets/voice_message.dart': (5, 'red play and record buttons'),
  // White on a photograph or on the black photo viewer.
  'screens/event_photo_viewer.dart': (13, 'black photo viewer'),
  'widgets/qr_camera.dart': (1, 'black until the camera shows its picture'),
  'widgets/qr_picture.dart': (1, 'a code needs white paper to be read'),
  'screens/community/community_photo.dart': (7, 'black photo viewer; cross and counter on a photo'),
  'widgets/profile_photo_editor.dart': (3, 'crop guides over a photo'),
  // Drawings that are the same in both modes, or forced light.
  'screens/tree_picture_sheet.dart': (2, 'light picture, red share button'),
  'widgets/family_book_painter.dart': (10, 'the printed book, always light'),
  'widgets/look/dhaka.dart': (1, 'the woven border'),
  'widgets/look/event_share_card.dart': (1, 'light invitation card'),
};

/// Pages of the event and invitation stories, which look after their own.
const _wheels = {
  'screens/access_invite_screen.dart',
  'screens/calendar_event_detail_screen.dart',
  'screens/calendar_events_screen.dart',
  'screens/claim_profile_screen.dart',
  'screens/events/calendar_event_history_screen.dart',
  'screens/events/event_roster.dart',
  'screens/events/event_roster_screen.dart',
  // The thin line for something already pressed.
  'widgets/look/quiet_loading.dart',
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

  // Waiting shows the page's own shape. A small wheel may turn only inside a
  // button that was just pressed, or over a book or album being prepared.
  test('no page waits on a bare wheel', () {
    final found = <String>{};
    for (final folder in ['lib/screens', 'lib/widgets']) {
      for (final file in Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))) {
        if (RegExp(r'Center\(\s*child: (const )?CircularProgressIndicator|LinearProgressIndicator\(\)')
            .hasMatch(file.readAsStringSync())) {
          found.add(file.path.substring('lib/'.length));
        }
      }
    }
    expect(found, _wheels);
  });
}
