import 'nepali_calendar_screen.dart';
import '../widgets/heritage.dart';
import 'home_dashboard.dart';
import 'member_account_screen.dart';
import 'sign_in_screen.dart';
import '../localization/my_claim_labels.dart';
import 'my_claims_screen.dart';
import 'package:flutter/material.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'person_detail_screen.dart';
import 'read_only_tree_screen.dart';
import 'claim_profile_screen.dart';
import 'change_request_screen.dart';
import 'calendar_events_screen.dart';
import 'profile_privacy_screen.dart';
import 'community_screen.dart';
import 'cultural_content_screen.dart';
import 'chat_screen.dart';
import 'household_map_screen.dart';
import 'notification_inbox_screen.dart';
import 'official_notices_screen.dart';
import 'follow_manager_screen.dart';
import 'authenticator_screen.dart';
import 'person_invitation_screen.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../widgets/language_menu.dart';

class PersonSearchScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final VoidCallback? onSignIn;
  final Future<void> Function()? onSignOut;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  final bool findFamilyOnOpen;
  final bool canFindFamily;
  final ValueChanged<Locale>? onLanguageSelected;

  const PersonSearchScreen(
      {super.key,
      required this.apiService,
      this.onSignIn,
      this.onSignOut,
      this.onEnablePush,
      this.findFamilyOnOpen = false,
      this.canFindFamily = false,
      this.onLanguageSelected,
      this.onDisablePush});

  @override
  State<PersonSearchScreen> createState() => _PersonSearchScreenState();
}

