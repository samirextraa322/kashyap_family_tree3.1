import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';

/// Carries the member's light or dark choice down to Settings. It sits above
/// the navigator, so every page sees it.
class AppearanceScope extends InheritedWidget {
  const AppearanceScope(
      {super.key,
      required this.mode,
      required this.onSelected,
      required super.child});

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onSelected;

  static AppearanceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>();

  @override
  bool updateShouldNotify(AppearanceScope oldWidget) => mode != oldWidget.mode;
}

/// "Same as phone", "Light" and "Dark" as visible choices.
class AppearanceChoice extends StatelessWidget {
  const AppearanceChoice({super.key, required this.scope});

  final AppearanceScope scope;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    Widget choice(ThemeMode mode, String key, String label) {
      final selected = scope.mode == mode;
      return ChoiceChip(
        key: ValueKey('settings-appearance-$key'),
        label: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : context.colors.text,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        selected: selected,
        selectedColor: AppTheme.sindoor,
        backgroundColor: context.colors.surface,
        side: BorderSide(
            color: selected ? AppTheme.sindoor : context.colors.outline),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => scope.onSelected(mode),
      );
    }

    return Wrap(spacing: 8, runSpacing: 8, children: [
      choice(ThemeMode.system, 'system',
          copy(ne: 'फोन अनुसार', en: 'Same as phone')),
      choice(ThemeMode.light, 'light', copy(ne: 'उज्यालो', en: 'Light')),
      choice(ThemeMode.dark, 'dark', copy(ne: 'अँध्यारो', en: 'Dark')),
    ]);
  }
}

/// Keeps the status and navigation bar icons readable on a dark page. In light
/// it changes nothing until the app has been dark, then puts the bar back.
class SystemBars extends StatefulWidget {
  const SystemBars({super.key, required this.child});

  final Widget child;

  @override
  State<SystemBars> createState() => _SystemBarsState();
}

class _SystemBarsState extends State<SystemBars> {
  bool _wasDark = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    _wasDark = _wasDark || dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark
          ? SystemUiOverlayStyle.light.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: context.colors.background)
          : _wasDark
              ? SystemUiOverlayStyle.dark
              : const SystemUiOverlayStyle(),
      child: widget.child,
    );
  }
}
