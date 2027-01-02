import '../localization/bs_calendar_labels.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../widgets/app_dialog.dart';
import '../widgets/notification_invite.dart';
import '../services/bs_calendar.dart';
import '../services/event_names.dart';
import '../services/calendar_time.dart';
import '../services/friendly_time.dart';
import '../services/several_events.dart';
import '../widgets/family_places_view.dart';
import 'calendar_event_card.dart';
import 'event_card_preview_sheet.dart';
import 'calendar_event_form_widgets.dart';
import 'calendar_audience_picker.dart';
import 'calendar_session_guard.dart';
import 'event_guests_row.dart';
import '../services/event_days.dart';
import '../services/review_features.dart';
import 'events/days/day_editor.dart';
import 'events/days/day_words.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'calendar_event_detail_screen.dart';
import '../services/genealogy_api_service.dart';
import '../localization/calendar_labels.dart';
import '../widgets/event_party_size.dart';
import '../widgets/family_date_picker.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/page_action_button.dart';
import '../widgets/nepal_day.dart';
import '../widgets/stale_notice.dart';

/// The last choice of who sees a new event, kept per account on this phone.
/// Only "family or chosen people" and "private" are ever kept: "everyone" is
/// chosen again each time, so nothing goes to the whole community by habit.
String _audienceKey(GenealogyApiService api) =>
    'new_event_audience_${api.chatAccountId}';

Future<bool> _lastWasPrivate(GenealogyApiService api) async {
  try {
    return await SharedPreferencesAsync().getString(_audienceKey(api)) ==
        'PRIVATE';
  } catch (_) {
    return false;
  }
}

Future<void> _rememberAudience(GenealogyApiService api,
    {required bool private, required bool community}) async {
  try {
    final preferences = SharedPreferencesAsync();
    community
        ? await preferences.remove(_audienceKey(api))
        : await preferences.setString(
            _audienceKey(api), private ? 'PRIVATE' : 'FAMILY');
  } catch (_) {
    // Forgetting the choice only means starting at "family" next time.
  }
}

/// Opens the add-event form from any screen. Returns the new event's id, or
/// null when nothing was added.
Future<String?> addCalendarEvent(
    BuildContext context, GenealogyApiService api,
    {String title = '', ValueSetter<String?>? onCreatedFamily}) async {
  // An earlier save with an unknown outcome is settled on the full screen.
  if (api.hasPendingCalendarCreate) {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => CalendarEventsScreen(apiService: api)));
    return null;
  }
  return Navigator.push(
      context,
      _formRoute(CalendarEventsScreen._form(api,
          title: title, onCreatedFamily: onCreatedFamily)));
}

/// Opens the edit or cancel form for one event from any screen.
Future<void> manageCalendarEvent(
    BuildContext context, GenealogyApiService api, Map<String, dynamic> event,
    {bool cancel = false, FamilyOperation? family}) async {
  await Navigator.push(
      context,
      _formRoute(
          CalendarEventsScreen._form(api, event: event, cancel: cancel, family: family)));
}

/// See-through, so the screen the member came from stays behind the form.
Route<String> _formRoute(Widget child) => PageRouteBuilder<String>(
    opaque: false,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) => child);

final _lastEventDay = DateTime.utc(2099, 12, 31);

/// The typed "2027-01-02 10:00" as a wall clock, or null.
DateTime? _wallText(String text) =>
    DateTime.tryParse('${text.trim().replaceFirst(' ', 'T')}Z');

class CalendarEventsScreen extends StatefulWidget {
  final GenealogyApiService apiService;

  final DateTime? preferredAdDate;
  const CalendarEventsScreen({super.key, required this.apiService, this.preferredAdDate})
      : _formOnly = false,
        _title = '',
        _event = null,
        _cancel = false,
        _onCreatedFamily = null,
        _family = null;

  const CalendarEventsScreen._form(this.apiService,
      {Map<String, dynamic>? event,
      bool cancel = false,
      String title = '',
      ValueSetter<String?>? onCreatedFamily,
      FamilyOperation? family})
      : preferredAdDate = null,
        _title = title,
        _formOnly = true,
        _event = event,
        _cancel = cancel,
        _onCreatedFamily = onCreatedFamily,
        _family = family;

  /// Shows one form over the previous screen, then closes itself.
  final bool _formOnly;
  final Map<String, dynamic>? _event;
  final bool _cancel;
  final ValueSetter<String?>? _onCreatedFamily;
  final FamilyOperation? _family;

  /// Words already filled in for a new event.
  final String _title;

  @override
  State<CalendarEventsScreen> createState() => _CalendarEventsScreenState();
}

class _CalendarEventsScreenState extends State<CalendarEventsScreen> with CalendarSessionGuard<CalendarEventsScreen>, NepalDayWatcher {
  @override
  GenealogyApiService get calendarApi => widget.apiService;
  int _epoch = 0;
  bool _resolvingCreate = false;
  DialogRoute<dynamic>? _activeDialog;

  static const _quickEvents = [
    ('puja', 'पूजा', 'Puja'),
    ('wedding', 'विवाह', 'Wedding'),
    ('bratabandha', 'व्रतबन्ध', 'Bratabandha'),
    ('birthday', 'जन्मदिन', 'Birthday'),
    ('gathering', 'भेटघाट', 'Gathering'),
    ('other', 'अन्य', 'Other'),
  ];
  VoidCallback? _clearDialogDraft;

  @override
  void clearCalendarSession() {
    _epoch++;
    _resolvingCreate = false;
    _events = [];
    _staleAt = null;
    _savingRsvps.clear();
    _blockedEdits.clear();
    _errorKey = 'sessionChanged';
    _loading = false;
    _clearDialogDraft?.call();
    final dialog = _activeDialog;
    if (dialog != null && dialog.isActive) dialog.navigator?.removeRoute(dialog);
    _activeDialog = null;
  }
  bool _loading = true;
  List<dynamic> _events = [];
  DateTime? _staleAt;
  String? _errorKey;
  final Set<String> _savingRsvps = {};
  final Set<String> _blockedEdits = {};

