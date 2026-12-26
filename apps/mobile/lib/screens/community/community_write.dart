import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import 'community_filters.dart';

/// What the write button's sheet can start.
enum CommunityWrite { post, photo, memory, event, announcement }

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
                copy(ne: 'फोटो', en: 'Photo')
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
