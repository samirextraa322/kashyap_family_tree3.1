import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/home/home_feed_models.dart' show CultureArticle;
import '../services/event_photo_cache.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

/// Loads one variant of an article's picture and keeps it while drawn.
abstract class _LoadsPicture<T extends StatefulWidget> extends State<T> {
  GenealogyApiService get api;
  CultureArticle get article;

  Uint8List? bytes;
  bool failed = false;
  int _serial = 0;

  EventPhotoCache get _cache => EventPhotoCache.articles(api);

  /// Smallest first: the small one is also kept on the phone, so a weak
  /// signal still shows something.
  List<String> get variants;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    load();
  }

  Future<void> load() async {
    final serial = ++_serial;
    final id = article.id, version = '${article.version}';
    for (final variant in variants.reversed) {
      final ready = _cache.peek(id, version, variant);
      if (ready == null) continue;
      bytes = ready;
      failed = false;
      if (variant == variants.last) return;
      break;
    }
    for (final variant in variants) {
      final loaded = await _cache.load(id, version, variant);
      if (!mounted || serial != _serial) return;
      if (loaded != null) setState(() => bytes = loaded);
    }
    if (mounted && serial == _serial) setState(() => failed = bytes == null);
  }
}

/// The small square picture beside an article's title. Decoration only: the
/// title says what the article is.
class ArticleThumbnail extends StatefulWidget {
  const ArticleThumbnail(
      {super.key, required this.api, required this.article, this.size = 56});

  final GenealogyApiService api;
  final CultureArticle article;
  final double size;

  /// Null when the article has no picture, so its row keeps no empty space.
  static Widget? of(GenealogyApiService? api, CultureArticle article,
          {double size = 56}) =>
      api == null || !article.hasPicture
          ? null
          : ArticleThumbnail(
              key: ValueKey('article-thumb-${article.id}'),
              api: api,
              article: article,
              size: size);

  @override
  State<ArticleThumbnail> createState() => _ArticleThumbnailState();
}

class _ArticleThumbnailState extends _LoadsPicture<ArticleThumbnail> {
  @override
  GenealogyApiService get api => widget.api;
  @override
  CultureArticle get article => widget.article;
  @override
  List<String> get variants => const ['thumbnail'];

  @override
  Widget build(BuildContext context) {
    final picture = bytes;
    final pixels =
        (widget.size * MediaQuery.devicePixelRatioOf(context)).round();
    final quiet = Center(
        child: AppIcon(AppGlyph.book,
            size: widget.size * .4, color: context.colors.accent));
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: widget.size,
          height: widget.size,
          color: context.colors.softPeach,
          child: picture == null
              ? quiet
              : Image(
                  // Wide pictures are cut to the square, so decode a bit more.
                  image: ResizeImage(MemoryImage(picture), width: pixels * 2),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => quiet,
                ),
        ),
      ),
    );
  }
}

/// The article's picture in its own shape, as wide as the page, with who took
/// it below. Nothing at all when there is none.
class ArticlePicture extends StatefulWidget {
  const ArticlePicture({super.key, required this.api, required this.article});

  final GenealogyApiService api;
  final CultureArticle article;

  @override
  State<ArticlePicture> createState() => _ArticlePictureState();
}

class _ArticlePictureState extends _LoadsPicture<ArticlePicture> {
  @override
  GenealogyApiService get api => widget.api;
  @override
  CultureArticle get article => widget.article;
  @override
  List<String> get variants => const ['thumbnail', 'display'];

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final small = Theme.of(context).textTheme.bodySmall;
    final picture = bytes;
    final description = pictureWords(article.pictureDescription ?? '',
        nepali: context.usesNepali);
    final credit = article.pictureCredit ?? '';
    if (picture == null && failed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(copy(ne: 'फोटो अहिले आएन।', en: 'The picture did not load.'),
                style: small),
            TextButton(style: context.redWords, 
                onPressed: load,
                child:
                    Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        LayoutBuilder(builder: (context, box) {
          final ratio = MediaQuery.devicePixelRatioOf(context);
          final height = math.min(
              box.maxWidth * 1.2, MediaQuery.sizeOf(context).height * .45);
          final waiting = ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Container(
                width: box.maxWidth,
                height: math.min(height, box.maxWidth * 2 / 3),
                color: context.colors.stone),
          );
          if (picture == null) return waiting;
          return Center(
            child: Semantics(
              image: true,
              label: description.isEmpty
                  ? copy(ne: 'लेखको फोटो', en: 'The article’s picture')
                  : description,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image(
                  // Decoded to exactly fill the width, or the height cap for a
                  // tall one, so the corners round the picture itself.
                  image: ResizeImage(
                    MemoryImage(picture, scale: ratio),
                    width: math.max(1, (box.maxWidth * ratio).floor()),
                    height: math.max(1, (height * ratio).floor()),
                    policy: ResizeImagePolicy.fit,
                    allowUpscaling: true,
                  ),
                  excludeFromSemantics: true,
                  gaplessPlayback: true,
                  frameBuilder: (_, child, frame, __) =>
                      frame == null ? waiting : child,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          );
        }),
        if (credit.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(copy(ne: 'फोटो: $credit', en: 'Photo: $credit'),
              style: small?.copyWith(color: context.colors.muted)),
        ],
      ]),
    );
  }
}

/// What a picture shows, in the reader's language. The prepared articles say it
/// in both, as "Nepali / English"; anything else is read as it was written.
String pictureWords(String description, {required bool nepali}) {
  final parts = description.split(' / ');
  final devanagari = RegExp(r'[\u0900-\u097F]');
  if (parts.length != 2 ||
      !devanagari.hasMatch(parts[0]) ||
      devanagari.hasMatch(parts[1])) {
    return description;
  }
  return parts[nepali ? 0 : 1].trim();
}
