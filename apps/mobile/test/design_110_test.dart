// DESIGN-110: the app's own icons only, one look for the answer "no", and red
// words only where a page asks for them. Everyone here is made up.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/family_pages_models.dart';
import 'package:kashyap_mobile/screens/new_family/possible_duplicate_screen.dart';
import 'package:kashyap_mobile/screens/new_family/second_yes_screen.dart';
import 'package:kashyap_mobile/services/voice_controller.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/throw_away_question.dart';
import 'package:kashyap_mobile/widgets/voice_message.dart';

import 'support/fake_voice_audio.dart';
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

Future<void> _show(WidgetTester tester, Widget page,
    {bool dark = false, double width = 412, double scale = 1}) async {
  await loadFonts();
  debugDisableShadows = false;
  await pumpSmall(tester, page,
      language: 'en', dark: dark, width: width, height: 915, scale: scale);
  await tester.pumpAndSettle();
}

Finder _button(String words) => find
    .ancestor(
        of: find.text(words), matching: find.bySubtype<ButtonStyleButton>())
    .first;

/// The colour the words are really written in.
Color _ink(WidgetTester tester, String words) =>
    DefaultTextStyle.of(tester.element(find.text(words))).style.color!;

Material _face(WidgetTester tester, String words) => tester.widget<Material>(
    find.descendant(of: _button(words), matching: find.byType(Material)).first);

void _expectRefusal(WidgetTester tester, String words, AppColors colors) {
  expect(_ink(tester, words), colors.text, reason: words);
  final face = _face(tester, words);
  expect(face.color!.a, 0, reason: '$words has no fill');
  expect((face.shape! as OutlinedBorder).side.color, colors.fieldOutline,
      reason: '$words has the outline');
}

void _expectYes(WidgetTester tester, String words) =>
    expect(_face(tester, words).color, AppTheme.sindoor, reason: words);

Future<void> _done(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  await picture(tester, name);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 1));
  debugDisableShadows = true;
}

void main() {
  testWidgets('no Material icon is drawn by the app, and every slim one paints',
      (tester) async {
    final left = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final (i, line) in file.readAsLinesSync().indexed)
            if (RegExp(r'(?<![A-Za-z])Icons\.\w').hasMatch(line))
              '${file.path}:${i + 1}'
    ];
    expect(left, isEmpty);
    // A menu with no icon of its own draws Material's three dots.
    final bare = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final menu in file.readAsStringSync().split(
              RegExp(r'PopupMenuButton<[^>]*>\(')).skip(1))
            if (!RegExp(r'\b(icon|child):')
                .hasMatch(menu.split('itemBuilder').first))
              file.path
    ];
    expect(bare, isEmpty);
    await _show(
        tester,
        Scaffold(
            body: Wrap(spacing: 14, runSpacing: 14, children: [
          for (final glyph in AppGlyph.values) AppIcon(glyph, size: 40),
        ])));
    await _done(tester, '110-all-icons');
  });

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    final colors = dark ? AppColors.dark : AppColors.light;

    testWidgets('words that act are quiet unless a page asks, $mode',
        (tester) async {
      final theme = dark ? AppTheme.dark : AppTheme.light;
      expect(theme.textButtonTheme.style!.foregroundColor!.resolve({}),
          colors.text);
    });

    testWidgets('throwing away: one red button, a quiet "no", $mode',
        (tester) async {
      await _show(
          tester,
          Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => askToThrowAway(context),
                      child: const Text('Ask')))),
          dark: dark);
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
      _expectYes(tester, 'Keep writing');
      _expectRefusal(tester, 'Throw away', colors);
      await _done(tester, '110-throw-away-$mode');
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('a second yes: "No" is outlined, $mode at $scale',
          (tester) async {
        await _show(
            tester,
            SecondYesScreen(
              info: SecondYesInfo(
                  personName: 'Nisha Adhikari', inviterName: 'Maya Adhikari'),
              onConfirmYes: () async {},
              onSomeoneElse: () async {},
              onNotSure: () async {},
            ),
            dark: dark,
            scale: scale);
        await tester.ensureVisible(find.text('No, this is someone else'));
        await tester.pumpAndSettle();
        _expectRefusal(tester, 'No, this is someone else', colors);
        await _done(tester, '110-second-yes-$mode-$scale');
      });
    }

    testWidgets('two records: "Different people" is outlined, $mode',
        (tester) async {
      await _show(
          tester,
          PossibleDuplicateScreen(
            info: PossibleDuplicateInfo(
                first: const DuplicateCandidateSide(name: 'Hari Adhikari'),
                second: const DuplicateCandidateSide(name: 'Hari P. Adhikari')),
            onSamePerson: () async {},
            onDifferentPeople: () async {},
            onNotSure: () async {},
          ),
          dark: dark);
      await tester.ensureVisible(find.text('Different people'));
      await tester.pumpAndSettle();
      _expectYes(tester, 'Same person');
      _expectRefusal(tester, 'Different people', colors);
      await _done(tester, '110-duplicate-$mode');
    });

    testWidgets('a voice message: Send is red, Delete outlined, $mode',
        (tester) async {
      final voice = VoiceController(FakeVoiceAudio());
      await voice.startRecording();
      await _show(
          tester,
          Scaffold(
              body:
                  VoiceRecorderBar(voice: voice, sending: false, onSend: () {})),
          dark: dark);
      _expectYes(tester, 'Send');
      _expectRefusal(tester, 'Delete', colors);
      await _done(tester, '110-voice-$mode');
      voice.dispose();
    });
  }
}
