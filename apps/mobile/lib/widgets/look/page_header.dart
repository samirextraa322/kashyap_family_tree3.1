import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/family_dates.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import 'app_icon.dart';
import 'app_logo.dart';
import 'header_metrics.dart';

/// Status bar icons that can be read on the header and on the page under it.
SystemUiOverlayStyle pageBars(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: context.colors.background)
        : SystemUiOverlayStyle.dark
            .copyWith(statusBarColor: Colors.transparent);

/// The top of a main tab: the mountains, in the morning when the app is light
/// and in the evening when it is dark, fading into the page. On them a title,
/// a small second line and up to two round buttons.
class PageHeader extends StatelessWidget {
  const PageHeader(
      {super.key,
      required this.child,
      this.actions = const [],
      this.leading,
      this.below,
      this.compact = false});

  /// With the usual size of words; larger words make it taller.
  static const height = 150.0;

  /// Lower header for the tree tab so the drawing gets more room.
  static const compactHeight = 104.0;

  /// The same on every tab: a little lower on a short phone, where the
  /// pages, and above all the tree, need the room.
  static double heightOn(BuildContext context) =>
      MediaQuery.sizeOf(context).height < 700 ? 122 : height;

  static const morning = 'assets/heritage/header_morning.webp';
  static const evening = 'assets/heritage/header_evening.webp';

  /// The words, usually a [PageTitle].
  final Widget child;
  final List<Widget> actions;

  /// A way back, on a page opened on top of another.
  final Widget? leading;

  /// Full-width line directly under the title and buttons, inside the header.
  final Widget? below;

  /// Shorter minHeight while keeping the buttons at the same top offset.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final buttons = [
      for (final action in actions)
        Padding(
            padding: const EdgeInsets.only(left: 8),
            child: _Round(child: action)),
    ];
    final back = leading == null ? null : _Round(child: leading!);
    // Main-tab titles fit one line beside their actions. Longer page titles
    // get the whole width when the phone enlarges words.
    final screenWidth = MediaQuery.sizeOf(context).width;
    final textLarge = MediaQuery.textScalerOf(context).scale(10) > 12;
    final mainTab = (child is PageTitle && (child as PageTitle).showLogo) ||
        (child is AppLogo && (child as AppLogo).showWordmark);
    final large =
        !mainTab && (textLarge || (screenWidth < 360 && buttons.length >= 3));
    final row = large
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
                if (back != null || buttons.isNotEmpty)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (back != null) back,
                      if (buttons.isNotEmpty)
                        Expanded(
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 0,
                            runSpacing: 6,
                            children: buttons,
                          ),
                        ),
                    ],
                  ),
                child,
              ])
        // Title and buttons start on one line on every tab, however long
        // the words are. Home puts its small greeting beside the buttons and
        // its date row below.
        : Row(
            crossAxisAlignment: below == null
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
                if (back != null)
                  Padding(
                      padding: const EdgeInsets.only(right: 10), child: back),
                Expanded(child: child),
                ...buttons,
              ]);
    // Large words: a main tab's small line leaves the narrow room beside the
    // buttons and takes the whole width under them.
    var top2 = row;
    var under = below;
    final title = child;
    if (textLarge &&
        under == null &&
        buttons.isNotEmpty &&
        title is PageTitle &&
        title.showLogo &&
        title.subtitle != null) {
      top2 = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (back != null)
          Padding(padding: const EdgeInsets.only(right: 10), child: back),
        Expanded(
            child:
                PageTitle(title.title, showLogo: true, compact: title.compact)),
        ...buttons,
      ]);
      under = _TwoLines(title.subtitle!, style: PageTitle.subtitleStyle(context));
    }
    final words = under == null
        ? top2
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              top2,
              const SizedBox(height: 2),
              under,
            ],
          );
    return Semantics(
        sortKey: const OrdinalSortKey(0),
        explicitChildNodes: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: pageBars(context),
        child: LayoutBuilder(builder: (context, box) {
          // Where the words end: the picture is washed out at least that far.
          final reach = large
              ? 1.0
              : ((box.maxWidth - 14 - buttons.length * 56) / box.maxWidth)
                  .clamp(.4, 1.0);
          return Stack(children: [
            Positioned.fill(child: _Mountains(reach: reach)),
            ConstrainedBox(
                constraints: BoxConstraints(
                    minHeight: compact
                        ? math.max(PageHeader.compactHeight, top + 64)
                        : math.max(heightOn(context), top + 72)),
                child: Padding(
                    // Large words leave no room to spare above the page.
                    // When only a narrow screen stacked 3 buttons, keep the
                    // top offset so those buttons align with the other tabs.
                    padding: textLarge
                        ? EdgeInsets.fromLTRB(20, top + 8, 14, compact ? 4 : 6)
                        : EdgeInsets.fromLTRB(
                            20, top + 10, 14, large ? 0 : (compact ? 6 : 14)),
                    child: words)),
          ]);
        })));
  }
}

