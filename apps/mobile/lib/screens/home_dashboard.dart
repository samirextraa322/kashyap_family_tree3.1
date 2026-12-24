import 'package:flutter/material.dart';
import '../config/app_layout.dart';
import '../models/person.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/close_family.dart';
import '../services/bs_calendar.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_date_tile.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/person_avatar.dart';
import '../widgets/stale_notice.dart';
import '../services/friendly_error.dart';
import 'calendar_event_detail_screen.dart';
import 'calendar_events_screen.dart';
import 'home_cards.dart';
import 'link_requests_screen.dart';
import 'profile_privacy_screen.dart';

class HomeDashboard extends StatefulWidget {
  final GenealogyApiService api;
  final List<PersonSummary> directory;
  final ValueChanged<PersonSummary> onPerson;
  final ValueChanged<String?> onTree;
  final VoidCallback onCalendar, onNotices, onCulture, onProfile;
  final VoidCallback? onSignIn, onFindFamily, onViewVerification, onEvents;
  final ValueChanged<String?>? onMyPersonId;

  /// The search box, placed where [HomeSection.search] is configured.
  final Widget? searchField;

  /// While a search is showing results, only the search box stays visible.
  final bool searching;

  /// The buttons beside the greeting, at the top of the page.
  final Widget? headerLeading;
  final List<Widget>? headerActions;

  /// Clock override for tests.
  final DateTime Function()? now;
  const HomeDashboard(
      {super.key,
      required this.api,
      required this.directory,
      required this.onPerson,
      required this.onTree,
      required this.onCalendar,
      required this.onNotices,
      required this.onCulture,
      required this.onProfile,
      this.onSignIn,
      this.onFindFamily,
      this.onViewVerification,
      this.onMyPersonId,
      this.onEvents,
      this.searchField,
      this.searching = false,
      this.headerLeading,
      this.headerActions,
      this.now});
  @override
  State<HomeDashboard> createState() => _HomeDashboardState();
}

