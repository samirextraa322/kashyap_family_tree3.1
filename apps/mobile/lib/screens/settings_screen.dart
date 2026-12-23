import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/language_choice.dart';
import '../widgets/security_route.dart';
import 'device_sessions_screen.dart';
import 'policy_acknowledgements_screen.dart';
import 'profile_privacy_screen.dart';
import 'sign_in_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen(
      {super.key, required this.api, this.onLanguageSelected});

  final GenealogyApiService api;
  final ValueChanged<Locale>? onLanguageSelected;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    void open(Widget page) => Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    Widget link(IconData icon, String title, VoidCallback onTap) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap);
    final select = onLanguageSelected;
    return Scaffold(
      appBar: AppBar(title: Text(copy(ne: 'सेटिङ', en: 'Settings'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (select != null) ...[
          Text(copy(ne: 'भाषा', en: 'Language'),
              style: Theme.of(context).textTheme.titleMedium),
          LanguageChoice(onSelected: select, keyPrefix: 'settings'),
          const SizedBox(height: 12),
        ],
        link(
            Icons.lock_outline,
            copy(ne: 'प्रोफाइल र गोपनीयता', en: 'Profile privacy'),
            () => open(ProfilePrivacyScreen(apiService: api))),
        link(Icons.devices_outlined, copy(ne: 'मेरा उपकरणहरू', en: 'My devices'),
            () => open(DeviceSessionsScreen(apiService: api))),
        link(
            Icons.security_outlined,
            copy(ne: 'सुरक्षा प्रमाणीकरण', en: 'Security verification'),
            () => Navigator.push(context, securityRoute(api))),
        link(Icons.policy_outlined, copy(ne: 'नीति र सहमति', en: 'Policies'),
            () => open(PolicyAcknowledgementsScreen(api: api))),
        if (api.chatAccountId != null)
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
                          onBrowsePublic: () {})))),
      ]),
    );
  }
}
