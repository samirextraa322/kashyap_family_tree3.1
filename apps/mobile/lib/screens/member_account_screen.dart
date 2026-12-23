import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/heritage.dart';
import '../widgets/profile_photo_editor.dart';
import 'profile_privacy_screen.dart';
import 'access_invite_screen.dart';
import 'my_claims_screen.dart';
import 'my_change_requests_screen.dart';
import 'follow_manager_screen.dart';
import 'device_sessions_screen.dart';
import 'policy_acknowledgements_screen.dart';
import 'sign_in_screen.dart';
import 'authenticator_screen.dart';
import 'read_only_tree_screen.dart';
import 'person_invitation_screen.dart';
import 'link_requests_screen.dart';

class MemberAccountScreen extends StatefulWidget {
  final GenealogyApiService api;
  final VoidCallback? onSignIn;
  final Future<void> Function()? onSignOut;
  final ValueChanged<Locale>? onLanguageSelected;
  const MemberAccountScreen(
      {super.key,
      required this.api,
      this.onSignIn,
      this.onSignOut,
      this.onLanguageSelected});
  @override
  State<MemberAccountScreen> createState() => _MemberAccountScreenState();
}

class _MemberAccountScreenState extends State<MemberAccountScreen> {
  late final GenealogyApiService _api;
  late final int _session;
  Map<String, dynamic>? _profile;
  bool _loadFailed = false;
  bool _showPhone = false;
  bool get _current =>
      mounted &&
      identical(widget.api, _api) &&
      _api.pushSessionGeneration == _session;
  @override
  void initState() {
    super.initState();
    _api = widget.api;
    _session = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    if (widget.api.authToken != null) _load();
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MemberAccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.api, oldWidget.api)) _sessionChanged();
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _profile = null;
        _showPhone = false;
        _loadFailed = false;
      });
    }
  }

  Future<void> _load() async {
    if (!_current || _api.authToken == null) return;
    try {
      final profile = await widget.api.getMyProfile();
      if (_current) {
        setState(() {
          _profile = profile;
          _loadFailed = false;
        });
      }
    } catch (_) {
      if (_current) {
        setState(() => _loadFailed = true);
      }
    }
  }

  Future<void> _open(Widget page) async {
    if (!_current || _api.authToken == null) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (_current && widget.api.authToken != null) _load();
  }

  Widget _link(IconData icon, String title, VoidCallback action) => ListTile(
      leading: Icon(icon, size: 21),
      title: Text(title, style: const TextStyle(fontSize: 13)),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: action);

  Widget _languageTile(BuildContext context) {
    final selectedCode =
        Localizations.maybeLocaleOf(context)?.languageCode == 'ne'
            ? 'ne'
            : 'en';
    final onSelected = widget.onLanguageSelected;
    // Kept bilingual for discoverability regardless of the active language.
    return ListTile(
      leading: const Icon(Icons.language, size: 21),
      title: const Text('भाषा / Language', style: TextStyle(fontSize: 13)),
      trailing: Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            key: const ValueKey('profile-language-ne'),
            label: const Text('नेपाली'),
            selected: selectedCode == 'ne',
            onSelected: onSelected == null
                ? null
                : (_) => onSelected(const Locale('ne')),
          ),
          ChoiceChip(
            key: const ValueKey('profile-language-en'),
            label: const Text('English'),
            selected: selectedCode == 'en',
            onSelected: onSelected == null
                ? null
                : (_) => onSelected(const Locale('en')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (!_current) {
      return Scaffold(
        body: Center(
            child: Text(copy(ne: 'सत्र बदलियो।', en: 'Your session changed.'))),
      );
    }
    if (widget.api.authToken == null) {
      return Scaffold(
          appBar:
              AppBar(title: Text(copy(ne: 'मेरो प्रोफाइल', en: 'My profile'))),
          body: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HeritageEmpty(
                      icon: Icons.person_outline,
                      message: copy(
                          ne: 'आफ्नो प्रोफाइल हेर्न साइन इन गर्नुहोस्।',
                          en: 'Sign in to view your profile.'),
                      action: TextButton(
                          onPressed: widget.onSignIn,
                          child: Text(
                              copy(ne: 'साइन इन गर्नुहोस्', en: 'Sign in')))),
                  if (widget.onLanguageSelected != null) ...[
                    const SizedBox(height: 16),
                    Card(child: _languageTile(context)),
                  ],
                ],
              )));
    }
    final person = _profile?['person'] as Map? ?? {};
    final personalProfile = _profile?['personalProfile'];
    final selfBirth =
        personalProfile is Map ? personalProfile['birthDate'] : null;
    final preferredName =
        person[context.usesNepali ? 'primaryNameNepali' : 'primaryNameEnglish'];
    final otherName =
        person[context.usesNepali ? 'primaryNameEnglish' : 'primaryNameNepali'];
    final name = preferredName is String && preferredName.trim().isNotEmpty
        ? preferredName
        : otherName?.toString() ?? '';
    final personId = _profile?['personId'] as String?;
    final phone = _profile?['phoneNumber'] as String? ?? '';
    return Scaffold(
        appBar:
            AppBar(title: Text(copy(ne: 'मेरो प्रोफाइल', en: 'My profile'))),
        body: _loadFailed
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(copy(
                    ne: 'प्रोफाइल खोल्न सकिएन।',
                    en: 'We couldn’t open your profile.')),
                TextButton(
                    onPressed: _load,
                    child: Text(
                        copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
              ]))
            : _profile == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    children: [
                        Card(
                            child: HeritagePaper(
                                child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(children: [
                                      ProfilePhotoEditor(
                                          api: widget.api,
                                          initialAsset:
                                              _profile!['avatarAssetId']
                                                  as String?,
                                          readOnly: true),
                                      const SizedBox(height: 14),
                                      Text(
                                          name.isEmpty
                                              ? copy(
                                                  ne: 'मेरो खाता',
                                                  en: 'My account')
                                              : name,
                                          textAlign: TextAlign.center,
                                          style: Theme.of(context)
                                              .textTheme
                                              .headlineSmall),
                                      const SizedBox(height: 8),
                                      Text(
                                          personId == null
                                              ? copy(
                                                  ne: 'परिवारसँग जोड्न बाँकी',
                                                  en: 'Family link incomplete')
                                              : copy(
                                                  ne: 'वंशावलीसँग जोडिएको',
                                                  en: 'Linked to genealogy'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                      if (person['generation'] != null)
                                        Chip(
                                            label: Text(copy(
                                                ne: 'पुस्ता ${person['generation']}',
                                                en: 'Generation ${person['generation']}'))),
                                    ])))),
                        if (personId == null)
                          Card(
                            child: Column(
                              children: [
                                ListTile(
                                  title: Text(copy(
                                      ne: 'परिवारसँग जोडिनुहोस्',
                                      en: 'Connect with your family')),
                                  subtitle: Text(copy(
                                    ne: 'निमन्त्रणा छ भने प्रयोग गर्नुहोस्। अनुरोध पठाइसक्नुभएको छ भने त्यसको स्थिति हेर्नुहोस्।',
                                    en: 'Use a family invitation if you have one. If you already sent a request, check its status.',
                                  )),
                                ),
                                _link(
                                    Icons.link,
                                    copy(
                                        ne:
                                            'परिवारको निमन्त्रणा स्वीकार गर्नुहोस्',
                                        en: 'Accept family invitation'),
                                    () => _open(PersonInvitationScreen(
                                        api: widget.api))),
                                _link(
                                    Icons.assignment_ind_outlined,
                                    copy(
                                        ne: 'जोडिने अनुरोधको स्थिति',
                                        en: 'Check family link requests'),
                                    () =>
                                        _open(MyClaimsScreen(api: widget.api))),
                              ],
                            ),
                          ),
                        HeritageHeading(copy(ne: 'खाता', en: 'Account')),
                        Card(
                            child: _link(
                                Icons.edit_note,
                                copy(
                                    ne: 'मेरा संशोधनहरू',
                                    en: 'My change requests'),
                                () => _open(
                                    MyChangeRequestsScreen(api: widget.api)))),
                        Card(
                            child: Column(children: [
                          if (personId != null)
                            _link(
                                Icons.person_add_alt,
                                copy(
                                    ne: 'परिवारको सदस्यलाई निम्तो दिनुहोस्',
                                    en: 'Invite family member'),
                                () => _open(
                                    AccessInviteScreen(api: widget.api))),
                          if (personId != null)
                            _link(
                                Icons.assignment_ind_outlined,
                                copy(ne: 'मेरा दाबीहरू', en: 'My claims'),
                                () => _open(MyClaimsScreen(api: widget.api))),
                          _link(
                              Icons.lock_outline,
                              copy(
                                  ne: 'प्रोफाइल र गोपनीयता',
                                  en: 'Profile privacy'),
                              () => _open(ProfilePrivacyScreen(
                                  apiService: widget.api))),
                          if (_profile?['isPhoneVerified'] == true)
                            _link(
                                Icons.mail_outline,
                                copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'),
                                () => _open(SignInScreen(
                                    apiService: widget.api,
                                    linkEmail: true,
                                    onSignedIn: () => Navigator.pop(context),
                                    onBrowsePublic: () {}))),
                        ])),
                        HeritageHeading(copy(
                            ne: 'व्यक्तिगत विवरण', en: 'Personal information')),
                        Card(
                            child: Column(children: [
                          if (_profile!['personId'] == null &&
                              selfBirth is Map &&
                              selfBirth['value'] is String)
                            _detail(
                                Icons.cake_outlined,
                                copy(ne: 'जन्म', en: 'Born'),
                                '${selfBirth['value']} ${selfBirth['calendar']}'),
                          if (person['birthDateBs'] != null ||
                              person['birthYearBs'] != null)
                            _detail(
                                Icons.cake_outlined,
                                copy(ne: 'जन्म', en: 'Born'),
                                '${person['birthDateBs'] ?? person['birthYearBs']} ${copy(ne: 'वि.सं.', en: 'BS')}'),
                          _detail(
                              Icons.location_on_outlined,
                              copy(ne: 'ठेगाना', en: 'Address'),
                              person['currentAddress']?.toString()),
                          _detail(
                              Icons.work_outline,
                              copy(ne: 'पेशा', en: 'Occupation'),
                              person['occupation']?.toString()),
                          if (phone.isNotEmpty)
                            ListTile(
                              leading:
                                  const Icon(Icons.phone_outlined, size: 18),
                              title: Text(
                                  copy(ne: 'फोन नम्बर', en: 'Phone number')),
                              subtitle: Text(_showPhone ? phone : '••••••••'),
                              trailing: IconButton(
                                tooltip: _showPhone
                                    ? copy(
                                        ne: 'फोन नम्बर लुकाउनुहोस्',
                                        en: 'Hide phone number')
                                    : copy(
                                        ne: 'फोन नम्बर देखाउनुहोस्',
                                        en: 'Show phone number'),
                                onPressed: () {
                                  if (_current && _api.authToken != null) {
                                    setState(() => _showPhone = !_showPhone);
                                  }
                                },
                                icon: Icon(_showPhone
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined),
                              ),
                            ),
                        ])),
                        HeritageHeading(copy(ne: 'वंशावली', en: 'Genealogy')),
                        Card(
                            child: Column(children: [
                          _link(
                              Icons.family_restroom,
                              copy(
                                  ne: 'पारिवारिक सम्बन्ध',
                                  en: 'Family connections'),
                              () => _open(LinkRequestsScreen(api: widget.api))),
                          if (personId != null)
                            _link(
                                Icons.account_tree_outlined,
                                copy(ne: 'मेरो रुख', en: 'My tree'),
                                () => _open(ReadOnlyTreeScreen(
                                    rootPersonId: personId,
                                    apiService: widget.api))),
                          _link(
                              Icons.people_outline,
                              copy(ne: 'पछ्याउने सूची', en: 'Following'),
                              () => _open(
                                  FollowManagerScreen(apiService: widget.api))),
                        ])),
                        HeritageHeading(copy(ne: 'सेटिङ', en: 'Settings')),
                        Card(
                            child: Column(children: [
                          _languageTile(context),
                          _link(
                              Icons.devices_outlined,
                              copy(ne: 'मेरा उपकरणहरू', en: 'My devices'),
                              () => _open(DeviceSessionsScreen(
                                  apiService: widget.api))),
                          _link(
                              Icons.security_outlined,
                              copy(
                                  ne: 'सुरक्षा प्रमाणीकरण',
                                  en: 'Security verification'),
                              () => _open(AuthenticatorScreen(
                                  apiService: widget.api,
                                  enrollmentRequested: true,
                                  manageCredentials: true,
                                  child: () => Scaffold(
                                      body: Center(
                                          child: Text(copy(
                                              ne: 'सुरक्षा प्रमाणीकरण पूरा भयो।',
                                              en: 'Security verification complete.'))))))),
                          _link(
                              Icons.policy_outlined,
                              copy(ne: 'नीति र सहमति', en: 'Policies'),
                              () => _open(PolicyAcknowledgementsScreen(
                                  api: widget.api))),
                        ])),
                        const SizedBox(height: 20),
                        OutlinedButton.icon(
                            onPressed: widget.onSignOut == null
                                ? null
                                : () async {
                                    final logoutError = copy(
                                        ne: 'सर्भरबाट साइन आउट पुष्टि हुन सकेन।',
                                        en: 'Server logout could not be confirmed.');
                                    try {
                                      await widget.onSignOut!();
                                    } catch (_) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(SnackBar(
                                                content: Text(logoutError)));
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.logout),
                            label: Text(copy(ne: 'साइन आउट', en: 'Log out'))),
                      ]));
  }

  Widget _detail(IconData icon, String title, String? value) => ListTile(
      leading: Icon(icon, size: 18),
      title: Text(title, style: Theme.of(context).textTheme.bodySmall),
      subtitle: Text(value?.isNotEmpty == true
          ? value!
          : context.launchText(ne: 'उपलब्ध छैन', en: 'Not provided')));
}
