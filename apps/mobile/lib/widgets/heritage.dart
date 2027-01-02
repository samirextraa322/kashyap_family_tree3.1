import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../config/app_layout.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';
import 'look/arch_frame.dart';

class HeritageHeading extends StatelessWidget {
  final String title;
  final String? subtitle;
  final AppGlyph? icon;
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
              child: AppIcon(icon!, size: 19, color: context.colors.accent)),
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

  /// True when the person's name is already shown beside the avatar so screen
  /// readers do not announce it twice.
  final bool decorative;
  const HeritageAvatar(
      {super.key,
      required this.name,
      this.size = 52,
      this.deceased = false,
      this.photo,
      this.decorative = false});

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
  /// Warm stone for those who have passed away, not a switched-off grey.
  static const deceasedColors = (Color(0xFFE8E1DB), Color(0xFF4A4340));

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

  static final _devanagari = RegExp(r'\p{Script=Devanagari}', unicode: true);
  static final _punctuation = RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true);
  static const _honorifics = <String>{
    'श्री',
    'श्रीमती',
    'सुश्री',
    'स्व',
    'डा',
    'mr',
    'mrs',
    'ms',
    'dr',
    'late',
  };

  /// The first grapheme of the first and last words, or empty without letters.
  /// Leading honorifics are skipped when another word remains.
  /// In Nepali only the first name's: two letters side by side read as a word.
  static String initialsFor(String name) {
    // A note in brackets is not part of the name.
    final plain = name.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    final words = <String>[
      for (final word in plain.split(_spaces))
        if (word.characters.any((g) => _letter.hasMatch(g))) word,
    ];
    if (words.isEmpty) return '';
    var start = 0;
    while (start < words.length - 1) {
      final token = words[start].replaceAll(_punctuation, '').toLowerCase();
      if (!_honorifics.contains(token)) break;
      start++;
    }
    final firsts = <String>[];
    for (final word in words.skip(start)) {
      for (final grapheme in word.characters) {
        if (_letter.hasMatch(grapheme)) {
          firsts.add(grapheme);
          break;
        }
      }
    }
    if (firsts.isEmpty) return '';
    return (firsts.length == 1 || _devanagari.hasMatch(firsts.first) ? firsts.first : '${firsts.first}${firsts.last}')
        .toUpperCase();
  }

  /// By the shown name, not an id: chats, posts and notices give a name and
  /// no person, and one person must have one colour on every page.
  /// Not [String.hashCode], which may differ between runs.
  static (Color, Color) colorsFor(String key,
      {bool deceased = false, Brightness brightness = Brightness.light}) {
    final isDark = brightness == Brightness.dark;
    if (deceased) return isDark ? darkDeceasedColors : deceasedColors;
    var hash = 0;
    final name = key
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .split(_spaces)
        .where((word) => word.isNotEmpty)
        .join(' ');
    for (final rune in name.runes) {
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
            ? AppIcon(AppGlyph.user, color: foreground, size: size * .52)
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
                            height: 1.2,
                            fontWeight: FontWeight.w600)))));
    // A photo given whole is decoded no bigger than the circle it fills.
    final whole = photo;
    final image = whole is MemoryImage
        ? ResizeImage(whole,
            width: (size * MediaQuery.devicePixelRatioOf(context)).round())
        : whole;
    final circle = Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(size / 2)),
        child: image == null
            ? fallback
            : Image(
                image: image,
                width: size,
                height: size,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                frameBuilder: (_, child, frame, synchronous) =>
                    synchronous || frame != null ? child : fallback,
                errorBuilder: (_, __, ___) => fallback));
    if (decorative) {
      return ExcludeSemantics(child: circle);
    }
    return Semantics(
        label: name,
        excludeSemantics: true,
        child: circle);
  }
}

/// Nothing here yet: an empty window, one friendly line and one thing to do.
/// Without [icon], as after a search, only the words.
class HeritageEmpty extends StatelessWidget {
  final AppGlyph? icon;
  final String message;
  final Widget? action;

  /// A quieter second line: what the reader can do here.
  final String? detail;
  const HeritageEmpty(
      {super.key, this.icon, required this.message, this.detail, this.action});
  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.symmetric(vertical: icon == null ? 16 : 24),
      child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          EmptyArch(icon: icon!),
          const SizedBox(height: 16),
        ],
        Text(message,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodyLarge
                ?.copyWith(color: context.colors.text)),
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(detail!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall),
        ],
        if (action != null) ...[const SizedBox(height: 16), action!],
      ])));
}

/// The bottom bar, built from [visibleAppTabs] in `config/app_layout.dart`: a
/// rounded bar floating over the page, the chosen tab a red pill.
///
/// The shell lays the page behind it ([Scaffold.extendBody]), so a page learns
/// the bar's height from the bottom padding of its [MediaQuery].
class HeritageNavigation extends StatelessWidget {
  final AppTab selected;
  final ValueChanged<AppTab> onSelect;
  final List<AppTabConfig>? tabs;
  const HeritageNavigation(
      {super.key, required this.selected, required this.onSelect, this.tabs});