  @override
  void initState() {
    super.initState();
    if (widget._formOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runForm());
    } else {
      _loadEvents();
    }
  }

  String? _createdId;

  final _scroll = ScrollController();
  final _page = GlobalKey();
  final _addButton = GlobalKey<PageActionButtonState>();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// What the member just saved, offered for sharing. Null for private events.
  Map<String, dynamic>? _justSaved;

  Future<void> _runForm() async {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final event = widget._event;
    try {
      if (event == null) {
        await _create();
      } else {
        await _manage(event, cancel: widget._cancel);
      }
    } finally {
      if (route != null && route.isActive) {
        if (route.isCurrent) {
          navigator.pop(_createdId);
        } else {
          navigator.removeRoute(route);
        }
      }
    }
  }

  Future<void> _loadEvents() async {
    if (widget._formOnly || !checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _loading = _events.isEmpty;
      _errorKey = null;
    });
    if (_events.isEmpty) {
      final saved = await widget.apiService.lastSeen.get('/calendar/events');
      if (epoch == _epoch && checkCalendarSession() && saved?.value is List) {
        final rows = saved!.value as List;
        setState(() {
          _events = [
            ...rows.where((e) => e is! Map || !calendarEventIsOver(e)),
            ...rows.where((e) => e is Map && calendarEventIsOver(e)),
          ];
          _loading = false;
        });
      }
    }

    try {
      final events = await widget.apiService.getCalendarEvents();
      if (epoch == _epoch && checkCalendarSession()) { setState(() {
        // What is still to come first; finished events after it.
        _events = [
          ...events.where((e) => e is! Map || !calendarEventIsOver(e)),
          ...events.where((e) => e is Map && calendarEventIsOver(e)),
        ];
        _staleAt = null;
        _blockedEdits.clear();
      }); }
    } catch (error) {
      final status = failureStatus(error);
      final refused = status == 401 || status == 403 || status == 404;
      final saved = refused
          ? null
          : await widget.apiService.lastSeen.get('/calendar/events');
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() {
          if (!refused && saved != null && _events.isNotEmpty) {
            _staleAt = saved.at;
            _errorKey = null;
          } else {
            _staleAt = null;
            _errorKey = 'loadFailed';
          }
        });
      }
    } finally {
      if (epoch == _epoch && checkCalendarSession()) { setState(() {
        _loading = false;
      }); }
    }
  }

  Future<void> _rsvp(String eventId, String response) async {
    if (!checkCalendarSession() || _savingRsvps.contains(eventId)) return;
    setState(() => _savingRsvps.add(eventId));
    try {
      final shown = _events
          .whereType<Map>()
          .where((event) => event['id'] == eventId)
          .firstOrNull;
      final seenVersion = shown?['version'] as int?;
      await widget.apiService.rsvpEvent(eventId, response,
          seenVersion: seenVersion);
      markNotificationWorthyAct(widget.apiService);
      await widget.apiService.eventRsvpOutbox.discard(eventId);
      if (!checkCalendarSession()) return;
      await _loadEvents();
    } catch (error) {
      if (isConnectionProblem(error) && widget.apiService.chatAccountId != null) {
        final shown = _events
            .whereType<Map>()
            .where((event) => event['id'] == eventId)
            .firstOrNull;
        await widget.apiService.eventRsvpOutbox.enqueue(
          eventId: eventId,
          response: response,
          seenVersion: shown?['version'] as int?,
        );
        if (mounted && checkCalendarSession()) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(context.launchText(
                  ne: 'पठाइनेछ। इन्टरनेट आएपछि पठाइनेछ।',
                  en: 'Will be sent when you have internet.'))));
        }
        return;
      }
      // Refused because the event moved on: show how it is now.
      if (error is ApiRequestException && error.statusCode == 409) {
        await widget.apiService.eventRsvpOutbox.discard(eventId);
        await _loadEvents();
      }
      if (mounted && checkCalendarSession()) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(isConnectionProblem(error)
            ? offlineMessage(nepali: context.usesNepali)
            : context.launchText(
            ne: 'तपाईंको जवाफ सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
            en: 'Your reply was not saved. Please try again.'))));
      }
    } finally {
      if (checkCalendarSession()) { setState(() => _savingRsvps.remove(eventId)); }
    }
  }

  Future<bool> _resolvePendingCreate() async {
    if (!checkCalendarSession() || _resolvingCreate || !widget.apiService.hasPendingCalendarCreate) return false;
    final labels = calendarLabels(nepali: context.usesNepali);
    setState(() => _resolvingCreate = true);
    try {
      final outcome = await widget.apiService.resolveCalendarCreate();
      if (!checkCalendarSession()) return false;
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(labels[outcome == 'CREATED' ? 'createRecovered' : 'createClosed']!))); }
      await _loadEvents();
      return checkCalendarSession();
    } catch (_) {
      if (mounted && checkCalendarSession()) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(labels['createFailed']!))); }
      return false;
    } finally { if (checkCalendarSession()) { setState(() => _resolvingCreate = false); } }
  }

  Future<void> _create() async {
    if (!checkCalendarSession() || _activeDialog != null) return;
    final initialLabels = calendarLabels(nepali: context.usesNepali);
    if (widget.apiService.hasPendingCalendarCreate) {
      try {
        await widget.apiService.createCalendarEvent();
        if (checkCalendarSession()) {
          await _loadEvents();
        }
      } catch (_) {
        if (mounted && checkCalendarSession()) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(initialLabels['createFailed']!)));
        }
      }
      return;
    }
    if (!mounted) return;
    // An earlier message would sit on top of the form's main button.
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final title = TextEditingController(text: widget._title);
    final description = TextEditingController();
    final location = TextEditingController();
    var eventType = 'GENERAL_EVENT';
    String? quick, filledTitle;
    final several = widget.apiService.familyPlaces.several;
    String? targetFamilyId = several
        ? await loadLastPostFamily(widget.apiService)
        : null;
    if (!mounted || !checkCalendarSession()) return;
    FamilyOperation? targetOp = targetFamilyId != null
        ? widget.apiService.captureFamilyFor(targetFamilyId)
        : null;
    // Family or chosen people, unless the member kept to private last time.
    var privateEvent = targetOp != null
        ? await targetOp.run(() => _lastWasPrivate(widget.apiService))
        : await _lastWasPrivate(widget.apiService);
    if (!mounted || !checkCalendarSession()) return;
    var community = false;
    DateTime? selected;
    var reminder = false;
    var askPartySize = false;
    var busy = false;
    var submitted = false;
    var moreOpen = false;
    // DAYS-116: asked only while the form is open; nothing waits for it.
    final capabilities = widget.apiService.capabilities();
    var manyDays = false;
    final drafts = <DayDraft>[];
    var dayErrors = <DayDraft, String>{};
    final daysField = GlobalKey();
    String? daysError;
    EventDaysApi? daysApi;
    ({String? familyId, List<DayDraft> drafts})? keepWay;
    String? error;
    String? titleError, descriptionError, locationError, dateError, audienceError;
    Map<String, dynamic>? audience;
    final titleField = GlobalKey();
    final descriptionField = GlobalKey();
    final locationField = GlobalKey();
    final dateField = GlobalKey();
    final audienceField = GlobalKey();
    final errorBox = GlobalKey();
    void reveal(GlobalKey key) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = key.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(target,
              alignment: 0.1, duration: const Duration(milliseconds: 200));
        }
      });
    }
    _clearDialogDraft = () {
      title.clear();
      description.clear();
      location.clear();
      selected = null;
      drafts.clear();
      audience = null;
      privateEvent = false;
      community = false;
    };
    try {
      final route = DialogRoute<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, update) {
              final usesNepali = context.usesNepali;
              final copy = context.launchText;
              final labels = calendarLabels(nepali: usesNepali);
              Future<void> choosePeople() async {
                if (!dialogContext.mounted ||
                    !checkCalendarSession() ||
                    busy ||
                    _activeDialog?.isCurrent != true) {
                  return;
                }
                update(() {
                  community = false;
                  privateEvent = false;
                  audienceError = null;
                });
                FocusManager.instance.primaryFocus?.unfocus();
                final picked = await Navigator.of(dialogContext)
                    .push<Map<String, dynamic>>(MaterialPageRoute(
                        builder: (_) => CalendarAudiencePicker(
                            api: widget.apiService,
                            familyId: targetFamilyId,
                            startWithPeople: true,
                            initial:
                                audience?['choice'] as AudienceChoice?)));
                if (dialogContext.mounted &&
                    checkCalendarSession() &&
                    picked != null) {
                  update(() {
                    audience = picked;
                    community = false;
                    privateEvent = false;
                    audienceError = null;
                    final invited = {
                      for (final guest in _dayGuests(context, picked)) guest.id
                    };
                    for (final day in drafts) {
                      day.guests = day.guests?.intersection(invited);
                    }
                  });
                }
              }
              final audienceSection = <Widget>[
                          Text(
                              key: audienceField,
                              copy(
                                  ne: 'कसले देख्न सक्छ?',
                                  en: 'Who can see it'),
                              style: Theme.of(context).textTheme.titleMedium),
                          CalendarAudienceOption(
                              key:
                                  const ValueKey('calendar-audience-invited'),
                              title: copy(
                                  ne: 'परिवार वा छानिएका मानिस',
                                  en: 'Family or chosen people'),
                              subtitle: copy(
                                  ne: 'नातेदार वा तपाईंले छानेका मानिस',
                                  en: 'Relatives, or people you choose'),
                              selected: !community && !privateEvent,
                              onTap: busy || submitted ? null : choosePeople),
                          if (!community && !privateEvent)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                  start: 40, bottom: 8),
                              child: Column(
                                  key: const ValueKey('calendar-chosen'),
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (audience != null) ...[
                                      Text(_guestNames(dialogContext, audience!),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall),
                                      Text(_guestCount(dialogContext, audience!),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall),
                                    ],
                                    OutlinedButton.icon(
                                        key: const ValueKey(
                                            'calendar-choose-people'),
                                        onPressed: busy || submitted
                                            ? null
                                            : choosePeople,
                                        icon: const AppIcon(AppGlyph.addPerson),
                                        label: Text(audience == null
                                            ? copy(
                                                ne: 'मानिस छान्नुहोस्',
                                                en: 'Choose people')
                                            : copy(
                                                ne: 'फेर्नुहोस्',
                                                en: 'Change'))),
                                    if (audienceError != null)
                                      Text(audienceError!,
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error)),
                                  ]),
                            ),
                          CalendarAudienceOption(
                              key: const ValueKey(
                                  'calendar-audience-community'),
                              title: copy(
                                  ne: 'मेरो परिवारका सबै जना',
                                  en: 'Everyone in my family'),
                              subtitle: copy(
                                  ne: 'सबैले देख्छन्, तर कसैलाई खबर जाँदैन। खबर पठाउन मानिस छान्नुहोस्।',
                                  en: 'Everyone can see it, but nobody gets a message. To send invitations, choose people.'),
                              selected: community,
                              onTap: busy || submitted
                                  ? null
                                  : () {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() {
                                          community = true;
                                          privateEvent = false;
                                          audience = null;
                                          audienceError = null;
                                          for (final day in drafts) {
                                            day.guests = null;
                                          }
                                        });
                                      }
                                    }),
                          CalendarAudienceOption(
                              key: const ValueKey('calendar-private-event'),
                              title: copy(
                                  ne: 'निजी · तपाईं मात्र',
                                  en: 'Private · only you'),
                              subtitle: copy(
                                  ne: 'अरू कसैले देख्दैनन्',
                                  en: 'Nobody else can see it'),
                              selected: privateEvent,
                              onTap: busy || submitted
                                  ? null
                                  : () {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() {
                                          community = false;
                                          privateEvent = true;
                                          audience = null;
                                          audienceError = null;
                                          for (final day in drafts) {
                                            day.guests = null;
                                          }
                                        });
                                      }
                                    }),
                          if (audience != null)
                            TextButton(
                                onPressed: busy || submitted
                                    ? null
                                    : () {
                                        if (dialogContext.mounted &&
                                            checkCalendarSession() &&
                                            !busy &&
                                            !submitted) {
                                          update(() {
                                            audience = null;
                                            audienceError = null;
                                          });
                                        }
                                      },
                                child: Text(copy(
                                    ne: 'यो सूची हटाउनुहोस्',
                                    en: 'Remove this list'))),
              ];
              return _askBeforeLosing(
                  dialogContext,
                  busy: busy,
                  // Once sent, the request is kept for trying again.
                  typed: () =>
                      !submitted &&
                      (title.text.trim() != widget._title.trim() ||
                          description.text.trim().isNotEmpty ||
                          location.text.trim().isNotEmpty ||
                          selected != null ||
                          drafts.any((day) => !day.isEmpty) ||
                          audience != null),
                  child: Scaffold(
                  key: const ValueKey('calendar-create-form'),
                  appBar: AppBar(
                    automaticallyImplyLeading: false,
                    // Smaller rather than cut, beside Close on a narrow phone.
                    title: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(labels['create']!)),
                    actions: [
                          // Never larger than the page's own title, which shrinks to fit.
                          MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.3,
                            child: TextButton.icon(
                              // Leaving is not an action to be red.
                              style: TextButton.styleFrom(
                                  foregroundColor: dialogContext.colors.muted),
                              onPressed: busy
                                  ? null
                                  : () {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          _activeDialog?.isCurrent == true) {
                                        Navigator.maybePop(dialogContext);
                                      }
                                    },
                              icon: const AppIcon(AppGlyph.close, size: 20),
                              label: Text(labels['close']!))),
                    ],
                  ),
                  // The buttons sit inside the body so the keyboard never
                  // covers them.
                  body: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (targetFamilyId != null) ...[
                            FamilyTargetPicker(
                              api: widget.apiService,
                              selectedFamilyId: targetFamilyId!,
                              enabled: !busy && !submitted,
                              titleNe: 'कहाँ थप्ने',
                              titleEn: 'Add in',
                              onSelect: (id) async {
                                if (id == targetFamilyId ||
                                    busy ||
                                    submitted) {
                                  return;
                                }
                                final nextOp = widget.apiService
                                    .captureFamilyFor(id);
                                final nextPrivate = await nextOp.run(
                                    () => _lastWasPrivate(widget.apiService));
                                if (!dialogContext.mounted ||
                                    !checkCalendarSession()) {
                                  return;
                                }
                                update(() {
                                  targetFamilyId = id;
                                  targetOp = nextOp;
                                  audience = null;
                                  audienceError = null;
                                  privateEvent = nextPrivate;
                                });
                              },
                            ),
                            const SizedBox(height: 14),
                          ],
                          // A shortcut for typing, never required. It fills the
                          // title and one of the two everyday event types.
                          Wrap(spacing: 8, runSpacing: 4, children: [
                            for (final (id, ne, en) in _quickEvents)
                              ChoiceChip(
                                  key: ValueKey('calendar-quick-$id'),
                                  label: Text(copy(ne: ne, en: en)),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.padded,
                                  selected: quick == id,
                                  onSelected: busy || submitted
                                      ? null
                                      : (_) {
                                          if (!dialogContext.mounted ||
                                              !checkCalendarSession() ||
                                              busy ||
                                              submitted) {
                                            return;
                                          }
                                          update(() {
                                            // Words the member typed stay.
                                            if (title.text.trim().isEmpty ||
                                                title.text == filledTitle) {
                                              title.text = id == 'other'
                                                  ? ''
                                                  : copy(ne: ne, en: en);
                                              filledTitle = title.text;
                                              titleError = null;
                                            }
                                            quick = id;
                                            eventType = id == 'gathering'
                                                ? 'COMMUNITY_MEETING'
                                                : 'GENERAL_EVENT';
                                          });
                                        }),
                          ]),
                          const SizedBox(height: 16),
                          KeyedSubtree(
                              key: titleField,
                              child: TextField(
                                  key: const ValueKey('calendar-title'),
                                  controller: title,
                                  enabled: !busy && !submitted,
                                  onChanged: (_) {
                                    if (titleError != null) {
                                      update(() => titleError = null);
                                    }
                                  },
                                  decoration: InputDecoration(
                                      labelText: labels['title'],
                                      errorText: titleError,
                                      errorMaxLines: 3,
                                      border: const OutlineInputBorder()))),
                          FutureBuilder<Capabilities>(
                              future: capabilities,
                              builder: (context, found) {
                                if (found.data?.eventDays != true) {
                                  return const SizedBox.shrink();
                                }
                                return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const SizedBox(height: 8),
                                      for (final (value, key, ne, en) in const [
                                        (false, 'calendar-one-day', 'एक दिन', 'One day'),
                                        (true, 'calendar-many-days', 'धेरै दिन', 'Several days'),
                                      ])
                                        Semantics(
                                          inMutuallyExclusiveGroup: true,
                                          checked: manyDays == value,
                                          child: ListTile(
                                            key: ValueKey(key),
                                            contentPadding: EdgeInsets.zero,
                                            enabled: !busy && !submitted,
                                            onTap: () => update(() {
                                              manyDays = value;
                                              dateError = null;
                                              daysError = null;
                                            }),
                                            leading: AppIcon(
                                                manyDays == value
                                                    ? AppGlyph.ringChosen
                                                    : AppGlyph.ring,
                                                color: manyDays == value
                                                    ? context.colors.accent
                                                    : null),
                                            title: Text(copy(ne: ne, en: en)),
                                          ),
                                        ),
                                    ]);
                              }),
                          if (!manyDays) ...[
                          const SizedBox(height: 16),
                          KeyedSubtree(
                              key: dateField,
                              child: CalendarDateTimeField(
                                  label: labels['time']!,
                                  placeholder: copy(
                                      ne: 'छान्न थिच्नुहोस्',
                                      en: 'Tap to choose'),
                                  value: selected == null
                                      ? null
                                      : context.chosenDayAndTime(selected!),
                                  errorText: dateError,
                                  helperText: labels['dateNote'],
                                  onTap: busy || submitted
                                      ? null
                                      : () async {
                                          if (!dialogContext.mounted ||
                                              !checkCalendarSession() ||
                                              busy ||
                                              _activeDialog?.isCurrent !=
                                                  true) {
                                            return;
                                          }
                                          FocusManager.instance.primaryFocus
                                              ?.unfocus();
                                          final today =
                                              nepalWallClock(DateTime.now());
                                          final earliest = DateTime.utc(
                                              today.year,
                                              today.month,
                                              today.day);
                                          final preferred =
                                              widget.preferredAdDate;
                                          final date =
                                              (await showFamilyDatePicker(
                                            context,
                                            initial: selected ??
                                                (preferred != null &&
                                                        !preferred.isBefore(
                                                            earliest) &&
                                                        !preferred.isAfter(
                                                            _lastEventDay)
                                                    ? preferred
                                                    : earliest.add(
                                                        const Duration(
                                                            days: 1))),
                                            first: earliest,
                                            last: _lastEventDay,
                                            startInBs: usesNepali,
                                          ))
                                                  ?.ad;
                                          if (date == null ||
                                              !context.mounted ||
                                              !checkCalendarSession()) {
                                            return;
                                          }
                                          final time = await showTimePicker(
                                              context: context,
                                              initialTime: selected == null
                                                  ? const TimeOfDay(
                                                      hour: 10, minute: 0)
                                                  : TimeOfDay.fromDateTime(
                                                      selected!));
                                          if (time != null &&
                                              context.mounted &&
                                              checkCalendarSession()) {
                                            update(() {
                                              selected = DateTime.utc(
                                                  date.year,
                                                  date.month,
                                                  date.day,
                                                  time.hour,
                                                  time.minute);
                                              dateError = null;
                                            });
                                          }
                                        })),
                          const SizedBox(height: 16),
                          KeyedSubtree(
                              key: locationField,
                              child: TextField(
                                  key: const ValueKey('calendar-location'),
                                  controller: location,
                                  enabled: !busy && !submitted,
                                  onChanged: (_) {
                                    if (locationError != null) {
                                      update(() => locationError = null);
                                    }
                                  },
                                  decoration: InputDecoration(
                                      labelText: labels['location'],
                                      errorText: locationError,
                                      errorMaxLines: 3,
                                      border: const OutlineInputBorder()))),
                          const SizedBox(height: 16),
                          ],
                          if (!manyDays) ...audienceSection,
                          if (manyDays) ...[
                            const SizedBox(height: 8),
                            ...audienceSection,
                            const SizedBox(height: 16),
                            KeyedSubtree(
                                key: daysField,
                                child: drafts.isEmpty
                                    ? EventTemplatePicker(
                                        key: ValueKey(
                                            'day-templates-$targetFamilyId'),
                                        days: daysApi = EventDaysApi(
                                            widget.apiService, targetOp),
                                        familyId: targetFamilyId,
                                        enabled: !busy && !submitted,
                                        onPick: (picked) => update(() {
                                              drafts.addAll(picked);
                                              daysError = null;
                                            }))
                                    : DayListEditor(
                                        drafts: drafts,
                                        guests: community || privateEvent
                                            ? const []
                                            : _dayGuests(context, audience),
                                        enabled: !busy && !submitted,
                                        errors: dayErrors,
                                        onChanged: () => update(() {}))),
                            if (drafts.isNotEmpty && !submitted)
                              TextButton(
                                  key: const ValueKey('day-start-again'),
                                  onPressed: busy
                                      ? null
                                      : () async {
                                          if (drafts.any((d) => !d.isEmpty) &&
                                              !await _startAgain(
                                                  dialogContext)) {
                                            return;
                                          }
                                          if (dialogContext.mounted &&
                                              checkCalendarSession()) {
                                            update(() {
                                              drafts.clear();
                                              dayErrors = {};
                                            });
                                          }
                                        },
                                  child: Text(copy(
                                      ne: 'अर्को सुझावबाट सुरु गर्ने',
                                      en: 'Start again from a suggestion'))),
                            if (daysError != null)
                              Text(daysError!,
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.error)),
                          ],
                          const SizedBox(height: 8),
                          Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton.icon(style: context.redWords, 
                                  key: const ValueKey('calendar-more-options'),
                                  onPressed: () =>
                                      update(() => moreOpen = !moreOpen),
                                  icon: AppIcon(moreOpen
                                      ? AppGlyph.collapse
                                      : AppGlyph.expand),
                                  label: Text(copy(
                                      ne: 'थप विकल्प', en: 'More options')))),
                          if (moreOpen) ...[
                          const SizedBox(height: 8),
                          if (quick == null || quick == 'other')
                          KeyedSubtree(
                              key: ValueKey('type-$eventType'),
                              child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              key: const ValueKey('calendar-event-type'),
                              initialValue: eventType,
                              decoration: InputDecoration(
                                  labelText: labels['eventType'],
                                  border: const OutlineInputBorder()),
                              items: [
                                DropdownMenuItem(
                                    value: 'GENERAL_EVENT',
                                    child: Text(labels['generalEvent']!,
                                        overflow: TextOverflow.ellipsis)),
                                DropdownMenuItem(
                                    value: 'COMMUNITY_MEETING',
                                    child: Text(labels['communityMeeting']!,
                                        overflow: TextOverflow.ellipsis))
                              ],
                              onChanged: busy || submitted
                                  ? null
                                  : (value) {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() => eventType = value!);
                                      }
                                    })),
                          const SizedBox(height: 16),
                          KeyedSubtree(
                              key: descriptionField,
                              child: TextField(
                                  key: const ValueKey('calendar-description'),
                                  controller: description,
                                  enabled: !busy && !submitted,
                                  minLines: 2,
                                  maxLines: 4,
                                  onChanged: (_) {
                                    if (descriptionError != null) {
                                      update(() => descriptionError = null);
                                    }
                                  },
                                  decoration: InputDecoration(
                                      labelText: labels['description'],
                                      errorText: descriptionError,
                                      errorMaxLines: 3,
                                      border: const OutlineInputBorder()))),
                          const SizedBox(height: 16),
                          const SizedBox(height: 8),
                          if (!manyDays)
                          CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(labels['reminder']!),
                              value: reminder,
                              onChanged: busy || submitted
                                  ? null
                                  : (value) {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() => reminder = value ?? false);
                                      }
                                    }),
                          if (!privateEvent)
                            EventPartySizeToggle(
                              value: askPartySize,
                              onChanged: busy || submitted
                                  ? null
                                  : (value) {
                                      if (dialogContext.mounted &&
                                          checkCalendarSession() &&
                                          !busy &&
                                          !submitted) {
                                        update(() => askPartySize = value);
                                      }
                                    },
                            ),
                          ],
                          if (error != null)
                            Text(error!,
                                key: errorBox,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                        ],
                      ),
                    ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          if (submitted)
                            TextButton(style: context.redWords, 
                                onPressed: busy
                                    ? null
                                    : () async {
                                        if (!dialogContext.mounted ||
                                            !checkCalendarSession() ||
                                            busy ||
                                            _activeDialog?.isCurrent != true) {
                                          return;
                                        }
                                        update(() => busy = true);
                                        final resolved =
                                            await _resolvePendingCreate();
                                        if (dialogContext.mounted &&
                                            checkCalendarSession()) {
                                          if (resolved) {
                                            Navigator.pop(dialogContext);
                                          } else {
                                            update(() => busy = false);
                                          }
                                        }
                                      },
                                child: Text(labels['resolveCreate']!)),
                          FilledButton(
                              key: const ValueKey('calendar-create-save'),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      if (!dialogContext.mounted ||
                                          !checkCalendarSession() ||
                                          busy ||
                                          _activeDialog?.isCurrent != true) {
                                        return;
                                      }
                                      final trimmedTitle = title.text.trim();
                                      final expiry = !submitted &&
                                              audience != null
                                          ? DateTime.tryParse(
                                              audience!['expiresAt'] as String)
                                          : null;
                                      final expired = !submitted &&
                                          audience != null &&
                                          (expiry == null ||
                                              !expiry.isAfter(DateTime.now()));
                                      update(() {
                                        error = null;
                                        titleError = trimmedTitle.isEmpty
                                            ? labels['titleRequired']
                                            : trimmedTitle.length > 255
                                                ? labels['titleLimit']
                                                : null;
                                        dateError =
                                            !manyDays && selected == null
                                                ? labels['required']
                                                : null;
                                        dayErrors = manyDays
                                            ? dayProblems(context, drafts)
                                            : {};
                                        daysError = manyDays && drafts.isEmpty
                                            ? copy(
                                                ne: 'कार्यक्रमको सूची बनाउनुहोस्।',
                                                en: 'Make the list of programs.')
                                            : null;
                                        audienceError = expired
                                            ? labels['audienceExpired']
                                            : !community &&
                                                    !privateEvent &&
                                                    audience == null
                                                ? copy(
                                                    ne: 'कसले देख्ने भनेर परिवार वा मानिस छान्नुहोस्।',
                                                    en: 'Choose the family or people who should see it.')
                                                : null;
                                        descriptionError =
                                            description.text.trim().length >
                                                    10000
                                                ? labels['descriptionLimit']
                                                : null;
                                        locationError = !manyDays &&
                                                location.text.trim().length >
                                                    255
                                            ? labels['locationLimit']
                                            : null;
                                      });
                                      if (descriptionError != null) {
                                        update(() => moreOpen = true);
                                      }
                                      final invalid = titleError != null
                                          ? titleField
                                          : dateError != null
                                              ? dateField
                                              : audienceError != null
                                                  ? audienceField
                                                  : descriptionError != null
                                                      ? descriptionField
                                                      : locationError != null
                                                          ? locationField
                                                          : daysError != null
                                                              ? daysField
                                                              : null;
                                      if (invalid != null) {
                                        reveal(invalid);
                                        return;
                                      }
                                      // The list shows the card itself.
                                      if (dayErrors.isNotEmpty) return;
                                      update(() {
                                        busy = true;
                                        submitted = true;
                                        error = null;
                                      });
                                      try {
                                        final chosenTarget = targetFamilyId;
                                        final chosenOp = targetOp;
                                        final eventPayload = {
                                          'title': title.text.trim(),
                                          'description':
                                              description.text.trim(),
                                          if (!manyDays)
                                            'location': location.text.trim(),
                                          'eventType': eventType,
                                          'audienceScope': privateEvent
                                              ? 'PRIVATE'
                                              : community
                                                  ? 'COMMUNITY'
                                                  : 'INVITED_ONLY',
                                          if (audience != null)
                                            'audienceSelection':
                                                audience!['audienceSelection'],
                                          if (audience != null)
                                            'audiencePreviewId':
                                                audience!['audiencePreviewId'],
                                          if (manyDays)
                                            'days': [
                                              for (final day in drafts)
                                                day.toInput()
                                            ]
                                          else ...{
                                            'startsAt':
                                                nepalWallTimeToUtc(selected!)
                                                    .toIso8601String(),
                                            'reminderOffsets':
                                                reminder ? [60] : <int>[],
                                          },
                                          if (!privateEvent)
                                            if (askPartySize) 'askPartySize': true,
                                        };
                                        final created = chosenOp != null
                                            ? await chosenOp.run(() => widget
                                                .apiService
                                                .createCalendarEvent(
                                                    eventPayload))
                                            : await widget.apiService
                                                .createCalendarEvent(
                                                    eventPayload);
                                        if (!checkCalendarSession()) return;
                                        markNotificationWorthyAct(
                                            widget.apiService);
                                        if (chosenOp != null) {
                                          await chosenOp.run(() =>
                                              _rememberAudience(
                                                  widget.apiService,
                                                  private: privateEvent,
                                                  community: community));
                                        } else {
                                          await _rememberAudience(
                                              widget.apiService,
                                              private: privateEvent,
                                              community: community);
                                        }
                                        if (chosenTarget != null) {
                                          await rememberLastPostFamily(
                                              widget.apiService, chosenTarget);
                                          widget._onCreatedFamily
                                              ?.call(chosenTarget);
                                        }
                                        _createdId = created is Map
                                            ? created['id']?.toString()
                                            : null;
                                        if (manyDays) {
                                          keepWay = (
                                            familyId: chosenTarget,
                                            drafts: [
                                              for (final d in drafts) d.copy()
                                            ]
                                          );
                                        }
                                        _justSaved = privateEvent
                                            ? null
                                            : {
                                                'title': title.text.trim(),
                                                'invitedCount':
                                                    audience?['recipientCount'],
                                                if (manyDays)
                                                  'schedule':
                                                      _draftSchedule(drafts)
                                                else ...{
                                                  'location':
                                                      location.text.trim(),
                                                  'startsAt':
                                                      nepalWallTimeToUtc(
                                                              selected!)
                                                          .toIso8601String(),
                                                },
                                              };
                                        if (dialogContext.mounted) {
                                          Navigator.pop(dialogContext);
                                        }
                                        if (!widget._formOnly) {
                                          await _loadEvents();
                                        }
                                      } catch (failure) {
                                        if (dialogContext.mounted &&
                                            checkCalendarSession()) {
                                          final offline = isConnectionProblem(failure)
                                              ? offlineMessage(nepali: context.usesNepali)
                                              : failure is ApiRequestException &&
                                                      (failure.errorCode
                                                              ?.startsWith(
                                                                  'EVENT_DAY') ??
                                                          false)
                                                  ? friendlyError(failure,
                                                      nepali: context.usesNepali)
                                                  : null;
                                          update(() {
                                            busy = false;
                                            error = offline ?? labels['createFailed'];
                                          });
                                          reveal(errorBox);
                                        }
                                      }
                                    },
                              child: Text(
                                  // The button says what it does: this one tells people.
                                  privateEvent
                                      ? labels['save']!
                                      : community
                                          ? copy(
                                              // Seen by all, sent to nobody.
                                              ne: 'परिवारलाई देखाउनुहोस्',
                                              en: 'Show to the family')
                                          : switch (audience?['recipientCount']) {
                                              final num count when count > 0 => copy(
                                                  ne: localDigits('$count जनालाई बोलाउनुहोस्', nepali: true),
                                                  en: count == 1 ? 'Invite 1 person' : 'Invite $count people'),
                                              _ => labels['save']!,
                                            },
                                  textAlign: TextAlign.center)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ));
            }),
      );
      _activeDialog = route;
      await Navigator.of(context).push(route);
      await route.completed;
      final saved = _justSaved;
      _justSaved = null;
      final way = keepWay;
      if (way != null && mounted && checkCalendarSession()) {
        await offerToKeepTemplate(
            context, daysApi ?? EventDaysApi(widget.apiService, targetOp),
            way.familyId, way.drafts);
      }
      if (saved != null && mounted && checkCalendarSession()) {
        await showEventCardPreview(context, event: saved, justSaved: true);
      }
    } finally {
      _activeDialog = null;
      _clearDialogDraft = null;
      title.dispose();
      description.dispose();
      location.dispose();
      if (checkCalendarSession()) {
        setState(() {});
      }
    }
  }

  /// The invited people who may be chosen for a single day.
  List<DayGuest> _dayGuests(
          BuildContext context, Map<String, dynamic>? audience) =>
      [
        for (final guest in (audience?['recipients'] as List? ?? const []))
          if (guest is Map && guest['personId'] is String)
            DayGuest(
                guest['personId'] as String,
                personNameIn(guest, context.usesNepali, guest['name']) ?? ''),
      ];

  /// The first and last day of what was just saved, for the card to share.
  static Map<String, dynamic>? _draftSchedule(List<DayDraft> drafts) {
    final days = [for (final d in drafts) if (d.day != null) d.day!]..sort();
    if (days.isEmpty) return null;
    String iso(DateTime day) => day.toIso8601String().substring(0, 10);
    return {
      'dayCount': drafts.length,
      'first': {'date': iso(days.first)},
      'last': {'date': iso(days.last)},
    };
  }

  Future<bool> _startAgain(BuildContext context) async =>
      await showDialog<bool>(
          context: context,
          builder: (dialog) {
            final copy = dialog.launchText;
            return AppDialog(
              scrollable: true,
              title: Text(copy(
                  ne: 'यो सूची हटाएर फेरि सुरु गर्ने?',
                  en: 'Remove this list and start again?')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(copy(ne: 'फेरि सुरु', en: 'Start again'))),
              ],
            );
          }) ==
      true;

  Future<void> _manage(Map event, {bool cancel = false}) async {
    if (!checkCalendarSession() || _activeDialog != null || _blockedEdits.contains(event['id'])) return;
    final title = TextEditingController(text: cancel ? '' : event['title'] as String? ?? '');
    final ordinary = !cancel && ['GENERAL_EVENT', 'COMMUNITY_MEETING'].contains(event['eventType']);
    final description = TextEditingController(text: ordinary ? event['description'] as String? ?? '' : '');
    final location = TextEditingController(text: ordinary ? event['location'] as String? ?? '' : '');
    final hasDays = EventSchedule.of(event) != null;
    final canReschedule = ordinary && !hasDays && event['startsAt'] != null && event['recurrenceRuleId'] == null;
    final start = TextEditingController(text: canReschedule ? nepalWallClock(DateTime.parse(event['startsAt'] as String)).toIso8601String().substring(0,16).replaceFirst('T', ' ') : '');
    var timeChanged = false;
    var askPartySize = event['askPartySize'] == true;
    var busy = false, needsReload = false;
    var moreOpen = description.text.isNotEmpty;
    String? error, titleError, descriptionError, locationError, startError;
    final titleField = GlobalKey();
    final descriptionField = GlobalKey();
    final locationField = GlobalKey();
    final startField = GlobalKey();
    // The buttons stay put while the form scrolls, so a failure is scrolled to.
    final failureBox = GlobalKey();
    void reveal(GlobalKey key) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = key.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(target,
              alignment: 0.1, duration: const Duration(milliseconds: 200));
        }
      });
    }
    _clearDialogDraft = () {title.clear(); description.clear(); location.clear(); start.clear();};
    final was = [title.text, description.text, location.text, start.text];
    try {
      final route = DialogRoute<void>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (context, update) {
        final copy = context.launchText;
        final labels = calendarLabels(nepali: context.usesNepali);
        return _askBeforeLosing(
          dialogContext,
          busy: busy,
          typed: () => !needsReload && (title.text != was[0] || description.text != was[1] ||
              location.text != was[2] || start.text != was[3]),
          child: AppDialog(
        scrollable: true,
        title: Text(cancel
            ? copy(ne: 'यो कार्यक्रम रद्द गर्ने?', en: 'Cancel this event?')
            : labels['edit']!),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (cancel && _toldOf(event) > 0) Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(copy(
                ne: '${localDigits('${_toldOf(event)}', nepali: true)} जनालाई खबर गरिनेछ।',
                en: _toldOf(event) == 1 ? '1 person will be told.' : '${_toldOf(event)} people will be told.'))),
          KeyedSubtree(key: titleField, child: TextField(key: const ValueKey('calendar-title'), controller: title, enabled: !busy,
            onChanged: (_) { if (titleError != null) update(() => titleError = null); },
            decoration: InputDecoration(labelText: cancel
                ? copy(ne: 'कारण', en: 'Reason')
                : labels['title'],
              // Below the box, where a small phone does not cut it off.
              helperText: cancel ? copy(ne: 'खाली छोड्न सकिन्छ', en: 'You can leave it empty') : null,
              helperMaxLines: 3, errorText: titleError, errorMaxLines: 3, border: const OutlineInputBorder()))),
          if(canReschedule) ...[
            const SizedBox(height: 12),
            KeyedSubtree(key: startField, child: KeyedSubtree(key: const ValueKey('calendar-edit-pick'), child: CalendarDateTimeField(
                  label: labels['time']!,
                  placeholder: copy(ne: 'छान्न थिच्नुहोस्', en: 'Tap to choose'),
                  value: _wallText(start.text) == null ? null : context.chosenDayAndTime(_wallText(start.text)!),
                  errorText: startError,
                  helperText: labels['dateNote'],
                  onTap: busy || needsReload ? null : () async {
                    FocusManager.instance.primaryFocus?.unfocus();
                    final current = _wallText(start.text);
                    final now = nepalWallClock(DateTime.now());
                    final picked = await showFamilyDatePicker(
                      context,
                      initial: current,
                      first: DateTime.utc(now.year, now.month, now.day),
                      last: _lastEventDay,
                      startInBs: context.usesNepali,
                    );
                    if (picked == null || !context.mounted || !checkCalendarSession()) return;
                    final time = await showTimePicker(
                      context: context,
                      initialTime: current == null
                          ? const TimeOfDay(hour: 10, minute: 0)
                          : TimeOfDay.fromDateTime(current),
                    );
                    if (time == null || !context.mounted || !checkCalendarSession()) return;
                    final day = picked.ad;
                    update(() {
                      start.text = DateTime.utc(day.year, day.month, day.day, time.hour, time.minute)
                          .toIso8601String().substring(0, 16).replaceFirst('T', ' ');
                      timeChanged = true;
                    });
                  },
                ))),
          ],
          if(ordinary) ...[
            const SizedBox(height: 12),
            if (!hasDays)
            KeyedSubtree(key: locationField, child: TextField(key: const ValueKey('calendar-location'), controller: location, enabled: !busy,
              decoration: InputDecoration(labelText: labels['location'], errorText: locationError, errorMaxLines: 3, border: const OutlineInputBorder()))),
            const SizedBox(height: 8),
            Text(labels['detailsAudience']!),
            TextButton.icon(style: context.redWords, 
              key: const ValueKey('calendar-more-options'),
              onPressed: () => update(() => moreOpen = !moreOpen),
              icon: AppIcon(moreOpen ? AppGlyph.collapse : AppGlyph.expand),
              label: Text(copy(ne: 'थप विकल्प', en: 'More options'))),
            if(moreOpen) ...[
            const SizedBox(height: 8),
            KeyedSubtree(key: descriptionField, child: TextField(key: const ValueKey('calendar-description'), controller: description, enabled: !busy, minLines: 2, maxLines: 4,
              decoration: InputDecoration(labelText: labels['description'], errorText: descriptionError, errorMaxLines: 3, border: const OutlineInputBorder()))),
            if (event['audienceScope'] != 'PRIVATE')
              EventPartySizeToggle(
                value: askPartySize,
                onChanged: busy || needsReload
                    ? null
                    : (value) => update(() => askPartySize = value),
              ),
            ],
          ],
          if(!cancel && event['audienceScope'] == 'INVITED_ONLY' && event['recurrenceRuleId'] == null)
            EventGuestsRow(api: widget.apiService, eventId: event['id'] as String, enabled: !busy && !needsReload),
          if(error != null) KeyedSubtree(key: failureBox, child: Text(error!, key: const ValueKey('calendar-edit-failure'), style: TextStyle(color: Theme.of(context).colorScheme.error))),
          if(needsReload) ...[
            Text(copy(
                ne: 'यो कार्यक्रम अरू कसैले बदलेको हुन सक्छ। तपाईंले लेखेको यहीँ छ। कपी गरेर राख्न सक्नुहुन्छ।',
                en: 'Someone else may have changed this event. What you typed is still here, so you can copy it.')),
            TextButton.icon(style: context.redWords, 
              key: const ValueKey('calendar-copy-typed'),
              icon: const AppIcon(AppGlyph.copy),
              onPressed: () async {
                final typed = [
                  title.text.trim(),
                  if (_wallText(start.text) case final picked? when timeChanged)
                    friendlyWall(picked, nepali: context.usesNepali),
                  location.text.trim(),
                  description.text.trim(),
                ].where((line) => line.isNotEmpty).join('\n');
                await Clipboard.setData(ClipboardData(text: typed));
              },
              label: Text(copy(ne: 'मैले लेखेको कपी गर्नुहोस्', en: 'Copy what I typed'))),
          ],
        ]),
        actions: [SizedBox(width: double.maxFinite, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          FilledButton(onPressed: busy || needsReload ? null : () async {
            if(!dialogContext.mounted || !checkCalendarSession() || busy || needsReload || _activeDialog?.isCurrent != true) return;
            String? updatedStart;
            update(() {
              error = null; startError = null;
              final length = title.text.trim().length;
              titleError = cancel
                  ? (length > 1000 ? labels['reasonLimit'] : null)
                  : (length == 0 || length > 255 ? labels['titleLimit'] : null);
              descriptionError = ordinary && description.text.trim().length > 10000 ? labels['descriptionLimit'] : null;
              locationError = ordinary && location.text.trim().length > 255 ? labels['locationLimit'] : null;
              if(canReschedule && timeChanged) {
                try { updatedStart = nepalWallInputToUtc(start.text.trim().replaceFirst(' ', 'T')); }
                on FormatException { startError = copy(ne: 'मिति र समय फेरि छान्नुहोस्', en: 'Choose the date and time again'); }
              }
            });
            if(descriptionError != null) update(() => moreOpen = true);
            final invalid = titleError != null ? titleField
                : descriptionError != null ? descriptionField
                : locationError != null ? locationField
                : startError != null ? startField : null;
            if(invalid != null) { reveal(invalid); return; }
            update(() {busy=true; error=null;});
            try {
              Future<dynamic> save() => widget.apiService.requestJson('/calendar/events/${event['id']}${cancel ? '/cancel' : ''}', method: cancel ? 'POST' : 'PATCH',
                data: {'version': event['version'],
                  if (!cancel || title.text.trim().isNotEmpty) (cancel ? 'reason' : 'title'): title.text.trim(),
                  if(ordinary) 'description': description.text.trim(), if(ordinary && !hasDays) 'location': location.text.trim(),
                  if(ordinary && event['audienceScope'] != 'PRIVATE' && askPartySize != (event['askPartySize'] == true)) 'askPartySize': askPartySize,
                  if(updatedStart != null) 'startsAt': updatedStart});
              final family = widget._family;
              if (family == null) {
                await save();
              } else {
                await family.run(save);
              }
              if(!checkCalendarSession()) return;
              if(dialogContext.mounted) Navigator.pop(dialogContext);
              await _loadEvents();
            } catch(failure) {
              if(dialogContext.mounted && checkCalendarSession()) {
                // Only a change somebody else made (or access taken away)
                // needs a reload. Anything else: keep the words, try again.
                if(const {403, 404, 409}.contains(failureStatus(failure))) {
                  setState(() => _blockedEdits.add(event['id'] as String));
                  update(() {busy=false; needsReload=true; error=labels['editFailed'];});
                } else {
                  update(() {busy=false; error=friendlyError(failure, nepali: context.usesNepali);});
                }
                reveal(failureBox);
              }
            }
          }, child: Text(error != null && !needsReload
              ? copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')
              : cancel ? copy(ne: 'कार्यक्रम रद्द गर्नुहोस्', en: 'Cancel the event') : labels['save']!)),
          TextButton(onPressed: busy ? null : () {if(dialogContext.mounted && checkCalendarSession() && !busy && _activeDialog?.isCurrent == true) Navigator.maybePop(dialogContext);},
              style: cancel ? dialogContext.refusal : null,
              child: Text(cancel ? copy(ne: 'रद्द नगर्ने', en: 'Keep it') : labels['close']!)),
          if(needsReload) TextButton(onPressed: busy ? null : () async {
            if(!dialogContext.mounted || !checkCalendarSession() || busy || _activeDialog?.isCurrent != true) return;
            Navigator.pop(dialogContext);
            await _loadEvents();
          }, child: Text(labels['closeReload']!)),
        ]))],
      ));
      }));
      _activeDialog=route;
      await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      _activeDialog=null; _clearDialogDraft=null;
      title.dispose(); description.dispose(); location.dispose(); start.dispose();
    }
  }

  /// Back and Close ask first when something typed would be lost.
  Widget _askBeforeLosing(BuildContext dialogContext,
          {required bool busy,
          required bool Function() typed,
          required Widget child}) =>
      PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop || busy) return;
            if (typed()) {
              final copy = dialogContext.launchText;
              final leave = await showDialog<bool>(
                  context: dialogContext,
                  builder: (ask) => AppDialog(
                        scrollable: true,
                        title: Text(copy(
                            ne: 'नसुरक्षित गरी बन्द गर्ने?',
                            en: 'Close without saving?')),
                        content: Text(copy(
                            ne: 'तपाईंले लेखेको हराउनेछ।',
                            en: 'What you typed will be lost.')),
                        actions: [
                          TextButton(
                              key: const ValueKey('calendar-leave'),
                              onPressed: () => Navigator.pop(ask, true),
                              child: Text(
                                  copy(ne: 'बन्द गर्नुहोस्', en: 'Close'))),
                          FilledButton(
                              key: const ValueKey('calendar-stay'),
                              onPressed: () => Navigator.pop(ask, false),
                              child: Text(
                                  copy(ne: 'लेखिरहनुहोस्', en: 'Keep writing'))),
                        ],
                      ));
              if (leave != true) return;
            }
            if (dialogContext.mounted && checkCalendarSession()) {
              Navigator.pop(dialogContext);
            }
          },
          child: child);

  /// How many a cancellation reaches.
  int _toldOf(Map event) {
    final count = event['noticeCount'];
    if (count is int) return count;
    final invited = event['invitedUserIds'];
    return invited is List
        ? invited.where((id) => id != event['createdByUserId']).length
        : 0;
  }

  /// The first few chosen names, then how many more.
  String _guestNames(BuildContext context, Map<String, dynamic> audience) {
    final nepali = context.usesNepali;
    final names = [
      for (final guest in (audience['recipients'] as List? ?? const []))
        if (guest is Map)
          personNameIn(guest, nepali, guest['name']) ?? ''
    ]..removeWhere((name) => name.isEmpty);
    if (names.length <= 6) return names.join(', ');
    final more = localDigits('${names.length - 6}', nepali: nepali);
    return '${names.take(6).join(', ')} ${context.launchText(ne: 'र थप $more जना', en: 'and $more more')}';
  }

  String _guestCount(BuildContext context, Map<String, dynamic> audience) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final count = (audience['recipientCount'] as num).toInt();
    final waiting = (audience['unclaimedPersonCount'] as num?)?.toInt() ?? 0;
    final people = localDigits('$count', nepali: nepali);
    final extra = localDigits('$waiting', nepali: nepali);
    return [
      copy(ne: '$people जना आमन्त्रित', en: '$people invited'),
      if (waiting > 0)
        copy(ne: '$extra जनासँग एप छैन', en: '$extra without the app'),
      copy(
          ne: 'उहाँहरूले मात्र देख्नुहुन्छ', en: 'only they can see this event'),
    ].join(' · ');
  }

  void _openPage(Widget page) {
    if (!checkCalendarSession()) return;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
  }

  void _more(String action) {
    if (!checkCalendarSession()) return;
    switch (action) {
      case 'browse':
        _openPage(CalendarBrowseScreen(api: widget.apiService));
      case 'recover':
        _resolvePendingCreate();
      case 'refresh':
        _loadEvents();
    }
  }

  Future<void> _openEvent(Map event) async {
    if (!checkCalendarSession()) return;
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => CalendarEventDetailScreen(
                api: widget.apiService,
                eventId: event['id'] as String,
                onEdit: (event) => _manage(event),
                onCancel: (event) => _manage(event, cancel: true))));
    if (checkCalendarSession()) await _loadEvents();
  }

  void _act(Map event, CalendarEventAction action) {
    if (!checkCalendarSession()) return;
    switch (action) {
      case CalendarEventAction.edit:
        _manage(event);
      case CalendarEventAction.cancel:
        _manage(event, cancel: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final labels = calendarLabels(nepali: usesNepali);
    final errorMessage = _errorKey == 'sessionChanged'
        ? calendarSessionChangedMessage(nepali: usesNepali)
        : _errorKey == 'loadFailed'
            ? copy(ne: 'कार्यक्रम लोड गर्न सकिएन।', en: 'Could not load family events.')
            : null;
    final pending = widget.apiService.hasPendingCalendarCreate;
    if (widget._formOnly) return const SizedBox.shrink();
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'पारिवारिक पात्रो', en: 'Calendar')),
        actions: [
          PopupMenuButton<String>(
            key: const ValueKey('calendar-more'),
            tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
            icon: const AppIcon(AppGlyph.more),
            enabled: calendarSessionCurrent,
            onSelected: _more,
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'browse',
                  child: Text(copy(
                      ne: 'वर्ष र महिनाबाट कार्यक्रम खोज्ने',
                      en: 'Find events by year and month'))),
              if (widget.apiService.hasPendingCalendarCreate &&
                  !_resolvingCreate)
                PopupMenuItem(
                    value: 'recover', child: Text(labels['resolveCreate']!)),
              PopupMenuItem(
                  value: 'refresh',
                  child: Text(copy(ne: 'पुनः लोड गर्नुहोस्', en: 'Refresh'))),
            ],
          ),
        ],
      ),
      // The same button as on the Events tab.
      floatingActionButton: !calendarSessionCurrent
          ? null
          : PageActionButton(
              key: _addButton,
              glyph: AppGlyph.eventAdd,
              buttonKey: const ValueKey('calendar-add'),
              heroTag: 'calendar-add',
              stepsAside: true,
              scroll: _scroll,
              page: _page,
              label: pending
                  ? copy(
                      ne: 'पहिलेको प्रयास जाँच्नुहोस्',
                      en: 'Retry pending creation')
                  : labels['create']!,
              onPressed: _create),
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
          child: KeyedSubtree(key: _page, child: !calendarSessionCurrent
          ? Center(child: Text(calendarSessionChangedMessage(nepali: usesNepali)))
          : _loading && _events.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : errorMessage != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(errorMessage,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                            const SizedBox(height: 12),
                            FilledButton(
                                onPressed: _loadEvents,
                                child: Text(copy(
                                    ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry'))),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _loadEvents,
                      child: Column(
                        children: [
                          if (_staleAt != null)
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: MetaData(
                                  metaData: keepClearOfPageButton,
                                  child: StaleNotice(
                                    retryKey: 'calendar-events',
                                    savedAt: _staleAt!,
                                    onRetry: _loadEvents,
                                  )),
                            ),
                          Expanded(
                            child: ListView.builder(
                        controller: _scroll,
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: _events.isEmpty ? 1 : _events.length,
                        padding: EdgeInsets.fromLTRB(
                            12,
                            12,
                            12,
                            24 +
                                pageButtonRoom +
                                MediaQuery.paddingOf(context).bottom),
                        itemBuilder: (context, index) {
                          if (_events.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.all(32),
                              child: Text(
                                  copy(
                                      ne: 'अहिले कुनै कार्यक्रम छैन।\nपूजा, विवाह वा भेटघाट थपेर परिवारलाई बोलाउनुहोस्।',
                                      en: 'No events yet.\nAdd a puja, a wedding or a gathering and invite the family.'),
                                  textAlign: TextAlign.center),
                            );
                          }
                          final event = _events[index] as Map;
                          return CalendarEventCard(
                            event: event,
                            blocked: _blockedEdits.contains(event['id']),
                            // Nobody is asked to reply to their own event.
                            isOwnEvent: widget.apiService.chatAccountId !=
                                    null &&
                                event['createdByUserId'] ==
                                    widget.apiService.chatAccountId,
                            showReplies: widget.apiService.authToken != null &&
                                (widget.apiService.chatAccountId == null ||
                                    event['createdByUserId'] !=
                                        widget.apiService.chatAccountId),
                            onOpen: () => _openEvent(event),
                            onRsvp: _savingRsvps.contains(event['id'])
                                ? null
                                : (reply) =>
                                    _rsvp(event['id'] as String, reply),
                            onAction: (action) => _act(event, action),
                          );
                        },
                            ),
                          ),
                        ],
                      ),
                    )),
        ),
      ),
    );
  }
}

