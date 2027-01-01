import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';

/// Marks what the page's button never rests on: a post's heart, comment and
/// menu buttons, a date, an answer button, a link.
const keepClearOfPageButton = Object();

/// Room a page leaves after its last line, so that its button lies on nothing
/// there.
const pageButtonRoom = 88.0;

/// The page's own button at the bottom right: the pencil on Community, the
/// calendar on Events. It stays fixed at the bottom right without climbing or
/// shrinking over cards, slides away while scrolling down, and returns when
/// scrolling up or at the top.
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

  /// Kept for existing callers; the button never climbs or shrinks.
  final bool stepsAside;

  final AppGlyph glyph;
  final Key buttonKey;
  final Object heroTag;

  final ScrollController scroll;

  /// Kept for existing callers.
  final GlobalKey page;
  final String label;
  final VoidCallback? onPressed;

  @override
  State<PageActionButton> createState() => PageActionButtonState();
}

class PageActionButtonState extends State<PageActionButton> {
  bool _hidden = false;

  @override
  void didUpdateWidget(covariant PageActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another list under it: bring the button back into view.
    if (oldWidget.scroll != widget.scroll) _hidden = false;
  }

  /// The page says how it moved.
  void scrolled(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return;
    }
    var hidden = _hidden;
    if (notification.metrics.pixels <= 0) {
      hidden = false;
    } else if (notification is ScrollUpdateNotification) {
      final by = notification.scrollDelta ?? 0;
      if (by > 0) {
        hidden = true;
      } else if (by < 0 && notification.metrics.extentAfter > 0) {
        // Settling back at the very end is the list's own move, not a finger
        // going up.
        hidden = false;
      }
    }
    if (hidden != _hidden) setState(() => _hidden = hidden);
  }

  /// The page's content changed under it. With nothing left to scroll up, the
  /// button would never come back by itself.
  void settle() {
    final scroll = widget.scroll;
    if (!scroll.hasClients ||
        scroll.positions.last.maxScrollExtent <= 0) {
      show();
    }
  }

  /// The page shows something else, such as another filter.
  void show() {
    if (_hidden && mounted) setState(() => _hidden = false);
  }

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final maxLabelWidth =
        (MediaQuery.sizeOf(context).width - 104).clamp(64.0, 260.0);
    return IgnorePointer(
      ignoring: _hidden,
      child: ExcludeSemantics(
        excluding: _hidden,
        child: AnimatedOpacity(
          opacity: _hidden ? 0 : 1,
          duration: duration,
          curve: Curves.easeOut,
          child: AnimatedSlide(
            offset: _hidden ? const Offset(0, 2) : Offset.zero,
            duration: duration,
            curve: Curves.easeOut,
            child: Semantics(
              sortKey: const OrdinalSortKey(20),
              container: true,
              button: true,
              label: widget.label,
              onTap: widget.onPressed,
              excludeSemantics: true,
              child: FloatingActionButton.extended(
                key: widget.buttonKey,
                heroTag: widget.heroTag,
                tooltip: widget.label,
                isExtended: true,
                onPressed: widget.onPressed,
                icon:
                    AppIcon(widget.glyph, size: 24, color: AppTheme.onSindoor),
                label: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxLabelWidth),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
