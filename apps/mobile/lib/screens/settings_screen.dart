import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/appearance.dart';
import '../widgets/language_choice.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/security_route.dart';
import 'account_deletion_screen.dart';
import 'follow_manager_screen.dart';
import 'blocked_people_screen.dart';
import 'change_password_screen.dart';
import 'device_sessions_screen.dart';
import 'help_screen.dart';
import 'notification_settings_screen.dart';
import 'policy_acknowledgements_screen.dart';
import 'profile_privacy_screen.dart';
import 'sign_in_screen.dart';
import '../widgets/look/look_parts.dart';
import '../services/friendly_time.dart';
import '../services/phone_guard.dart';
import 'account_copy_screen.dart';
import '../services/qr_join.dart';

class SettingsScreen extends StatelessWidget {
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

  Future<void> _logOut(BuildContext context) async {
    final copy = context.launchText;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final signOut = onSignOut!;
    final failure = copy(
        ne: 'यो फोनमा साइन आउट भयो, तर हाम्रो सर्भरसम्म पुग्न सकिएन।',
        en: 'You are signed out here, but we could not reach our server.');
    // Somebody who joined by a code and has no email cannot come back.
    var noWayBack = false;
    try {
      noWayBack = (await api.qrOwnAccount().timeout(const Duration(seconds: 4)))
          .needsEmail;
    } catch (_) {
      // Unreachable: the usual question is asked.
    }
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(copy(ne: 'साइन आउट गर्ने?', en: 'Log out?')),
        content: Text([
          noWayBack
              ? copy(
                  ne:
                      'तपाईंको खातामा इमेल छैन। साइन आउट गरेपछि यो खातामा फर्कन सकिँदैन। पहिले इमेल जोड्नुहोस्।',
                  en:
                      'Your account has no email. If you log out you cannot get back into it. Add an email first.')
              : copy(
                  ne: 'फेरि प्रयोग गर्न साइन इन गर्नुपर्नेछ।',
                  en: 'You will need to sign in again to use the app.'),
          copy(
              ne: 'यो फोनका नपठाइएका सन्देश र मस्यौदा हट्नेछन्।',
              en: 'Unsent messages and drafts on this phone will be removed.'),
        ].join('\n\n')),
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
    void open(Widget page) =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    Widget choice(String title, Widget child) => Semantics(
          container: true,
          explicitChildNodes: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title,
                        style: Theme.of(context).textTheme.bodyLarge),
                  ),
                  const SizedBox(height: 8),
                  child,
                ]),
          ),
        );
    final select = onLanguageSelected;
    final appearance = AppearanceScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'सेटिङ', en: 'Settings')),
      ),
      body: ListView(
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
        children: [
          RowsCard(title: copy(ne: 'एप', en: 'App'), children: [
            LinkRow(
              key: const ValueKey('settings-help'),
              icon: Icons.help_outline,
              title: copy(ne: 'मद्दत', en: 'Help'),
              onTap: () => open(HelpScreen(
                api: api,
                onLanguageSelected: onLanguageSelected,
                onEnablePush: onEnablePush,
                onDisablePush: onDisablePush,
                onSignOut: onSignOut,
              )),
            ),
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
              glyph: AppGlyph.follow,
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
              _EmailRow(api: api),
              LinkRow(
                icon: Icons.password_outlined,
                title: copy(ne: 'पासवर्ड', en: 'Password'),
                onTap: () => open(ChangePasswordScreen(api: api)),
              ),
            ],
            // Asked again for the next account.
            _ExtraCheckRow(
                key: ValueKey('extra-check-${api.chatAccountId}'), api: api),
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
            LinkRow(
              key: const Key('settings-account-copy'),
              icon: Icons.download_outlined,
              title: copy(ne: 'मेरो विवरणको प्रति', en: 'A copy of my information'),
              onTap: () => open(AccountCopyScreen(api: api)),
            ),
          ]),
          // Apart from the rest and in words, so nobody presses it by mistake.
          TextButton(
            key: const Key('settings-delete-account'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => open(AccountDeletionScreen(api: api)),
            child:
                Text(copy(ne: 'मेरो खाता हटाउनुहोस्', en: 'Delete my account')),
          ),
        ],
      ),
    );
  }
}

/// "Extra sign-in check" means nothing to most members: it is offered to
/// admins, and to anyone who already set it up.
/// "Link email", said more plainly to somebody who joined by a code and has no
/// other way back in.
class _EmailRow extends StatefulWidget {
  const _EmailRow({required this.api});
  final GenealogyApiService api;

  @override
  State<_EmailRow> createState() => _EmailRowState();
}

