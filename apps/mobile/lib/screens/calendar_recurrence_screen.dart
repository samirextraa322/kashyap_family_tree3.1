import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../localization/launch_copy.dart';
import '../widgets/look/look_parts.dart';
import 'calendar_session_guard.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/localized_counter.dart';
import '../widgets/look/quiet_loading.dart';

class CalendarRecurrenceScreen extends StatefulWidget {
  final GenealogyApiService api;
  final Map? source;
  const CalendarRecurrenceScreen({super.key, required this.api, this.source});
  @override
  State<CalendarRecurrenceScreen> createState() => _CalendarRecurrenceScreenState();
}

class _CalendarRecurrenceScreenState extends State<CalendarRecurrenceScreen> with CalendarSessionGuard<CalendarRecurrenceScreen> {
  @override
  GenealogyApiService get calendarApi => widget.api;
  @override
  void clearCalendarSession() {
    _expired=true; _items=[]; _next=null; _preview=null;
    _reference.clear(); _reason.clear(); _time.clear(); _year.clear();
    _consent=false; _policy=null; _busy=false; _errorKey='sessionChanged'; _errorText=null;
  }
  final _reference = TextEditingController();
  final _reason = TextEditingController();
  final _time = TextEditingController(text: '09:00');
  final _year = TextEditingController();
  String? _owner, _policy, _next, _errorKey, _errorText;
  bool _busy = false, _queue = false, _consent = false, _expired = false;
  List<dynamic> _items = [];
  Map? _preview;
  /// The button an error belongs above: 'propose', a row's id, or null (top).
  Object? _at;
  Object? _previewRow;

  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'sessionChanged' => calendarSessionChangedMessage(nepali: context.usesNepali),
      'proposeRequired' => copy(
          ne: 'सहमति, नीति, समय र प्रमाण आवश्यक',
          en: 'Consent, policy, time and evidence required',
        ),
      'reasonShort' => copy(
          ne: 'कारण कम्तीमा १० अक्षर',
          en: 'Reason needs at least 10 characters',
        ),
      _ => _errorText,
    };
  }

  @override
  void initState() {
    super.initState();
    _owner = widget.api.chatAccountId;
    final nepal = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 45));
    _year.text = '${nepal.year + 1}';
    _run(() => _load());
  }
  bool _current() => checkCalendarSession();
  @override
  void dispose() {
    for (final c in [_reference, _reason, _time, _year]) { c.dispose(); }
    super.dispose();
  }
  Future<dynamic> _request(String suffix, {Map<String, dynamic>? data}) {
    if (!_current()) throw StateError('Session changed');
    return widget.api.requestJson('/calendar/recurrences$suffix', method: data == null ? 'GET' : 'POST', data: data, boundAccountId: _owner);
  }
  Future<void> _load({bool more = false}) async {
    final query = Uri(queryParameters: {'queue': '$_queue', if (more && _next != null) 'after': _next!}).query;
    final page = await _request('?$query') as Map;
    if (!_current()) return;
    setState(() { _items = more ? [..._items, ...page['items'] as List] : page['items'] as List; _next = page['nextAfter'] as String?; });
  }
  Future<void> _run(Future<void> Function() action, [Object? at]) async {
    if (_busy || !_current()) return;
    setState(() { _at = at; _busy = true; _errorKey = null; _errorText = null; _preview = null; });
    try { await action(); }
    catch (e) { if (mounted && _current()) setState(() { _errorKey = null; _errorText = friendlyError(e, nepali: context.usesNepali); }); }
    finally { if (_current()) setState(() => _busy = false); }
  }
  Future<void> _propose() async {
    if (!_consent || _policy == null || _reference.text.trim().length < 10 || !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(_time.text)) {
      setState(() { _errorKey = 'proposeRequired'; _errorText = null; }); return;
    }
    await _request('', data: {'sourceEventId': widget.source!['id'], 'sourceVersion': widget.source!['version'], 'localTime': _time.text, 'leapDayPolicy': _policy, 'sourceRef': _reference.text.trim(), 'consent': true});
    if (!_current()) return;
    setState(() { _consent = false; _reference.clear(); });
    await _load();
  }
  Future<void> _decide(Map row, String decision) async {
    final reason = _reason.text.trim();
    if (reason.length < 10) { setState(() { _errorKey = 'reasonShort'; _errorText = null; }); return; }
    await _request('/${row['id']}/decisions', data: {'version': row['version'], 'decision': decision, 'reason': reason});
    await _load();
  }
  String _leapText(BuildContext context, Object? policy) {
    final copy = context.launchText;
    return switch (policy) {
      'SKIP_YEAR' => copy(ne: 'अधिवर्ष नभए छोड्ने', en: 'Skips non-leap years'),
      'FEBRUARY_28' => copy(ne: 'अधिवर्ष नभए फेब्रुअरी २८', en: 'February 28 in non-leap years'),
      'MARCH_01' => copy(ne: 'अधिवर्ष नभए मार्च १', en: 'March 1 in non-leap years'),
      _ => '',
    };
  }

  String _stateText(BuildContext context, Object? state) {
    final copy = context.launchText;
    return switch (state) {
      'PENDING' => copy(ne: 'स्वीकृति बाँकी', en: 'Waiting for approval'),
      'APPROVED' => copy(ne: 'स्वीकृत', en: 'Approved'),
      'REJECTED' => copy(ne: 'अस्वीकृत', en: 'Rejected'),
      'WITHDRAWN' => copy(ne: 'फिर्ता लिइएको', en: 'Withdrawn'),
      _ => copy(ne: 'अवस्था उपलब्ध छैन', en: 'Status unavailable'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    Widget errorBox() => Container(
          key: const ValueKey('recurrence-error'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: context.colors.softPeach,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            errorMessage!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.accent),
          ),
        );
    return Scaffold(
    appBar: AppBar(
      title: BarTitle(copy(ne: 'वार्षिक निजी सम्झना', en: 'Annual reminders')),
    ),
    body: !calendarSessionCurrent ? Center(child: Text(calendarSessionChangedMessage(nepali: usesNepali))) : ListView(padding: const EdgeInsets.all(20), children: [
      Text(copy(
        ne: 'अरूले जाँचेर स्वीकृत गरेपछि अर्को वर्षदेखि निजी सम्झना आउँछ। तिथि र सांस्कृतिक नियम अहिले उपलब्ध छैनन्।',
        en: 'Private reminders start next year after another person approves them. Cultural dates are not available yet.',
      )),
      const SizedBox(height: 12),
      if (errorMessage != null && (_at == null || _expired)) errorBox(),
      if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: BusyLine()),
      if (!_expired) ...[
        if (widget.source != null) ...[
          Text('${widget.source!['title']} · v${widget.source!['version']}'),
          const SizedBox(height: 10),
          TextField(controller: _time, enabled: !_busy, decoration: InputDecoration(labelText: copy(ne: 'नेपाल समय HH:mm', en: 'Nepal time HH:mm'))),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(isExpanded: true, initialValue: _policy, decoration: InputDecoration(labelText: copy(ne: 'फेब्रुअरी २९ नीति', en: 'Leap-day policy')), items: [
            DropdownMenuItem(value: 'SKIP_YEAR', child: Text(copy(ne: 'वर्ष छोड्ने', en: 'Skip non-leap year'))),
            DropdownMenuItem(value: 'FEBRUARY_28', child: Text(copy(ne: 'फेब्रुअरी २८', en: 'February 28'))),
            DropdownMenuItem(value: 'MARCH_01', child: Text(copy(ne: 'मार्च १', en: 'March 1'))),
          ], onChanged: _busy ? null : (v) => setState(() => _policy = v)),
          const SizedBox(height: 10),
          TextField(controller: _reference, enabled: !_busy, maxLength: 500, buildCounter: localizedCounter, decoration: InputDecoration(labelText: copy(ne: 'मिति प्रमाण सन्दर्भ', en: 'Date evidence reference'))),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: _consent, title: Text(copy(ne: 'निजी सम्झनामा सहमति', en: 'Consent to private reminders')), onChanged: _busy ? null : (v) => setState(() => _consent = v ?? false)),
          if (errorMessage != null && _at == 'propose') errorBox(),
          FilledButton(onPressed: _busy ? null : () => _run(_propose, 'propose'), child: Text(copy(ne: 'जाँच्न पठाउनुहोस्', en: 'Send for approval'))),
          const SizedBox(height: 16),
        ],
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _queue, title: Text(copy(ne: 'समीक्षा सूची', en: 'Review list')), subtitle: Text(copy(ne: 'अधिकृत व्यवस्थापक मात्र', en: 'Authorized admins only')), onChanged: _busy ? null : (v) { setState(() { _queue = v; _items = []; _next = null; }); _run(() => _load()); }),
        const SizedBox(height: 8),
        TextField(controller: _reason, enabled: !_busy, maxLength: 1000, buildCounter: localizedCounter, decoration: InputDecoration(labelText: copy(ne: 'कारण', en: 'Reason'))),
        const SizedBox(height: 10),
        TextField(controller: _year, enabled: !_busy, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: copy(ne: 'हेर्ने साल (सन् २०००–२०९०)', en: 'Preview year (2000–2090)'))),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(style: context.redWords, onPressed: _busy ? null : () => _run(() => _load()), child: Text(copy(ne: 'फेरि लोड गर्नुहोस्', en: 'Reload proposals'))),
        ),
        ..._items.map((row) => Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${friendlyDateTime(row['source_date'], nepali: usesNepali)} · ${row['local_time']} ${copy(ne: 'नेपाल समय', en: 'Nepal time')} · ${_leapText(context, row['leap_policy'])} · ${_stateText(context, row['state'])} · ${copy(ne: 'संस्करण', en: 'Version')} ${row['version']}'),
          Text('${row['source_ref']}'),
          Text('${copy(ne: 'मूल कार्यक्रमको संस्करण', en: 'Source event version')}: ${row['source_version']}'),
          if (_preview != null && _previewRow == row['id']) Text('${_preview!['year']}: ${_preview!['startsAt'] ?? copy(ne: 'यो वर्ष सम्झना छैन', en: 'No occurrence')} · Asia/Kathmandu · ${_preview!['deliveryEnabled'] == true ? copy(ne: 'पठाउन योग्य', en: 'Delivery eligible') : copy(ne: 'पठाइँदैन', en: 'Delivery blocked')}', key: const ValueKey('recurrence-preview')),
          if (errorMessage != null && _at == row['id']) errorBox(),
          Wrap(children: [
            TextButton(style: context.redWords, onPressed: _busy ? null : () => _run(() async {
              final year = _year.text.trim();
              if (!RegExp(r'^\d{4}$').hasMatch(year) || int.parse(year) < 2000 || int.parse(year) > 2090) throw const FormatException('Supported AD year required');
              final preview = await _request('/${row['id']}/preview?year=$year') as Map;
              if (_current()) setState(() { _preview = preview; _previewRow = row['id']; });
            }, row['id']), child: Text(copy(ne: 'पूर्वावलोकन', en: 'Preview'))),
            if (_queue) ...['APPROVED', 'REJECTED'].map((decision) => (decision == 'APPROVED' ? FilledButton.new : TextButton.new)(style: decision == 'APPROVED' ? null : context.refusal, onPressed: _busy ? null : () => _run(() => _decide(row as Map, decision), row['id']), child: Text(decision == 'APPROVED' ? copy(ne: 'स्वीकृत', en: 'Approve') : copy(ne: 'अस्वीकृत', en: 'Reject'))))
            else if (['PENDING', 'APPROVED'].contains(row['state'])) TextButton(onPressed: _busy ? null : () => _run(() => _decide(row as Map, 'WITHDRAWN'), row['id']), child: Text(copy(ne: 'सहमति फिर्ता', en: 'Withdraw'))),
          ]),
        ])))),
        if (_next != null) TextButton(style: context.redWords, onPressed: _busy ? null : () => _run(() => _load(more: true)), child: Text(copy(ne: 'थप प्रस्ताव', en: 'More proposals'))),
      ],
    ]),
  );
  }
}
