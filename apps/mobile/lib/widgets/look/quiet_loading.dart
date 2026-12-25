import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';

/// Shows [child] only when the wait is longer than a moment, and lets it fade
/// in once. Nothing blinks, spins or shimmers.
class QuietLoading extends StatefulWidget {
  const QuietLoading({super.key, required this.child});

  final Widget child;

  @override
  State<QuietLoading> createState() => _QuietLoadingState();
}

class _QuietLoadingState extends State<QuietLoading>
    with SingleTickerProviderStateMixin {
  late final _show = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 500))
    ..forward();
  late final _fade =
      CurvedAnimation(parent: _show, curve: const Interval(.6, 1));

  @override
  void dispose() {
    _fade.dispose();
    _show.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: context.launchText(ne: 'आउँदै छ…', en: 'Loading…'),
        child: ExcludeSemantics(
            child: FadeTransition(opacity: _fade, child: widget.child)),
      );
}

/// A word, a face or a card that has not arrived yet.
class LoadingShape extends StatelessWidget {
  const LoadingShape.line({super.key, this.width = 120, this.height = 12})
      : radius = 6;
  const LoadingShape.face({super.key, double size = 48})
      : width = size,
        height = size,
        radius = size / 2;
  const LoadingShape.card(
      {super.key, this.width = double.infinity, this.height = 120})
      : radius = 20;

  final double width, height, radius;

  @override
  Widget build(BuildContext context) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
          color: context.colors.stone,
          borderRadius: BorderRadius.circular(radius)));
}

/// A list of people or messages on its way.
class LoadingRows extends StatelessWidget {
  const LoadingRows(
      {super.key, this.count = 4, this.padding = EdgeInsets.zero});

  /// Fills a page: the usual edges and a few more rows.
  const LoadingRows.page({super.key})
      : count = 6,
        padding = const EdgeInsets.fromLTRB(20, 16, 20, 16);

  final int count;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => QuietLoading(
        child: ClipRect(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: padding,
            child: Column(children: [
              for (var i = 0; i < count; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(children: [
                    const LoadingShape.face(),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LoadingShape.line(width: i.isEven ? 160 : 120),
                            const SizedBox(height: 10),
                            LoadingShape.line(width: i.isEven ? 100 : 180),
                          ]),
                    ),
                  ]),
                ),
            ]),
          ),
        ),
      );
}

/// One card on its way.
class LoadingCard extends StatelessWidget {
  const LoadingCard({super.key, this.height = 160});

  final double height;

  @override
  Widget build(BuildContext context) =>
      QuietLoading(child: LoadingShape.card(height: height));
}

/// A person's page on its way: the arch, the name and the buttons.
class LoadingPerson extends StatelessWidget {
  const LoadingPerson({super.key});

  @override
  Widget build(BuildContext context) => QuietLoading(
        child: ClipRect(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
            child: Column(children: [
              Container(
                  width: 132,
                  height: 168,
                  decoration: BoxDecoration(
                      color: context.colors.stone,
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(66)))),
              const SizedBox(height: 24),
              const LoadingShape.line(width: 180, height: 18),
              const SizedBox(height: 12),
              const LoadingShape.line(),
              const SizedBox(height: 28),
              const LoadingShape.card(height: 52),
              const SizedBox(height: 32),
              const LoadingRows(count: 2),
            ]),
          ),
        ),
      );
}

/// The family tree on its way: parents, the person in the middle, children.
class LoadingTree extends StatelessWidget {
  const LoadingTree({super.key});

  @override
  Widget build(BuildContext context) => const QuietLoading(
        child: Center(
          child: SingleChildScrollView(
            physics: NeverScrollableScrollPhysics(),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                LoadingShape.face(size: 80),
                SizedBox(width: 48),
                LoadingShape.face(size: 80),
              ]),
              SizedBox(height: 40),
              LoadingShape.face(size: 112),
              SizedBox(height: 12),
              LoadingShape.line(),
              SizedBox(height: 40),
              LoadingShape.face(size: 80),
            ]),
          ),
        ),
      );
}

/// A row of faces on its way, as on Home.
class LoadingFaces extends StatelessWidget {
  const LoadingFaces({super.key});

  @override
  Widget build(BuildContext context) => QuietLoading(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(children: [
            for (var i = 0; i < 4; i++)
              const Padding(
                padding: EdgeInsets.only(right: 24),
                child: Column(children: [
                  LoadingShape.face(size: 68),
                  SizedBox(height: 12),
                  LoadingShape.line(width: 56),
                ]),
              ),
          ]),
        ),
      );
}

/// Something is being saved or fetched while the page stays as it is.
class BusyLine extends StatelessWidget {
  const BusyLine({super.key});

  @override
  Widget build(BuildContext context) => QuietLoading(
      child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: const LinearProgressIndicator()));
}

/// The app's own mark while it opens, where the phone's start screen
/// had it: Android 12 and later draw the icon as a circle of 160.
/// It stays until there is something to show, so nothing flashes in between.
class StartPage extends StatelessWidget {
  const StartPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        // The colour of the phone's opening screen and of the page after it.
        backgroundColor: AppTheme.tabLook(Theme.of(context))
            .scaffoldBackgroundColor,
        body: Center(
          child: Semantics(
            label: context.launchText(ne: 'खुल्दै छ…', en: 'Opening…'),
            // Shaped and sized like the icon the phone has just shown.
            child: ClipRRect(
              borderRadius: BorderRadius.circular(44),
              child: Image.asset('assets/heritage/app_icon.png',
                  width: 150, height: 150, excludeFromSemantics: true),
            ),
          ),
        ),
      );
}
