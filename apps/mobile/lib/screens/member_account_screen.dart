import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/dhaka.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/own_profile_avatar.dart';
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

  Widget _link(Widget icon, String title, VoidCallback action,
          {bool divider = true}) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: action,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
                child: Row(
                  children: [
                    icon,
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: context.colors.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (divider) Divider(height: 1, color: context.colors.outline),
        ],
      );

  Widget _languageTile(BuildContext context) {
    final nepali = context.usesNepali;
    final onSelected = widget.onLanguageSelected;
    Widget choice(String code, String label, bool selected) => Semantics(
          button: true,
          selected: selected,
          child: Material(
            color: selected ? AppTheme.sindoor : Colors.transparent,
            borderRadius: BorderRadius.circular(17),
            child: InkWell(
              key: ValueKey('profile-language-$code'),
              borderRadius: BorderRadius.circular(17),
              onTap: onSelected == null ? null : () => onSelected(Locale(code)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.3,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected ? Colors.white : context.colors.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Text(
            context.launchText(ne: 'भाषा', en: 'Language'),
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: context.colors.surface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Wrap(
              children: [
                choice('ne', 'नेपाली', nepali),
                choice('en', 'English', !nepali),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmSignOut() async {
    final copy = context.launchText;
    final logoutError = copy(
        ne: 'सर्भरबाट साइन आउट पुष्टि हुन सकेन।',
        en: 'You are signed out here, but we could not reach our server.');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(copy(ne: 'साइन आउट गर्ने?', en: 'Log out?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
          FilledButton(
              key: const ValueKey('profile-logout-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'साइन आउट', en: 'Log out'))),
        ],
      ),
    );
    if (confirmed != true || !_current) return;
    try {
      await widget.onSignOut!();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(logoutError)));
      }
    }
  }

  Widget _buildHeader(BuildContext context, String title) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
        child: Row(
          children: [
            if (Navigator.maybeOf(context)?.canPop() == true)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => Navigator.maybeOf(context)?.pop(),
                  icon: const AppIcon(AppGlyph.back, size: 24),
                ),
              ),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );

  Widget _buildProfileActions(BuildContext context, String? personId) {
    final copy = context.launchText;
    final editButton = Expanded(
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: context.colors.stone,
          foregroundColor: context.colors.text,
          minimumSize: const Size(48, 52),
        ),
        onPressed: () => _open(ProfilePrivacyScreen(apiService: widget.api)),
        child: Text(
          copy(ne: 'प्रोफाइल सम्पादन', en: 'Edit profile'),
          textAlign: TextAlign.center,
        ),
      ),
    );
    if (personId == null) {
      return Row(children: [editButton]);
    }
    final inviteButton = Expanded(
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.sindoor,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 52),
        ),
        onPressed: () => _open(AccessInviteScreen(api: widget.api)),
        child: Text(
          copy(
            ne: 'परिवार निम्त्याउनुहोस्',
            en: 'Invite family',
          ),
          textAlign: TextAlign.center,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaled = MediaQuery.textScalerOf(context).scale(16) > 21;
        if (scaled || constraints.maxWidth < 320) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: context.colors.stone,
                  foregroundColor: context.colors.text,
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: () =>
                    _open(ProfilePrivacyScreen(apiService: widget.api)),
                child: Text(
                  copy(ne: 'प्रोफाइल सम्पादन', en: 'Edit profile'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 10),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.sindoor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: () => _open(AccessInviteScreen(api: widget.api)),
                child: Text(
                  copy(
                    ne: 'परिवार निम्त्याउनुहोस्',
                    en: 'Invite family',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        }
        return Row(
          children: [editButton, const SizedBox(width: 10), inviteButton],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final headerTitle = copy(ne: 'मेरो प्रोफाइल', en: 'My profile');
    if (!_current) {
      return Scaffold(
        body: Center(
          child: Text(copy(ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.')),
        ),
      );
    }
    if (widget.api.authToken == null) {
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const DhakaRibbon(),
              _buildHeader(context, headerTitle),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HeritageEmpty(
                        icon: Icons.person_outline,
                        message: copy(
                          ne: 'आफ्नो प्रोफाइल हेर्न साइन इन गर्नुहोस्।',
                          en: 'Sign in to view your profile.',
                        ),
                        action: TextButton(
                          onPressed: widget.onSignIn,
                          child: Text(
                            copy(ne: 'साइन इन गर्नुहोस्', en: 'Sign in'),
                          ),
                        ),
                      ),
                      if (widget.onLanguageSelected != null) ...[
                        const SizedBox(height: 16),
                        _languageTile(context),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final person = _profile?['person'] as Map? ?? {};
    final personalProfile = _profile?['personalProfile'];
    final selfBirth =
        personalProfile is Map ? personalProfile['birthDate'] : null;
    final preferredName =
        person[context.usesNepali ? 'primaryNameNepali' : 'primaryNameEnglish'];
    final otherName =
        person[context.usesNepali ? 'primaryNameEnglish' : 'primaryNameNepali'];
    final recordName =
        preferredName is String && preferredName.trim().isNotEmpty
            ? preferredName
            : otherName?.toString() ?? '';
    // An account outside the tree has only the name it gave at setup.
    final selfName =
        personalProfile is Map ? personalProfile['fullName'] : null;
    final name = recordName.trim().isNotEmpty
        ? recordName
        : selfName?.toString() ?? '';
    final personId = _profile?['personId'] as String?;
    final phone = _profile?['phoneNumber'] as String? ?? '';
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const DhakaRibbon(),
            _buildHeader(context, headerTitle),
            Expanded(
              child: _loadFailed
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(copy(
                            ne: 'प्रोफाइल खोल्न सकिएन।',
                            en: 'We couldn’t open your profile.',
                          )),
                          TextButton(
                            onPressed: _load,
                            child: Text(copy(
                              ne: 'फेरि प्रयास गर्नुहोस्',
                              en: 'Try again',
                            )),
                          ),
                        ],
                      ),
                    )
                  : _profile == null
                      ? const Center(child: CircularProgressIndicator())
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
                          children: [
                            Center(
                              child: OwnProfileAvatar(
                                api: widget.api,
                                assetId: _profile!['avatarAssetId'] as String?,
                                name: name,
                                size: 112,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              name.isEmpty
                                  ? copy(ne: 'मेरो खाता', en: 'My account')
                                  : name,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              personId == null
                                  ? copy(
                                      ne: 'वंशावलीमा जोडिन बाँकी',
                                      en: 'Not in the family tree yet',
                                    )
                                  : copy(
                                      ne: 'वंशावलीसँग जोडिएको',
                                      en: 'In the family tree',
                                    ),
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(color: context.colors.muted),
                            ),
                            if (person['generation'] != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Center(
                                  child: SoftPill(
                                    copy(
                                      ne: 'पुस्ता ${localDigits('${person['generation']}', nepali: true)}',
                                      en: 'Generation ${person['generation']}',
                                    ),
                                    background: context.colors.marigoldSoft,
                                    foreground: context.colors.marigoldInk,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 18),
                            _buildProfileActions(context, personId),
                            if (personId == null) ...[
                              const SizedBox(height: 18),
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
                                      copy(
                                        ne: 'परिवारसँग जोडिनुहोस्',
                                        en: 'Connect with your family',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      copy(
                                        ne: 'निमन्त्रणा छ भने प्रयोग गर्नुहोस्। अनुरोध पठाइसक्नुभएको छ भने त्यसको स्थिति हेर्नुहोस्।',
                                        en: 'Use a family invitation if you have one. If you already sent a request, check its status.',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                    const SizedBox(height: 8),
                                    _link(
                                      Icon(Icons.link,
                                          size: 22, color: context.colors.text),
                                      copy(
                                        ne: 'परिवारको निमन्त्रणा स्वीकार गर्नुहोस्',
                                        en: 'Accept family invitation',
                                      ),
                                      () => _open(PersonInvitationScreen(
                                        api: widget.api,
                                      )),
                                    ),
                                    _link(
                                      Icon(Icons.assignment_ind_outlined,
                                          size: 22, color: context.colors.text),
                                      copy(
                                        ne: 'जोडिने अनुरोधको स्थिति',
                                        en: 'Check family link requests',
                                      ),
                                      () => _open(
                                          MyClaimsScreen(api: widget.api)),
                                      divider: false,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            _link(
                              AppIcon(AppGlyph.user,
                                  size: 23, color: context.colors.text),
                              copy(ne: 'मेरा संशोधनहरू', en: 'My corrections'),
                              () => _open(
                                  MyChangeRequestsScreen(api: widget.api)),
                            ),
                            _link(
                              AppIcon(AppGlyph.people,
                                  size: 23, color: context.colors.text),
                              copy(
                                ne: 'पारिवारिक सम्बन्ध',
                                en: 'Family connections',
                              ),
                              () => _open(LinkRequestsScreen(api: widget.api)),
                            ),
                            if (personId != null)
                              _link(
                                AppIcon(AppGlyph.tree,
                                    size: 23, color: context.colors.text),
                                copy(ne: 'मेरो वंशवृक्ष', en: 'My tree'),
                                () => _open(ReadOnlyTreeScreen(
                                  rootPersonId: personId,
                                  apiService: widget.api,
                                  myPersonId: personId,
                                )),
                              ),
                            _link(
                              Icon(Icons.people_outline,
                                  size: 23, color: context.colors.text),
                              copy(ne: 'पछ्याउने सूची', en: 'Following'),
                              () => _open(
                                FollowManagerScreen(apiService: widget.api),
                              ),
                            ),
                            if (personId != null)
                              _link(
                                Icon(Icons.assignment_ind_outlined,
                                    size: 23, color: context.colors.text),
                                copy(ne: 'प्रोफाइल अनुरोधहरू', en: 'Profile requests'),
                                () => _open(MyClaimsScreen(api: widget.api)),
                              ),
                            _link(
                              Icon(Icons.lock_outline,
                                  size: 23, color: context.colors.text),
                              copy(
                                ne: 'प्रोफाइल र गोपनीयता',
                                en: 'Profile privacy',
                              ),
                              () => _open(
                                ProfilePrivacyScreen(apiService: widget.api),
                              ),
                            ),
                            _link(
                              Icon(Icons.devices_outlined,
                                  size: 23, color: context.colors.text),
                              copy(ne: 'मेरा उपकरणहरू', en: 'My devices'),
                              () => _open(
                                DeviceSessionsScreen(apiService: widget.api),
                              ),
                            ),
                            _link(
                              Icon(Icons.security_outlined,
                                  size: 23, color: context.colors.text),
                              copy(
                                ne: 'सुरक्षा प्रमाणीकरण',
                                en: 'Extra sign-in check',
                              ),
                              () => _open(AuthenticatorScreen(
                                apiService: widget.api,
                                enrollmentRequested: true,
                                manageCredentials: true,
                                child: () => Scaffold(
                                  body: Center(
                                    child: Text(copy(
                                      ne: 'सुरक्षा प्रमाणीकरण पूरा भयो।',
                                      en: 'Extra sign-in check complete.',
                                    )),
                                  ),
                                ),
                              )),
                            ),
                            if (_profile?['isPhoneVerified'] == true)
                              _link(
                                Icon(Icons.mail_outline,
                                    size: 23, color: context.colors.text),
                                copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'),
                                () => _open(SignInScreen(
                                  apiService: widget.api,
                                  linkEmail: true,
                                  onSignedIn: () => Navigator.pop(context),
                                  onBrowsePublic: () {},
                                )),
                              ),
                            _link(
                              Icon(Icons.policy_outlined,
                                  size: 23, color: context.colors.text),
                              copy(ne: 'नियम र गोपनीयता', en: 'Rules and privacy'),
                              () => _open(
                                PolicyAcknowledgementsScreen(api: widget.api),
                              ),
                              divider: false,
                            ),
                            const SizedBox(height: 12),
                            _languageTile(context),
                            HeritageHeading(
                              copy(ne: 'मेरो विवरण', en: 'My details'),
                            ),
                            if (_profile!['personId'] == null &&
                                selfBirth is Map &&
                                selfBirth['value'] is String)
                              _detail(
                                Icons.cake_outlined,
                                copy(ne: 'जन्म', en: 'Born'),
                                '${selfBirth['value']} ${selfBirth['calendar']}',
                              ),
                            if (person['birthDateBs'] != null ||
                                person['birthYearBs'] != null)
                              _detail(
                                Icons.cake_outlined,
                                copy(ne: 'जन्म', en: 'Born'),
                                '${person['birthDateBs'] ?? person['birthYearBs']} ${copy(ne: 'वि.सं.', en: 'BS')}',
                              ),
                            _detail(
                              Icons.location_on_outlined,
                              copy(ne: 'ठेगाना', en: 'Address'),
                              person['currentAddress']?.toString(),
                            ),
                            _detail(
                              Icons.work_outline,
                              copy(ne: 'पेशा', en: 'Occupation'),
                              person['occupation']?.toString(),
                            ),
                            if (phone.isNotEmpty)
                              ListTile(
                                contentPadding:
                                    const EdgeInsets.symmetric(horizontal: 2),
                                leading: Icon(Icons.phone_outlined,
                                    size: 23, color: context.colors.text),
                                title: Text(
                                  copy(ne: 'फोन नम्बर', en: 'Phone number'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                subtitle: Text(
                                  _showPhone ? phone : '••••••••',
                                  style: Theme.of(context).textTheme.bodyLarge,
                                ),
                                trailing: IconButton(
                                  tooltip: _showPhone
                                      ? copy(
                                          ne: 'फोन नम्बर लुकाउनुहोस्',
                                          en: 'Hide phone number',
                                        )
                                      : copy(
                                          ne: 'फोन नम्बर देखाउनुहोस्',
                                          en: 'Show phone number',
                                        ),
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
                            const SizedBox(height: 24),
                            OutlinedButton.icon(
                              key: const ValueKey('profile-logout'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(50),
                              ),
                              onPressed: widget.onSignOut == null
                                  ? null
                                  : _confirmSignOut,
                              icon: const Icon(Icons.logout),
                              label: Text(
                                copy(ne: 'साइन आउट', en: 'Log out'),
                              ),
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(IconData icon, String title, String? value) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 2),
        leading: Icon(icon, size: 23, color: context.colors.text),
        title: Text(title, style: Theme.of(context).textTheme.bodySmall),
        subtitle: Text(
          value?.isNotEmpty == true
              ? value!
              : context.launchText(ne: 'उपलब्ध छैन', en: 'Not provided'),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      );
}