  /// Room between a name and the sides of its tab, and the pill's corners.
  static const _nameSide = 3.0, _corner = 18.0;

  /// The name's size before the phone's text setting.
  static const _size = 13.0;

  @override
  Widget build(BuildContext context) {
    final shown = tabs ?? visibleAppTabs;
    // A bar with one place in it leads nowhere. While typing it makes way.
    if (shown.length < 2 || MediaQuery.viewInsetsOf(context).bottom > 0) {
      return const SizedBox.shrink();
    }
    final colors = context.colors;
    final names = [
      for (final entry in shown)
        context.launchText(ne: entry.labelNe, en: entry.labelEn)
    ];
    final base = Theme.of(context).textTheme.labelSmall!;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    // A narrow phone gives the room around the bar to the names.
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final side = narrow ? 6.0 : 10.0, inset = narrow ? 3.0 : 4.0;
    // The page's own colour: the bar stands outside the tabs' theme.
    final page = AppTheme.tabLook(Theme.of(context))
        .extension<AppColors>()!
        .background;
    final floating = Padding(
        padding: EdgeInsets.fromLTRB(
            side, 4, side, bottom + 4 > side ? bottom + 4 : side),
        child: DecoratedBox(
            key: const ValueKey('nav-bar'),
            decoration: BoxDecoration(
                color: colors.bar,
                borderRadius: BorderRadius.circular(34),
                boxShadow: [
                  BoxShadow(
                      color: colors.shadow.withValues(alpha: .16),
                      blurRadius: 24,
                      offset: const Offset(0, 8))
                ]),
            child: Material(
                type: MaterialType.transparency,
                child: Padding(
                    padding: EdgeInsets.all(inset),
                    child: LayoutBuilder(
                        builder: (context, box) => _row(
                            context, shown, names, base, box.maxWidth))))));
    // What scrolls behind fades into the page, so nothing shows cut off in
    // the strip under the bar. Taps go through it.
    return Semantics(
      sortKey: const OrdinalSortKey(100),
      explicitChildNodes: true,
      child: Stack(children: [
        Positioned.fill(
            child: IgnorePointer(
                child: DecoratedBox(
                    key: const ValueKey('nav-fade'),
                    decoration: BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [page.withValues(alpha: 0), page],
                            stops: const [0, .7]))))),
        floating,
      ]),
    );
  }

  /// Every tab is as wide as the others, so the middle one is in the middle of
  /// the screen. The names follow the phone's text size, all at one size, until
  /// the longest of them fills its tab.
  Widget _row(BuildContext context, List<AppTabConfig> shown,
      List<String> names, TextStyle base, double room) {
    final style = base.copyWith(fontSize: _size, height: 1.35);
    final asked = MediaQuery.textScalerOf(context).scale(_size) / _size;
    final most = room / shown.length - _nameSide * 2;
    // Measured bold, so a name does not grow or shrink when it is chosen.
    double fit(String name) {
      final painter = TextPainter(
          text: TextSpan(
              text: name,
              style: style.copyWith(fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr,
          maxLines: 1)
        ..layout();
      final width = painter.width;
      painter.dispose();
      return width * asked <= most ? asked : most / width;
    }

    final localizations = MaterialLocalizations.of(context);
    final size = _size * names.map(fit).reduce(math.min);
    return Row(children: [
      for (var i = 0; i < shown.length; i++)
        Expanded(
            child: _tab(
                context,
                shown[i],
                names[i],
                style.copyWith(fontSize: size),
                localizations.tabLabel(
                    tabIndex: i + 1, tabCount: shown.length))),
    ]);
  }

  Widget _tab(BuildContext context, AppTabConfig entry, String name,
      TextStyle style, String place) {
    final chosen = entry.tab == selected;
    final ink = chosen ? AppTheme.onSindoor : context.colors.barInk;
    return Semantics(
        key: ValueKey('tab-${entry.tab.name}'),
        container: true,
        button: true,
        selected: chosen,
        label: '$name\n$place',
        onTap: () => onSelect(entry.tab),
        excludeSemantics: true,
        child: Material(
            color: chosen ? AppTheme.sindoor : Colors.transparent,
            shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(_corner))),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                onTap: () => onSelect(entry.tab),
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AppIcon(entry.glyph, size: 22, color: ink),
                          const SizedBox(height: 2),
                          Text(name,
                              maxLines: 1,
                              softWrap: false,
                              textScaler: TextScaler.noScaling,
                              style: style.copyWith(
                                  color: ink,
                                  fontWeight: chosen
                                      ? FontWeight.w700
                                      : FontWeight.w600)),
                        ])))));
  }
}