class CalendarBrowseScreen extends StatefulWidget {
  const CalendarBrowseScreen({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<CalendarBrowseScreen> createState() => _CalendarBrowseScreenState();
}

class _CalendarBrowseScreenState extends State<CalendarBrowseScreen>
    with CalendarSessionGuard<CalendarBrowseScreen> {
  int _epoch = 0;
  int? _year;
  int? _month;
  String? _next;
  String? _cursor;
  var _items = <Map<String, dynamic>>[];
  var _busy = true;
  var _failed = false;
  var _loaded = false;

  @override
  GenealogyApiService get calendarApi => widget.api;

  @override
  void clearCalendarSession() {
    _epoch++;
    _year = null;
    _month = null;
    _next = null;
    _cursor = null;
    _items = [];
    _busy = _failed = _loaded = false;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _clearResults() {
    _epoch++;
    _next = null;
    _cursor = null;
    _items = [];
    _failed = _loaded = false;
  }

  Future<void> _load([String? before]) async {
    if (!checkCalendarSession() ||
        (_year != null && !BsDay.supportedYears.contains(_year))) {
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _failed = false;
      // "Show more" adds to what is shown; anything else starts again.
      if (before == null) {
        _loaded = false;
        _items = [];
        _next = null;
      }
      _cursor = before;
    });
    final query = Uri(queryParameters: {
      if (before != null) 'before': before,
      if (_year != null) 'yearBs': _year.toString(),
      if (_month != null) 'monthBs': _month.toString(),
    }).query;
    try {
      final result = await widget.api.requestJson('/calendar/browse?$query')
          as Map<String, dynamic>;
      if (epoch != _epoch || !checkCalendarSession()) return;
      setState(() {
        _items = _byDate([
          ..._items,
          ...(result['items'] as List).cast<Map<String, dynamic>>(),
        ]);
        _next = result['nextBefore'] as String?;
        _loaded = true;
      });
    } catch (_) {
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _failed = true);
      }
    } finally {
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
          title: Text(context.launchText(
              ne: 'वर्ष र महिनाबाट', en: 'By year and month'))),
      body: !calendarSessionCurrent
          ? Center(
              child: Text(
                  calendarSessionChangedMessage(nepali: context.usesNepali)))
          : ListView(padding: const EdgeInsets.all(16), children: [
              Text(
                context.launchText(
                  ne: 'वर्ष र महिना छान्नुहोस्, अनि तलको बटन थिच्नुहोस्।',
                  en: 'Choose a year and a month, then tap the button below.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                key: const ValueKey('calendar-filter-year'),
                isExpanded: true,
                initialValue: _year ?? 0,
                decoration: InputDecoration(
                    labelText:
                        context.launchText(ne: 'वि.सं. वर्ष', en: 'BS year')),
                items: [
                  DropdownMenuItem(
                      value: 0,
                      child: Text(
                          context.launchText(ne: 'सबै वर्ष', en: 'All years'))),
                  for (final year in BsDay.supportedYears.toList().reversed)
                    DropdownMenuItem(
                        value: year, child: Text(context.bsNumber(year))),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (!checkCalendarSession() ||
                            value == null ||
                            (value != 0 &&
                                !BsDay.supportedYears.contains(value))) {
                          return;
                        }
                        setState(() {
                          _year = value == 0 ? null : value;
                          _clearResults();
                        });
                      },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _month ?? 0,
                decoration: InputDecoration(
                    labelText:
                        context.launchText(ne: 'वि.सं. महिना', en: 'BS month')),
                items: [
                  DropdownMenuItem(
                      value: 0,
                      child: Text(context.launchText(
                          ne: 'सबै महिना', en: 'All months'))),
                  for (var month = 1; month <= 12; month++)
                    DropdownMenuItem(
                        value: month, child: Text(context.bsMonthName(month))),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (!checkCalendarSession() || value == null) return;
                        setState(() {
                          _month = value == 0 ? null : value;
                          _clearResults();
                        });
                      },
              ),
              const SizedBox(height: 12),
              TextButton(style: context.redWords, 
                onPressed: _busy ? null : () => _load(),
                child: Text(context.launchText(
                    ne: 'कार्यक्रम देखाउनुहोस्', en: 'Show events')),
              ),
              if (_loaded && _items.isEmpty)
                Text(context.launchText(
                    ne: 'त्यो वर्ष र महिनामा कुनै कार्यक्रम छैन।',
                    en: 'No events in that year and month.')),
              for (final event in _items) _eventTile(event),
              if (_busy)
                Center(
                    child: CircularProgressIndicator(
                  semanticsLabel: context.launchText(
                      ne: 'कार्यक्रम लोड हुँदैछन्', en: 'Loading events'),
                ))
              else if (_failed) ...[
                Text(context.launchText(
                    ne: 'कार्यक्रम लोड गर्न सकिएन।',
                    en: 'Could not load events.')),
                TextButton(style: context.redWords, 
                    onPressed: () => _load(_cursor),
                    child: Text(context.launchText(
                        ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
              ] else if (_next != null)
                TextButton(style: context.redWords, 
                    onPressed: () => _load(_next),
                    child: Text(context.launchText(
                        ne: 'थप देखाउनुहोस्', en: 'Show more'))),
            ]),
    );
  }

  Widget _eventTile(Map<String, dynamic> event) {
    final cancelled = event['lifecycleState'] == 'CANCELLED';
    return Card(
        child: ListTile(
      title: Text(event['title'] as String),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (cancelled)
          Text(calendarLabels(nepali: context.usesNepali)['cancelled']!,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontWeight: FontWeight.w700)),
        Text(_eventDate(event)),
        if (EventSchedule.of(event) case final schedule?)
          if (nextProgramLine(context, schedule) case final next?) Text(next),
      ]),
      trailing: const AppIcon(AppGlyph.next),
      onTap: () {
        if (!checkCalendarSession()) return;
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => CalendarEventDetailScreen(
                api: widget.api, eventId: event['id'] as String)));
      },
    ));
  }

  /// Calendar order, the earliest day first. A day known only by its Tithi has
  /// no place in it and goes last.
  static List<Map<String, dynamic>> _byDate(List<Map<String, dynamic>> items) {
    DateTime? day(Map<String, dynamic> event) {
      final solar = event['solarDate'];
      final bs = solar is String ? BsDay.parse(solar)?.ad : null;
      if (bs != null) return DateTime.utc(bs.year, bs.month, bs.day);
      final start = event['startsAt'];
      final instant = start is String ? DateTime.tryParse(start) : null;
      return instant == null ? null : nepalWallClock(instant);
    }

    return items
      ..sort((a, b) {
        final x = day(a), y = day(b);
        if (x == null || y == null) {
          return x == null ? (y == null ? 0 : 1) : -1;
        }
        return x.compareTo(y);
      });
  }

  String _eventDate(Map<String, dynamic> event) {
    if (EventSchedule.of(event) != null) {
      return calendarEventDateLine(context, event);
    }
    final solar = event['solarDate'] as String?;
    final start = event['startsAt'] as String?;
    final bs = solar == null ? null : BsDay.parse(solar);
    // Both calendars, in words.
    if (start != null) return calendarEventDateLine(context, event);
    if (bs != null) {
      final ad = bs.ad;
      return [
        context.bsDate(bs),
        if (ad != null) friendlyWeekdayDate(ad, nepali: context.usesNepali, includeYear: true),
      ].join(' · ');
    }
    final year = event['tithiYearBs'] as int?;
    final month = event['tithiMonthBs'] as int?;
    final number = event['tithiNumber'] as int?;
    final paksha = switch (event['tithiPaksha']) {
      'SHUKLA' => context.launchText(ne: 'शुक्ल पक्ष', en: 'Shukla Paksha'),
      'KRISHNA' => context.launchText(ne: 'कृष्ण पक्ष', en: 'Krishna Paksha'),
      _ => '',
    };
    final unavailable = context.launchText(
        ne: 'तिथि रूपान्तरण उपलब्ध छैन', en: 'Tithi conversion unavailable');
    if (year == null ||
        month == null ||
        month < 1 ||
        month > 12 ||
        number == null) {
      return unavailable;
    }
    final recorded = context.bsMonthYear(BsDay(year, month, 1));
    return '$recorded · $paksha ${context.bsNumber(number)} · $unavailable';
  }
}
