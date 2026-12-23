import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/native_push_inbox_router.dart';
import '../widgets/notification_invite.dart';
import 'notification_inbox_screen.dart';

/// Lives below authentication/MFA and uses the authenticated route's navigator.
class NativePushInboxEntry extends StatefulWidget {
  final GenealogyApiService apiService;
  final NativePushInboxRouter router;
  final Widget child;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  const NativePushInboxEntry({super.key, required this.apiService,
    required this.router, required this.child, this.onEnablePush, this.onDisablePush});

  @override
  State<NativePushInboxEntry> createState() => _NativePushInboxEntryState();
}

class _NativePushInboxEntryState extends State<NativePushInboxEntry> {
  late final int _generation;
  late final void Function() _detach;
  bool _inboxOpen = false;

  bool get _current => mounted && widget.apiService.authToken != null &&
      _generation == widget.apiService.pushSessionGeneration;

  @override
  void initState() {
    super.initState();
    _generation = widget.apiService.pushSessionGeneration;
    _detach = widget.router.attach(openInbox: _open, prompt: _prompt);
    final enable = widget.onEnablePush;
    if (enable != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_current || _inboxOpen) { return; }
        offerNotificationsOnce(context, api: widget.apiService, onEnable: enable);
      });
    }
  }

  void _open() {
    if (!_current || _inboxOpen) { return; }
    _inboxOpen = true; // Coalesce both queued frames and an already open route.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!_current) { _inboxOpen = false; return; }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
        NotificationInboxScreen(apiService: widget.apiService,
          onEnablePush: widget.onEnablePush, onDisablePush: widget.onDisablePush)));
      _inboxOpen = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _prompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current || _inboxOpen) { return; }
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(context.launchText(
            ne: 'नयाँ सूचना उपलब्ध छ', en: 'New notification available')),
        action: SnackBarAction(
            label: context.launchText(ne: 'खोल्नुहोस्', en: 'Open'),
            onPressed: _open),
      ));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() { _detach(); super.dispose(); }

  @override
  Widget build(BuildContext context) => widget.child;
}
