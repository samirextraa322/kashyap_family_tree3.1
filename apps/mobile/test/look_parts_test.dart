import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/widgets/look/arch_frame.dart';
import 'package:kashyap_mobile/widgets/look/dhaka.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05));
}

void main() {
  test('text colours of the look stay readable', () {
    for (final (text, ground) in [
      (Colors.white, AppTheme.sindoor),
      (AppTheme.sindoor, Colors.white),
      (AppTheme.sindoor, AppColors.light.softPeach),
      (AppColors.light.text, AppColors.light.softPeach),
      (AppColors.light.muted, Colors.white),
      (AppColors.light.muted, AppColors.light.stone),
      (AppColors.light.marigoldInk, AppColors.light.marigoldSoft),
    ]) {
      expect(_contrast(text, ground), greaterThanOrEqualTo(4.5),
          reason: '$text on $ground');
    }
  });

  testWidgets('shared parts draw at 360 wide with large Nepali text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.theme,
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: Scaffold(
          body: SingleChildScrollView(
            child: Column(children: [
              const DhakaRibbon(),
              Wrap(children: [
                for (final glyph in AppGlyph.values) ...[
                  AppIcon(glyph),
                  AppIcon(glyph, filled: true),
                ],
              ]),
              const ArchFrame(
                  child: HeritageAvatar(
                      name: 'सीता अधिकारी', size: 132, arch: true)),
              const DateTile(day: '१०', month: 'पुस'),
              const InfoLine(
                  glyph: AppGlyph.pin,
                  title: 'काल्पनिक पारिवारिक घर, भक्तपुर नगरपालिका',
                  subtitle: 'नमुना ठेगाना'),
              const SoftPill('९ दिनपछि'),
            ]),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('सीता अधिकारी'), findsOneWidget);
    final avatar = tester.getSize(find.byType(HeritageAvatar));
    expect(avatar.height, greaterThan(avatar.width));
  });
}
