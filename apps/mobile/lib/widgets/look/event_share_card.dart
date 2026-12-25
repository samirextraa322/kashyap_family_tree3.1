import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'app_icon.dart';
import 'arch_frame.dart';
import 'dhaka.dart';

/// Decorative carved-window photo shared by [EventShareCard] and its renderer.
const eventCardHeroAsset = 'assets/heritage/window.jpg';

/// A shareable event invitation card sized 360x450 logical pixels (exported at
/// 3x as 1080x1350 PNG for WhatsApp and other messaging apps).
///
/// All visible strings are supplied already formatted in a single language so
/// the card never mixes Nepali and English. Guests, replies, notes and phone
/// numbers are intentionally excluded.
class EventShareCard extends StatelessWidget {
  const EventShareCard({
    super.key,
    required this.title,
    required this.dateLine,
    required this.brandName,
    this.timeLine,
    this.venue,
    this.link,
  });

  static const double ribbonHeight = 10;

  /// The card leaves the phone, so its paper is white in every mode.
  static const Color paper = Colors.white;

  static const double cardWidth = 360;
  static const double cardHeight = 450;
  static const double exportPixelRatio = 3;

  final String title;
  final String dateLine;
  final String? timeLine;
  final String? venue;
  final String brandName;
  final String? link;

  String? _trimmedOrNull(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.maybeOf(context) ?? const MediaQueryData();
    final cleanTitle = title.trim();
    final cleanDate = dateLine.trim();
    final cleanTime = _trimmedOrNull(timeLine);
    final cleanVenue = _trimmedOrNull(venue);
    final cleanBrand = brandName.trim();
    final cleanLink = _trimmedOrNull(link);

    // The picture leaves the phone, so it is light whatever the app's mode.
    return Theme(
      data: AppTheme.light,
      child: MediaQuery(
        data: mediaQuery.copyWith(textScaler: TextScaler.noScaling),
        child: SizedBox(
          width: cardWidth,
          height: cardHeight,
          child: ColoredBox(
            color: paper,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const DhakaRibbon(height: ribbonHeight),
                const SizedBox(height: 14),
                Center(child: _buildPhotoArch()),
                const SizedBox(height: 10),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    // Long names shrink a little instead of running out.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: cardWidth - 48,
                        child: _buildDetails(
                          title: cleanTitle,
                          dateLine: cleanDate,
                          timeLine: cleanTime,
                          venue: cleanVenue,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                  child: _buildFooter(brand: cleanBrand, link: cleanLink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhotoArch() {
    return ArchFrame(
      width: 148,
      height: 168,
      child: Image(
        image: const AssetImage(eventCardHeroAsset),
        width: 148,
        height: 168,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.32),
        excludeFromSemantics: true,
        errorBuilder: (_, __, ___) => ColoredBox(color: AppColors.light.stone),
      ),
    );
  }

  Widget _buildDetails({
    required String title,
    required String dateLine,
    required String? timeLine,
    required String? venue,
  }) {
    final titleStyle = AppTheme.editorial.copyWith(
      fontSize: 26,
      height: 1.2,
      color: AppColors.light.text,
    );
    final rowStyle = AppTheme.editorial.copyWith(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      height: 1.3,
      color: AppColors.light.text,
    );
    final secondaryStyle = AppTheme.editorial.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      height: 1.3,
      color: AppColors.light.muted,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: titleStyle,
        ),
        const SizedBox(height: 10),
        _detailRow(
          key: const ValueKey('event-card-date-row'),
          glyph: AppGlyph.clock,
          text: dateLine,
          style: rowStyle,
          secondaryText: timeLine,
          secondaryStyle: secondaryStyle,
        ),
        if (venue != null) ...[
          const SizedBox(height: 8),
          _detailRow(
            key: const ValueKey('event-card-venue-row'),
            glyph: AppGlyph.pin,
            text: venue,
            style: rowStyle,
          ),
        ],
      ],
    );
  }

  Widget _detailRow({
    required Key key,
    required AppGlyph glyph,
    required String text,
    required TextStyle style,
    String? secondaryText,
    TextStyle? secondaryStyle,
  }) {
    return Row(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.light.stone,
            borderRadius: BorderRadius.circular(10),
          ),
          child: AppIcon(glyph, size: 18, color: AppColors.light.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
              if (secondaryText != null && secondaryStyle != null)
                Text(
                  secondaryText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: secondaryStyle,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFooter({required String brand, required String? link}) {
    final brandStyle = AppTheme.editorial.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.25,
      color: AppColors.light.muted,
    );
    final linkStyle = AppTheme.editorial.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      height: 1.25,
      color: AppColors.light.muted,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, thickness: 1, color: AppColors.light.outline),
        const SizedBox(height: 8),
        if (link != null) ...[
          Text(
            link,
            key: const ValueKey('event-card-link'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: linkStyle,
          ),
          const SizedBox(height: 2),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: AppColors.light.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                brand,
                key: const ValueKey('event-card-brand'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: brandStyle,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
