import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../screens/access_invite_screen.dart';
import '../screens/calendar_events_screen.dart';
import '../screens/cultural_content_screen.dart';
import '../screens/follow_manager_screen.dart';
import '../screens/household_map_screen.dart';
import '../screens/link_requests_screen.dart';
import '../screens/my_requests_screen.dart';
import '../screens/notification_inbox_screen.dart';
import '../screens/official_notices_screen.dart';
import '../screens/settings_screen.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'language_choice.dart';

/// Side menu. The bottom bar already holds Home, Events, Tree, Community and
/// Profile, and Messages is the chat icon at the top, so those are not repeated
/// here.
class AppMenu extends StatelessWidget {
  const AppMenu({
    super.key,
    required this.api,
    this.selectedPerson,
    this.canFindFamily = false,
    this.onFindFamily,
    this.onLanguageSelected,
    this.onSignOut,
    this.onEnablePush,
    this.onDisablePush,
  });

  final GenealogyApiService api;
  final PersonSummary? selectedPerson;
  final bool canFindFamily;
  final VoidCallback? onFindFamily;
  final ValueChanged<Locale>? onLanguageSelected;
  final Future<void> Function()? onSignOut;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;

  Future<void> _logOut(BuildContext context) async {
    final copy = context.launchText;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final signOut = onSignOut!;
    final failure = copy(
      ne: 'स्थानीय सत्र हटाइयो; सर्भरबाट साइन आउट पुष्टि हुन सकेन।',
      en: 'Local session cleared; server logout could not be confirmed.',
    );
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
              title: Text(copy(ne: 'साइन आउट गर्ने?', en: 'Log out?')),
              content: Text(copy(
                  ne: 'फेरि प्रयोग गर्न साइन इन गर्नुपर्नेछ।',
                  en: 'You will need to sign in again to use the app.')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: Text(copy(ne: 'रद्द', en: 'Cancel'))),
                FilledButton(
                    key: const ValueKey('menu-logout-confirm'),
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text(copy(ne: 'साइन आउट', en: 'Log out'))),
              ],
            ));
    if (confirmed != true) return;
    if (navigator.canPop()) navigator.pop();
    try {
      await signOut();
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(failure)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final signedIn = api.authToken != null;
    final select = onLanguageSelected;
    Widget entry(IconData icon, String title, VoidCallback onTap, {Key? key}) =>
        ListTile(key: key, leading: Icon(icon), title: Text(title), onTap: onTap);
    Widget page(IconData icon, String title, Widget Function() build) =>
        entry(icon, title, () {
          final navigator = Navigator.of(context);
          navigator.pop();
          navigator.push(MaterialPageRoute<void>(builder: (_) => build()));
        });
    return Drawer(
      child: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          Container(
            color: AppTheme.warmCream,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    copy(ne: 'नेपाली वंशावली', en: 'Nepali Bansawali'),
                    style: const TextStyle(
                        color: AppTheme.heritageBrown,
                        fontSize: 18,
                        fontFamily: 'PlayfairDisplay',
                        fontWeight: FontWeight.bold),
                  ),
                  if (select != null) ...[
                    const SizedBox(height: 8),
                    LanguageChoice(onSelected: select, keyPrefix: 'menu'),
                  ],
                ]),
          ),
          if (canFindFamily && onFindFamily != null)
            entry(Icons.link,
                copy(ne: 'परिवार खोज्नुहोस्', en: 'Find my family'), () {
              Navigator.pop(context);
              onFindFamily!();
            }),
          page(Icons.calendar_month_outlined, copy(ne: 'पात्रो', en: 'Calendar'),
              () => CalendarEventsScreen(apiService: api)),
          if (signedIn) ...[
            page(
                Icons.family_restroom,
                copy(ne: 'पारिवारिक सम्बन्ध', en: 'Family connections'),
                () => LinkRequestsScreen(api: api)),
            if (!canFindFamily)
              page(
                  Icons.person_add_alt,
                  copy(
                      ne: 'परिवारको सदस्यलाई निम्तो दिनुहोस्',
                      en: 'Invite family member'),
                  () => AccessInviteScreen(api: api)),
            page(Icons.people_outline, copy(ne: 'अनुसरण', en: 'Following'),
                () => FollowManagerScreen(apiService: api)),
          ],
          page(
              Icons.assignment_outlined,
              copy(ne: 'मेरा अनुरोधहरू', en: 'My requests'),
              () => MyRequestsScreen(
                  api: api, selectedPerson: selectedPerson)),
          if (signedIn) ...[
            page(
                Icons.notifications_outlined,
                copy(ne: 'सूचनाहरू', en: 'Notifications'),
                () => NotificationInboxScreen(
                    apiService: api,
                    onEnablePush: onEnablePush,
                    onDisablePush: onDisablePush)),
            page(
                Icons.campaign_outlined,
                copy(ne: 'प्रशासनिक सूचनाहरू', en: 'Official notices'),
                () => OfficialNoticesScreen(apiService: api)),
            page(Icons.menu_book_outlined, copy(ne: 'संस्कृति', en: 'Culture'),
                () => CulturalContentScreen(apiService: api)),
          ],
          page(
              Icons.map_outlined,
              copy(ne: 'परिवारको स्थान', en: 'Localities'),
              () => HouseholdMapScreen(apiService: api)),
          if (signedIn)
            page(
                Icons.settings_outlined,
                copy(ne: 'सेटिङ', en: 'Settings'),
                () => SettingsScreen(
                    api: api, onLanguageSelected: onLanguageSelected)),
          if (signedIn && onSignOut != null)
            entry(Icons.logout, copy(ne: 'साइन आउट', en: 'Log out'),
                () => _logOut(context),
                key: const ValueKey('menu-logout')),
        ]),
      ),
    );
  }
}
