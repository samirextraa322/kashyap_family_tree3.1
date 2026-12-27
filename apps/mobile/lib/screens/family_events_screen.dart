import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/family_dates.dart';
import '../widgets/stale_notice.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_date_tile.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/nepal_day.dart';
import 'calendar_event_detail_screen.dart';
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

  /// Set while the list is the saved copy and the server could not be reached.
  DateTime? _staleAt;
  int _request = 0;
  bool _calendar = false;
  final _listScroll = ScrollController(), _monthScroll = ScrollController();
  final _page = GlobalKey();
  final _addButton = GlobalKey<PageActionButtonState>();

  /// Told when an event was added, for the month view.
  final _added = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    _listScroll.dispose();
    _monthScroll.dispose();
    _added.dispose();
    super.dispose();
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
      _staleAt = null;
    });
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    if (widget.api.authToken == null) return;
    final session = widget.api.pushSessionGeneration;
    bool current() =>
        mounted &&
        request == _request &&
        widget.api.pushSessionGeneration == session;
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
    setState(() {
      _dates = kept?.result ?? result;
      _staleAt = kept?.at;
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) await _load();
  }

  /// The new event opens at once, so it can be shared with the family.
  Future<void> _add() async {
    final id = await addCalendarEvent(context, widget.api);
    if (!mounted) return;
    _added.value++;
    if (id == null) return _load();
    await _open(CalendarEventDetailScreen(api: widget.api, eventId: id));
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
    final dates = _dates?.asOf(widget.now?.call());
    // Any signed-in member may create an event; hide it until events load.
    final canCreate = signedIn && dates != null && !dates.eventsFailed;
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
                icon: Icons.lock_outline,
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
      body: NotificationListener<ScrollMetricsNotification>(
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
        icon: Icons.event_busy,
        message: copy(
            ne: 'कार्यक्रम अहिले उपलब्ध छैन।',
            en: 'Events are temporarily unavailable.'),
        action: TextButton(
            onPressed: () {
              setState(() => _dates = null);
              _load();
            },
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry'))),
      )));
    } else if (dates.isEmpty) {
      // Events have no far edge, so this means nothing at all is coming.
      children.add(HeritageEmpty(
        icon: Icons.event_outlined,
        message: copy(
            ne: 'आउँदो पारिवारिक मिति अहिले कुनै छैन',
            en: 'No family dates coming up'),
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
                  AppIcon(AppGlyph.next,
                      size: 22, color: context.colors.muted),
                ]),
              ),
            ),
          ),
        ))));
    return children;
  }
}
