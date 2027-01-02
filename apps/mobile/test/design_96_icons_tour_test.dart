// DESIGN-96: the new slim icons beside the Material ones they replace, at real
// size and four times. Run with --dart-define=UI_SNAPSHOT_DIR=… for the sheet.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

import 'support/pictures.dart' show loadFonts, picture;

const _pairs = [
  (Icons.menu_book_outlined, AppGlyph.book, 'Family book'),
  (Icons.devices_outlined, AppGlyph.devices, 'My devices'),
  (Icons.block_outlined, AppGlyph.block, 'Blocked people'),
  (Icons.password_outlined, AppGlyph.password, 'Password'),
  (Icons.download_outlined, AppGlyph.download, 'Download'),
  (Icons.help_outline, AppGlyph.help, 'Help'),
  (Icons.logout, AppGlyph.signOut, 'Log out'),
  (Icons.description_outlined, AppGlyph.document, 'Rules'),
  (Icons.flag_outlined, AppGlyph.flag, 'Report'),
  (Icons.delete_outline, AppGlyph.bin, 'Remove'),
  (Icons.link, AppGlyph.link, 'Link'),
  (Icons.qr_code_2_outlined, AppGlyph.qr, 'QR code'),
  (Icons.person_off_outlined, AppGlyph.personOff, 'Wrong person'),
  (Icons.assignment_ind_outlined, AppGlyph.idCard, 'Profile requests'),
  (Icons.attach_file, AppGlyph.clip, 'Attach'),
  (Icons.visibility_outlined, AppGlyph.eye, 'Who can see'),
  (Icons.undo, AppGlyph.undo, 'Take back'),
  // The app's own, for comparison.
  (Icons.person_outline, AppGlyph.user, 'Own: person'),
  (Icons.notifications_outlined, AppGlyph.bell, 'Own: bell'),
  (Icons.settings_outlined, AppGlyph.settings, 'Own: settings'),
];

void main() {
  setUpAll(loadFonts);

  testWidgets('DESIGN-96: the icon sheet', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(620, 20 * 104 + 40);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepaintBoundary(
        key: const Key('picture-capture'),
        child: MaterialApp(
            theme: AppTheme.theme,
            debugShowCheckedModeBanner: false,
            home: Material(
                color: Colors.white,
                child: Column(children: [
                  const SizedBox(
                      height: 40,
                      child: Center(
                          child: Text('before 24 · after 24 · before ×4 · after ×4'))),
                  for (final (old, glyph, name) in _pairs)
                    SizedBox(
                        height: 104,
                        child: Row(children: [
                          SizedBox(width: 170, child: Text('  $name')),
                          SizedBox(width: 50, child: Icon(old, size: 24)),
                          SizedBox(width: 50, child: Center(child: AppIcon(glyph, size: 24))),
                          SizedBox(width: 160, child: Icon(old, size: 96)),
                          SizedBox(width: 160, child: Center(child: AppIcon(glyph, size: 96))),
                        ])),
                ])))));
    await tester.pumpAndSettle();
    await picture(tester, 'icons');
    expect(tester.takeException(), isNull);
  });
}
