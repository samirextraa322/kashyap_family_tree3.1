import 'package:flutter/material.dart';

/// Keeps a keyboard that is no longer there from squeezing the pages.
///
/// Leaving the app while typing can make Android keep reporting the old
/// keyboard height after the return, so every page stays in the top half.
/// Focus is dropped on the way out, and until a text box is used again the
/// reported keyboard height is ignored: without a text box there is no keyboard.
class KeyboardInsetGuard extends StatefulWidget {
  final Widget child;
  const KeyboardInsetGuard({super.key, required this.child});

  @override
  State<KeyboardInsetGuard> createState() => _KeyboardInsetGuardState();
}

class _KeyboardInsetGuardState extends State<KeyboardInsetGuard>
    with WidgetsBindingObserver {
  bool _returned = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_focusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (mounted) setState(() => _returned = true);
  }

  void _focusChanged() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (!_returned || focused == null) return;
    if (focused.findAncestorStateOfType<EditableTextState>() != null) {
      setState(() => _returned = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final stale = _returned && media.viewInsets.bottom > 0;
    return MediaQuery(
      data: stale
          ? media.copyWith(
              viewInsets: media.viewInsets.copyWith(bottom: 0),
              padding: media.padding.copyWith(bottom: media.viewPadding.bottom),
            )
          : media,
      child: widget.child,
    );
  }
}
