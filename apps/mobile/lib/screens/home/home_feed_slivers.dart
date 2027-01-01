import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../home_cards.dart';
import 'home_feed_cards.dart';
import 'home_feed_controller.dart';
import '../../widgets/look/quiet_loading.dart';

/// Top-of-feed header + composer + error/notice banners.
class HomeFeedTopBlock extends StatelessWidget {
  const HomeFeedTopBlock({
    super.key,
    required this.authorName,
    this.personId,
    this.photoVersion,
    required this.controller,
    required this.onCompose,
    required this.onRetry,
    this.showComposer = true,
    this.showShareButton = false,
  });

  final String authorName;
  final String? personId;
  final String? photoVersion;
  final HomeFeedController controller;
  final VoidCallback onCompose;
  final VoidCallback onRetry;
  final bool showComposer;
  final bool showShareButton;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final inlineError = controller.inlineError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionTitle(
          copy(ne: 'पारिवारिक समाचार', en: 'Family news'),
          action: showShareButton
              ? TextButton.icon(
                  key: const ValueKey('home-news-share'),
                  style: TextButton.styleFrom(
                    backgroundColor: colors.softPeach,
                    foregroundColor: colors.accent,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: onCompose,
                  icon: AppIcon(AppGlyph.plus, size: 16, color: colors.accent),
                  label: Text(copy(ne: 'साझा गर्नुहोस्', en: 'Share')),
                )
              : null,
        ),
        if (showComposer) ...[
          const SizedBox(height: 8),
          HomeComposerBar(
            authorName: authorName,
            personId: personId,
            photoVersion: photoVersion,
            onCompose: onCompose,
            api: controller.api,
          ),
        ],
        if (inlineError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colors.softPeach,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                switch (inlineError) {
                  'rsvp_failed' => copy(
                      ne: 'जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not save your reply. Please try again.',
                    ),
                  'like_failed' => copy(
                      ne: 'मन पर्‍यो सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not update like. Please try again.',
                    ),
                  _ => copy(
                      ne: 'अहिले लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                      en: 'Could not load right now. Please try again.',
                    ),
                },
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.accent,
                ),
              ),
            ),
          ),
        ],
        if (controller.feedLoading)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LoadingCard(),
          ),
        if (!controller.feedLoading && controller.postsFailed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    copy(
                      ne: 'पारिवारिक पोस्ट अहिले लोड भएन।',
                      en: 'Family posts could not load right now.',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: onRetry,
                  child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// News that waits while somebody reads further down. It lies over the page,
/// so nothing moves.
class NewFamilyNewsButton extends StatelessWidget {
  const NewFamilyNewsButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Positioned(
        top: 8,
        left: 20,
        right: 20,
        child: Semantics(
          sortKey: const OrdinalSortKey(20),
          explicitChildNodes: true,
          child: Center(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                backgroundColor: context.colors.softPeach,
                foregroundColor: context.colors.accent,
                side: BorderSide.none,
              ),
              onPressed: onPressed,
              icon: const Icon(Icons.arrow_upward, size: 18),
              label: Text(context.launchText(
                ne: 'नयाँ समाचार',
                en: 'New family news',
              )),
            ),
          ),
        ),
      );
}

/// Home's blocks, read aloud in the order they stand. The wrapper carries the
/// block's own key, so a card keeps its state when another appears above it.
SliverChildBuilderDelegate homeBlocksDelegate(List<Widget> blocks) =>
    SliverChildBuilderDelegate(
      (context, index) => Semantics(
        key: blocks[index].key == null
            ? null
            : ValueKey<Key>(blocks[index].key!),
        sortKey: OrdinalSortKey(1 + index / 1000.0),
        explicitChildNodes: true,
        child: blocks[index],
      ),
      childCount: blocks.length,
      findChildIndexCallback: (key) {
        final wanted = key is ValueKey<Key> ? key.value : key;
        final index = blocks.indexWhere((child) => child.key == wanted);
        return index < 0 ? null : index;
      },
    );
