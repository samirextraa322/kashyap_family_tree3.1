import 'package:flutter/material.dart';
import '../localization/birth_date_words.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/own_profile_avatar.dart';
import '../widgets/stale_notice.dart';
import 'profile_privacy_screen.dart';
import 'access_invite_screen.dart';
import 'my_claims_screen.dart';
import 'person_invitation_screen.dart';
import 'my_family_screen.dart';
import 'my_requests_screen.dart';
import 'help_screen.dart';
import 'settings_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/arch_frame.dart';
import '../widgets/language_choice.dart';
import 'cultural_content_screen.dart';
import '../models/person.dart';

class MemberAccountScreen extends StatefulWidget {
  final GenealogyApiService api;
  final VoidCallback? onSignIn;
  final Future<void> Function()? onSignOut;
  final ValueChanged<Locale>? onLanguageSelected;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;

  /// Who the member last looked at, for a request about them.
  final PersonSummary? selectedPerson;
  const MemberAccountScreen(
      {super.key,
      required this.api,
      this.onSignIn,
      this.onSignOut,
      this.onLanguageSelected,
      this.onEnablePush,
      this.onDisablePush,
      this.selectedPerson});
  @override
  State<MemberAccountScreen> createState() => _MemberAccountScreenState();
}

class _MemberAccountScreenState extends State<MemberAccountScreen> {
  late final GenealogyApiService _api;
  late final int _session;
  Map<String, dynamic>? _profile;
  DateTime? _staleAt;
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
        _staleAt = null;
        _showPhone = false;
        _loadFailed = false;
      });
    }
  }

  late final Future<bool> _culture = widget.api.authToken == null
      ? Future.value(false)
      : widget.api.hasCultureStories();

  Future<void> _load() async {
    if (!_current || _api.authToken == null) return;
    if (_profile == null) {
      final saved = await widget.api.lastSeen.get('/profile/me');
      if (!_current) return;
      if (saved?.value is Map) {
        setState(() => _profile = Map<String, dynamic>.from(saved!.value as Map));
      }
    }
    try {
      final profile = await widget.api.getMyProfile();
      if (_current) {
        setState(() {
          _profile = profile;
          _staleAt = null;
          _loadFailed = false;
        });
      }
    } catch (error) {
      final status = failureStatus(error);
      final refused = status == 401 || status == 403 || status == 404;
      final saved =
          refused ? null : await widget.api.lastSeen.get('/profile/me');
      if (!_current) return;
      setState(() {
        if (refused) {
          _profile = null;
          _staleAt = null;
          _loadFailed = true;
        } else if (saved != null && _profile != null) {
          _staleAt = saved.at;
          _loadFailed = false;
        } else {
          _loadFailed = _profile == null;
        }
      });
    }
  }

  Future<void> _open(Widget page) async {
    if (!_current || _api.authToken == null) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (_current && widget.api.authToken != null) _load();
  }

  Widget _pages(BuildContext context, String? personId) {
    final copy = context.launchText;
    return RowsCard(children: [
      LinkRow(
        glyph: AppGlyph.people,
        title: copy(ne: 'मेरो परिवार', en: 'My family'),
        onTap: () => _open(MyFamilyScreen(
            api: widget.api,
            canInvite: personId != null)),
      ),
      LinkRow(
        icon: Icons.assignment_outlined,
        title: copy(
            ne: 'मेरा अनुरोधहरू', en: 'My requests'),
        onTap: () =>
            _open(MyRequestsScreen(
                api: widget.api,
                selectedPerson:
                    widget.selectedPerson)),
      ),
      FutureBuilder<bool>(
        future: _culture,
        initialData: widget.api.cultureStoriesSeen,
        builder: (context, snapshot) =>
            snapshot.data == true
                ? LinkRow(
                    icon: Icons.menu_book_outlined,
                    title: copy(
                        ne: 'संस्कृति', en: 'Culture'),
                    onTap: () => _open(
                        CulturalContentScreen(
                            apiService: widget.api)),
                  )
                : const SizedBox.shrink(),
      ),
      LinkRow(
        glyph: AppGlyph.settings,
        title: copy(ne: 'सेटिङ', en: 'Settings'),
        onTap: () => _open(SettingsScreen(
          api: widget.api,
          onLanguageSelected: widget.onLanguageSelected,
          onEnablePush: widget.onEnablePush,
          onDisablePush: widget.onDisablePush,
          onSignOut: widget.onSignOut,
        )),
      ),
      LinkRow(
        key: const ValueKey('profile-help'),
        icon: Icons.help_outline,
        title: copy(ne: 'मद्दत', en: 'Help'),
        onTap: () => _open(HelpScreen(
          api: widget.api,
          onLanguageSelected: widget.onLanguageSelected,
          onEnablePush: widget.onEnablePush,
          onDisablePush: widget.onDisablePush,
          onSignOut: widget.onSignOut,
        )),
      ),
    ]);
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

  void _edit([String? field]) => _open(ProfilePrivacyScreen(
      apiService: widget.api, editDetails: true, focusField: field));

  Widget _buildProfileActions(BuildContext context, String? personId) {
    final copy = context.launchText;
    final edit = copy(ne: 'प्रोफाइल सम्पादन', en: 'Edit profile');
    final invite = copy(ne: 'परिवार निम्त्याउनुहोस्', en: 'Invite family');
    final editButton = OutlinedButton(
        onPressed: _edit, child: Text(edit, textAlign: TextAlign.center));
    if (personId == null) {
      return Row(children: [Expanded(child: editButton)]);
    }
    return ButtonPair(labels: [edit, invite], iconSpace: 0, children: [
      editButton,
      FilledButton(
        onPressed: () => _open(AccessInviteScreen(api: widget.api)),
        child: Text(invite, textAlign: TextAlign.center),
      ),
    ]);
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
              const SizedBox(height: 4),
              _buildHeader(context, headerTitle),
              Expanded(
                child: SingleChildScrollView(
                  padding: pageInsets(context, const EdgeInsets.all(20)),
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
                        RowsCard(children: [
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: LanguageChoice(
                                onSelected: widget.onLanguageSelected!,
                                keyPrefix: 'profile'),
                          ),
                        ]),
                      ],
                      const SizedBox(height: 16),
                      RowsCard(children: [
                        LinkRow(
                          key: const ValueKey('profile-help'),
                          icon: Icons.help_outline,
                          title: copy(ne: 'मद्दत', en: 'Help'),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => HelpScreen(
                                api: widget.api,
                                onLanguageSelected: widget.onLanguageSelected,
                                onEnablePush: widget.onEnablePush,
                                onDisablePush: widget.onDisablePush,
                                onSignOut: widget.onSignOut,
                              ),
                            ),
                          ),
                        ),
                      ]),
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
            const SizedBox(height: 4),
            _buildHeader(context, headerTitle),
            Expanded(
              child: _loadFailed
                  // Settings and signing out never wait for the profile.
                  ? ListView(
                      padding: pageInsets(
                          context, const EdgeInsets.fromLTRB(20, 32, 20, 32)),
                      children: [
                        Text(
                            copy(
                              ne: 'प्रोफाइल खोल्न सकिएन।',
                              en: 'We couldn’t open your profile.',
                            ),
                            textAlign: TextAlign.center),
                        Center(
                          child: TextButton(
                            onPressed: _load,
                            child: Text(copy(
                              ne: 'फेरि प्रयास गर्नुहोस्',
                              en: 'Try again',
                            )),
                          ),
                        ),
                        const SizedBox(height: 24),
                        _pages(context, null),
                      ],
                    )
                  : _profile == null
                      ? const LoadingPerson()
                      : ListView(
                          padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 6, 20, 32)),
                          children: [
                            if (_staleAt != null)
                              StaleNotice(
                                retryKey: 'member-account',
                                savedAt: _staleAt!,
                                onRetry: _load,
                              ),
                            Center(
                              child: ArchFrame(
                                child: OwnProfileAvatar(
                                  api: widget.api,
                                  assetId:
                                      _profile!['avatarAssetId'] as String?,
                                  name: name,
                                  colorKey: personId,
                                  size: 140,
                                  arch: true,
                                ),
                              ),
                            ),
                            Center(
                              child: TextButton(
                                key: const Key('profile-change-photo'),
                                onPressed: _edit,
                                child: Text(copy(
                                    ne: 'फोटो बदल्नुहोस्',
                                    en: 'Change photo')),
                              ),
                            ),
                            Text(
                              name.isEmpty
                                  ? copy(ne: 'मेरो खाता', en: 'My account')
                                  : name,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            if (personId == null ||
                                person['generation'] != null)
                              Text(
                                personId == null
                                    ? copy(
                                        ne: 'वंशावलीमा जोडिन बाँकी',
                                        en: 'Not in the family tree yet',
                                      )
                                    : copy(
                                        ne: 'पुस्ता ${localDigits('${person['generation']}', nepali: true)}',
                                        en: 'Generation ${person['generation']}',
                                      ),
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(color: context.colors.muted),
                              ),
                            const SizedBox(height: 16),
                            _buildProfileActions(context, personId),
                            if (personId == null) ...[
                              const SizedBox(height: 24),
                              RowsCard(
                                title: copy(
                                  ne: 'परिवारसँग जोडिनुहोस्',
                                  en: 'Connect with your family',
                                ),
                                children: [
                                  LinkRow(
                                    icon: Icons.link,
                                    title: copy(
                                      ne: 'परिवारको निमन्त्रणा स्वीकार गर्नुहोस्',
                                      en: 'Accept family invitation',
                                    ),
                                    onTap: () => _open(
                                        PersonInvitationScreen(
                                            api: widget.api)),
                                  ),
                                  LinkRow(
                                    icon: Icons.assignment_ind_outlined,
                                    title: copy(
                                      ne: 'जोडिने अनुरोधको स्थिति',
                                      en: 'Check family link requests',
                                    ),
                                    onTap: () =>
                                        _open(MyClaimsScreen(api: widget.api)),
                                  ),
                                ],
                              ),
                            ] else
                              const SizedBox(height: 24),
                            _pages(context, personId),
                            RowsCard(
                              title: copy(ne: 'मेरो विवरण', en: 'My details'),
                              children: [
                                if (birthDateWords(context,
                                        bs: person['birthDateBs'],
                                        yearBs: person['birthYearBs'],
                                        ad: person['birthDateAd']) ??
                                    (selfBirth is Map &&
                                            selfBirth['value'] is String
                                        ? selfBirth['calendar'] == 'BS'
                                            ? birthDateWords(context,
                                                bs: selfBirth['value'])
                                            : birthDateWords(context,
                                                ad: selfBirth['value'])
                                        : null)
                                    case final born?)
                                  _detail(
                                    copy(ne: 'जन्म', en: 'Born'),
                                    born,
                                  ),
                                _detail(
                                  copy(ne: 'ठेगाना', en: 'Address'),
                                  person['currentAddress']?.toString(),
                                  add: copy(
                                      ne: 'ठेगाना थप्नुहोस्',
                                      en: 'Add your address'),
                                  onTap: () => _edit('currentAddress'),
                                ),
                                _detail(
                                  copy(ne: 'पेशा', en: 'Occupation'),
                                  person['occupation']?.toString(),
                                  add: copy(
                                      ne: 'पेशा थप्नुहोस्',
                                      en: 'Add your occupation'),
                                  onTap: () => _edit('occupation'),
                                ),
                                if (phone.isNotEmpty)
                                  _detail(
                                    copy(ne: 'फोन नम्बर', en: 'Phone number'),
                                    _showPhone ? phone : '••••••••',
                                    trailing: TextButton(
                                      onPressed: () {
                                        if (_current &&
                                            _api.authToken != null) {
                                          setState(
                                              () => _showPhone = !_showPhone);
                                        }
                                      },
                                      child: Text(_showPhone
                                          ? copy(ne: 'लुकाउनुहोस्', en: 'Hide')
                                          : copy(
                                              ne: 'देखाउनुहोस्', en: 'Show')),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  /// What is written about the member; an empty one says how to fill it in.
  Widget _detail(String title, String? value,
      {String? add, VoidCallback? onTap, Widget? trailing}) {
    final text = Theme.of(context).textTheme;
    final empty = value == null || value.isEmpty;
    return ListTile(
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      title: Text(title,
          style: text.bodySmall?.copyWith(color: context.colors.muted)),
      subtitle: Text(empty ? add ?? '' : value,
          style: empty
              ? text.bodyLarge?.copyWith(
                  color: context.colors.accent, fontWeight: FontWeight.w600)
              : text.bodyLarge),
      trailing: trailing ??
          (onTap == null
              ? null
              : AppIcon(AppGlyph.next, size: 20, color: context.colors.muted)),
      onTap: onTap,
    );
  }
}