class _EmailRowState extends State<_EmailRow> {
  QrOwnAccount _own = const QrOwnAccount();

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    var own = const QrOwnAccount();
    try {
      own = await widget.api.qrOwnAccount();
    } catch (_) {
      // The plain row still works.
    }
    if (mounted) setState(() => _own = own);
  }

  String _day(DateTime at) => accountDeadline(at, nepali: context.usesNepali);

  Future<void> _link() async {
    // The first email decides who can get into this account from now on.
    if (_own.needsEmail && !await unlockPhone(context)) return;
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (screenContext) => SignInScreen(
          apiService: widget.api,
          linkEmail: true,
          onSignedIn: () => Navigator.pop(screenContext),
        ),
      ),
    );
    if (mounted && _own.needsEmail) await _ask();
  }

  Future<void> _sure(
      {required String title,
      required String text,
      required String yes,
      required Future<void> Function() run}) async {
    final copy = context.launchText;
    final messenger = ScaffoldMessenger.of(context);
    final failed = copy(
        ne: 'पूरा भएन। फेरि प्रयास गर्नुहोस्।',
        en: 'That did not go through. Try again.');
    final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
                scrollable: true,
                title: Text(title),
                content: Text(text),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(copy(ne: 'पछाडि', en: 'Back'))),
                  FilledButton(
                      key: const Key('settings-account-yes'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(yes)),
                ]));
    if (sure != true || !mounted) return;
    try {
      await run();
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
    if (mounted) await _ask();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final waits = _own.waitingEmailId, ready = _own.emailReady;
    final goes = _own.deletionAt;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (goes != null)
        LinkRow(
          key: const Key('settings-keep-account'),
          icon: Icons.undo,
          title: copy(
              ne: 'खाता ${_day(goes)} मा हट्छ। राख्न यहाँ थिच्नुहोस्',
              en: 'Your account will be deleted on ${_day(goes)}. Tap here to keep it'),
          onTap: () => _sure(
              title: copy(ne: 'खाता राख्ने?', en: 'Keep your account?'),
              text: copy(
                  ne: 'खाता हटाउने अनुरोध रद्द हुन्छ।',
                  en: 'The request to delete it is taken back.'),
              yes: copy(ne: 'राख्नुहोस्', en: 'Keep it'),
              run: widget.api.keepAccount),
        ),
      if (waits != null && ready != null)
        LinkRow(
          key: const Key('settings-email-waiting'),
          glyph: AppGlyph.mail,
          title: copy(
              ne: 'तपाईंको इमेल ${_day(ready)} मा जोडिन्छ। रोक्न यहाँ थिच्नुहोस्',
              en: 'Your email will be added on ${_day(ready)}. Tap here to stop it'),
          onTap: () => _sure(
              title: copy(ne: 'यो इमेल रोक्ने?', en: 'Stop this email?'),
              text: copy(
                  ne: 'त्यसपछि अर्को इमेल जोड्न सकिन्छ।',
                  en: 'You can then add another one.'),
              yes: copy(ne: 'रोक्नुहोस्', en: 'Stop it'),
              run: () => widget.api.stopQrEmail(waits)),
        )
      else
        LinkRow(
          key: const Key('settings-email'),
          glyph: AppGlyph.mail,
          title: _own.needsEmail
              ? copy(
                  ne: 'फेरि भित्र आउन इमेल जोड्नुहोस्',
                  en: 'Add an email so you can always get back in')
              : copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'),
          onTap: _link,
        ),
    ]);
  }
}

class _ExtraCheckRow extends StatefulWidget {
  const _ExtraCheckRow({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<_ExtraCheckRow> createState() => _ExtraCheckRowState();
}

class _ExtraCheckRowState extends State<_ExtraCheckRow> {
  bool _offered = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    void use(Object? status) {
      if (!mounted || status is! Map) return;
      setState(() =>
          _offered = status['eligible'] == true || status['enrolled'] == true);
    }

    try {
      use((await widget.api.lastSeen.get('/auth/mfa/status'))?.value);
      use(await widget.api.requestJson('/auth/mfa/status'));
    } catch (_) {
      // Without an answer the last one stands.
    }
  }

  @override
  Widget build(BuildContext context) => _offered
      ? LinkRow(
          key: const ValueKey('settings-extra-sign-in-check'),
          icon: Icons.verified_user_outlined,
          title: context.launchText(
              ne: 'थप सुरक्षा जाँच', en: 'Extra sign-in check'),
          onTap: () => Navigator.push(context, securityRoute(widget.api)),
        )
      : const SizedBox.shrink();
}
