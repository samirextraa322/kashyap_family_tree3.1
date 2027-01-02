import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

class LanguageMenu extends StatelessWidget {
  const LanguageMenu({super.key, required this.onSelected});

  final ValueChanged<Locale> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<Locale>(
        tooltip: context.launchText(ne: 'भाषा बदल्नुहोस्', en: 'Change language'),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: AppIcon(AppGlyph.globe, color: context.colors.text),
        initialValue: Localizations.localeOf(context),
        onSelected: onSelected,
        itemBuilder: (_) => const [
          PopupMenuItem(value: Locale('ne'), child: Text('नेपाली')),
          PopupMenuItem(value: Locale('en'), child: Text('English')),
        ],
      );
}