class _PersonSearchScreenState extends State<PersonSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<PersonSummary> _results = [];
  List<PersonSummary> _directory = [];
  PersonSummary? _selectedPerson;
  bool _isLoading = false;
  String? _error;
  int _searchVersion = 0;
  int _tab = 0;
  String? _treeId;
  bool _familyLinkConfirmed = false;
  String? _myPersonId;
  int _myPersonSession = -1;
  bool _loadingMyPersonId = false;

  String? get _currentMyPersonId =>
      _myPersonSession == widget.apiService.pushSessionGeneration
          ? _myPersonId
          : null;

  Future<void> _loadMyPersonIdForTree() async {
    final session = widget.apiService.pushSessionGeneration;
    if (_loadingMyPersonId || widget.apiService.authToken == null) return;
    _loadingMyPersonId = true;
    try {
      final profile = await widget.apiService.getMyProfile();
      if (!mounted || widget.apiService.pushSessionGeneration != session) {
        return;
      }
      final raw = profile['personId'];
      final id = raw is String && raw.isNotEmpty ? raw : null;
      setState(() {
        _myPersonSession = session;
        _myPersonId = id;
        if (_tab == 1 && !_canFindFamily && _treeId == null && id != null) {
          _treeId = id;
        }
      });
    } catch (_) {
      // Fall back to person chooser on the Tree tab.
    } finally {
      _loadingMyPersonId = false;
    }
  }

  bool get _canFindFamily =>
      widget.canFindFamily &&
      !_familyLinkConfirmed &&
      widget.apiService.authToken != null;

  @override
  void initState() {
    super.initState();
    if (widget.findFamilyOnOpen) {
      _tab = 1;
    }
    if (!widget.findFamilyOnOpen) _performSearch('');
  }

  Future<void> _performSearch(String query) async {
    final version = ++_searchVersion;
    final session = widget.apiService.pushSessionGeneration;
    final normalized = query.trim();
    if (_tab == 1 && _canFindFamily && normalized.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = null;
        _results = [];
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final items = await widget.apiService.searchPersons(query: normalized);
      if (!mounted ||
          version != _searchVersion ||
          session != widget.apiService.pushSessionGeneration) {
        return;
      }
      setState(() {
        _results = items;
        if (normalized.isEmpty) _directory = items;
        if (!_results.any((p) => p.id == _selectedPerson?.id)) {
          _selectedPerson = null;
        }
      });
    } catch (_) {
      if (!mounted ||
          version != _searchVersion ||
          session != widget.apiService.pushSessionGeneration) {
        return;
      }
      setState(() {
        _error = 'search';
      });
    } finally {
      if (mounted &&
          version == _searchVersion &&
          session == widget.apiService.pushSessionGeneration) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final selectPersonFirst = copy(
      ne: 'कृपया पहिले व्यक्ति चयन गर्नुहोस्',
      en: 'Please select a person first',
    );
    return Scaffold(
      appBar: _tab == 0 || (_tab == 1 && _treeId == null)
          ? AppBar(
              centerTitle: false,
              title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(copy(ne: 'नेपाली वंशावली', en: 'Nepali Bansawali'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.editorial
                            .copyWith(color: AppTheme.saffron, fontSize: 19)),
                  ]),
              actions: [
                if (_tab == 0)
                  IconButton(
                    tooltip: copy(ne: 'पात्रो', en: 'Calendar'),
                    icon: const Icon(Icons.calendar_month_outlined),
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                NepaliCalendarScreen(api: widget.apiService))),
                  ),
                if (widget.apiService.authToken != null)
                  IconButton(
                      tooltip: copy(ne: 'सूचनाहरू', en: 'Notifications'),
                      icon: const Icon(Icons.notifications_none),
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => NotificationInboxScreen(
                                  apiService: widget.apiService,
                                  onEnablePush: widget.onEnablePush,
                                  onDisablePush: widget.onDisablePush)))),
                if (widget.apiService.authToken != null)
                  IconButton(
                      tooltip: copy(
                          ne: 'सुरक्षा प्रमाणीकरण',
                          en: 'Security verification'),
                      icon: const Icon(Icons.security_outlined),
                      onPressed: () {
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => AuthenticatorScreen(
                                apiService: widget.apiService,
                                enrollmentRequested: true,
                                manageCredentials: true,
                                child: () => Scaffold(
                                    appBar: AppBar(
                                        title: Text(copy(
                                            ne: 'सुरक्षा प्रमाणीकरण',
                                            en: 'Security verification'))),
                                    body: Padding(
                                        padding: const EdgeInsets.all(20),
                                        child: Text(copy(
                                            ne: 'सुरक्षा प्रमाणीकरण पूरा भयो वा तपाईंको खाताका लागि आवश्यक छैन।',
                                            en: 'Security verification is complete or is not required for your current account.')))))));
                      }),
                if (widget.apiService.authToken == null &&
                    widget.onSignIn != null)
                  IconButton(
                      tooltip: copy(ne: 'साइन इन', en: 'Sign in'),
                      onPressed: widget.onSignIn,
                      icon: const Icon(Icons.login)),
                if (widget.apiService.authToken != null &&
                    widget.onSignOut != null)
                  IconButton(
                      tooltip: copy(ne: 'साइन आउट', en: 'Sign out'),
                      icon: const Icon(Icons.logout),
                      onPressed: () async {
                        final logoutError = copy(
                          ne: 'स्थानीय सत्र हटाइयो; सर्भरबाट साइन आउट पुष्टि हुन सकेन।',
                          en: 'Local session cleared; server logout could not be confirmed.',
                        );
                        try {
                          await widget.onSignOut!();
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(logoutError)));
                          }
                        }
                      }),
              ],
            )
          : null,
      bottomNavigationBar: HeritageNavigation(
          selected: _tab,
          onSelect: (index) {
            setState(() {
              if (_tab == 1 && _canFindFamily && index == 0) {
                _searchController.clear();
                ++_searchVersion;
                _isLoading = false;
                _error = null;
              }
              _tab = index;
              if (index == 1) {
                final selfId = _currentMyPersonId;
                _treeId = _canFindFamily
                    ? null
                    : (selfId ?? _selectedPerson?.id);
              }
            });
            if (index == 1 &&
                !_canFindFamily &&
                _treeId == null &&
                widget.apiService.authToken != null) {
              _loadMyPersonIdForTree();
            }
            if (index == 0 &&
                _directory.isEmpty &&
                _searchController.text.isEmpty) {
              _performSearch('');
            }
          }),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            DrawerHeader(
              decoration: const BoxDecoration(color: AppTheme.warmCream),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    copy(ne: 'नेपाली वंशावली', en: 'Nepali Bansawali'),
                    style: const TextStyle(
                        color: AppTheme.heritageBrown,
                        fontSize: 18,
                        fontFamily: 'PlayfairDisplay',
                        fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(copy(ne: 'नेभिगेसन मेनु', en: 'Navigation Menu'),
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 12)),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.search, color: AppTheme.saffron),
              title: Text(copy(ne: 'व्यक्ति खोजी', en: 'Person Search')),
              onTap: () => Navigator.pop(context),
            ),
            if (_canFindFamily)
              ListTile(
                leading: const Icon(Icons.link),
                title: Text(copy(
                    ne: 'परिवार खोज्नुहोस्', en: 'Find my family')),
                onTap: () {
                  Navigator.pop(context);
                  _openFamilyDiscovery();
                },
              ),
            if (widget.onLanguageSelected != null)
              ListTile(
                leading: const Icon(Icons.language),
                title: Text(copy(ne: 'भाषा', en: 'Language')),
                trailing: LanguageMenu(onSelected: widget.onLanguageSelected!),
              ),
            ListTile(
              leading:
                  const Icon(Icons.account_tree, color: AppTheme.heritageBrown),
              title: Text(copy(ne: 'वंशावली रुख', en: 'Family Tree')),
              onTap: () {
                final targetId = _selectedPerson?.id;
                if (targetId == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(selectPersonFirst)),
                  );
                  return;
                }
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReadOnlyTreeScreen(
                        rootPersonId: targetId, apiService: widget.apiService),
                  ),
                );
              },
            ),
            if (widget.apiService.authToken != null)
              ListTile(
                  leading: const Icon(Icons.assignment_ind),
                  title: Text(myClaimLabels(nepali: usesNepali)['title']!),
                  onTap: () {
                    if (widget.apiService.authToken == null) return;
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                MyClaimsScreen(api: widget.apiService)));
                  }),
            ListTile(
              leading: const Icon(Icons.verified_user, color: Colors.blue),
              title: Text(copy(ne: 'दाबी प्रमाणीकरण', en: 'Profile Claims')),
              onTap: () {
                final targetPerson = _selectedPerson;
                if (targetPerson == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(selectPersonFirst)),
                  );
                  return;
                }
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ClaimProfileScreen(
                      personId: targetPerson.id,
                      personName: targetPerson.displayName(context.usesNepali),
                      apiService: widget.apiService,
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_document, color: Colors.amber),
              title: Text(copy(ne: 'संशोधन अनुरोध', en: 'Change Requests')),
              onTap: () {
                final targetPerson = _selectedPerson;
                if (targetPerson == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(selectPersonFirst)),
                  );
                  return;
                }
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ChangeRequestScreen(
                      personId: targetPerson.id,
                      personName: targetPerson.displayName(context.usesNepali),
                      apiService: widget.apiService,
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.forum),
              title: Text(copy(ne: 'समुदाय', en: 'Community')),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            CommunityScreen(apiService: widget.apiService)));
              },
            ),
            if (widget.apiService.authToken != null)
              ListTile(
                  leading: const Icon(Icons.menu_book),
                  title: Text(copy(ne: 'संस्कृति', en: 'Culture')),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => CulturalContentScreen(
                                apiService: widget.apiService)));
                  }),
            ListTile(
                leading: const Icon(Icons.map),
                title: Text(copy(ne: 'परिवारको स्थान', en: 'Localities')),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => HouseholdMapScreen(
                              apiService: widget.apiService)));
                }),
            if (widget.apiService.chatAccountId != null)
              ListTile(
                  leading: const Icon(Icons.email),
                  title: Text(copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email')),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (screenContext) => SignInScreen(
                                apiService: widget.apiService,
                                linkEmail: true,
                                onSignedIn: () {
                                  Navigator.pop(screenContext);
                                },
                                onBrowsePublic: () {})));
                  }),
            ListTile(
                leading: const Icon(Icons.chat),
                title: Text(copy(ne: 'सन्देश', en: 'Messages')),
                onTap: () {
                  Navigator.pop(context);
                  _openMessages();
                }),
            if (widget.apiService.authToken != null)
              ListTile(
                  leading: const Icon(Icons.notifications),
                  title: Text(copy(ne: 'सूचनाहरू', en: 'Notifications')),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => NotificationInboxScreen(
                                apiService: widget.apiService,
                                onEnablePush: widget.onEnablePush,
                                onDisablePush: widget.onDisablePush)));
                  }),
            if (widget.apiService.authToken != null)
              ListTile(
                  leading: const Icon(Icons.person_add_alt_1),
                  title: Text(copy(ne: 'अनुसरण', en: 'Following')),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => FollowManagerScreen(
                                apiService: widget.apiService)));
                  }),
            if (widget.apiService.authToken != null)
              ListTile(
                  leading: const Icon(Icons.campaign),
                  title: Text(copy(
                      ne: 'प्रशासनिक सूचनाहरू', en: 'Official notices')),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => OfficialNoticesScreen(
                                apiService: widget.apiService)));
                  }),
            ListTile(
              leading:
                  const Icon(Icons.calendar_month, color: Colors.deepOrange),
              title: Text(copy(ne: 'पात्रो तथा कार्यक्रम', en: 'Calendar')),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        CalendarEventsScreen(apiService: widget.apiService),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.security, color: Colors.purple),
              title: Text(copy(
                  ne: 'प्रोफाइल तथा गोपनीयता', en: 'Profile Privacy')),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        ProfilePrivacyScreen(apiService: widget.apiService),
                  ),
                );
              },
            ),
          ],
        ),
      ),
      body: _tabBody(),
    );
  }

  void _openPerson(PersonSummary person) {
    setState(() => _selectedPerson = person);
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => PersonDetailScreen(
                personId: person.id,
                apiService: widget.apiService,
                viewerPersonId: _currentMyPersonId)));
  }

  void _openTree(String? personId) {
    final id = personId ?? _selectedPerson?.id;
    if (id == null) {
      setState(() {
        _tab = 1;
        _treeId = null;
      });
    } else {
      Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => ReadOnlyTreeScreen(
                  rootPersonId: id, apiService: widget.apiService)));
    }
  }

  void _openCalendar() {
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                CalendarEventsScreen(apiService: widget.apiService)));
  }

  void _openFamilyDiscovery() {
    setState(() {
      _tab = 1;
      _treeId = null;
    });
    if (_searchController.text.trim().isEmpty) _performSearch('');
  }

  void _claimExistingRecord(PersonSummary person) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ClaimProfileScreen(
        personId: person.id,
        personName: person.displayName(context.usesNepali),
        apiService: widget.apiService,
      ),
    ));
  }

  void _openVerification() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MyClaimsScreen(api: widget.apiService),
    ));
  }

  void _openMessages() => setState(() => _tab = 2);

  Future<void> _acceptFamilyInvitation() async {
    final session = widget.apiService.pushSessionGeneration;
    final linked = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PersonInvitationScreen(
          api: widget.apiService,
          onLinked: () {
            if (mounted && widget.apiService.pushSessionGeneration == session) {
              setState(() => _familyLinkConfirmed = true);
            }
          }),
    ));
    if (linked == true &&
        mounted &&
        widget.apiService.pushSessionGeneration == session) {
      setState(() => _tab = 4);
    }
  }

  Widget _tabBody() {
    if (_tab == 2) {
      return ChatScreen(
          // A new sign-in gets a fresh inbox instead of the previous session's state.
          key: ValueKey(
              'messages-tab-${widget.apiService.pushSessionGeneration}'),
          apiService: widget.apiService,
          onFindFamily: _canFindFamily ? _openFamilyDiscovery : null,
          onSignIn: widget.onSignIn);
    }
    if (_tab == 3) {
      return CommunityScreen(
        apiService: widget.apiService,
        onFindFamily: _canFindFamily ? _openFamilyDiscovery : null,
        onSignIn: widget.onSignIn,
      );
    }
    if (_tab == 4) {
      return MemberAccountScreen(
          api: widget.apiService,
          onSignIn: widget.onSignIn,
          onSignOut: widget.onSignOut,
          onLanguageSelected: widget.onLanguageSelected);
    }
    if (_tab == 1 && _treeId != null) {
      return ReadOnlyTreeScreen(
          rootPersonId: _treeId!, apiService: widget.apiService);
    }
    final discovery = _tab == 1 && _canFindFamily;
    final hasQuery = _searchController.text.trim().isNotEmpty;
    final searching = hasQuery || (_tab == 1 && !discovery);
    return ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        children: [
          if (discovery) ...[
            HeritageHeading(
              context.launchText(ne: 'परिवार खोज्नुहोस्', en: 'Find my family'),
              icon: Icons.account_tree_outlined,
              subtitle: context.launchText(
                ne: 'आफ्नो वा चिनेको आफन्तको नामबाट खोज सुरु गर्नुहोस्। शाखा र पुस्ता जाँचेर मात्र आफ्नो अभिलेखको समीक्षा माग्नुहोस्।',
                en: 'Search for yourself or a relative. Compare branch and generation before requesting review of your own record.',
              ),
            ),
            OutlinedButton.icon(
              key: const Key('family-search-invitation'),
              onPressed: _acceptFamilyInvitation,
              icon: const Icon(Icons.link),
              label: Text(context.launchText(
                  ne: 'निमन्त्रणा कोड प्रयोग गर्नुहोस्',
                  en: 'Use invitation code')),
            ),
            TextButton(
              onPressed: _openVerification,
              child: Text(context.launchText(
                  ne: 'समीक्षा स्थिति हेर्नुहोस्', en: 'Check review status')),
            ),
            const SizedBox(height: 8),
          ],
          if (_tab == 1 && !_canFindFamily)
            HeritageHeading(
                context.launchText(
                    ne: 'आफ्नो वंशावली रुख हेर्नुहोस्',
                    en: 'Explore your family tree'),
                subtitle: context.launchText(
                    ne: 'रुख सुरु गर्न व्यक्ति छान्नुहोस्।',
                    en: 'Choose a person to start.'),
                icon: Icons.account_tree_outlined),
          TextField(
              key: const Key('family-search-query'),
              controller: _searchController,
              onChanged: _performSearch,
              decoration: InputDecoration(
                  hintText: context.launchText(
                      ne: 'परिवारका सदस्य खोज्नुहोस्…',
                      en: 'Search family members…'),
                  prefixIcon: const Icon(Icons.search, size: 21),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: context.launchText(
                              ne: 'खोज मेट्नुहोस्', en: 'Clear search'),
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () {
                            _searchController.clear();
                            _performSearch('');
                          }))),
          const SizedBox(height: 18),
          if (discovery && !hasQuery)
            HeritageEmpty(
                icon: Icons.person_search_outlined,
                message: context.launchText(
                    ne: 'नेपाली वा अङ्ग्रेजीमा नाम लेख्नुहोस्।',
                    en: 'Enter a name in Nepali or English.')),
          if (searching && _isLoading)
            Semantics(
                liveRegion: true,
                label: context.launchText(
                    ne: 'खोज हुँदैछ', en: 'Searching family records'),
                child: const LinearProgressIndicator()),
          if (_error != null)
            HeritageEmpty(
                icon: Icons.cloud_off_outlined,
                message: context.launchText(
                    ne: 'खोज अहिले उपलब्ध छैन।',
                    en: 'Search is temporarily unavailable.'),
                action: TextButton(
                    onPressed: () => _performSearch(_searchController.text),
                    child: Text(context.launchText(
                        ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry search')))),
          if (searching && !_isLoading && _error == null) ...[
            if (_results.isEmpty)
              HeritageEmpty(
                  icon: Icons.person_search_outlined,
                  message: context.launchText(
                      ne: 'मिल्दो नाम भेटिएन। अर्को हिज्जे वा आफन्तको नाम प्रयोग गर्नुहोस्।',
                      en: 'No matching records. Try another spelling or a relative’s name.'),
                  action: discovery
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                              context.launchText(
                                ne: 'अझै भेटिएन भने परिवारका समीक्षकसँग पुरानो अभिलेख जाँच्न अनुरोध गर्नुहोस्। यसले दोहोरो अभिलेख बन्नबाट जोगाउँछ।',
                                en: 'Still unsure? Ask a family reviewer to check the existing records. This helps avoid duplicates.',
                              ),
                              textAlign: TextAlign.center),
                        )
                      : null),
            ..._results.map((person) => Card(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          selected: _selectedPerson?.id == person.id,
                          onTap: () {
                            if (_tab == 1 && !discovery) {
                              setState(() {
                                _selectedPerson = person;
                                _treeId = person.id;
                              });
                            } else {
                              _openPerson(person);
                            }
                          },
                          leading: HeritageAvatar(
                              name: person.displayName(usesNepali),
                              deceased:
                                  person.livingStatus == LivingStatus.deceased),
                          title: Text(person.displayName(usesNepali),
                              style: Theme.of(context).textTheme.titleMedium),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (person.secondaryName(usesNepali)
                                  case final other?)
                                Text(other,
                                    style:
                                        Theme.of(context).textTheme.bodySmall),
                              if ([
                                    if (person.branchName?.isNotEmpty == true)
                                      person.branchName!,
                                    if (person.generation case final generation?)
                                      copy(
                                          ne: 'पुस्ता ${context.bsNumber(generation)}',
                                          en: 'Generation $generation'),
                                    if (person.livingStatus ==
                                        LivingStatus.deceased)
                                      copy(ne: 'दिवंगत', en: 'Deceased'),
                                  ]
                                  case final meta when meta.isNotEmpty)
                                Text(meta.join(' · '),
                                    style:
                                        Theme.of(context).textTheme.bodySmall),
                            ],
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                        ),
                        if (discovery &&
                            person.livingStatus == LivingStatus.living &&
                            !person.isClaimed &&
                            !person.isArchived &&
                            !person.isMinorProtected)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                            child: OutlinedButton.icon(
                              onPressed: () => _claimExistingRecord(person),
                              icon: const Icon(Icons.assignment_ind_outlined),
                              label: Text(context.launchText(
                                  ne: 'यो मेरो अभिलेख हो',
                                  en: 'This is my record')),
                            ),
                          ),
                      ]),
                )),
          ],
          if (_tab == 0 && !searching)
            HomeDashboard(
                key: const ValueKey('home-dashboard'),
                api: widget.apiService,
                directory: _directory,
                onPerson: _openPerson,
                onTree: _openTree,
                onCalendar: _openCalendar,
                onProfile: () => setState(() => _tab = 4),
                onSignIn: widget.onSignIn,
                onFindFamily: _canFindFamily ? _openFamilyDiscovery : null,
                onViewVerification: _openVerification,
                onMyPersonId: (id) {
                  _myPersonSession = widget.apiService.pushSessionGeneration;
                  _myPersonId = id;
                },
                onNotices: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => OfficialNoticesScreen(
                            apiService: widget.apiService))),
                onCulture: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => CulturalContentScreen(
                            apiService: widget.apiService))),
                onMessages: _openMessages),
        ]);
  }
}
