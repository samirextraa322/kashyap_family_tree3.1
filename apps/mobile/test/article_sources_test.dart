import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/article_sources.dart';

const _provenance = 'Made-up Library: Gotra: https://example.test/gotra\n'
    'Made-up Book, pp. 1–2: https://example.test/book\n'
    'Told by the elders\n'
    'Picture: https://example.test/photo';

Widget _app(String locale) => MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const Scaffold(
          body: SingleChildScrollView(
              child: ArticleSources(provenance: _provenance))),
    );

void main() {
  test('every line is kept, with its name and its address', () {
    final all = parseArticleSources('$_provenance\n\nhttps://example.test/x');
    expect(all.map((s) => s.name), [
      'Made-up Library: Gotra',
      'Made-up Book, pp. 1–2',
      'Told by the elders',
      'Picture',
      'example.test',
    ]);
    expect(all.map((s) => s.link?.path),
        ['/gotra', '/book', null, '/photo', '/x']);
  });

  for (final (locale, line, picture) in [
    ('en', 'Sources (4)', 'Picture'),
    ('ne', 'स्रोत (४)', 'तस्बिर'),
  ]) {
    testWidgets('one line opens to names that can be tapped ($locale)',
        (tester) async {
      final opened = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, (call) async {
        opened.add('${call.method} ${(call.arguments as Map)['url']}');
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, null));
      await tester.pumpWidget(_app(locale));
      await tester.pumpAndSettle();
      expect(find.text(line), findsOneWidget);
      expect(find.textContaining('Made-up'), findsNothing);
      await tester.tap(find.text(line));
      await tester.pumpAndSettle();
      expect(find.text('Told by the elders'), findsOneWidget);
      expect(find.text(picture), findsOneWidget);
      expect(find.textContaining('https://'), findsNothing);
      await tester.tap(find.text('Made-up Book, pp. 1–2'));
      await tester.pumpAndSettle();
      expect(opened, ['openWeb https://example.test/book']);
    });
  }

  testWidgets('with no browser the address is copied', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        inviteShareChannel,
        (_) async => throw PlatformException(code: 'NO_APP'));
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(_app('en'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sources (4)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Made-up Library: Gotra'));
    await tester.pumpAndSettle();
    expect(copied, 'https://example.test/gotra');
    expect(find.text('Could not open it. The address is copied.'), findsOneWidget);
  });
}
