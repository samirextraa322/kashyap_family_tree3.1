import 'events/several_remembrance_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/family_dates.dart';
import '../services/friendly_time.dart';
import '../services/several_events.dart';
import '../widgets/family_places_view.dart';
import '../widgets/stale_notice.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_date_tile.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/nepal_day.dart';
import 'calendar_event_detail_screen.dart';
import 'events/days/day_words.dart';
import 'calendar_events_screen.dart';
import 'nepali_calendar_screen.dart';
import 'past_events_screen.dart';
import 'person_detail_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/page_header.dart';
import '../widgets/look/page_action_button.dart';

/// The Events tab: a dated list first, with the month calendar one tap away.
class FamilyEventsScreen extends StatefulWidget {
  const FamilyEventsScreen({
    super.key,
    required this.api,
    this.messagesAction,
    this.onSignIn,
    this.showBackButton = false,
    this.now,
  });

  final GenealogyApiService api;
  final Widget? messagesAction;
  final VoidCallback? onSignIn;
  final bool showBackButton;

  /// Clock override for tests.
  final DateTime Function()? now;

  @override
  State<FamilyEventsScreen> createState() => _FamilyEventsScreenState();
}

class _FamilyEventsScreenState extends State<FamilyEventsScreen>
    with WidgetsBindingObserver, NepalDayWatcher {
  late int _session;
  FamilyDatesLoadResult? _dates;
  SeveralEventsPage? _severalPage;
  List<SeveralEventItem> _severalItems = [];
  bool _severalLoading = false;
  bool _severalLoadingMore = false;
  bool _severalFailed = false;
  bool _severalUnsupported = false;
  String? _filterFamilyId;
  late String _fromMonth;
  late String _toMonth;

  /// Set while the list is the saved copy and the server could not be reached.
  DateTime? _staleAt;
  int _request = 0;
  bool _calendar = false;
  late final ScrollController _listScroll;
  final _monthScroll = ScrollController();
  late int _memoryEpoch;
  String get _memoryKey => 'events:${widget.api.familyPlaces.chosenFamilyId}';
  double _offset = 0;
  final _page = GlobalKey();
  final _addButton = GlobalKey<PageActionButtonState>();

  /// Told when an event was added, for the month view.
  final _added = ValueNotifier<int>(0);

  bool get _useSeveral =>
      widget.api.familyPlaces.several && !_severalUnsupported;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    final range =
        defaultSeveralEventsMonths(widget.now?.call() ?? DateTime.now());
    _fromMonth = range.fromMonth;
    _toMonth = range.toMonth;
    // The list as it was left, while the server is asked again.
    _memoryEpoch = widget.api.pageMemory.epoch;
    final memory = widget.api.authToken == null || _useSeveral
        ? null
        : widget.api.pageMemory
            .read<(FamilyDatesLoadResult, double)>(_memoryKey);
    _dates = memory?.$1;
    _offset = memory?.$2 ?? 0;
    _listScroll = ScrollController(initialScrollOffset: _offset)
      ..addListener(() => _offset = _listScroll.offset);
    widget.api.sessionChanges.addListener(_sessionChanged);
    widget.api.familyPlaces.addListener(_placesChanged);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    final dates = _dates;
    if (dates != null &&
        !dates.eventsFailed &&
        _staleAt == null &&
        !_useSeveral &&
        widget.api.pushSessionGeneration == _session) {
      widget.api.pageMemory
          .keep(_memoryKey, (dates, _offset), _memoryEpoch);
    }
    widget.api.sessionChanges.removeListener(_sessionChanged);
    widget.api.familyPlaces.removeListener(_placesChanged);
    WidgetsBinding.instance.removeObserver(this);
    _listScroll.dispose();
    _monthScroll.dispose();
    _added.dispose();
    super.dispose();
  }

  void _placesChanged() {
    if (!mounted) return;
    if (_filterFamilyId != null &&
        !widget.api.familyPlaces.contains(_filterFamilyId!)) {
      _filterFamilyId = null;
    }
    if (!widget.api.familyPlaces.several) {
      _severalPage = null;
      _severalItems = [];
      _severalFailed = false;
      _severalUnsupported = false;
    }
    _load();
  }

  @override
  DateTime nepalNow() => widget.now?.call() ?? DateTime.now();

  @override
  void onNewNepalDay(DateTime previous) => _load();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  void _sessionChanged() {
    if (!mounted || widget.api.pushSessionGeneration == _session) return;
    setState(() {
      _session = widget.api.pushSessionGeneration;
      _dates = null;
      _severalPage = null;
      _severalItems = [];
      _severalFailed = false;
      _severalUnsupported = false;
      _filterFamilyId = null;
      _staleAt = null;
    });
    _load();
  }

  Future<void> _load() async {
    if (_useSeveral) {
      await _loadSeveral();
      return;
    }
    final request = ++_request;
    if (widget.api.authToken == null) return;
    final session = widget.api.pushSessionGeneration;
    bool current() =>
        mounted &&
        request == _request &&
        widget.api.pushSessionGeneration == session;
    final askedAt = widget.api.pageMemory.epoch;
    final asked = loadUpcomingFamilyDates(widget.api, now: widget.now?.call());
    if (_dates == null) {
      final saved =
          await loadSavedFamilyDates(widget.api, now: widget.now?.call());
      if (!current()) return;
      if (saved != null) setState(() => _dates = saved.result);
    }
    final result = await asked;
    if (!current()) return;
    final kept = result.eventsFailed
        ? await loadSavedFamilyDates(widget.api, now: widget.now?.call())
        : null;
    if (!current()) return;
    // Asked since the last change: this may be remembered again.
    if (!result.eventsFailed) _memoryEpoch = askedAt;
    setState(() {
      _dates = kept?.result ?? result;
      _staleAt = kept?.at;
    });
  }

  Future<void> _loadSeveral({bool loadMore = false}) async {
    if (widget.api.authToken == null) return;
    if (loadMore && (_severalLoadingMore || !(_severalPage?.hasMore ?? false))) {
      return;
    }
    final request = ++_request;
    final session = widget.api.pushSessionGeneration;
    final filter = _filterFamilyId;
    final fromMonth = _fromMonth;
    final toMonth = _toMonth;
    final cursor = loadMore ? _severalPage?.nextCursor : null;
    bool current() =>
        mounted &&
        request == _request &&
        widget.api.pushSessionGeneration == session &&
        _filterFamilyId == filter &&
        _fromMonth == fromMonth &&
        _toMonth == toMonth;

    if (loadMore) {
      setState(() => _severalLoadingMore = true);
    } else {
      setState(() {
        _severalLoading = _severalItems.isEmpty;
        _severalFailed = false;
      });
      if (_severalItems.isEmpty) {
        final saved = await loadSavedSeveralEvents(
          widget.api,
          fromMonth: fromMonth,
          toMonth: toMonth,
          filterFamilyId: filter,
        );
        if (!current()) return;
        if (saved != null) {
          setState(() {
            _severalPage = saved.page;
            _severalItems = saved.page.items;
            _severalLoading = false;
            _staleAt = saved.at;
          });
        }
      }
    }

    final result = await loadSeveralEvents(
      widget.api,
      fromMonth: fromMonth,
      toMonth: toMonth,
      cursor: cursor,
      filterFamilyId: filter,
    );
    if (!current()) return;

    if (result.unsupported) {
      setState(() {
        _severalUnsupported = true;
        _severalLoading = false;
        _severalLoadingMore = false;
        _severalPage = null;
        _severalItems = [];
      });
      await _load();
      return;
    }

    if (result.staleCursor) {
      setState(() => _severalLoadingMore = false);
      await _loadSeveral(loadMore: false);
      return;
    }

    final page = result.page;
    if (page != null) {
      setState(() {
        _severalPage = page;
        _severalItems = loadMore
            ? mergeSeveralEventItems(_severalItems, page.items)
            : page.items;
        _severalLoading = false;
        _severalLoadingMore = false;
        _severalFailed = false;
        _staleAt = null;
      });
      return;
    }

    // Request failed: show saved offline copy if available for page 1.
    if (!loadMore) {
      final saved = await loadSavedSeveralEvents(
        widget.api,
        fromMonth: fromMonth,
        toMonth: toMonth,
        filterFamilyId: filter,
      );
      if (!current()) return;
      if (saved != null) {
        setState(() {
          _severalPage = saved.page;
          _severalItems = saved.page.items;
          _severalLoading = false;
          _severalLoadingMore = false;
          _severalFailed = false;
          _staleAt = saved.at;
        });
        return;
      }
    }
    setState(() {
      _severalLoading = false;
      _severalLoadingMore = false;
      _severalFailed = true;
    });
  }

  void _selectFamilyFilter(String? familyId) {
    if (_filterFamilyId == familyId) return;
    setState(() {
      _filterFamilyId = familyId;
      _severalPage = null;
      _severalItems = [];
      _staleAt = null;
      _severalFailed = false;
    });
    if (!_calendar) _loadSeveral();
  }

  void _shiftMonths(int delta) {
    setState(() {
      _fromMonth = shiftAdMonth(_fromMonth, delta);
      _toMonth = shiftAdMonth(_toMonth, delta);
      _severalPage = null;
      _severalItems = [];
      _staleAt = null;
      _severalFailed = false;
    });
    _loadSeveral();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) await _load();
  }

  /// The new event opens at once, so it can be shared with the family.
  Future<void> _add() async {
    String? createdFamilyId;
    final id = await addCalendarEvent(
      context,
      widget.api,
      onCreatedFamily: (fid) => createdFamilyId = fid,
    );
    if (!mounted) return;
    _added.value++;
    if (id == null) return _load();
    await _open(CalendarEventDetailScreen(
      api: widget.api,
      eventId: id,
      familyId: createdFamilyId,
    ));
  }

  /// A white pill on a grey track; the chosen side is also bolder.
  Widget _switch(BuildContext context) {
    final copy = context.launchText;
    final style = Theme.of(context).textTheme.titleMedium;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(builder: (context, box) {
        final labels = [
          copy(ne: 'आउँदा', en: 'Upcoming'),
          copy(ne: 'पात्रो', en: 'Calendar'),
        ];
        // Side by side only while each word fits its half on one line.
        final stacked = labels.any((label) {
          final painter = TextPainter(
              text: TextSpan(
                  text: label,
                  style: style?.copyWith(fontWeight: FontWeight.w700)),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context))
            ..layout();
          final width = painter.width;
          painter.dispose();
          return width + 40 > box.maxWidth / 2;
        });
        // Two pills of its own: a segmented button squares the inner side.
        Widget side(bool calendar, String label) {
          final selected = _calendar == calendar;
          return Semantics(
            button: true,
            selected: selected,
            inMutuallyExclusiveGroup: true,
            child: Material(
              key: ValueKey(calendar ? 'events-calendar' : 'events-upcoming'),
              color: !selected
                  ? Colors.transparent
                  : Theme.of(context).brightness == Brightness.dark
                      ? context.colors.raised
                      : context.colors.surface,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: selected
                    ? null
                    : () {
                        setState(() => _calendar = calendar);
                        if (!calendar) _load();
                      },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  alignment: Alignment.center,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  // Never split: a long word shrinks to its pill instead.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: style?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w400,
                        color: selected
                            ? context.colors.text
                            : context.colors.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final sides = [side(false, labels[0]), side(true, labels[1])];
        return Container(
          key: const ValueKey('events-view-switch'),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
              color: context.colors.field,
              borderRadius: BorderRadius.circular(32)),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: sides)
              : Row(children: [for (final one in sides) Expanded(child: one)]),
        );
      }),
    );
  }

  /// A date, an answer button or a link: the add button never rests on it.
  static Widget _clear(Widget child) =>
      MetaData(metaData: keepClearOfPageButton, child: child);

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final signedIn = widget.api.authToken != null;
    final useSeveral = _useSeveral;
    final dates = useSeveral ? null : _dates?.asOf(widget.now?.call());
    // Any signed-in member may create an event; hide it until events load.
    final canCreate = useSeveral
        ? signedIn &&
            _severalPage != null &&
            !_severalPage!.directoryUnavailable
        : signedIn && dates != null && !dates.eventsFailed;
    final endRoom = canCreate ? pageButtonRoom : 0.0;
    final view = _calendar
        ? NepaliCalendarScreen(
            key: ValueKey('events-calendar-$_session'),
            api: widget.api,
            showBackButton: widget.showBackButton,
            messagesAction: widget.messagesAction,
            header: _clear(_switch(context)),
            scroll: _monthScroll,
            endRoom: endRoom,
            changed: _added,
            now: widget.now,
            filterFamilyId: useSeveral ? _filterFamilyId : null,
            onFilterFamilyChanged:
                useSeveral ? _selectFamilyFilter : null,
            onSeveralUnsupported: useSeveral
                ? () {
                    setState(() => _severalUnsupported = true);
                    _load();
                  }
                : null,
          )
        : RefreshIndicator(
        onRefresh: _load,
        child: StatusShade(child: Builder(builder: (below) => ListView(
          controller: _listScroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding:
              pageInsets(below, EdgeInsets.only(bottom: 24 + endRoom)),
          children: [
            PageHeader(
                leading: widget.showBackButton ? const HeaderBack() : null,
                actions: [
                  if (widget.messagesAction != null) widget.messagesAction!
                ],
                child: PageTitle(copy(ne: 'कार्यक्रम', en: 'Events'),
                    subtitle: todayLine(context, widget.now?.call()),
                    showLogo: !widget.showBackButton)),
            ...[
            _clear(_switch(context)),
            if (signedIn && _staleAt != null)
              _clear(StaleNotice(savedAt: _staleAt!, onRetry: _load)),
            if (!signedIn)
              HeritageEmpty(
                icon: AppGlyph.lock,
                message: copy(
                    ne: 'पारिवारिक कार्यक्रम हेर्न साइन इन गर्नुहोस्।',
                    en: 'Sign in to see family events.'),
                action: widget.onSignIn == null
                    ? null
                    : FilledButton(
                        onPressed: widget.onSignIn,
                        child:
                            Text(copy(ne: 'साइन इन गर्नुहोस्', en: 'Sign in'))),
              )
            else if (useSeveral)
              ..._severalList(context)
            else if (dates == null)
              const LoadingRows(count: 5)
            else
              ..._list(context, dates),
          ].map((child) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: child)),
          ],
        ))),
      );
    return Scaffold(
      floatingActionButton: canCreate
          ? PageActionButton(
              key: _addButton,
              glyph: AppGlyph.eventAdd,
              buttonKey: const ValueKey('events-add'),
              heroTag: 'events-add',
              stepsAside: true,
              scroll: _calendar ? _monthScroll : _listScroll,
              page: _page,
              label: copy(ne: 'कार्यक्रम थप्नुहोस्', en: 'Add event'),
              onPressed: _add)
          : null,
      // Rows arriving move the dates too.
      body: Semantics(
        sortKey: const OrdinalSortKey(1),
        explicitChildNodes: true,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _addButton.currentState?.settle();
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              _addButton.currentState?.scrolled(notification);
              return false;
            },
            child: KeyedSubtree(key: _page, child: view),
          ),
        ),
      ),
    );
  }

  List<Widget> _severalList(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final page = _severalPage;
    final nepali = context.usesNepali;
    final children = <Widget>[
      _clear(FamilyFilterChips(
        api: widget.api,
        selectedFamilyId: _filterFamilyId,
        allCount: _filterFamilyId == null &&
                page != null &&
                !page.eventsUnavailable &&
                !page.directoryUnavailable
            ? _severalItems.length
            : null,
        onSelect: _selectFamilyFilter,
      )),
      const SizedBox(height: 10),
      _clear(Row(
        children: [
          IconButton(
            key: const ValueKey('events-month-prev'),
            tooltip: copy(ne: 'अघिल्लो महिना', en: 'Previous month'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _shiftMonths(-1),
            icon: const AppIcon(AppGlyph.back),
          ),
          Expanded(
            child: Text(
              adMonthRangeLabel(_fromMonth, _toMonth, nepali: nepali),
              key: const ValueKey('events-month-range'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            key: const ValueKey('events-month-next'),
            tooltip: copy(ne: 'अर्को महिना', en: 'Next month'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _shiftMonths(1),
            icon: const AppIcon(AppGlyph.next),
          ),
        ],
      )),
    ];

    if (_severalLoading) {
      children.add(const LoadingRows(count: 4));
      return children;
    }

    if (page?.directoryUnavailable == true) {
      children.add(_clear(HeritageEmpty(
        icon: AppGlyph.peopleOff,
        message: copy(
          ne: 'परिवारको सूची अहिले उपलब्ध छैन।',
          en: 'Your family list is temporarily unavailable.',
        ),
        action: TextButton(style: context.redWords, 
          onPressed: _loadSeveral,
          child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
        ),
      )));
    } else if (_severalFailed && _severalItems.isEmpty) {
      children.add(_clear(HeritageEmpty(
        icon: AppGlyph.eventOff,
        message: copy(
          ne: 'कार्यक्रम अहिले उपलब्ध छैन।',
          en: 'Events are temporarily unavailable.',
        ),
        action: TextButton(style: context.redWords, 
          onPressed: _loadSeveral,
          child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
        ),
      )));
    } else if (page?.eventsUnavailable == true) {
      children.add(_clear(HeritageEmpty(
        icon: AppGlyph.eventOff,
        message: copy(
          ne: 'कार्यक्रम अहिले उपलब्ध छैन।',
          en: 'Events could not be loaded right now.',
        ),
        action: TextButton(style: context.redWords, 
          onPressed: _loadSeveral,
          child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
        ),
      )));
    } else if (_severalItems.isEmpty) {
      children.add(HeritageEmpty(
        icon: AppGlyph.event,
        message: copy(
          ne: 'यी महिनामा कुनै पारिवारिक कार्यक्रम छैन।',
          en: 'No family events in these months.',
        ),
      ));
    } else {
      String? previousMonth;
      for (final item in _severalItems) {
        final month = item.adMonth ?? _fromMonth;
        if (month != previousMonth) {
          previousMonth = month;
          children.add(Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Semantics(
              header: true,
              child: Text(
                nepali
                    ? adMonthHeading(month, nepali: true)
                    : adMonthHeading(month, nepali: false).toUpperCase(),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.marigoldInk,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ));
        }
        children.add(_severalEventCard(context, item));
      }

      if (_severalFailed) {
        children.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            copy(
              ne: 'थप कार्यक्रम ल्याउन सकिएन।',
              en: 'Could not load more events right now.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(color: colors.accent),
          ),
        ));
      }

      if (page?.hasMore == true) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 10),
          child: _clear(SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: const ValueKey('events-load-more'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _severalLoadingMore
                  ? null
                  : () => _loadSeveral(loadMore: true),
              child: Text(_severalLoadingMore
                  ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                  : copy(ne: 'अझै हेर्नुहोस्', en: 'Show more')),
            ),
          )),
        ));
      }
    }

    children.add(Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: colors.marigoldSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                copy(
                  ne: 'जन्मदिन र पूजाका मिति आफैं देखिन्छन्',
                  en: 'Birthdays and puja dates show automatically',
                ),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: colors.text, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            AppIcon(AppGlyph.bell,
                size: 20, color: colors.marigoldInk),
          ],
        ),
      ),
    ));
    return children;
  }

  Widget _severalEventCard(BuildContext context, SeveralEventItem item) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final colors = context.colors;
    final nepali = context.usesNepali;
    final tone = familyTone(context, widget.api, item.familyId);
    final familyLabel = severalFamilyLabel(
      widget.api,
      item.familyId,
      item.familyName,
      nepali: nepali,
    );
    final bs = item.bsDay;
    final ymd = item.nepalDateYmd;
    final monthShort = bs != null
        ? context.bsMonthName(bs.month)
        : (ymd != null
            ? adMonthHeading(ymd.substring(0, 7), nepali: nepali)
            : '');
    final dayNumber = bs != null
        ? context.bsNumber(bs.day)
        : (ymd != null
            ? localDigits('${int.tryParse(ymd.substring(8, 10)) ?? ''}',
                nepali: nepali)
            : '–');
    final title = item.title ??
        switch (item.kind) {
          SeveralEventKind.birthday =>
            copy(ne: 'जन्मदिन', en: 'Birthday'),
          SeveralEventKind.remembrance =>
            copy(ne: 'सम्झना दिन', en: 'Remembrance day'),
          SeveralEventKind.event =>
            copy(ne: 'पारिवारिक कार्यक्रम', en: 'Family event'),
        };
    final schedule = item.schedule;
    final dateText = schedule != null
        ? daySpan(context, schedule)
        : item.isEvent && item.date != null && item.date!.contains('T')
            ? friendlyEventDateTime(item.date!, nepali: nepali)
            : (ymd != null ? friendlyDateOnly(ymd, nepali: nepali) : null);
    final next = schedule == null ? null : nextProgramLine(context, schedule);
    final details = <String>[
      if (item.isBirthday) copy(ne: 'जन्मदिन', en: 'Birthday'),
      if (item.isRemembrance) copy(ne: 'सम्झना दिन', en: 'Remembrance day'),
      if (dateText != null && dateText.isNotEmpty) dateText,
      if (next != null) next,
      if (schedule == null && item.location != null) item.location!,
    ].join(' · ');

    return SoftCard(
      key: ValueKey('several-event-${item.uniqueKey}'),
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(
          item.isEvent
              ? CalendarEventDetailScreen(
                  api: widget.api,
                  eventId: item.id,
                  familyId: item.familyId,
                )
              : item.isRemembrance
                  ? SeveralRemembranceScreen(api: widget.api, item: item)
                  : PersonDetailScreen(
                  personId: item.id,
                  apiService: widget.api,
                  familyId: item.familyId,
                ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: tone.wash,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (monthShort.isNotEmpty)
                      Text(
                        monthShort,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tone.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    Text(
                      dayNumber,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: tone.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FamilyTag(
                      api: widget.api,
                      familyId: item.familyId,
                      label: familyLabel,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: item.isCancelled ? colors.muted : colors.text,
                        decoration: item.isCancelled
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (item.isCancelled)
                      Text(
                        copy(ne: 'कार्यक्रम रद्द भयो', en: 'Cancelled'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (details.isNotEmpty)
                      Text(
                        details,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.muted),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _list(BuildContext context, FamilyDatesLoadResult dates) {
    final copy = context.launchText;
    final headings = {
      FamilyDateBucket.today: copy(ne: 'आज', en: 'Today'),
      FamilyDateBucket.tomorrow: copy(ne: 'भोलि', en: 'Tomorrow'),
      FamilyDateBucket.thisWeek: copy(ne: 'यो हप्ता', en: 'This week'),
      FamilyDateBucket.later: copy(ne: 'पछि', en: 'Later'),
    };
    FamilyDateBucket? previous;
    final children = <Widget>[];
    if (dates.eventsFailed) {
      children.add(_clear(HeritageEmpty(
        icon: AppGlyph.eventOff,
        message: copy(
            ne: 'कार्यक्रम अहिले उपलब्ध छैन।',
            en: 'Events are temporarily unavailable.'),
        action: TextButton(style: context.redWords, 
            onPressed: () {
              setState(() => _dates = null);
              _load();
            },
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry'))),
      )));
    } else if (dates.isEmpty) {
      // Events have no far edge, so this means nothing at all is coming.
      children.add(HeritageEmpty(
        icon: AppGlyph.event,
        message: copy(
            ne: 'आउँदो पारिवारिक मिति अहिले कुनै छैन',
            en: 'No family dates coming up'),
        detail: widget.api.authToken != null
            ? copy(
                ne: 'पूजा वा भेटघाट थपेर परिवारलाई बोलाउनुहोस्।',
                en: 'Add a puja or a gathering and invite the family.')
            : null,
      ));
    }
    for (final item in dates.items) {
      if (item.bucket != previous) {
        previous = item.bucket;
        children.add(Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Semantics(
            header: true,
            child: Text(headings[item.bucket]!,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(color: context.colors.muted)),
          ),
        ));
      }
      // Each date on a card of its own.
      children.add(SoftCard(
          margin: const EdgeInsets.symmetric(vertical: 5),
          clipBehavior: Clip.antiAlias,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: FamilyDateTile(
        key: ValueKey('family-date-${item.kind.name}-${item.id}'),
        api: widget.api,
        item: item,
        isCurrent: () =>
            mounted && widget.api.pushSessionGeneration == _session,
        showReply: true,
        onOpen: () => _open(item.isBirthday
            ? PersonDetailScreen(personId: item.id, apiService: widget.api)
            : CalendarEventDetailScreen(api: widget.api, eventId: item.id)),
      ))));
    }
    // A row like the ones above it, with an arrow: it opens a page.
    children.add(_clear(SoftCard(
        key: const ValueKey('events-past'),
        margin: const EdgeInsets.only(top: 16),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: () =>
                _open(PastEventsScreen(api: widget.api, now: widget.now)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(children: [
                  Expanded(
                      child: Text(copy(ne: 'बितेका कार्यक्रम', en: 'Past events'),
                          style: Theme.of(context).textTheme.titleMedium)),
                  const SizedBox(width: 8),
                  const RowArrow(),
                ]),
              ),
            ),
          ),
        ))));
    return children;
  }
}
