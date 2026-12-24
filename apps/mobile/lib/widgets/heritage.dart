import 'package:flutter/material.dart';
import '../config/app_layout.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

class HeritageHeading extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? action;
  const HeritageHeading(this.title,
      {super.key, this.subtitle, this.icon, this.action});
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (icon != null)
          Padding(
              padding: const EdgeInsets.only(right: 8, top: 3),
              child: Icon(icon, size: 19, color: context.colors.accent)),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle != null)
            Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(subtitle!,
                    style: Theme.of(context).textTheme.bodySmall)),
        ])),
        if (action != null) action!,
      ]));
}

class HeritageAvatar extends StatelessWidget {
  final String name;
  final double size;
  final bool deceased;

  /// A photo the signed-in account is already allowed to see, loaded by the
  /// caller through the API. Initials show while it loads or if it fails.
  final ImageProvider? photo;
  const HeritageAvatar(
      {super.key,
      required this.name,
      this.size = 52,
      this.deceased = false,
      this.arch = false,
      this.photo});

  /// An arched frame like a Nepali window, a little taller than it is wide.
  final bool arch;

  /// Soft background and readable ink, as (background, foreground).
  static const palette = <(Color, Color)>[
    (Color(0xFFF4E8D8), Color(0xFF5A3A22)),
    (Color(0xFFE3EEDC), Color(0xFF2F4F25)),
    (Color(0xFFDCEAF2), Color(0xFF1F4661)),
    (Color(0xFFF3DFE0), Color(0xFF7A2E35)),
    (Color(0xFFEAE2F3), Color(0xFF4A3570)),
    (Color(0xFFDDEFEA), Color(0xFF1E5049)),
    (Color(0xFFF8ECC4), Color(0xFF5F4600)),
  ];
  static const deceasedColors = (Color(0xFFE6E5E8), Color(0xFF45454D));

  /// The same families of colour for dark: a deep circle with pale letters.
  static const darkPalette = <(Color, Color)>[
    (Color(0xFF4A3628), Color(0xFFF2DFCB)),
    (Color(0xFF2E4228), Color(0xFFD5E8CC)),
    (Color(0xFF233D52), Color(0xFFCFE3F2)),
    (Color(0xFF52292E), Color(0xFFF6D5D8)),
    (Color(0xFF3B2F55), Color(0xFFE2D8F4)),
    (Color(0xFF1F423C), Color(0xFFCBEAE3)),
    (Color(0xFF4A3D12), Color(0xFFF3E3A8)),
  ];
  static const darkDeceasedColors = (Color(0xFF3A393F), Color(0xFFDCDBE2));

  static final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _spaces = RegExp(r'\s+');

  /// The first grapheme of the first and last words, or empty without letters.
  static String initialsFor(String name) {
    final firsts = <String>[];
    // A note in brackets is not part of the name.
    final plain = name.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    for (final word in plain.split(_spaces)) {
      for (final grapheme in word.characters) {
        if (_letter.hasMatch(grapheme)) {
          firsts.add(grapheme);
          break;
        }
      }
    }
    if (firsts.isEmpty) return '';
    return (firsts.length == 1 ? firsts.first : '${firsts.first}${firsts.last}')
        .toUpperCase();
  }

  /// Not [String.hashCode], which may differ between runs.
  static (Color, Color) colorsFor(String name,
      {bool deceased = false, Brightness brightness = Brightness.light}) {
    final isDark = brightness == Brightness.dark;
    if (deceased) return isDark ? darkDeceasedColors : deceasedColors;
    var hash = 0;
    for (final rune in name.trim().runes) {
      hash = (hash * 31 + rune) & 0x3fffffff;
    }
    return (isDark ? darkPalette : palette)[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = colorsFor(name,
        deceased: deceased, brightness: Theme.of(context).brightness);
    final initials = initialsFor(name);
    final fallback = Center(
        child: initials.isEmpty
            ? Icon(Icons.person_outline, color: foreground, size: size * .52)
            : Padding(
                padding: const EdgeInsets.all(4),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(initials,
                        // The circle has a fixed size; the name beside it
                        // follows the reader's text size.
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                            color: foreground,
                            fontSize: size < 40 ? 14 : size * .36,
                            fontWeight: FontWeight.w600)))));
    final image = photo;
    return Semantics(
        label: name,
        excludeSemantics: true,
        child: Container(
            width: size,
            height: arch ? size * 1.2 : size,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
                color: background,
                borderRadius: arch
                    ? BorderRadius.vertical(
                        top: Radius.circular(size / 2),
                        bottom: Radius.circular(size * .16))
                    : BorderRadius.circular(size / 2)),
            child: image == null
                ? fallback
                : Image(
                    image: image,
                    width: size,
                    height: arch ? size * 1.2 : size,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    frameBuilder: (_, child, frame, synchronous) =>
                        synchronous || frame != null ? child : fallback,
                    errorBuilder: (_, __, ___) => fallback)));
  }
}

class HeritageEmpty extends StatelessWidget {
  final IconData icon;
  final String message;
  final Widget? action;
  const HeritageEmpty(
      {super.key, required this.icon, required this.message, this.action});
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            Icon(icon, size: 32, color: context.colors.muted),
            const SizedBox(height: 12),
            Text(message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall),
            if (action != null) action!
          ])));
}

/// Fine lines echo the paper/mandala motifs in the supplied design.
class HeritagePaper extends StatelessWidget {
  final Widget child;
  const HeritagePaper({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _PaperLines(), child: child);
}

class _PaperLines extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppTheme.gold.withValues(alpha: .07)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final center = Offset(size.width * .88, size.height * .28);
    for (var radius = 45.0; radius < size.longestSide; radius += 35) {
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_PaperLines oldDelegate) => false;
}

/// The bottom bar, built from [visibleAppTabs] in `config/app_layout.dart`.
class HeritageNavigation extends StatelessWidget {
  final AppTab selected;
  final ValueChanged<AppTab> onSelect;
  final List<AppTabConfig>? tabs;
  const HeritageNavigation(
      {super.key, required this.selected, required this.onSelect, this.tabs});
  @override
  Widget build(BuildContext context) {
    final shown = tabs ?? visibleAppTabs;
    // NavigationBar needs two destinations; hiding all but one hides the bar.
    if (shown.length < 2) return const SizedBox.shrink();
    final position = shown.indexWhere((entry) => entry.tab == selected);
    return Container(
        decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.colors.outline))),
        child: NavigationBar(
            selectedIndex: position < 0 ? 0 : position,
            onDestinationSelected: (index) => onSelect(shown[index].tab),
            labelBehavior: MediaQuery.textScalerOf(context).scale(12) > 17
                ? NavigationDestinationLabelBehavior.onlyShowSelected
                : NavigationDestinationLabelBehavior.alwaysShow,
            destinations: [
              for (final entry in shown)
                NavigationDestination(
                    icon: AppIcon(entry.glyph,
                        size: 25, color: context.colors.muted),
                    selectedIcon: AppIcon(entry.glyph,
                        size: 25, color: context.colors.accent),
                    label: context.launchText(
                        ne: entry.labelNe, en: entry.labelEn)),
            ]));
  }
}
