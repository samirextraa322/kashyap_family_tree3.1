import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';
import 'look_parts.dart';

/// One of the big buttons on a page: a picture over its name.
typedef Tile = ({Key? key, AppGlyph? glyph, IconData? icon, String label, VoidCallback onTap});

/// Big buttons three to a row, two where the words would not fit, each row as
/// high as its longest name.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.tiles});

  final List<Tile> tiles;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) {
        final words = MediaQuery.textScalerOf(context).scale(1);
        final across = box.maxWidth / words >= 260 ? 3 : 2;
        return Column(children: [
          for (var i = 0; i < tiles.length; i += across) ...[
            if (i > 0) const SizedBox(height: 10),
            IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  for (var j = 0; j < across; j++) ...[
                    if (j > 0) const SizedBox(width: 10),
                    Expanded(
                        child: i + j < tiles.length
                            ? _tile(context, tiles[i + j])
                            : const SizedBox.shrink()),
                  ]
                ])),
          ]
        ]);
      });

  Widget _tile(BuildContext context, Tile tile) {
    final ink = context.colors.text;
    return Semantics(
        button: true,
        child: SoftCard(
            key: tile.key,
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
                onTap: tile.onTap,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 100),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 12),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              tile.glyph != null
                                  ? AppIcon(tile.glyph!, size: 30, color: ink)
                                  : Icon(tile.icon, size: 30, color: ink),
                              const SizedBox(height: 8),
                              Text(tile.label,
                                  textAlign: TextAlign.center,
                                  style:
                                      Theme.of(context).textTheme.titleSmall),
                            ]))))));
  }
}
