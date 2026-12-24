import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../services/event_card_image.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/dhaka.dart';
import 'access_invite_screen.dart';

/// Shows the family tree as one picture. Nothing leaves the phone until the
/// member taps Share. [tree] is released when the sheet closes.
Future<void> showTreePicture(
  BuildContext context, {
  required ui.Image tree,
  required Size treeSize,
  required String name,
  MethodChannel shareChannel = inviteShareChannel,
  Future<Uint8List?> Function(GlobalKey card, double pixelRatio)? renderer,
}) async {
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.colors.sheet,
      builder: (_) => _TreePictureSheet(
          tree: tree,
          treeSize: treeSize,
          name: name,
          shareChannel: shareChannel,
          renderer: renderer),
    );
  } finally {
    // The closing sheet still draws the picture for a moment.
    Future<void>.delayed(const Duration(seconds: 1), tree.dispose);
  }
}

class _TreePictureSheet extends StatefulWidget {
  const _TreePictureSheet(
      {required this.tree,
      required this.treeSize,
      required this.name,
      required this.shareChannel,
      this.renderer});

  final ui.Image tree;
  final Size treeSize;
  final String name;
  final MethodChannel shareChannel;
  final Future<Uint8List?> Function(GlobalKey card, double pixelRatio)?
      renderer;

  @override
  State<_TreePictureSheet> createState() => _TreePictureSheetState();
}

class _TreePictureSheetState extends State<_TreePictureSheet> {
  final _card = GlobalKey();
  bool _busy = false, _failed = false;

  Future<void> _share() async {
    if (_busy) return;
    final copy = context.launchText;
    final title = copy(ne: 'वंशवृक्ष पठाउनुहोस्', en: 'Share family tree');
    final text = _title(context);
    setState(() {
      _busy = true;
      _failed = false;
    });
    var shared = false;
    try {
      final size = _card.currentContext?.size ?? const Size(360, 480);
      final ratio = math.min(3.0, 2400 / size.longestSide);
      final bytes = await (widget.renderer?.call(_card, ratio) ??
          captureBoundaryPng(_card, pixelRatio: ratio));
      if (bytes != null) {
        await widget.shareChannel.invokeMethod<Object?>('shareImage',
            {'bytes': bytes, 'text': text, 'chooserTitle': title});
        shared = true;
      }
    } on PlatformException {
      shared = false;
    } on MissingPluginException {
      shared = false;
    }
    if (!mounted) return;
    if (shared) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  String _title(BuildContext context) => context.launchText(
      ne: '${widget.name}को परिवार', en: 'Family of ${widget.name}');

  /// The picture leaves the phone, so it is light whatever the app's mode.
  Widget _picture() => Theme(
      data: AppTheme.light, child: Builder(builder: _lightPicture));

  Widget _lightPicture(BuildContext context) {
    // The card grows with the tree, so names stay as sharp as on the screen.
    final width = math.max(360.0, widget.treeSize.width + 32);
    final scale = (width / 360).clamp(1.0, 2.4);
    return RepaintBoundary(
      key: _card,
      child: ColoredBox(
        color: Colors.white,
        child: SizedBox(
          width: width,
          child: MediaQuery.withNoTextScaling(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DhakaRibbon(height: 10 * scale),
              Padding(
                padding: EdgeInsets.fromLTRB(20, 18 * scale, 20, 4),
                child: Text(_title(context),
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontSize: 22 * scale)),
              ),
              SizedBox(
                width: widget.treeSize.width,
                height: widget.treeSize.height,
                child: RawImage(image: widget.tree, fit: BoxFit.fill),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 20, 14 * scale),
                child: Text(
                    context.launchText(
                        ne: 'नेपाली वंशावली', en: 'Nepali Bansawali'),
                    style: TextStyle(
                        fontSize: 13 * scale,
                        fontWeight: FontWeight.w600,
                        color: context.colors.accent)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(copy(ne: 'वंशवृक्ष पठाउनुहोस्', en: 'Share family tree'),
              style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            copy(
                ne: 'यो तस्बिर पाउने जोसुकैले यहाँका नाम र फोटो देख्छन्।',
                en: 'Anyone who gets this picture can see these names and photos.'),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Semantics(
            image: true,
            label: _title(context),
            child: ExcludeSemantics(
              child: Center(
                child: Container(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .5),
                  foregroundDecoration: BoxDecoration(
                    border: Border.all(color: context.colors.outline),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  clipBehavior: Clip.antiAlias,
                  decoration:
                      BoxDecoration(borderRadius: BorderRadius.circular(20)),
                  child: FittedBox(
                      fit: BoxFit.scaleDown, child: _picture()),
                ),
              ),
            ),
          ),
          if (_failed) ...[
            const SizedBox(height: 12),
            Text(
              copy(
                  ne: 'तस्बिर पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Could not share the picture. Please try again.'),
              key: const ValueKey('tree-picture-failed'),
              textAlign: TextAlign.center,
              style:
                  theme.textTheme.bodySmall?.copyWith(color: context.colors.accent),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('tree-picture-share'),
            onPressed: _busy ? null : _share,
            icon: const AppIcon(AppGlyph.share, size: 20, color: Colors.white),
            label: Text(_busy
                ? copy(ne: 'तयार हुँदैछ…', en: 'Preparing…')
                : copy(ne: 'पठाउनुहोस्', en: 'Share')),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(copy(ne: 'बन्द गर्नुहोस्', en: 'Close')),
          ),
        ],
      ),
    );
  }
}
