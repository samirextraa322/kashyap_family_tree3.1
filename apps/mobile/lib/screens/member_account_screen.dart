import '../widgets/family_places_view.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import '../localization/birth_date_words.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/when_code_waits.dart';
import '../widgets/elder_stories.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/page_header.dart';
import '../widgets/own_profile_avatar.dart';
import '../widgets/stale_notice.dart';
import 'profile_privacy_screen.dart';
import 'access_invite_screen.dart';
import 'family_book_screen.dart';
import 'my_claims_screen.dart';
import 'person_invitation_screen.dart';
import 'family_group_screen.dart';
import 'my_family_screen.dart';
import 'my_requests_screen.dart';
import 'help_screen.dart';
import 'settings_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../services/our_roots.dart';
import '../widgets/look/tiles.dart';
import 'my_photo_screen.dart';
import '../widgets/language_choice.dart';
import 'our_roots_screen.dart';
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

  /// The bell, when this is the Profile tab.
  final Widget? noticesAction;
  const MemberAccountScreen(
      {super.key,
      required this.api,
      this.onSignIn,
      this.onSignOut,
      this.onLanguageSelected,
      this.onEnablePush,
      this.onDisablePush,
      this.selectedPerson,
      this.noticesAction});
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
        _familiesOn = false;
        _staleAt = null;
        _showPhone = false;
        _loadFailed = false;
      });
    }
  }

  /// Starting families is on, so the family has a page of its own.
  bool _familiesOn = false;

  /// Goes up with every load, so the stories are read again too.
  int _stories = 0;

  /// The viewer's recorded line, for the card under their name.
  Vansha? _vansha;

  /// Extra words on the card: whatever goes wrong, they are simply left out.
  Future<void> _loadFamilyLine() async {
    final cache = widget.api.lastSeen;
    Object? raw;
    try {
      raw = await widget.api.requestJson(ourRootsPath);
      unawaited(cache.put(ourRootsPath, raw));
    } catch (error) {
      final status = failureStatus(error);
      if (status != 401 && status != 403 && status != 404) {
        raw = (await cache.get(ourRootsPath))?.value;
      }
    }
    if (!_current) return;
    Vansha? vansha;
    try {
      vansha = OurRoots.parse(raw).vansha;
    } catch (_) {
      vansha = null;
    }
    setState(() => _vansha = vansha);
  }

  /// Gotra and branch as recorded; a gotra nobody has confirmed is not said.
  String _familyLine(BuildContext context, String? personId) {
    final vansha = _vansha;
    if (vansha == null || vansha.personId != personId) return '';
    final gotra = vansha.gotraConfirmed ? vansha.gotra : null;
    return [
      if (gotra != null)
        context.launchText(ne: '$gotra गोत्र', en: '$gotra gotra'),
      if (vansha.branch(nepali: context.usesNepali) case final branch?) branch,
    ].join(' · ');
  }

  Future<void> _load() async {
    if (!_current || _api.authToken == null) return;
    unawaited(widget.api.capabilities().then((offered) {
      if (_current && offered.familiesStart != _familiesOn) {
        setState(() => _familiesOn = offered.familiesStart);
      }
    }));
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
          _stories++;
          _profile = profile;
          _staleAt = null;
          _loadFailed = false;
        });
        // Only someone in the tree has a line to say.
        if (profile['personId'] != null) unawaited(_loadFamilyLine());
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
        glyph: AppGlyph.family,
        title: copy(ne: 'मेरा नातेदार', en: 'My relatives'),
        onTap: () => _open(MyFamilyScreen(
            api: widget.api,
            canInvite: personId != null)),
      ),
      if (_familiesOn && personId != null) _familyGroupRow(context),
      FamilyPlacesView(api: widget.api, profile: true),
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
      LinkRow(
        icon: Icons.menu_book_outlined,
        title: copy(ne: 'हाम्रो वंश', en: 'Our roots'),
        onTap: () => _open(OurRootsScreen(api: widget.api)),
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

  Widget _buildHeader(BuildContext context, String title) {
    final canPop = Navigator.maybeOf(context)?.canPop() == true;
    return PageHeader(
        compact: widget.api.familyPlaces.several,
        leading: canPop ? const HeaderBack() : null,
        actions: [if (widget.noticesAction != null) widget.noticesAction!],
        child: PageTitle(title, showLogo: !canPop));
  }

  void _edit([String? field]) => _open(ProfilePrivacyScreen(
      apiService: widget.api, editDetails: true, focusField: field));

  /// The member's photo, name and the way to change what is written.
  Widget _photoCard(BuildContext context,
      {required String name, required String? personId}) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final photo = OwnProfileAvatar(
        api: widget.api,
        assetId: _profile!['avatarAssetId'] as String?,
        name: name,
        size: widget.api.familyPlaces.several ? 64 : 96);
    return SoftCard(
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(builder: (context, box) {
              // Large words and narrow phones: the photo over the name.
              final stacked = box.maxWidth /
                      MediaQuery.textScalerOf(context).scale(1) <
                  260;
              final align =
                  stacked ? TextAlign.center : TextAlign.start;
              final words = Column(
                  crossAxisAlignment: stacked
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                        name.isEmpty
                            ? copy(ne: 'मेरो खाता', en: 'My account')
                            : name,
                        textAlign: align,
                        style: theme.textTheme.titleLarge),
                    if (_familyLine(context, personId) case final line
                        when line.isNotEmpty)
                      Text(line,
                          key: const ValueKey('profile-family-line'),
                          textAlign: align,
                          style: theme.textTheme.bodySmall),
                    if (personId == null)
                      Text(
                          copy(
                              ne: 'वंशवृक्षमा जोडिन बाँकी',
                              en: 'Not in the family tree yet'),
                          textAlign: align,
                          style: theme.textTheme.bodySmall),
                    const SizedBox(height: 8),
                    OutlinedButton(
                        onPressed: _edit,
                        child: Text(
                            copy(ne: 'प्रोफाइल सम्पादन', en: 'Edit profile'),
                            textAlign: TextAlign.center)),
                  ]);
              return stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [photo, const SizedBox(height: 10), words])
                  : Row(children: [
                      photo,
                      const SizedBox(width: 16),
                      Expanded(child: words),
                    ]);
            })));
  }

  /// The big buttons. Each opens a page that exists.
  Widget _tiles(BuildContext context, String? personId) {
    final copy = context.launchText;
    return TileGrid(tiles: [
      (
        key: const ValueKey('profile-details'),
        glyph: AppGlyph.user,
        icon: null,
        label: copy(ne: 'मेरो विवरण', en: 'My details'),
        onTap: _edit
      ),
      (
        key: const ValueKey('profile-family'),
        glyph: AppGlyph.family,
        icon: null,
        label: copy(ne: 'मेरा नातेदार', en: 'My relatives'),
        onTap: () => _open(
            MyFamilyScreen(api: widget.api, canInvite: personId != null))
      ),
      (
        key: const ValueKey('profile-requests'),
        glyph: AppGlyph.requests,
        icon: null,
        label: copy(ne: 'मेरा अनुरोधहरू', en: 'My requests'),
        onTap: () => _open(MyRequestsScreen(
            api: widget.api, selectedPerson: widget.selectedPerson))
      ),
      (
        key: const Key('profile-change-photo'),
        glyph: AppGlyph.camera,
        icon: null,
        label: copy(ne: 'मेरो फोटो', en: 'My photo'),
        onTap: () => _open(MyPhotoScreen(
            api: widget.api,
            initialAsset: _profile?['avatarAssetId'] as String?))
      ),
      (
        key: const ValueKey('profile-privacy'),
        glyph: AppGlyph.shield,
        icon: null,
        label: copy(ne: 'गोपनीयता', en: 'Privacy'),
        onTap: () => _open(ProfilePrivacyScreen(apiService: widget.api))
      ),
      (
        key: const ValueKey('profile-settings'),
        glyph: AppGlyph.settings,
        icon: null,
        label: copy(ne: 'सेटिङ', en: 'Settings'),
        onTap: () => _open(SettingsScreen(
              api: widget.api,
              onLanguageSelected: widget.onLanguageSelected,
              onEnablePush: widget.onEnablePush,
              onDisablePush: widget.onDisablePush,
              onSignOut: widget.onSignOut,
            ))
      ),
    ]);
  }

  /// Under the big buttons: the roots, by their village, and help.
  Widget _rows(BuildContext context, String? personId) {
    final copy = context.launchText;
    return RowsCard(children: [
      if (_familiesOn && personId != null) _familyGroupRow(context),
      if (!widget.api.familyPlaces.several) FamilyPlacesView(api: widget.api, profile: true),
      LinkRow(
        leading: ClipOval(
            child: Image.asset('assets/heritage/village.webp',
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                alignment: const Alignment(.6, 0),
                cacheHeight:
                    (44 * MediaQuery.devicePixelRatioOf(context)).round())),
        title: copy(ne: 'हाम्रो वंश', en: 'Our roots'),
        onTap: () => _open(OurRootsScreen(api: widget.api)),
      ),
      if (personId != null && defaultTargetPlatform == TargetPlatform.android)
        LinkRow(
          key: const ValueKey('profile-family-book'),
          icon: Icons.menu_book_outlined,
          title: copy(ne: 'वंशावली पुस्तक', en: 'Family book'),
          onTap: () => _open(FamilyBookScreen(
            apiService: widget.api,
            focusId: personId,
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

  /// The family as a group: its name, place, connected families and admins.
  Widget _familyGroupRow(BuildContext context) => LinkRow(
        key: const ValueKey('profile-family-group'),
        glyph: AppGlyph.gather,
        title: context.launchText(
          ne: 'मेरो परिवार',
          en: 'My family',
        ),
        subtitle: context.launchText(
          ne: 'नाम, व्यवस्थापक, जोडिएका परिवार',
          en: 'Name, admins, connected families',
        ),
        onTap: () => _open(FamilyGroupScreen(api: widget.api)),
      );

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
        body: StatusShade(
          child: SingleChildScrollView(
            padding: pageInsets(context, EdgeInsets.zero),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
              _buildHeader(context, headerTitle),
              Padding(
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
                  )),
              ]),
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
    final header = _buildHeader(context, headerTitle);
    // The picture runs to the edges of the screen; the rows keep their margin.
    Widget inset(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20), child: child);
    return Scaffold(
      body: StatusShade(
          child: _loadFailed
                  // Settings and signing out never wait for the profile.
                  ? ListView(
                      padding: pageInsets(
                          context, const EdgeInsets.only(bottom: 32)),
                      children: [
                        header,
                        const SizedBox(height: 24),
                        ...[
                        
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
                        ].map(inset),
                      ],
                    )
                  : _profile == null
                      ? Column(children: [
                          header,
                          const Expanded(child: LoadingPerson()),
                        ])
                      : ListView(
                          padding: pageInsets(
                              context, const EdgeInsets.only(bottom: 32)),
                          children: [
                            header,
                            ...[
                            
                            if (_staleAt != null)
                              StaleNotice(
                                retryKey: 'member-account',
                                savedAt: _staleAt!,
                                onRetry: _load,
                              ),
                            _photoCard(context,
                                name: name, personId: personId),
                            const SizedBox(height: 12),
                            if (widget.api.familyPlaces.several) ...[
                              FamilyPlacesView(api: widget.api, profile: true),
                              const SizedBox(height: 16),
                            ],
                            _tiles(context, personId),
                            if (personId != null) ...[
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: () => _open(
                                    AccessInviteScreen(api: widget.api)),
                                child: Text(
                                    copy(
                                        ne: 'परिवार निम्त्याउनुहोस्',
                                        en: 'Invite family'),
                                    textAlign: TextAlign.center),
                              ),
                            ],
                            if (personId == null) ...[
                              const SizedBox(height: 24),
                              RowsCard(
                                title: copy(
                                  ne: 'परिवारसँग जोडिनुहोस्',
                                  en: 'Connect with your family',
                                ),
                                children: [
                                  WhenCodeWaits(
                                      api: widget.api,
                                      child: LinkRow(
                                        icon: Icons.link,
                                        title: copy(
                                          ne: 'व्यवस्थापकको कोड प्रयोग गर्नुहोस्',
                                          en: 'Use the admin’s code',
                                        ),
                                        onTap: () => _open(
                                            PersonInvitationScreen(
                                                api: widget.api)),
                                      )),
                                  LinkRow(
                                    icon: Icons.assignment_ind_outlined,
                                    title: copy(
                                      ne: 'मेरो अनुरोध हेर्नुहोस्',
                                      en: 'Check my request',
                                    ),
                                    onTap: () =>
                                        _open(MyClaimsScreen(api: widget.api)),
                                  ),
                                ],
                              ),
                            ] else
                              const SizedBox(height: 24),
                            _rows(context, personId),
                            if (personId != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 24),
                                child: PersonStoriesSection(
                                    key: ValueKey('my-stories-$_stories'),
                                    api: widget.api,
                                    personId: personId,
                                    own: true),
                              ),
                            RowsCard(
                              title: copy(ne: 'मेरो बारेमा', en: 'About me'),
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
                            ].map(inset),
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
