import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/appearance.dart';
import '../widgets/language_choice.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/security_route.dart';
import 'account_deletion_screen.dart';
import 'blocked_people_screen.dart';
import 'change_password_screen.dart';
import 'device_sessions_screen.dart';
import 'notification_settings_screen.dart';
import 'policy_acknowledgements_screen.dart';
import 'profile_privacy_screen.dart';
import 'sign_in_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen(
      {super.key,
      required this.api,
      this.onLanguageSelected,
      this.onEnablePush,
      this.onDisablePush});

  final GenealogyApiService api;
  final ValueChanged<Locale>? onLanguageSelected;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    void open(Widget page) => Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    Widget link(IconData icon, String title, VoidCallback onTap,
            {bool divider = true}) =>
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              leading: Icon(icon, color: context.colors.text),
              title: Text(title, style: Theme.of(context).textTheme.bodyLarge),
              trailing:
                  Icon(Icons.chevron_right, color: context.colors.muted),
              onTap: onTap,
            ),
            if (divider) Divider(height: 1, color: context.colors.outline),
          ],
        );
    final select = onLanguageSelected;
    final appearance = AppearanceScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'सेटिङ', en: 'Settings')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          if (select != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.colors.stone,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    copy(ne: 'भाषा', en: 'Language'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  LanguageChoice(onSelected: select, keyPrefix: 'settings'),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (appearance != null) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.colors.stone,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    copy(ne: 'रूप', en: 'Appearance'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  AppearanceChoice(scope: appearance),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          link(
            Icons.notifications_outlined,
            copy(ne: 'सूचनाहरू', en: 'Notifications'),
            () => open(NotificationSettingsScreen(
                apiService: api,
                onEnablePush: onEnablePush,
                onDisablePush: onDisablePush)),
          ),
          link(
            Icons.lock_outline,
            copy(ne: 'प्रोफाइल र गोपनीयता', en: 'Profile privacy'),
            () => open(ProfilePrivacyScreen(apiService: api)),
          ),
          link(
            Icons.devices_outlined,
            copy(ne: 'मेरा फोन र यन्त्र', en: 'My devices'),
            () => open(DeviceSessionsScreen(apiService: api)),
          ),
          link(
            Icons.security_outlined,
            copy(ne: 'थप सुरक्षा जाँच', en: 'Extra sign-in check'),
            () => Navigator.push(context, securityRoute(api)),
          ),
          link(
            Icons.policy_outlined,
            copy(ne: 'नियम र गोपनीयता', en: 'Rules and privacy'),
            () => open(PolicyAcknowledgementsScreen(api: api)),
            divider: true,
          ),
          if (api.chatAccountId != null) ...[
            link(
              Icons.block_outlined,
              copy(ne: 'रोकिएका व्यक्ति', en: 'Blocked people'),
              () => open(BlockedPeopleScreen(api: api)),
              divider: true,
            ),
            link(
              Icons.mail_outline,
              copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'),
              () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (screenContext) => SignInScreen(
                    apiService: api,
                    linkEmail: true,
                    onSignedIn: () => Navigator.pop(screenContext),
                    onBrowsePublic: () {},
                  ),
                ),
              ),
              divider: true,
            ),
            link(
              Icons.password_outlined,
              copy(ne: 'पासवर्ड', en: 'Password'),
              () => open(ChangePasswordScreen(api: api)),
              divider: true,
            ),
          ],
          ListTile(
            key: const Key('settings-delete-account'),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            leading: Icon(Icons.delete_outline, color: context.colors.accent),
            title: Text(
              copy(ne: 'मेरो खाता हटाउनुहोस्', en: 'Delete my account'),
              style: Theme.of(context)
                  .textTheme
                  .bodyLarge
                  ?.copyWith(color: context.colors.accent),
            ),
            trailing: Icon(Icons.chevron_right, color: context.colors.muted),
            onTap: () => open(AccountDeletionScreen(api: api)),
          ),
        ],
      ),
    );
  }
}
