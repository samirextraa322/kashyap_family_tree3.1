import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/family_dates.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/family_date_tile.dart';
import '../widgets/heritage.dart';
import 'calendar_event_detail_screen.dart';
import 'calendar_events_screen.dart';
import 'nepali_calendar_screen.dart';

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
    with WidgetsBindingObserver {
  late int _session;
  FamilyDatesLoadResult? _dates;
  int _request = 0;
  bool _calendar = false;
  bool _wishing = false;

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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  void _sessionChanged() {
    if (!mounted || widget.api.pushSessionGeneration == _session) return;
    setState(() {
      _session = widget.api.pushSessionGeneration;
      _dates = null;
      _wishing = false;
    });
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    if (widget.api.authToken == null) return;
    final session = widget.api.pushSessionGeneration;
    final result =
        await loadUpcomingFamilyDates(widget.api, now: widget.now?.call());
    if (!mounted ||
        request != _request ||
        widget.api.pushSessionGeneration != session) {
      return;
    }
    setState(() => _dates = result);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) await _load();
  }

  Future<void> _sendWishes(FamilyDateItem item) async {
    if (_wishing) return;
    _wishing = true;
    final session = widget.api.pushSessionGeneration;
    try {
      await sendBirthdayWishes(
        context: context,
        api: widget.api,
        personId: item.id,
        isCurrent: () =>
            mounted && widget.api.pushSessionGeneration == session,
      );
    } finally {
      _wishing = false;
    }
  }

  Widget _switch(BuildContext context) {
    final copy = context.launchText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SegmentedButton<bool>(
        key: const ValueKey('events-view-switch'),
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
              value: false,
              icon: const Icon(Icons.view_agenda_outlined),
              label: Text(copy(ne: 'आउँदा', en: 'Upcoming'))),
          ButtonSegment(
              value: true,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(copy(ne: 'पात्रो', en: 'Calendar'))),
        ],
        selected: {_calendar},
        onSelectionChanged: (selection) {
          setState(() => _calendar = selection.first);
          if (!_calendar) _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_calendar) {
      return NepaliCalendarScreen(
        key: ValueKey('events-calendar-$_session'),
        api: widget.api,
        showBackButton: widget.showBackButton,
        messagesAction: widget.messagesAction,
        header: _switch(context),
      );
    }
    final copy = context.launchText;
    final signedIn = widget.api.authToken != null;
    final dates = _dates;
    // Any signed-in member may create an event; hide it until events load.
    final canCreate = signedIn && dates != null && !dates.eventsFailed;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.showBackButton,
        title: Text(copy(ne: 'कार्यक्रम', en: 'Events')),
        actions: [
          if (widget.messagesAction != null) widget.messagesAction!,
        ],
      ),
      // Outside the scroll area, so the button never covers a row.
      bottomNavigationBar: canCreate
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Align(
                  alignment: Alignment.centerRight,
                  heightFactor: 1,
                  child: FloatingActionButton.extended(
                    key: const ValueKey('events-add'),
                    heroTag: 'events-add',
                    onPressed: () =>
                        _open(CalendarEventsScreen(apiService: widget.api)),
                    icon: const Icon(Icons.add),
                    label: Text(
                        copy(ne: 'कार्यक्रम थप्नुहोस्', en: 'Add event')),
                  ),
                ),
              ),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            _switch(context),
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
              const LinearProgressIndicator()
            else ..._list(context, dates),
          ],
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
      children.add(HeritageEmpty(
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
      ));
    } else if (dates.isEmpty) {
      children.add(HeritageEmpty(
        icon: Icons.event_outlined,
        message: copy(
            ne: 'अर्को ३० दिनमा कुनै पारिवारिक मिति छैन',
            en: 'No family dates in the next 30 days'),
      ));
    }
    for (final item in dates.items) {
      if (item.bucket != previous) {
        previous = item.bucket;
        children.add(Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(headings[item.bucket]!,
                style: Theme.of(context).textTheme.titleLarge),
          ),
        ));
      }
      children.add(FamilyDateTile(
        key: ValueKey('family-date-${item.kind.name}-${item.id}'),
        item: item,
        showReply: true,
        onOpen: item.isBirthday
            ? null
            : () => _open(
                CalendarEventDetailScreen(api: widget.api, eventId: item.id)),
        onSendWishes: item.isBirthday ? () => _sendWishes(item) : null,
      ));
    }
    return children;
  }
}
