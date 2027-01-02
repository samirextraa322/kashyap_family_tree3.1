import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/oem_battery_service.dart';
import '../theme/app_theme.dart';
import 'oem_battery_checklist_screen.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/app_icon.dart';

/// Device notifications, the background checklist and inbox preferences.
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen(
      {super.key,
      required this.apiService,
      this.onEnablePush,
      this.onDisablePush,
      this.oemBatteryService});

  final GenealogyApiService apiService;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  final OemBatteryService? oemBatteryService;

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  late final OemBatteryService _oemService =
      widget.oemBatteryService ?? OemBatteryService();
  Map<String, dynamic>? _preferences;
  bool _busy = false, _failed = false;
  String? _pushStatusKey;

  /// Whether this sign-in is registered for notifications on the server.
  /// Null until the server answers: showing "off" meanwhile would make people
  /// turn off what is already on.
  bool? _deviceOn;
  bool _deviceFailed = false;

  /// Whether the phone itself lets the app show notices; null if unknown.
  bool? _phoneAllows;
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    // The answer may have been changed in the phone's settings meanwhile.
    _back = AppLifecycleListener(onResume: _askPhone);
    _askPhone();
    _load();
    if (widget.onEnablePush != null) _loadDevice();
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  Future<void> _askPhone() async {
    final allowed = await _oemService.noticesAllowed();
    if (mounted) setState(() => _phoneAllows = allowed);
  }

  /// Asks in the app first; a phone that no longer asks opens its own page.
  Future<void> _allow() async {
    if (widget.onEnablePush != null) {
      await _enable();
      await _askPhone();
    }
    if (mounted && _phoneAllows == false) {
      await _oemService.openNoticeSettings();
    }
  }

  Widget _notAllowed(BuildContext context) {
    final copy = context.launchText;
    return Container(
      key: const Key('phone-blocks-notices'),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: context.colors.softPeach,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(copy(
              ne: 'यो फोनमा एपका सूचना रोकिएका छन्।',
              en: 'App notifications are blocked on this phone.')),
          TextButton(style: context.redWords, 
            key: const Key('allow-notices'),
            onPressed: _busy ? null : _allow,
            child: Text(copy(ne: 'अनुमति दिनुहोस्', en: 'Allow notifications')),
          ),
        ],
      ),
    );
  }

  Future<void> _loadDevice() async {
    setState(() => _deviceFailed = false);
    try {
      final result = await widget.apiService.currentPushRegistration();
      if (mounted && !_busy && _pushStatusKey == null) {
        setState(() =>
            _deviceOn = result is Map && result['registration'] != null);
      }
    } catch (_) {
      // A failed check says nothing about the existing registration.
      if (mounted && _pushStatusKey == null) {
        setState(() => _deviceFailed = true);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final prefs = await widget.apiService
          .requestJson('/notifications/preferences') as Map<String, dynamic>;
      if (mounted) setState(() => _preferences = prefs);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  String? _pushStatusText(BuildContext context) {
    final copy = context.launchText;
    return switch (_pushStatusKey) {
      'enabled' =>
        copy(ne: 'यो फोनमा सूचना सुरु भयो।', en: 'Notifications on this phone are turned on.'),
      'notEnabled' => copy(
          ne: 'अहिले सुरु भएन। फोनको सूचना अनुमति जाँचेर फेरि प्रयास गर्नुहोस्।',
          en: 'Not turned on yet. Check your phone permission and try again.',
        ),
      'unavailable' => copy(
          ne: 'यो फोनमा सूचना अहिले उपलब्ध छैन।', en: 'Notifications on this phone are unavailable right now.'),
      'disabled' =>
        copy(ne: 'यो फोनमा सूचना बन्द भयो।', en: 'Notifications on this phone are turned off.'),
      'removeFailed' => copy(
          ne: 'बन्द भएको पक्का भएन। फेरि प्रयास गर्नुहोस्।', en: 'Could not confirm it was turned off. Please try again.'),
      _ => null,
    };
  }

  Future<void> _openOemChecklist() async {
    if (!mounted || defaultTargetPlatform != TargetPlatform.android) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => OemBatteryChecklistScreen(service: _oemService),
      ),
    );
  }

  Future<void> _enable() async {
    setState(() {
      _busy = true;
      _pushStatusKey = null;
    });
    try {
      final enabled = await widget.onEnablePush!();
      if (!mounted) return;
      setState(() {
        _pushStatusKey = enabled ? 'enabled' : 'notEnabled';
        _deviceOn = enabled;
      });
      if (enabled && defaultTargetPlatform == TargetPlatform.android) {
        final alreadyShown = await _oemService.hasShownChecklist();
        if (!alreadyShown && mounted) {
          await _oemService.markChecklistShown();
          await _openOemChecklist();
        }
      }
    } catch (_) {
      if (mounted) setState(() => _pushStatusKey = 'unavailable');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disable() async {
    setState(() {
      _busy = true;
      _pushStatusKey = null;
    });
    try {
      await widget.onDisablePush!();
      if (mounted) {
        setState(() {
          _pushStatusKey = 'disabled';
          _deviceOn = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _pushStatusKey = 'removeFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preference(String key, bool value) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final prefs = await widget.apiService.requestJson(
          '/notifications/preferences',
          method: 'PATCH',
          data: {key: value});
      if (mounted) {
        setState(() => _preferences = prefs as Map<String, dynamic>);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final pushStatus = _pushStatusText(context);
    final preferences = _preferences;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'सूचना सेटिङ', en: 'Notification settings')),
      ),
      body: ListView(
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
        children: [
          if (_phoneAllows == false) _notAllowed(context),
          if (widget.onEnablePush != null) ...[
            if (_deviceFailed)
              TextButton(
                key: const Key('device-notifications-retry'),
                style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
                onPressed: _busy ? null : _loadDevice,
                child: Text(copy(ne: 'यो फोनको सूचना जाँच भएन। फेरि प्रयास गर्नुहोस्',
                    en: 'Could not check this phone. Try again')),
              )
            else SwitchListTile(
              key: const Key('device-notifications'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                copy(ne: 'यो फोनमा सूचना', en: 'Notifications on this phone'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              subtitle: Text(_deviceOn == null
                  ? copy(ne: 'यो फोनको सूचना जाँच हुँदैछ…', en: 'Checking this phone…')
                  : copy(ne: 'एप बन्द हुँदा पनि सन्देश र कार्यक्रमको खबर आउँछ।',
                      en: 'Hear about messages and events even when the app is closed.')),
              value: _deviceOn == true && _phoneAllows != false,
              onChanged: _busy ||
                      _deviceOn == null ||
                      (_deviceOn! &&
                          _phoneAllows != false &&
                          widget.onDisablePush == null)
                  ? null
                  : (on) => on ? _allow() : _disable(),
            ),
            if (pushStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  pushStatus,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 12),
          ],
          if (defaultTargetPlatform == TargetPlatform.android)
            ListTile(
              key: const ValueKey('oem-battery-checklist-tile'),
              contentPadding: EdgeInsets.zero,
              leading: AppIcon(
                AppGlyph.battery,
                color: context.colors.text,
              ),
              title: Text(copy(
                ne: 'सूचना ढिलो आउँछ?',
                en: 'Notifications arriving late?',
              )),
              subtitle: Text(
                copy(
                  ne: 'यो फोनको ब्याट्री सेटिङ मिलाउनुहोस्',
                  en: 'Check the battery settings of this phone',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              trailing:
                  const RowArrow(),
              onTap: _busy ? null : _openOemChecklist,
            ),
          const SizedBox(height: 24),
          Text(
            copy(ne: 'केको सूचना पाउने?', en: 'What to notify me about'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (_failed) ...[
            const SizedBox(height: 8),
            Text(
              copy(
                ne: 'तपाईंको छनौट खोल्न वा सेभ गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                en: 'Your choices could not be loaded or saved. Please try again.',
              ),
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: context.colors.accent),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(style: context.redWords, 
                onPressed: _load,
                child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
              ),
            ),
          ],
          if (preferences != null)
            for (final item in <(String, String)>[
              ('inAppEnabled', copy(ne: 'एपभित्रका सूचना', en: 'Inside the app')),
              ('workflowEnabled', copy(ne: 'अनुरोध र स्वीकृति', en: 'Requests and approvals')),
              ('chatEnabled', copy(ne: 'सन्देश', en: 'Messages')),
              ('familyEventsEnabled', copy(ne: 'कार्यक्रम', en: 'Events')),
              // A server from before this choice does not name it.
              if (preferences.containsKey('postAnswersEnabled'))
                (
                  'postAnswersEnabled',
                  copy(ne: 'मेरो पोस्टमा जवाफ', en: 'Answers to my posts')
                ),
            ])
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(item.$2),
                value: preferences[item.$1] == true,
                onChanged: _busy ? null : (v) => _preference(item.$1, v),
              ),
        ],
      ),
    );
  }
}