/// At most two lines with no word broken or left out: where the phone's words
/// are too large for that, they are set a little smaller.
class _TwoLines extends StatelessWidget {
  const _TwoLines(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) {
        final look = DefaultTextStyle.of(context).style.merge(style);
        var scaler = MediaQuery.textScalerOf(context);
        var size = look.fontSize ?? 14;
        bool fits() {
          final painter = TextPainter(
              text: TextSpan(text: text, style: look.copyWith(fontSize: size)),
              textScaler: scaler,
              textDirection: Directionality.of(context),
              maxLines: 2)
            ..layout(maxWidth: box.maxWidth);
          final ok = !painter.didExceedMaxLines &&
              painter.minIntrinsicWidth <= box.maxWidth;
          painter.dispose();
          return ok;
        }

        while (size > 10 && !fits()) {
          size -= .5;
        }
        return Text(text,
            maxLines: 2, style: look.copyWith(fontSize: size));
      });
}

/// Today in both calendars, for the second line of a header.
String todayLine(BuildContext context, DateTime? now) {
  final bs = BsDay.today(now);
  return [
    if (bs != null) context.bsDayMonth(bs),
    friendlyWeekdayDate(nepalTodayDate(now), nepali: context.usesNepali),
  ].join(' · ');
}

/// A title and a small line under it.
class PageTitle extends StatelessWidget {
  const PageTitle(this.title,
      {super.key, this.subtitle, this.showLogo = false, this.compact = false});

  final String title;
  final String? subtitle;
  final bool showLogo;
  final bool compact;

  /// Large to begin with; words the phone already enlarges start a step down.
  static TextStyle? style(BuildContext context, {bool compact = false}) {
    final theme = Theme.of(context).textTheme;
    if (compact) {
      return (MediaQuery.textScalerOf(context).scale(10) > 12
              ? theme.titleMedium
              : theme.titleLarge)
          ?.copyWith(fontSize: 21, fontWeight: FontWeight.w700, height: 1.15);
    }
    return MediaQuery.textScalerOf(context).scale(10) > 12
        ? theme.headlineSmall
        : theme.headlineMedium;
  }

  static TextStyle? subtitleStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .bodySmall
      ?.copyWith(color: context.colors.muted, fontWeight: FontWeight.w500);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final titleWidget = Text(title,
        maxLines: showLogo ? 1 : null,
        style: showLogo
            ? theme.titleLarge?.copyWith(
                fontSize: HeaderMetrics.title,
                fontWeight: FontWeight.w700,
                height: 1.15)
            : PageTitle.style(context, compact: compact));
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
            header: true,
            child: showLogo
                ? SizedBox(
                    height: HeaderMetrics.firstLine,
                    child: Align(
                        // Narrow titles can fit down by different amounts;
                        // enlarged words still begin on the same line.
                        alignment:
                            MediaQuery.textScalerOf(context).scale(10) > 12
                                ? AlignmentDirectional.topStart
                                : AlignmentDirectional.centerStart,
                        child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: titleWidget)))
                : titleWidget),
        if (subtitle != null)
          Text(subtitle!,
              style: showLogo
                  ? subtitleStyle(context)
                  : theme.bodySmall?.copyWith(
                      color:
                          compact ? context.colors.muted : context.colors.text,
                      fontWeight: compact ? FontWeight.w500 : FontWeight.w600)),
      ],
    );
    if (!showLogo) return words;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(
          height: HeaderMetrics.firstLine,
          child: Center(child: AppLogo(size: HeaderMetrics.logo))),
      const SizedBox(width: HeaderMetrics.gap),
      Expanded(child: words),
    ]);
  }
}

