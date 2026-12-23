import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import 'calendar_session_guard.dart';
import '../models/person.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';

class CalendarAudiencePicker extends StatefulWidget {
  final GenealogyApiService api;
  const CalendarAudiencePicker({super.key, required this.api});
  @override
  State<CalendarAudiencePicker> createState() => _CalendarAudiencePickerState();
}

class _CalendarAudiencePickerState extends State<CalendarAudiencePicker> with CalendarSessionGuard<CalendarAudiencePicker> {
  @override
  GenealogyApiService get calendarApi => widget.api;
  @override
  void clearCalendarSession() {
    _epoch++; _generation.clear(); _query.clear(); _branch=null; _ancestor=null;
    _branches=[]; _roots=[]; _preview=null; _busy=false; _errorKey='sessionChanged';
  }
  final _generation = TextEditingController();
  final _query = TextEditingController();
  String _type = 'BRANCH';
  String? _branch;
  PersonSummary? _ancestor;
  List<dynamic> _branches = [];
  List<PersonSummary> _roots = [];
  Map<String, dynamic>? _preview;
  String? _errorKey, _errorText;
  bool _busy = false;
  int _epoch = 0;

  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'sessionChanged' => calendarSessionChangedMessage(nepali: context.usesNepali),
      'chooseAudience' => copy(ne: 'समूह छान्नुहोस्', en: 'Choose a valid audience'),
      'previewExpired' => copy(ne: 'म्याद सकियो, फेरि पूर्वावलोकन गर्नुहोस्', en: 'Preview expired; preview again'),
      _ => _errorText,
    };
  }

  @override
  void initState() { super.initState(); _loadBranches(); }
  @override
  void dispose() { _epoch++; _generation.dispose(); _query.dispose(); super.dispose(); }

  void _change(VoidCallback change) {
    if (!checkCalendarSession()) return;
    _epoch++;
    setState(() {change(); _preview = null; _errorKey = null; _errorText = null; _busy = false;});
  }
  Future<void> _loadBranches() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() => _busy = true);
    try {
      final result = await widget.api.requestJson('/genealogy/branches');
      if (epoch == _epoch && checkCalendarSession()) setState(() => _branches = result as List);
    } catch (e) { if (mounted && epoch == _epoch && checkCalendarSession()) setState(() { _errorKey = null; _errorText = friendlyError(e, nepali: context.usesNepali); }); }
    finally { if (epoch == _epoch && checkCalendarSession()) setState(() => _busy = false); }
  }
  Map<String, dynamic>? _selection() {
    if (_type == 'DESCENDANTS') return _ancestor == null ? null : {'type': _type, 'ancestorPersonId': _ancestor!.id};
    if (_branch == null) return null;
    if (_type == 'GENERATION') {
      final generation = int.tryParse(_generation.text);
      if (generation == null || generation < 1 || generation > 100) return null;
      return {'type': _type, 'branchId': _branch, 'generation': generation};
    }
    return {'type': _type, 'branchId': _branch};
  }
  Future<void> _search() async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {_busy = true; _errorKey = null; _errorText = null; _roots = [];});
    try {
      final roots = await widget.api.searchPersons(query: _query.text.trim());
      if (epoch == _epoch && checkCalendarSession()) setState(() => _roots = roots);
    } catch(e) {if (mounted && epoch == _epoch && checkCalendarSession()) setState(() { _errorKey = null; _errorText = friendlyError(e, nepali: context.usesNepali); });}
    finally {if (epoch == _epoch && checkCalendarSession()) setState(() => _busy = false);}
  }
  Future<void> _resolve() async {
    if (!checkCalendarSession()) return;
    final selection = _selection();
    if (selection == null) {setState(() { _errorKey = 'chooseAudience'; _errorText = null; }); return;}
    final epoch = ++_epoch;
    setState(() {_busy = true; _errorKey = null; _errorText = null; _preview = null;});
    try {
      final result = await widget.api.requestJson('/calendar/events/preview', method: 'POST', data: {
        'audienceScope': 'INVITED_ONLY', 'audienceSelection': selection,
      });
      if (epoch != _epoch || !checkCalendarSession()) return;
      setState(() => _preview = Map<String, dynamic>.from(result as Map));
    } catch(e) {if (mounted && epoch == _epoch && checkCalendarSession()) setState(() { _errorKey = null; _errorText = friendlyError(e, nepali: context.usesNepali); });}
    finally {if (epoch == _epoch && checkCalendarSession()) setState(() => _busy = false);}
  }
  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    return Scaffold(
    appBar: AppBar(title: Text(copy(ne: 'आमन्त्रित समूह', en: 'Invitation audience'))),
    body: !calendarSessionCurrent ? Center(child: Text(calendarSessionChangedMessage(nepali: usesNepali))) : SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(isExpanded: true, initialValue: _type, decoration: InputDecoration(labelText: copy(ne: 'छनोट विधि', en: 'Selection method')),
        items: [DropdownMenuItem(value: 'BRANCH', child: Text(copy(ne: 'शाखा', en: 'Branch'))), DropdownMenuItem(value: 'GENERATION', child: Text(copy(ne: 'पुस्ता', en: 'Generation'))),
          DropdownMenuItem(value: 'DESCENDANTS', child: Text(copy(ne: 'वंशज', en: 'Descendants')))],
        onChanged: _busy ? null : (value) => _change(() {_type = value!; _ancestor = null; _roots = [];})),
      if (_type != 'DESCENDANTS') DropdownButtonFormField<String>(isExpanded: true, initialValue: _branch, decoration: InputDecoration(labelText: copy(ne: 'आमन्त्रण शाखा', en: 'Invitation branch')),
        items: _branches.map((b) => DropdownMenuItem<String>(value: b['id'] as String, child: Text('${(usesNepali ? b['nameNepali'] : b['nameEnglish']) ?? b['nameEnglish'] ?? b['nameNepali']}'))).toList(),
        onChanged: _busy ? null : (value) => _change(() => _branch = value)),
      if (_type != 'DESCENDANTS' && _branches.isEmpty) TextButton(onPressed: _busy ? null : _loadBranches, child: Text(copy(ne: 'शाखा फेरि लोड गर्नुहोस्', en: 'Reload branches'))),
      if (_type == 'GENERATION') TextField(controller: _generation, enabled: !_busy, keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: copy(ne: 'पुस्ता १–१००', en: 'Generation 1–100')), onChanged: (_) => _change(() {})),
      if (_type == 'DESCENDANTS') ...[
        TextField(controller: _query, enabled: !_busy, decoration: InputDecoration(labelText: copy(ne: 'पूर्वज खोज्नुहोस्', en: 'Find ancestor')),
          onChanged: (_) => _change(() {_ancestor = null; _roots = [];})),
        TextButton(onPressed: _busy || _query.text.trim().length < 2 ? null : _search, child: Text(copy(ne: 'पूर्वज खोज्नुहोस्', en: 'Search ancestor'))),
        for (final root in _roots) Semantics(selected: _ancestor?.id == root.id, child: ListTile(title: Text((usesNepali ? root.primaryNameNepali : (root.primaryNameEnglish?.isNotEmpty == true ? root.primaryNameEnglish! : root.primaryNameNepali))),
          subtitle: Text('${copy(ne: 'पुस्ता', en: 'Generation')}: ${root.generation}${_ancestor?.id == root.id ? ' · ${copy(ne: 'छानिएको पूर्वज', en: 'Selected ancestor')}' : ''}'),
          selected: _ancestor?.id == root.id, onTap: _busy ? null : () => _change(() => _ancestor = root))),
      ],
      const SizedBox(height: 12),
      Text(copy(ne: 'प्रमाणित योग्य खाताहरू मात्र समावेश हुन्छन्। वंशज छनोटमा पूर्वज स्वयं र निजी वा संरक्षित अभिलेखका मार्ग समावेश हुँदैनन्।', en: 'Only eligible verified accounts are included; descendants exclude the ancestor and paths through private or protected records.')),
      Text(copy(ne: 'स्वीकृत सम्बन्ध समूह उपलब्ध छैनन्।', en: 'Authority-defined relationship groups are unavailable.')),
      if (errorMessage != null) Text(errorMessage, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      if (_busy) const LinearProgressIndicator(),
      TextButton(onPressed: _busy ? null : _resolve, child: Text(copy(ne: 'समूह पूर्वावलोकन', en: 'Preview audience'))),
      if (_preview != null) ...[
        Text('${copy(ne: 'आमन्त्रित खाताहरू', en: 'Recipient accounts')}: ${_preview!['recipientCount']}'),
        Text('${copy(ne: 'म्याद', en: 'Expires')}: ${friendlyDateTime(_preview!['expiresAt'], nepali: usesNepali)}'),
        for (final recipient in _preview!['recipients'] as List) Text(recipient['name'] as String),
        ElevatedButton(onPressed: _busy || _preview!['recipientCount'] == 0 ? null : () {
          if (!checkCalendarSession()) return;
          final expires = DateTime.tryParse(_preview!['expiresAt'] as String);
          if (expires == null || !expires.isAfter(DateTime.now())) {setState(() {_preview = null; _errorKey = 'previewExpired'; _errorText = null;}); return;}
          Navigator.pop(context, {'audienceSelection': _preview!['selection'], 'audiencePreviewId': _preview!['previewId'], 'expiresAt': _preview!['expiresAt'], 'recipientCount': _preview!['recipientCount']});
        }, child: Text(copy(ne: 'यो समूह प्रयोग गर्नुहोस्', en: 'Use audience'))),
      ],
    ])),
  );
  }
}
