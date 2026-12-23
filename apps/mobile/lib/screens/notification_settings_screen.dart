import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/oem_battery_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import 'oem_battery_checklist_screen.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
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
        copy(ne: 'उपकरण सूचना सक्रिय भयो', en: 'Device notifications enabled'),
      'notEnabled' => copy(
          ne: 'अहिले सक्रिय भएन। उपकरणको अनुमति जाँच गर्नुहोस् वा पछि फेरि प्रयास गर्नुहोस्।',
          en: 'Not enabled yet. Check device permission or try again later.',
        ),
      'unavailable' => copy(
          ne: 'उपकरण सूचना उपलब्ध छैन', en: 'Device notifications unavailable'),
      'disabled' =>
        copy(ne: 'उपकरण सूचना बन्द भयो', en: 'Device notifications disabled'),
      'removeFailed' => copy(
          ne: 'बन्द भएको पुष्टि हुन सकेन', en: 'Could not confirm removal'),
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
      setState(() => _pushStatusKey = enabled ? 'enabled' : 'notEnabled');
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
      if (mounted) setState(() => _pushStatusKey = 'disabled');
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
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'सूचना सेटिङ', en: 'Notification settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          if (widget.onEnablePush != null) ...[
            Text(
              copy(ne: 'उपकरण सूचना', en: 'Device notifications'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy ? null : _enable,
                  child: Text(
                    copy(ne: 'उपकरण सूचना खोल्नुहोस्', en: 'Enable'),
                  ),
                ),
                if (widget.onDisablePush != null)
                  OutlinedButton(
                    onPressed: _busy ? null : _disable,
                    child: Text(
                      copy(ne: 'उपकरण सूचना बन्द गर्नुहोस्', en: 'Disable'),
                    ),
                  ),
              ],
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
              leading: const Icon(
                Icons.battery_saver_outlined,
                color: AppTheme.textDark,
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
                  const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: _busy ? null : _openOemChecklist,
            ),
          const Divider(color: AppTheme.outline),
          Text(
            copy(ne: 'केको सूचना पाउने?', en: 'What to notify me about'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (_failed) ...[
            const SizedBox(height: 8),
            Text(
              copy(
                ne: 'प्राथमिकता लोड वा सुरक्षित हुन सकेन।',
                en: 'Preferences could not be loaded or saved.',
              ),
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: AppTheme.sindoor),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _load,
                child: Text(copy(ne: 'पुनः प्रयास', en: 'Retry')),
              ),
            ),
          ],
          if (preferences != null)
            for (final item in <(String, String)>[
              ('inAppEnabled', copy(ne: 'एपभित्रका सूचना', en: 'Inside the app')),
              ('workflowEnabled', copy(ne: 'अनुरोध र स्वीकृति', en: 'Requests and approvals')),
              ('chatEnabled', copy(ne: 'सन्देश', en: 'Messages')),
              ('familyEventsEnabled', copy(ne: 'कार्यक्रम', en: 'Events')),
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