class _HomeDashboardState extends State<HomeDashboard>
    with WidgetsBindingObserver {
  late final int _session;
  Map<String, dynamic>? _profile;
  FamilyDatesLoadResult? _dates;
  List<dynamic>? _notices;
  List<PersonSummary> _family = [];
  bool _profileFailed = false, _noticesFailed = false;
  bool _hasCulture = false;
  /// When the profile and the dates on screen came from the server.
  DateTime? _profileAt, _datesAt;
  bool _profileStale = false, _datesStale = false;
  bool _wishing = false;
  bool _familyLoaded = false;
  int _datesRequest = 0;
  bool _checkingFamily = false;
  String? _claimStatus;
  static const _openClaims = {
    'PENDING_TIER1',
    'PENDING_TIER2',
    'RESUBMITTED',
    'ESCALATED',
    'CORRECTION_REQUESTED',
    'DISPUTED',
  };
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    if (widget.api.authToken != null) {
      _loadProfile();
      _loadDates();
      _loadNotices();
      _loadCulture();
    }
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _profile = null;
        _dates = null;
        _notices = null;
        _hasCulture = false;
        _family = [];
        _familyLoaded = false;
        _claimStatus = null;
        _profileStale = false;
        _datesStale = false;
      });
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // "Today" may have changed while the app was away.
    if (state == AppLifecycleState.resumed &&
        _current &&
        widget.api.authToken != null) {
      _loadDates();
    }
  }

  /// Draws the last-seen profile and close family while the server answers.
  Future<void> _showSavedProfile() async {
    final saved = await widget.api.lastSeen.get('/profile/me');
    if (!_current || saved == null || _profile != null) return;
    final profile = Map<String, dynamic>.from(saved.value as Map);
    final id = profile['personId'];
    final linked = id is String && id.isNotEmpty;
    final family = linked ? await _savedFamily(id) : null;
    if (!_current || _profile != null) return;
    setState(() {
      _profile = profile;
      _profileAt = saved.at;
      if (family != null) {
        _family = family;
        _familyLoaded = true;
      }
    });
    widget.onMyPersonId?.call(linked ? id : null);
  }

  Future<List<PersonSummary>?> _savedFamily(String id) async {
    final saved = await widget.api.lastSeen.get('/genealogy/people/$id');
    if (saved == null) return null;
    return closeFamilyOf(PersonDetail.fromJson(
        Map<String, dynamic>.from(saved.value as Map)));
  }

  Future<void> _loadProfile() async {
    if (!_current || _checkingFamily) return;
    setState(() {
      _checkingFamily = true;
      _profileFailed = false;
    });
    try {
      // Ask at once; the copy is drawn while the answer travels.
      final asked = widget.api.getMyProfile()..ignore();
      if (_profile == null) await _showSavedProfile();
      final profile = await asked;
      if (!_current) return;
      setState(() => _profile = profile);
      final id = profile['personId'];
      widget.onMyPersonId?.call(id is String && id.isNotEmpty ? id : null);
      if (id is String && id.isNotEmpty) {
        setState(() => _claimStatus = null);
        final family = await loadCloseFamily(widget.api, id);
        if (!_current) return;
        setState(() {
          _family = family;
          _familyLoaded = true;
          _profileAt = DateTime.now();
          _profileStale = false;
        });
      } else {
        setState(() {
          _profileAt = DateTime.now();
          _profileStale = false;
        });
        setState(() => _family = []);
        final response = await widget.api.requestJson('/claims/mine?paged=true',
            boundAccountId: widget.api.chatAccountId);
        if (!_current) return;
        if (response is! Map || response['items'] is! List) {
          throw const FormatException('Family review status unavailable');
        }
        final statuses = (response['items'] as List)
            .whereType<Map>()
            .map((claim) => claim['status'])
            .whereType<String>();
        final active = statuses.where(_openClaims.contains);
        setState(() => _claimStatus = active.firstOrNull);
      }
    } catch (error) {
      final saved = await widget.api.lastSeen.get('/profile/me');
      if (!_current) return;
      final refused = const {403, 404}.contains(failureStatus(error));
      final id = _profile?['personId'];
      // A relative the server no longer shows has left the copy already.
      final family = id is String && saved != null
          ? await _savedFamily(id)
          : null;
      if (!_current) return;
      setState(() {
        if (refused) {
          _profile = null;
          _family = [];
          _familyLoaded = false;
        } else if (saved != null) {
          _family = family ?? (_familyLoaded ? <PersonSummary>[] : _family);
        }
        _profileStale = !refused && saved != null && _profile != null;
        _profileFailed = !_profileStale;
      });
    } finally {
      if (_current) setState(() => _checkingFamily = false);
    }
  }

  Future<void> _refreshDashboard() async {
    if (!_current || _checkingFamily) return;
    setState(() => _noticesFailed = false);
    await Future.wait(
        [_loadProfile(), _loadDates(), _loadNotices(), _loadCulture()]);
  }

  Future<void> _loadDates() async {
    final request = ++_datesRequest;
    bool latest() => _current && request == _datesRequest;
    final asked =
        loadUpcomingFamilyDates(widget.api, now: widget.now?.call());
    if (_dates == null) {
      final saved =
          await loadSavedFamilyDates(widget.api, now: widget.now?.call());
      if (!latest()) return;
      if (saved != null) {
        setState(() {
          _dates = saved.result;
          _datesAt = saved.at;
        });
      }
    }
    final result = await asked;
    if (!latest()) return;
    final kept = result.eventsFailed
        ? await loadSavedFamilyDates(widget.api, now: widget.now?.call())
        : null;
    if (!latest()) return;
    setState(() {
      _dates = kept?.result ?? result;
      _datesAt = kept?.at ?? DateTime.now();
      _datesStale = kept != null;
    });
  }

  /// The older of the two copies still on screen.
  DateTime? get _staleAt {
    final times = [
      if (_profileStale) _profileAt,
      if (_datesStale) _datesAt,
    ].whereType<DateTime>().toList()
      ..sort();
    return times.firstOrNull;
  }

  Future<void> _loadCulture() async {
    final has = await widget.api.hasCultureStories();
    if (_current && has != _hasCulture) setState(() => _hasCulture = has);
  }

  Future<void> _loadNotices() async {
    try {
      final notices = await widget.api.requestJson('/notifications/broadcasts');
      if (notices is! List) throw const FormatException();
      if (_current) setState(() => _notices = notices.take(1).toList());
    } catch (_) {
      if (_current) setState(() => _noticesFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    final usesNepali = context.usesNepali;
    final authenticated = widget.api.authToken != null;
    final person = _profile?['person'];
    final personal = _profile?['personalProfile'];
    final personId = _profile?['personId'];
    final linked = personId is String && personId.isNotEmpty;
    final pending = _claimStatus != null;
    final needsCorrection = _claimStatus == 'CORRECTION_REQUESTED';
    final personalName = personal is Map ? personal['fullName'] : null;
    String pickName(Object? preferred, Object? fallback) {
      final p = preferred is String ? preferred.trim() : '';
      if (p.isNotEmpty) return p;
      return fallback is String ? fallback.trim() : '';
    }

    final name = !linked &&
            personalName is String &&
            personalName.trim().isNotEmpty
        ? personalName.trim()
        : person is Map
            ? pickName(
                person[usesNepali ? 'primaryNameNepali' : 'primaryNameEnglish'],
                person[usesNepali ? 'primaryNameEnglish' : 'primaryNameNepali'],
              )
            : personalName is String
                ? personalName.trim()
                : '';
    final people = authenticated && linked
        ? _family
        : authenticated
            ? <PersonSummary>[]
            : widget.directory.take(8).toList();
    final (action, caption) = switch ((authenticated, linked, pending)) {
      (false, _, _) => (
          widget.onSignIn,
          context.launchText(ne: 'साइन इन गर्नुहोस्', en: 'Sign in')
        ),
      (_, _, true) => (
          widget.onViewVerification,
          context.launchText(ne: 'समीक्षा स्थिति', en: 'View review status')
        ),
      _ when _checkingFamily && _profile == null => (null, ''),
      _ when widget.onFindFamily != null => (
          widget.onFindFamily,
          context.launchText(ne: 'परिवार खोज्नुहोस्', en: 'Find my family')
        ),
      _ => (
          widget.onProfile,
          context.launchText(ne: 'मेरो प्रोफाइल', en: 'My profile')
        ),
    };
    // Linked members, and everyone while the link status is still being
    // checked, get a quiet greeting; the others also get a guidance card.
    final quietGreeting = authenticated &&
        (linked ||
            _profile == null && !_profileFailed && _claimStatus == null);
    // The greeting and the top buttons stay while a search hides the rest.
    final children = <Widget>[
      Padding(
          key: const ValueKey('home-header'),
          padding: const EdgeInsets.only(bottom: 16),
          child: HomeHeader(
              leading: widget.headerLeading,
              actions: widget.headerActions,
              greeting: _greeting(context, name, status: quietGreeting))),
      if (authenticated && _staleAt != null && !widget.searching)
        Padding(
            key: const ValueKey('home-stale'),
            padding: const EdgeInsets.only(bottom: 12),
            child: StaleNotice(
                savedAt: _staleAt!, onRetry: _refreshDashboard)),
    ];
    for (final entry in homeSections) {
      if (!entry.visible) continue;
      if (widget.searching && entry.section != HomeSection.search) continue;
      final Widget? section = switch (entry.section) {
        HomeSection.greeting => quietGreeting
            ? null
            : _guidance(context,
                authenticated: authenticated,
                linked: linked,
                pending: pending,
                needsCorrection: needsCorrection,
                action: action,
                caption: caption),
        HomeSection.nextInFamily =>
          authenticated ? _nextInFamily(context, linked: linked) : null,
        HomeSection.myFamily =>
          _myFamily(context, people, linked: authenticated && linked),
        HomeSection.search => widget.searchField,
        HomeSection.notices => authenticated ? _noticesSection(context) : null,
        HomeSection.culture => _culture(context),
      };
      if (section == null) continue;
      // Keys keep the search box (and its keyboard focus) while others hide.
      children.add(Padding(
          key: ValueKey('home-section-${entry.section.name}'),
          padding: const EdgeInsets.only(bottom: 20),
          child: section));
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _guidance(BuildContext context,
      {required bool authenticated,
      required bool linked,
      required bool pending,
      required bool needsCorrection,
      required VoidCallback? action,
      required String caption}) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('home-guidance'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
          color: context.colors.softPeach, borderRadius: BorderRadius.circular(26)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            switch ((authenticated, linked, pending)) {
              (false, _, _) => context.launchText(
                  ne: 'परिवारका कार्यक्रम र सन्देशका लागि साइन इन गर्नुहोस्।',
                  en: 'Sign in for family events and messages.'),
              (_, _, true) when needsCorrection => context.launchText(
                  ne: 'समीक्षकले थप जानकारी माग्नुभएको छ।',
                  en: 'Your reviewer has asked for more information.'),
              (_, _, true) => context.launchText(
                  ne: 'तपाईंको परिवार जोड्ने अनुरोध समीक्षामा छ।',
                  en: 'Your request to link a family record is under review.'),
              _ when _checkingFamily && _profile == null => context.launchText(
                  ne: 'पारिवारिक स्थिति हेर्दै…',
                  en: 'Checking your family-link status…'),
              _ => context.launchText(
                  ne: 'वंशावलीमा आफूलाई खोज्नुहोस् र आफ्नो परिवारसँग जोडिनुहोस्।',
                  en: 'Find yourself in the family tree and connect with your relatives.'),
            },
            style: theme.textTheme.bodyLarge),
        if (action != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: FilledButton(onPressed: action, child: Text(caption)),
          ),
        if (_profileFailed)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  context.launchText(
                      ne: 'अहिले पारिवारिक स्थिति हेर्न सकिएन।',
                      en: 'We couldn’t refresh your family-link status.'),
                  style: theme.textTheme.bodySmall)),
        if (pending || _profileFailed)
          TextButton(
              onPressed: _checkingFamily ? null : _refreshDashboard,
              child: Text(context.launchText(
                  ne: 'स्थिति अद्यावधिक गर्नुहोस्', en: 'Refresh status'))),
      ]),
    );
  }

  Widget _greeting(BuildContext context, String name, {required bool status}) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final now = widget.now?.call();
    // A linked member is greeted by first name; others see the name they gave.
    final first = status ? name.trim().split(RegExp(r'\s+')).first : name.trim();
    final bs = BsDay.today(now);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // One line: it shrinks a little, then a long name is cut.
      LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * 1.5),
            child: Text(
                first.isEmpty
                    ? copy(ne: 'नमस्ते!', en: 'Namaste!')
                    : copy(ne: 'नमस्ते, $first', en: 'Namaste, $first'),
                key: const Key('home-greeting'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall),
          ),
        ),
      ),
      if (bs != null) Text(context.bsDate(bs), style: theme.textTheme.bodySmall),
      Text(
          friendlyWeekdayDate(nepalTodayDate(now),
              nepali: context.usesNepali, includeYear: true),
          style: theme.textTheme.bodySmall),
      if (status && _checkingFamily && _profile == null)
        Text(
            copy(
                ne: 'पारिवारिक स्थिति हेर्दै…',
                en: 'Checking your family-link status…'),
            style: theme.textTheme.bodySmall),
      if (status && _profileFailed) ...[
        Text(
            copy(
                ne: 'अहिले पारिवारिक स्थिति हेर्न सकिएन।',
                en: 'We couldn’t refresh your family-link status.'),
            style: theme.textTheme.bodySmall),
        TextButton(
            onPressed: _checkingFamily ? null : _refreshDashboard,
            child: Text(
                copy(ne: 'स्थिति अद्यावधिक गर्नुहोस्', en: 'Refresh status'))),
      ],
    ]);
  }

  Future<void> _sendWishes(FamilyDateItem item) async {
    if (_wishing || !_current) return;
    _wishing = true;
    try {
      await sendBirthdayWishes(
          context: context,
          api: widget.api,
          personId: item.id,
          isCurrent: () => _current);
    } finally {
      _wishing = false;
    }
  }

  Future<void> _openEvent(FamilyDateItem item) async {
    if (!_current) return;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) =>
                CalendarEventDetailScreen(api: widget.api, eventId: item.id)));
    if (_current) await _loadDates();
  }

  Future<void> _addEvent() async {
    if (!_current) return;
    final id = await addCalendarEvent(context, widget.api);
    if (!mounted || !_current) return;
    if (id != null) {
      await Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (_) =>
                  CalendarEventDetailScreen(api: widget.api, eventId: id)));
    }
    if (_current) await _loadDates();
  }

  void _openFamilyDate(FamilyDateItem item) {
    if (item.isBirthday) {
      _sendWishes(item);
    } else {
      _openEvent(item);
    }
  }

  Widget _nextInFamily(BuildContext context, {required bool linked}) {
    final copy = context.launchText;
    final dates = _dates;
    if (dates == null) return const LinearProgressIndicator();
    final items = dates.items;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (dates.eventsFailed)
        HeritageEmpty(
            icon: Icons.event_busy,
            message: copy(
                ne: 'पात्रो अहिले उपलब्ध छैन।',
                en: 'Calendar is temporarily unavailable.'),
            action: TextButton(
                onPressed: () {
                  setState(() => _dates = null);
                  _loadDates();
                },
                child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')))),
      if (items.isNotEmpty)
        _nextCard(context, items.first, linked: linked)
      else if (!dates.eventsFailed)
        _quietCard(context, linked: linked),
      const SizedBox(height: 12),
      // No heading over an empty list.
      HomeSectionTitle(
          items.length > 1 ? copy(ne: 'आउँदै छ', en: 'Coming up') : '',
          action: TextButton(
              key: const ValueKey('home-all-events'),
              onPressed: widget.onEvents ?? widget.onCalendar,
              child: Text(copy(
                  ne: 'सबै कार्यक्रम हेर्नुहोस्', en: 'See all events')))),
      for (final item in items.skip(1).take(3))
        FamilyDateTile(
            key: ValueKey('home-date-${item.kind.name}-${item.id}'),
            item: item,
            showRelativeDay: true,
            showReply: true,
            onOpen: () => _openFamilyDate(item)),
    ]);
  }

  /// A button under the card's words: red once the member is linked. Until
  /// then the guidance card holds the one red action.
  Widget _cardButton(
      {required Key key,
      required bool linked,
      required VoidCallback onPressed,
      required String label}) {
    final words = Text(label, textAlign: TextAlign.center);
    return linked
        ? FilledButton(key: key, onPressed: onPressed, child: words)
        : OutlinedButton(key: key, onPressed: onPressed, child: words);
  }

  Widget _nextCard(BuildContext context, FamilyDateItem item,
      {required bool linked}) {
    final copy = context.launchText;
    final venue = item.venue;
    final title = item.displayTitle(context);
    return HomeHeroCard(
      key: const ValueKey('home-next-card'),
      label: item.isBirthday
          ? '${item.relativeDayLabel(context)} · ${copy(ne: 'जन्मदिन', en: 'Birthday')}'
          : item.relativeDayLabel(context),
      title: title,
      lines: [item.formattedDate(context), if (venue != null) venue],
      archName: item.isBirthday ? title : null,
      button: _cardButton(
          key: const ValueKey('home-next-action'),
          linked: linked,
          onPressed: () => _openFamilyDate(item),
          label: item.isBirthday
              ? copy(ne: 'शुभकामना दिनुहोस्', en: 'Send wishes')
              : copy(ne: 'कार्यक्रम हेर्नुहोस्', en: 'See event')),
    );
  }

  Future<void> _addPhoto() async {
    if (!_current) return;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => ProfilePrivacyScreen(apiService: widget.api)));
    if (_current) await _loadProfile();
  }

  /// Nothing coming up: offer one step the app can do today, chosen from what
  /// Home already knows.
  Widget _quietCard(BuildContext context, {required bool linked}) {
    final copy = context.launchText;
    if (_checkingFamily && _profile == null) {
      return const LinearProgressIndicator();
    }
    final profile = _profile;
    final (title, button) = profile != null && profile['avatarAssetId'] == null
        ? (
            copy(
                ne: 'आफन्तले चिन्ने गरी फोटो राख्नुहोस्',
                en: 'Add a photo so relatives know you'),
            _cardButton(
                key: const ValueKey('home-add-photo'),
                linked: linked,
                onPressed: _addPhoto,
                label: copy(ne: 'आफ्नो फोटो थप्नुहोस्', en: 'Add your photo'))
          )
        : linked && _familyLoaded && _family.isEmpty
            ? (
                copy(
                    ne: 'आफ्नो परिवार जोड्नुहोस्',
                    en: 'Connect your family'),
                _cardButton(
                    key: const ValueKey('home-add-relative'),
                    linked: linked,
                    onPressed: _openLinkRequests,
                    label: copy(
                        ne: 'परिवारको सदस्य थप्नुहोस्',
                        en: 'Add a family member'))
              )
            : (
                copy(ne: 'भेटघाटको योजना बनाउनुहोस्', en: 'Plan a day together'),
                _cardButton(
                    key: const ValueKey('home-add-event'),
                    linked: linked,
                    onPressed: _addEvent,
                    label: copy(
                        ne: 'पारिवारिक कार्यक्रम थप्नुहोस्',
                        en: 'Add a family event'))
              );
    return HomeHeroCard(
      key: const ValueKey('home-next-card'),
      label: copy(
          ne: 'अर्को ३० दिनमा कुनै पारिवारिक मिति छैन',
          en: 'No family dates in the next 30 days'),
      title: title,
      lines: const [],
      button: button,
    );
  }

  void _openLinkRequests() {
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => LinkRequestsScreen(api: widget.api)));
  }

  Widget _myFamily(BuildContext context, List<PersonSummary> people,
      {required bool linked}) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final theme = Theme.of(context);
    final width = MediaQuery.textScalerOf(context).scale(1) > 1.2 ? 128.0 : 92.0;
    Widget tile({Key? key, required VoidCallback onTap, required Widget child}) =>
        SizedBox(
            width: width,
            child: InkWell(
                key: key,
                onTap: onTap,
                borderRadius: BorderRadius.circular(8),
                child: child));
    final nameStyle =
        theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HomeSectionTitle(
          linked
              ? copy(ne: 'मेरो परिवार', en: 'My family')
              : copy(ne: 'वंशवृक्ष हेर्नुहोस्', en: 'Family tree'),
          action: TextButton(
              onPressed: () => widget.onTree(_profile?['personId'] as String?),
              child: Text(copy(ne: 'वंशवृक्ष', en: 'View tree')))),
      const SizedBox(height: 8),
      if (people.isEmpty)
        HeritageEmpty(
            icon: Icons.account_tree_outlined,
            message: copy(
                ne: 'वंशावलीमा जोडिएपछि तपाईंका आफन्त यहाँ देखिनेछन्।',
                en: 'Your relatives appear here once you join the tree.')),
      if (people.isNotEmpty || linked)
        // No fixed height: long names and large text make the row taller.
        SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final p in people) ...[
                tile(
                    onTap: () => widget.onPerson(p),
                    child: Column(children: [
                      PersonAvatar(
                          api: widget.api,
                          personId: p.id,
                          photoVersion: p.photoVersion,
                          name: p.displayName(usesNepali),
                          size: 66,
                          deceased: p.livingStatus == LivingStatus.deceased),
                      const SizedBox(height: 8),
                      Text(p.displayName(usesNepali),
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: nameStyle),
                      if (p.generation != null)
                        Text(
                            copy(
                                ne: 'पुस्ता ${context.bsNumber(p.generation!)}',
                                en: 'Generation ${p.generation}'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall),
                    ])),
                const SizedBox(width: 10),
              ],
              if (linked)
                tile(
                    key: const ValueKey('home-add-family'),
                    onTap: _openLinkRequests,
                    child: Column(children: [
                      CircleAvatar(
                          radius: 33,
                          backgroundColor: context.colors.stone,
                          child: AppIcon(AppGlyph.plus,
                              size: 28, color: context.colors.text)),
                      const SizedBox(height: 8),
                      Text(copy(ne: 'परिवार थप्नुहोस्', en: 'Add family'),
                          textAlign: TextAlign.center, style: nameStyle),
                    ])),
            ])),
    ]);
  }

  Widget? _noticesSection(BuildContext context) {
    final copy = context.launchText;
    if (!_noticesFailed && _notices?.isNotEmpty != true) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_noticesFailed)
        HeritageEmpty(
            icon: Icons.campaign_outlined,
            message: copy(
                ne: 'आधिकारिक सूचना अहिले उपलब्ध छैन।',
                en: 'Notices unavailable')),
      if (_notices?.isNotEmpty == true)
        Card(
            child: InkWell(
                onTap: widget.onNotices,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            AppIcon(AppGlyph.pin,
                                size: 18, color: context.colors.accent),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(
                                    copy(
                                        ne: 'आधिकारिक सूचना',
                                        en: 'OFFICIAL NOTICE'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: context.colors.accent)))
                          ]),
                          const SizedBox(height: 10),
                          Text(
                              (_notices!.first as Map)['title']?.toString() ??
                                  '',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 10),
                          Text(
                              copy(
                                  ne: 'पूरा सूचना पढ्नुहोस् →',
                                  en: 'Read announcement →'),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: context.colors.accent)),
                        ])))),
    ]);
  }

  Widget? _culture(BuildContext context) {
    // Nothing to open until there are stories.
    if (!_hasCulture) return null;
    final copy = context.launchText;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: widget.onCulture,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Image.asset('assets/heritage/temple.jpg',
                    height: 140,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                        height: 100,
                        child: Center(
                            child: Icon(Icons.auto_stories, size: 44)))),
                Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              copy(
                                  ne: 'संस्कृति केन्द्र',
                                  en: 'CULTURAL HUB'),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: context.colors.accent)),
                          const SizedBox(height: 8),
                          Text(
                              copy(
                                  ne: 'हाम्रो संस्कृति, हाम्रो सम्पदा',
                                  en: 'Our culture, our heritage'),
                              style:
                                  Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 8),
                          Text(
                              copy(
                                  ne: 'हाम्रो समुदायले साझा गरेका कथा र परम्पराहरू हेर्नुहोस्।',
                                  en: 'Explore the stories and traditions shared by our community.'),
                              style: Theme.of(context).textTheme.bodySmall),
                        ])),
              ])));
  }
}
