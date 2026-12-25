import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/appearance.dart';
import '../widgets/language_choice.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/security_route.dart';
import 'account_deletion_screen.dart';
import 'blocked_people_screen.dart';
import 'change_password_screen.dart';
import 'device_sessions_screen.dart';
import 'follow_manager_screen.dart';
import 'notification_settings_screen.dart';
import 'policy_acknowledgements_screen.dart';
import 'profile_privacy_screen.dart';
import 'sign_in_screen.dart';
import '../widgets/look/look_parts.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen(
      {super.key,
      required this.api,
      this.onLanguageSelected,
      this.onEnablePush,
      this.onDisablePush,
      this.onSignOut});

  final GenealogyApiService api;
  final ValueChanged<Locale>? onLanguageSelected;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  final Future<void> Function()? onSignOut;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _showExtraSignInCheck = false;
  late int _session;

  GenealogyApiService get api => widget.api;
  ValueChanged<Locale>? get onLanguageSelected => widget.onLanguageSelected;
  Future<bool> Function()? get onEnablePush => widget.onEnablePush;
  Future<void> Function()? get onDisablePush => widget.onDisablePush;
  Future<void> Function()? get onSignOut => widget.onSignOut;

  @override
  void initState() {
    super.initState();
    _session = api.pushSessionGeneration;
    api.sessionChanges.addListener(_onSessionChanged);
    _loadMfaVisibility();
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api)) {
      oldWidget.api.sessionChanges.removeListener(_onSessionChanged);
      _session = api.pushSessionGeneration;
      api.sessionChanges.addListener(_onSessionChanged);
      _showExtraSignInCheck = false;
      _loadMfaVisibility();
    }
  }

  @override
  void dispose() {
    api.sessionChanges.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted || api.pushSessionGeneration == _session) return;
    _session = api.pushSessionGeneration;
    setState(() => _showExtraSignInCheck = false);
    _loadMfaVisibility();
  }

  bool _mfaShownFor(Object? value) =>
      value is Map &&
      (value['eligible'] == true || value['enrolled'] == true);

  Future<void> _loadMfaVisibility() async {
    final session = _session;
    if (api.authToken == null) return;
    try {
      final saved = await api.lastSeen.get('/auth/mfa/status');
      if (mounted && api.pushSessionGeneration == session && saved != null) {
        final show = _mfaShownFor(saved.value);
        if (show != _showExtraSignInCheck) {
          setState(() => _showExtraSignInCheck = show);
        }
      }
    } catch (_) {
      // Ignore cache read failures; live check below decides.
    }
    try {
      final status = await api.requestJson('/auth/mfa/status');
      if (mounted && api.pushSessionGeneration == session) {
        final show = _mfaShownFor(status);
        if (show != _showExtraSignInCheck) {
          setState(() => _showExtraSignInCheck = show);
        }
      }
    } catch (_) {
      // Leave hidden if status cannot be confirmed.
    }
  }

  Future<void> _logOut(BuildContext context) async {
    final copy = context.launchText;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final signOut = onSignOut!;
    final failure = copy(
        ne: 'यो फोनमा साइन आउट भयो, तर हाम्रो सर्भरसम्म पुग्न सकिएन।',
        en: 'You are signed out here, but we could not reach our server.');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(copy(ne: 'साइन आउट गर्ने?', en: 'Log out?')),
        content: Text(copy(
            ne: 'फेरि प्रयोग गर्न साइन इन गर्नुपर्नेछ।',
            en: 'You will need to sign in again to use the app.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
          FilledButton(
              key: const ValueKey('settings-logout-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'साइन आउट', en: 'Log out'))),
        ],
      ),
    );
    if (confirmed != true) return;
    // The sign-in page comes up under this one.
    if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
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
    void open(Widget page) => Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    Widget choice(String title, Widget child) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 8),
                child,
              ]),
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
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
        children: [
          RowsCard(title: copy(ne: 'एप', en: 'App'), children: [
            if (select != null)
              choice(copy(ne: 'भाषा', en: 'Language'),
                  LanguageChoice(onSelected: select, keyPrefix: 'settings')),
            if (appearance != null)
              choice(copy(ne: 'रूप', en: 'Appearance'),
                  AppearanceChoice(scope: appearance)),
            LinkRow(
              glyph: AppGlyph.bell,
              title: copy(ne: 'सूचनाहरू', en: 'Notifications'),
              onTap: () => open(NotificationSettingsScreen(
                  apiService: api,
                  onEnablePush: onEnablePush,
                  onDisablePush: onDisablePush)),
            ),
            LinkRow(
              key: const ValueKey('settings-following'),
              glyph: AppGlyph.people,
              title: copy(ne: 'अनुसरण', en: 'Following'),
              onTap: () => open(FollowManagerScreen(apiService: api)),
            ),
          ]),
          RowsCard(title: copy(ne: 'गोपनीयता', en: 'Privacy'), children: [
            LinkRow(
              glyph: AppGlyph.lock,
              title: copy(
                  ne: 'मेरो विवरण कसले देख्छ', en: 'Who can see my details'),
              onTap: () => open(ProfilePrivacyScreen(apiService: api)),
            ),
            LinkRow(
              icon: Icons.devices_outlined,
              title: copy(ne: 'मेरा फोन र यन्त्र', en: 'My devices'),
              onTap: () => open(DeviceSessionsScreen(apiService: api)),
            ),
            if (api.chatAccountId != null)
              LinkRow(
                icon: Icons.block_outlined,
                title: copy(ne: 'रोकिएका व्यक्ति', en: 'Blocked people'),
                onTap: () => open(BlockedPeopleScreen(api: api)),
              ),
          ]),
          RowsCard(title: copy(ne: 'खाता', en: 'Account'), children: [
            if (api.chatAccountId != null) ...[
              LinkRow(
                glyph: AppGlyph.mail,
                title: copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (screenContext) => SignInScreen(
                      apiService: api,
                      linkEmail: true,
                      onSignedIn: () => Navigator.pop(screenContext),
                    ),
                  ),
                ),
              ),
              LinkRow(
                icon: Icons.password_outlined,
                title: copy(ne: 'पासवर्ड', en: 'Password'),
                onTap: () => open(ChangePasswordScreen(api: api)),
              ),
            ],
            if (_showExtraSignInCheck)
              LinkRow(
                key: const ValueKey('settings-extra-sign-in-check'),
                icon: Icons.verified_user_outlined,
                title: copy(ne: 'थप सुरक्षा जाँच', en: 'Extra sign-in check'),
                onTap: () => Navigator.push(context, securityRoute(api)),
              ),
            LinkRow(
              icon: Icons.description_outlined,
              title: copy(ne: 'नियम र गोपनीयता', en: 'Rules and privacy'),
              onTap: () => open(PolicyAcknowledgementsScreen(api: api)),
            ),
            if (onSignOut != null)
              LinkRow(
                key: const ValueKey('settings-logout'),
                icon: Icons.logout,
                title: copy(ne: 'साइन आउट', en: 'Log out'),
                arrow: false,
                onTap: () => _logOut(context),
              ),
          ]),
          // Apart from the rest and in words, so nobody presses it by mistake.
          TextButton(
            key: const Key('settings-delete-account'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => open(AccountDeletionScreen(api: api)),
            child: Text(copy(ne: 'मेरो खाता हटाउनुहोस्', en: 'Delete my account')),
          ),
        ],
      ),
    );
  }
}
