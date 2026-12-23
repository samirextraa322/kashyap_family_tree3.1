import 'package:flutter/material.dart';
import '../models/person.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/calendar_time.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';

class HomeDashboard extends StatefulWidget {
  final GenealogyApiService api;
  final List<PersonSummary> directory;
  final ValueChanged<PersonSummary> onPerson;
  final ValueChanged<String?> onTree;
  final VoidCallback onCalendar, onNotices, onCulture, onProfile, onMessages;
  final VoidCallback? onSignIn, onFindFamily, onViewVerification;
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
      required this.onMessages});
  @override
  State<HomeDashboard> createState() => _HomeDashboardState();
}

class _HomeDashboardState extends State<HomeDashboard> {
  late final int _session;
  Map<String, dynamic>? _profile;
  List<dynamic>? _events, _notices;
  List<PersonSummary> _family = [];
  bool _profileFailed = false, _eventsFailed = false, _noticesFailed = false;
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
    if (widget.api.authToken != null) {
      _loadProfile();
      _loadEvents();
      _loadNotices();
    }
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _profile = null;
        _events = null;
        _notices = null;
        _family = [];
        _claimStatus = null;
      });
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _loadProfile() async {
    if (!_current || _checkingFamily) return;
    setState(() {
      _checkingFamily = true;
      _profileFailed = false;
    });
    try {
      final profile = await widget.api.getMyProfile();
      if (!_current) return;
      setState(() => _profile = profile);
      final id = profile['personId'];
      if (id is String && id.isNotEmpty) {
        setState(() => _claimStatus = null);
        final person = await widget.api.getPerson(id);
        if (!_current) return;
        final family = <PersonSummary>[
          ...person.parents.map((p) => p.person).whereType<PersonSummary>(),
          ...person.spouses.map((p) => p.person).whereType<PersonSummary>(),
          ...person.children.map((p) => p.person).whereType<PersonSummary>(),
        ];
        final unique = <String, PersonSummary>{for (final p in family) p.id: p};
        setState(() => _family = unique.values.toList());
      } else {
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
    } catch (_) {
      if (_current) setState(() => _profileFailed = true);
    } finally {
      if (_current) setState(() => _checkingFamily = false);
    }
  }

  Future<void> _refreshDashboard() async {
    if (!_current || _checkingFamily) return;
    setState(() {
      _eventsFailed = false;
      _noticesFailed = false;
    });
    await Future.wait([_loadProfile(), _loadEvents(), _loadNotices()]);
  }

  Future<void> _loadEvents() async {
    try {
      final events = await widget.api.getCalendarEvents();
      if (_current) {
        setState(() => _events = events
            .where((e) => e is Map && e['lifecycleState'] != 'CANCELLED')
            .take(3)
            .toList());
      }
    } catch (_) {
      if (_current) setState(() => _eventsFailed = true);
    }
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
    final copy = context.launchText;
    final authenticated = widget.api.authToken != null;
    final person = _profile?['person'];
    final personal = _profile?['personalProfile'];
    final personId = _profile?['personId'];
    final linked = personId is String && personId.isNotEmpty;
    final pending = _claimStatus != null;
    final needsCorrection = _claimStatus == 'CORRECTION_REQUESTED';
    final personalName = personal is Map ? personal['fullName'] : null;
    final name = !linked && personalName is String
        ? personalName
        : person is Map
            ? (person[context.usesNepali
                        ? 'primaryNameNepali'
                        : 'primaryNameEnglish'] ??
                    person['primaryNameNepali'] ??
                    person['primaryNameEnglish'] ??
                    '')
                .toString()
            : personal is Map
                ? (personal['fullName'] ?? '').toString()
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
      (_, true, _) => (
          () => widget.onTree(personId as String),
          context.launchText(ne: 'मेरो वंशवृक्ष', en: 'View my family tree')
        ),
      (_, _, true) => (
          widget.onViewVerification,
          context.launchText(ne: 'समीक्षा स्थिति', en: 'View review status')
        ),
      _ when _checkingFamily => (null, ''),
      _ when widget.onFindFamily != null => (
          widget.onFindFamily,
          context.launchText(ne: 'परिवार खोज्नुहोस्', en: 'Find my family')
        ),
      _ => (
          widget.onProfile,
          context.launchText(ne: 'मेरो प्रोफाइल', en: 'My profile')
        ),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: const LinearGradient(
                  colors: [Color(0xFF643403), AppTheme.saffron]),
              boxShadow: [
                BoxShadow(
                    color: AppTheme.saffron.withValues(alpha: .14),
                    blurRadius: 14,
                    offset: const Offset(0, 5))
              ]),
          child: HeritagePaper(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(
                    name.isEmpty
                        ? context.launchText(ne: 'नमस्ते!', en: 'Welcome')
                        : context.launchText(
                            ne: 'नमस्ते, $name', en: 'Welcome, $name'),
                    style: AppTheme.editorial
                        .copyWith(color: Colors.white, fontSize: 27)),
                const SizedBox(height: 8),
                Text(
                    switch ((authenticated, linked, pending)) {
                      (false, _, _) => context.launchText(
                          ne: 'परिवारका कार्यक्रम र सन्देशका लागि साइन इन गर्नुहोस्।',
                          en: 'Sign in for family events and messages.'),
                      (_, true, _) => context.launchText(
                          ne: 'आफ्नो परिवारका सम्बन्ध र कार्यक्रम हेर्नुहोस्।',
                          en: 'Explore your family connections and upcoming events.'),
                      (_, _, true) when needsCorrection => context.launchText(
                          ne: 'समीक्षकले थप जानकारी माग्नुभएको छ।',
                          en: 'Your reviewer has asked for more information.'),
                      (_, _, true) => context.launchText(
                          ne: 'तपाईंको परिवार जोड्ने अनुरोध समीक्षामा छ।',
                          en: 'Your request to link a family record is under review.'),
                      _ when _checkingFamily => context.launchText(
                          ne: 'पारिवारिक स्थिति हेर्दै…',
                          en: 'Checking your family-link status…'),
                      _ => context.launchText(
                          ne: 'परिवारको अभिलेख खोज्नुहोस् वा निमन्त्रणा प्रयोग गर्नुहोस्।',
                          en: 'Find your family record or use an invitation from a reviewer.'),
                    },
                    style: const TextStyle(
                        color: Color(0xFFFFF3E0), fontSize: 14, height: 1.5)),
                if (action != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: FilledButton.tonal(
                        onPressed: action, child: Text(caption)),
                  ),
                if (_profileFailed)
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                          context.launchText(
                              ne: 'अहिले पारिवारिक स्थिति हेर्न सकिएन।',
                              en:
                                  'We couldn’t refresh your family-link status.'),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12))),
                if (pending || _profileFailed)
                  TextButton(
                      onPressed: _checkingFamily ? null : _refreshDashboard,
                      style:
                          TextButton.styleFrom(foregroundColor: Colors.white),
                      child: Text(context.launchText(
                          ne: 'स्थिति अद्यावधिक गर्नुहोस्',
                          en: 'Refresh status'))),
              ]))),
      if (authenticated)
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
                onPressed: widget.onMessages,
                icon: const Icon(Icons.chat_bubble_outline),
                label: Text(context.launchText(ne: 'सन्देश', en: 'Messages')))),
      if (authenticated) ...[
        HeritageHeading(
            context.launchText(ne: 'पारिवारिक पात्रो', en: 'Family calendar'),
            icon: Icons.calendar_today_outlined,
            action: TextButton(
                onPressed: widget.onCalendar,
                child: Text(
                    context.launchText(ne: 'सबै हेर्नुहोस्', en: 'View all')))),
        if (_events == null && !_eventsFailed) const LinearProgressIndicator(),
        if (_eventsFailed)
          HeritageEmpty(
              icon: Icons.event_busy,
              message: context.launchText(
                  ne: 'पात्रो अहिले उपलब्ध छैन।',
                  en: 'Calendar is temporarily unavailable.'),
              action: TextButton(
                  onPressed: () {
                    setState(() => _eventsFailed = false);
                    _loadEvents();
                  },
                  child: Text(context.launchText(
                      ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')))),
        if (_events?.isEmpty == true)
          HeritageEmpty(
              icon: Icons.event_outlined,
              message: context.launchText(
                  ne: 'अहिलेसम्म देखाउन मिल्ने कार्यक्रम छैन।',
                  en: 'There are no family events to show yet.')),
        if (_events?.isNotEmpty == true)
          SizedBox(
              height: 55 + MediaQuery.textScalerOf(context).scale(100),
              child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _events!.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, i) {
                    final event = _events![i] as Map;
                    return SizedBox(
                        width: 240,
                        child: Card(
                            child: InkWell(
                                onTap: widget.onCalendar,
                                borderRadius: BorderRadius.circular(8),
                                child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Icon(Icons.event_outlined,
                                              size: 20,
                                              color: AppTheme.saffron),
                                          const SizedBox(height: 8),
                                          Text(
                                              event['title']?.toString() ??
                                                  copy(
                                                      ne: 'पारिवारिक कार्यक्रम',
                                                      en: 'Family event'),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium),
                                          const Spacer(),
                                          Text(
                                              event['startsAt'] is String
                                                  ? formatNepalInstant(
                                                      event['startsAt']
                                                          as String,
                                                      nepali: usesNepali)
                                                  : event['solarDate']
                                                          ?.toString() ??
                                                      copy(
                                                          ne: 'तिथि आधारित',
                                                          en: 'Tithi-based'),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall),
                                        ])))));
                  })),
      ],
      HeritageHeading(
          authenticated && linked
              ? context.launchText(ne: 'मेरो परिवार', en: 'My family')
              : context.launchText(
                  ne: 'वंशवृक्ष हेर्नुहोस्', en: 'Explore the lineage'),
          icon: Icons.groups_outlined,
          action: TextButton(
              onPressed: () => widget.onTree(_profile?['personId'] as String?),
              child:
                  Text(context.launchText(ne: 'वंशवृक्ष', en: 'View tree')))),
      if (people.isEmpty)
        HeritageEmpty(
            icon: Icons.account_tree_outlined,
            message: context.launchText(
                ne: 'प्रमाणित पारिवारिक सम्बन्ध यहाँ देखिनेछन्।',
                en: 'Verified family connections appear here.')),
      if (people.isNotEmpty)
        SizedBox(
            height: 92 + MediaQuery.textScalerOf(context).scale(70),
            child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: people.length,
                separatorBuilder: (_, __) => const SizedBox(width: 16),
                itemBuilder: (context, index) {
                  final p = people[index];
                  final preferred = usesNepali
                      ? p.primaryNameNepali
                      : p.primaryNameEnglish;
                  final fallback = usesNepali
                      ? p.primaryNameEnglish
                      : p.primaryNameNepali;
                  final displayName =
                      (preferred != null && preferred.trim().isNotEmpty)
                          ? preferred
                          : (fallback ?? '');
                  return SizedBox(
                      width: 84,
                      child: InkWell(
                          onTap: () => widget.onPerson(p),
                          borderRadius: BorderRadius.circular(8),
                          child: Column(children: [
                            HeritageAvatar(
                                name: displayName,
                                size: 68,
                                deceased:
                                    p.livingStatus == LivingStatus.deceased),
                            const SizedBox(height: 8),
                            Text(displayName,
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                            if (p.generation != null)
                              Text(
                                  copy(
                                      ne: 'पुस्ता ${p.generation}',
                                      en: 'Generation ${p.generation}'),
                                  style: Theme.of(context).textTheme.bodySmall),
                          ])));
                })),
      if (authenticated) ...[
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
                  child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: const BoxDecoration(
                          border: Border(
                              left: BorderSide(
                                  color: AppTheme.saffronLight, width: 3))),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              const Icon(Icons.push_pin_outlined, size: 16),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: Text(
                                      copy(
                                          ne: 'आधिकारिक सूचना',
                                          en: 'OFFICIAL NOTICE'),
                                      style: const TextStyle(
                                          fontSize: 10,
                                          color: AppTheme.saffron)))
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
                                style: const TextStyle(
                                    fontSize: 12, color: AppTheme.saffron)),
                          ])))),
      ],
      const SizedBox(height: 18),
      Card(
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
                                  style: const TextStyle(
                                      fontSize: 10,
                                      letterSpacing: 1.6,
                                      color: AppTheme.saffron)),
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
                                  style: const TextStyle(
                                      fontSize: 12, color: AppTheme.textMuted)),
                            ])),
                  ]))),
      const SizedBox(height: 24),
    ]);
  }
}
