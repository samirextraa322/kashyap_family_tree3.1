import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';

/// Marks what the page's button never rests on: a post's heart, comment and
/// menu buttons, a date, an answer button, a link.
const keepClearOfPageButton = Object();

/// Room a page leaves after its last line, so that its button lies on nothing
/// there.
const pageButtonRoom = 88.0;

/// The page's own button at the bottom right: the pencil on Community, the
/// calendar on Events. It carries its word at the top of the page and is the
/// icon alone while the reader goes down. Where the page rests at its top or its
/// end on something marked, it moves up out of the way.
class PageActionButton extends StatefulWidget {
  const PageActionButton(
      {super.key,
      required this.scroll,
      required this.page,
      required this.label,
      required this.onPressed,
      required this.glyph,
      required this.buttonKey,
      required this.heroTag,
      this.stepsAside = false});

  /// On a page full of dates and answers the button gives up its word before it
  /// climbs, and is put away until the page is moved sooner than climbing into
  /// the top half.
  final bool stepsAside;

  final AppGlyph glyph;
  final Key buttonKey;
  final Object heroTag;

  final ScrollController scroll;

  /// Everything marked [keepClearOfPageButton] in here is kept clear.
  final GlobalKey page;
  final String label;
  final VoidCallback? onPressed;

  @override
  State<PageActionButton> createState() => PageActionButtonState();
}

class PageActionButtonState extends State<PageActionButton> {
  bool _small = false;
  double _lift = 0;
  bool _aside = false;

  /// The word is given up for want of room.
  bool _narrow = false;
  final _button = GlobalKey();

  @override
  void didUpdateWidget(covariant PageActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another list under it: its own places are tried afresh.
    if (oldWidget.scroll != widget.scroll) _narrow = false;
  }

  /// The page says how it moved.
  void scrolled(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return;
    }
    var small = _small;
    if (notification.metrics.pixels <= 0) {
      small = false;
    } else if (notification is ScrollUpdateNotification) {
      final by = notification.scrollDelta ?? 0;
      if (by != 0) small = by > 0;
    }
    if (small != _small) setState(() => _small = small);
    if (notification is ScrollUpdateNotification && _narrow) {
      setState(() => _narrow = false);
    }
    settle();
  }

  /// Looks again after the next frame.
  void settle() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _keepClear());
  }

  void _keepClear() {
    if (!mounted) return;
    var lift = 0.0;
    var aside = false;
    final button = _button.currentContext?.findRenderObject() as RenderBox?;
    final page = widget.page.currentContext;
    if (button != null &&
        button.hasSize &&
        page != null &&
        widget.scroll.hasClients) {
      final at = widget.scroll.position;
      if (at.pixels <= .5 || at.pixels >= at.maxScrollExtent - .5) {
        // Where it stands when nothing is in the way.
        // By its middle, which stays put while the button grows into place.
        final home = Rect.fromCenter(
                center: button
                    .localToGlobal(button.size.center(Offset.zero)),
                width: button.size.width,
                height: button.size.height)
            .translate(0, _lift);
        final taken = _buttonsOn(page);
        for (var i = 0; i < taken.length; i++) {
          final here = home.translate(0, -lift).inflate(4);
          final hit = taken.where(here.overlaps).firstOrNull;
          if (hit == null) break;
          lift = home.bottom - hit.top + 8;
        }
        if (widget.stepsAside && lift > .5 && !_small && !_narrow) {
          // Alone the icon is narrower and may need no other place: look again.
          setState(() => _narrow = true);
          return;
        }
        final whole = page.findRenderObject();
        if (widget.stepsAside &&
            whole is RenderBox &&
            whole.hasSize &&
            home.center.dy - lift <
                whole.localToGlobal(whole.size.center(Offset.zero)).dy) {
          aside = true;
          lift = 0;
        }
      }
    }
    if ((lift - _lift).abs() > .5 || aside != _aside) {
      setState(() {
        _lift = lift;
        _aside = aside;
      });
    }
  }

  static List<Rect> _buttonsOn(BuildContext page) {
    final found = <Rect>[];
    void look(Element element) {
      final widget = element.widget;
      if (widget is MetaData && widget.metaData == keepClearOfPageButton) {
        final box = element.renderObject;
        if (box is RenderBox && box.attached && box.hasSize) {
          found.add(box.localToGlobal(Offset.zero) & box.size);
        }
        return;
      }
      element.visitChildElements(look);
    }

    page.visitChildElements(look);
    return found;
  }

  @override
  Widget build(BuildContext context) {
    settle();
    return Padding(
      padding: EdgeInsets.only(bottom: _lift),
      // Put away it keeps its size, so its place can still be measured.
      child: Visibility(
        visible: !_aside,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: Semantics(
        button: true,
        label: widget.label,
        onTap: widget.onPressed,
        excludeSemantics: true,
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            settle();
            return true;
          },
          child: SizeChangedLayoutNotifier(
          key: _button,
          child: FloatingActionButton.extended(
            key: widget.buttonKey,
            heroTag: widget.heroTag,
            tooltip: widget.label,
            isExtended: !_small && !_narrow,
            onPressed: widget.onPressed,
            icon: AppIcon(widget.glyph, size: 24, color: AppTheme.onSindoor),
            label: Text(widget.label),
          ),
        )),
      ),
      ),
    );
  }
}