class _Mountains extends StatelessWidget {
  const _Mountains({required this.reach});

  final double reach;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    Color wash(double alpha) => colors.scrim.withValues(alpha: alpha);
    return ExcludeSemantics(child: LayoutBuilder(builder: (context, box) {
      // Decoded no larger than it is drawn. The picture is twice as wide as
      // it is high.
      final wide = math.max(box.maxWidth, box.maxHeight * 2) * ratio;
      return Stack(fit: StackFit.expand, children: [
        Image.asset(dark ? PageHeader.evening : PageHeader.morning,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -.1),
            cacheWidth: math.min(wide.ceil(), 1200),
            gaplessPlayback: true),
        DecoratedBox(
            decoration: BoxDecoration(
                gradient: LinearGradient(colors: [
          wash(dark ? .78 : .84),
          wash(dark ? .66 : .62),
          wash(dark ? (reach > .9 ? .66 : .08) : (reach > .9 ? .62 : 0)),
        ], stops: [
          0,
          reach > .9 ? .8 : reach - .06,
          1
        ]))),
        // Soft into the page below.
        DecoratedBox(
            decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
              colors.background.withValues(alpha: 0),
              colors.background.withValues(alpha: .45),
              colors.background,
            ],
                    stops: const [
              .6,
              .82,
              1
            ]))),
      ]);
    }));
  }
}

/// The soft circle that keeps a button readable on the picture.
class _Round extends StatelessWidget {
  const _Round({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isPill = child is TextButton;
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surface.withValues(alpha: .86),
          shape: isPill ? BoxShape.rectangle : BoxShape.circle,
          borderRadius: isPill ? BorderRadius.circular(24) : null,
          boxShadow: [
            BoxShadow(
              color: context.colors.shadow.withValues(alpha: .12),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: isPill
            ? ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: child,
              )
            : SizedBox(width: 48, height: 48, child: Center(child: child)),
      ),
    );
  }
}

/// A way back on a header.
class HeaderBack extends StatelessWidget {
  const HeaderBack({super.key, this.onPressed, this.backKey});

  final VoidCallback? onPressed;
  final Key? backKey;

  @override
  Widget build(BuildContext context) => IconButton(
      key: backKey,
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: onPressed ?? () => Navigator.maybeOf(context)?.maybePop(),
      icon: Semantics(
        label: MaterialLocalizations.of(context).backButtonTooltip,
        child: AppIcon(AppGlyph.back, size: 24, color: context.colors.text),
      ));
}

/// A header that scrolls away with the page leaves the words under the status
/// bar; a strip of page colour comes over them as it goes.
class StatusShade extends StatefulWidget {
  const StatusShade({super.key, required this.child});

  final Widget child;

  @override
  State<StatusShade> createState() => _StatusShadeState();
}

class _StatusShadeState extends State<StatusShade> {
  final _covered = ValueNotifier<double>(0);

  @override
  void dispose() {
    _covered.dispose();
    super.dispose();
  }

  bool _moved(ScrollMetrics metrics, int depth) {
    if (depth == 0 && metrics.axis == Axis.vertical) {
      _covered.value = (metrics.pixels / 40).clamp(0.0, 1.0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
        value: pageBars(context),
        child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) => _moved(n.metrics, n.depth),
            child: NotificationListener<ScrollNotification>(
                onNotification: (n) => _moved(n.metrics, n.depth),
                child: Stack(fit: StackFit.expand, children: [
                  widget.child,
                  Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: top,
                      child: IgnorePointer(
                          child: ValueListenableBuilder<double>(
                              valueListenable: _covered,
                              builder: (context, value, _) => ColoredBox(
                                  key: const ValueKey('status-shade'),
                                  color: context.colors.background
                                      .withValues(alpha: value))))),
                ]))));
  }
}
