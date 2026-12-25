import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import 'community_filters.dart';

/// What the write button's sheet can start.
enum CommunityWrite { post, photo, memory, event, announcement }

/// Marks a post's heart, comment and menu buttons: the write button never
/// rests on one.
const communityKeepClear = Object();

/// The rows of the sheet; with a filter on, the one that matches it is first.
Future<CommunityWrite?> chooseWhatToWrite(BuildContext context,
    {required CommunityFilter filter, required bool announce}) {
  final rows = [
    CommunityWrite.post,
    CommunityWrite.photo,
    CommunityWrite.memory,
    CommunityWrite.event,
    if (announce) CommunityWrite.announcement,
  ];
  final first = switch (filter) {
    CommunityFilter.memories => CommunityWrite.memory,
    CommunityFilter.events => CommunityWrite.event,
    CommunityFilter.announcements => CommunityWrite.announcement,
    _ => CommunityWrite.post,
  };
  if (rows.remove(first)) rows.insert(0, first);
  return showModalBottomSheet<CommunityWrite>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) {
      final copy = sheet.launchText;
      (AppGlyph, String) look(CommunityWrite row) => switch (row) {
            CommunityWrite.post => (
                AppGlyph.edit,
                copy(ne: 'पोस्ट लेख्नुहोस्', en: 'Write a post')
              ),
            CommunityWrite.photo => (
                AppGlyph.photo,
                copy(ne: 'तस्बिर', en: 'Photo')
              ),
            CommunityWrite.memory => (
                AppGlyph.heart,
                copy(ne: 'सम्झना', en: 'Memory')
              ),
            CommunityWrite.event => (
                AppGlyph.event,
                copy(ne: 'कार्यक्रम', en: 'Event')
              ),
            CommunityWrite.announcement => (
                AppGlyph.bell,
                copy(ne: 'सूचना', en: 'Announcement')
              ),
          };
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final row in rows)
              ListTile(
                key: ValueKey('community-write-${row.name}'),
                minTileHeight: 64,
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: AppIcon(look(row).$1,
                    size: 26, color: sheet.colors.accent),
                title: Text(look(row).$2,
                    style: Theme.of(sheet).textTheme.titleMedium),
                onTap: () => Navigator.pop(sheet, row),
              ),
          ]),
        ),
      );
    },
  );
}

/// The pencil at the bottom right. It carries its word at the top of the page
/// and is the pencil alone while the reader goes down. Where the page rests at
/// its top or its end on a post's button, it moves up out of the way.
class CommunityWriteButton extends StatefulWidget {
  const CommunityWriteButton(
      {super.key,
      required this.scroll,
      required this.page,
      required this.label,
      required this.onPressed});

  final ScrollController scroll;

  /// The list whose buttons are kept clear.
  final GlobalKey page;
  final String label;
  final VoidCallback? onPressed;

  @override
  State<CommunityWriteButton> createState() => CommunityWriteButtonState();
}

class CommunityWriteButtonState extends State<CommunityWriteButton> {
  bool _small = false;
  double _lift = 0;
  final _button = GlobalKey();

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
    settle();
  }

  /// Looks again after the next frame.
  void settle() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _keepClear());
  }

  void _keepClear() {
    if (!mounted) return;
    var lift = 0.0;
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
      }
    }
    if ((lift - _lift).abs() > .5) setState(() => _lift = lift);
  }

  static List<Rect> _buttonsOn(BuildContext page) {
    final found = <Rect>[];
    void look(Element element) {
      final widget = element.widget;
      if (widget is MetaData && widget.metaData == communityKeepClear) {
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
            key: const ValueKey('community-write'),
            heroTag: 'community-write',
            tooltip: widget.label,
            isExtended: !_small,
            onPressed: widget.onPressed,
            icon: const AppIcon(AppGlyph.edit,
                size: 24, color: AppTheme.onSindoor),
            label: Text(widget.label),
          ),
        )),
      ),
    );
  }
}
