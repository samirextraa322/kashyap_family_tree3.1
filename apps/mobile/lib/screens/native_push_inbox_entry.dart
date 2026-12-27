import 'dart:async';
import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/native_push_inbox_router.dart';
import '../widgets/notification_invite.dart';
import 'notification_inbox_screen.dart';
import 'push_destination.dart';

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
  PushKind? _openKind;
  String? _openDeliveryId;

  bool get _current => mounted && widget.apiService.authToken != null &&
      _generation == widget.apiService.pushSessionGeneration;

  @override
  void initState() {
    super.initState();
    _generation = widget.apiService.pushSessionGeneration;
    _detach = widget.router.attach(openInbox: _open, prompt: _prompt);
    notificationInviteTracker.addListener(_maybeOfferNotifications);
    if (widget.onEnablePush != null) unawaited(migrateNotificationInvite());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeOfferNotifications();
  }

  void _maybeOfferNotifications() {
    final enable = widget.onEnablePush;
    if (enable == null || !notificationInviteTracker.hasPending(_generation)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current || _inboxOpen) return;
      offerNotificationsAfterAct(
        context,
        api: widget.apiService,
        onEnable: enable,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _open([PushKind? arrived, String? arrivedDeliveryId]) {
    final kind = arrived ?? widget.router.openedKind;
    final deliveryId = arrived != null ? arrivedDeliveryId : widget.router.openedDeliveryId;
    // Coalesce both queued frames and an already open route of the same notification.
    if (!_current || (_inboxOpen && kind == _openKind && deliveryId == _openDeliveryId)) { return; }
    _inboxOpen = true;
    _openKind = kind;
    _openDeliveryId = deliveryId;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_current) { _inboxOpen = false; return; }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      final target = await pushDestination(widget.apiService, kind, deliveryId: deliveryId);
      if (!mounted || !_current) { _inboxOpen = false; return; }
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: target ?? (_) =>
        NotificationInboxScreen(apiService: widget.apiService,
          onEnablePush: widget.onEnablePush, onDisablePush: widget.onDisablePush)));
      if (_openKind == kind && _openDeliveryId == deliveryId) { _inboxOpen = false; }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _prompt() {
    final kind = widget.router.arrivedKind;
    final deliveryId = widget.router.arrivedDeliveryId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current || _inboxOpen) { return; }
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(context.launchText(
            ne: 'नयाँ सूचना उपलब्ध छ', en: 'New notification available')),
        action: SnackBarAction(
            label: context.launchText(ne: 'खोल्नुहोस्', en: 'Open'),
            onPressed: () => _open(kind, deliveryId)),
      ));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    notificationInviteTracker.removeListener(_maybeOfferNotifications);
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
