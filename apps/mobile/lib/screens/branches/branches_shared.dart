import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/bs_calendar.dart';
import '../../services/calendar_time.dart';
import '../../services/family_branches.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';

/// Formats a server UTC ISO instant using BS dates in Nepali and AD dates in
/// English, on Nepal wall clock. Returns null if unavailable.
String? branchDateText(BuildContext context, String? iso, {bool withTime = false}) {
  if (iso == null || iso.trim().isEmpty) return null;
  final instant = DateTime.tryParse(iso);
  if (instant == null) return null;
  final wall = instant.isUtc ? nepalWallClock(instant) : instant;
  final bs = context.usesNepali ? BsDay.fromAd(wall) : null;
  final date = bs != null
      ? context.bsDate(bs)
      : friendlyDate(wall, nepali: context.usesNepali);
  if (!withTime) return date;
  final clock = friendlyClock(wall, nepali: context.usesNepali);
  final zone = context.launchText(ne: 'नेपाल समय', en: 'Nepal time');
  return '$date · $clock · $zone';
}

/// Formats a count with Nepali digits when the app is in Nepali.
String branchCountText(BuildContext context, int count) =>
    localDigits('$count', nepali: context.usesNepali);

/// "43 people" / "४३ जना", or "people hidden" / "सदस्य लुकाइएका".
String branchPeopleLabel(BuildContext context, int? count) {
  final copy = context.launchText;
  if (count == null) {
    return copy(ne: 'सदस्य लुकाइएका', en: 'People hidden');
  }
  final numText = branchCountText(context, count);
  return copy(
    ne: '$numText जना',
    en: count == 1 ? '1 person' : '$numText people',
  );
}

/// One quiet sentence explaining where join, archive, and splitting big branches live.
class BranchAdminWebsiteNote extends StatelessWidget {
  const BranchAdminWebsiteNote({super.key});

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return FamilyInfoNote(
      key: const Key('branch-admin-website-note'),
      icon: Icons.info_outline,
      text: copy(
        ne: 'शाखा जोड्ने, हटाएर राख्ने र ठूला शाखा टुक्र्याउने काम व्यवस्थापक वेबसाइटबाट गरिन्छ।',
        en: 'Joining, archiving, and splitting large branches are done on the admin website.',
      ),
    );
  }
}

/// Small soft pill with a lock icon for a private branch.
class BranchPrivatePill extends StatelessWidget {
  const BranchPrivatePill({super.key, this.onWhite = false});

  final bool onWhite;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: onWhite ? colors.raised : colors.softPeach,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(AppGlyph.lock, size: 14, color: colors.accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              copy(ne: 'निजी', en: 'Private'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.accent,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when the signed-in account changed while this screen was open.
class BranchSessionChangedView extends StatelessWidget {
  const BranchSessionChangedView({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            context.launchText(
              ne: 'तपाईंको साइन इन बदलियो।',
              en: 'Your sign-in changed.',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
}

/// Gentle warning shown when a branch has fewer than two admins.
class BranchNeedsSecondAdminCard extends StatelessWidget {
  const BranchNeedsSecondAdminCard({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final text = count == 0
        ? copy(
            ne: 'अहिले यस शाखामा व्यवस्थापक हुनुहुन्न। दुई जना व्यवस्थापक राख्न राम्रो हुन्छ।',
            en: 'This branch has no admin right now. Two admins work best.',
          )
        : copy(
            ne: 'प्रत्येक शाखामा दुई जना व्यवस्थापक राख्न राम्रो हुन्छ। अहिले एक जना मात्र हुनुहुन्छ।',
            en: 'Two admins per branch work best. There is only one right now.',
          );
    return SoftCard(
      key: const Key('branch-needs-second-admin'),
      margin: EdgeInsets.zero,
      color: colors.marigoldSoft,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.info_outline,
                size: 18,
                color: colors.marigoldInk,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.marigoldInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Plain heading for a branch history change row.
String branchChangeHeadline(BuildContext context, FamilyBranchChange c) {
  final copy = context.launchText;
  final nepali = context.usesNepali;
  final branch = c.branchName(nepali);
  final other = c.otherBranchName(nepali);
  return switch (c.kind) {
    FamilyBranchChangeKind.create => copy(
        ne: '$branch बनाइयो',
        en: '$branch created',
      ),
    FamilyBranchChangeKind.move => copy(
        ne: '$branchमा सारियो',
        en: 'Moved to $branch',
      ),
    FamilyBranchChangeKind.join => other == null
        ? copy(ne: '$branchमा जोडियो', en: 'Joined into $branch')
        : copy(
            ne: '$otherलाई $branchमा जोडियो',
            en: '$other joined into $branch',
          ),
    FamilyBranchChangeKind.archive => copy(
        ne: '$branch हटाएर राखियो',
        en: '$branch archived',
      ),
    FamilyBranchChangeKind.madePrivate => copy(
        ne: '$branch निजी बनाइयो', en: '$branch made private',
      ),
    FamilyBranchChangeKind.madeOpen => copy(
        ne: '$branch खुला बनाइयो', en: '$branch made open',
      ),
    FamilyBranchChangeKind.unknown => copy(
        ne: '$branchमा परिवर्तन',
        en: 'Change to $branch',
      ),
  };
}

/// Scrollable confirmation dialog matching the neighbouring screens.
Future<bool> showBranchConfirmDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String yesLabel,
  String? noLabel,
  Key yesKey = const Key('branch-dialog-yes'),
}) async {
  final said = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(title),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(body),
          const SizedBox(height: 20),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(
                  noLabel ??
                      dialog.launchText(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                ),
              ),
              FilledButton(
                key: yesKey,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(yesLabel, textAlign: TextAlign.center),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return said == true;
}
