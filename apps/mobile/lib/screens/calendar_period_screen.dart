import '../localization/bs_calendar_labels.dart';
import '../localization/calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/bs_calendar.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import 'calendar_session_guard.dart';
import 'calendar_event_detail_screen.dart';
import '../services/genealogy_api_service.dart';
import '../services/calendar_time.dart';

class CalendarPeriodScreen extends StatefulWidget {
 final GenealogyApiService api;
 final bool loadCurrentMonth;
 const CalendarPeriodScreen({super.key,required this.api,this.loadCurrentMonth=false});
 @override
 State<CalendarPeriodScreen> createState()=>_CalendarPeriodScreenState();
}
class _CalendarPeriodScreenState extends State<CalendarPeriodScreen> with CalendarSessionGuard<CalendarPeriodScreen>{
 @override
 GenealogyApiService get calendarApi => widget.api;
 int _epoch=0;
 @override
 void clearCalendarSession(){_epoch++;_date.clear();_page=null;_errorKey='sessionChanged';_busy=false;}
 final _date=TextEditingController();
 String _source='AD',_view='MONTH';
 bool _busy=false;
 String? _errorKey;
 Map? _page;

 String? _errorMessage(BuildContext context) {
  final copy = context.launchText;
  return switch (_errorKey) {
   'sessionChanged' => calendarSessionChangedMessage(nepali: context.usesNepali),
   'invalidBs' => copy(
     ne: 'उपलब्ध वि.सं. मिति ${context.bsNumber(BsDay.first.year)}–${context.bsNumber(BsDay.last.year)} भित्र YYYY-MM-DD ढाँचामा लेख्नुहोस्।',
     en: 'Enter a valid BS date in YYYY-MM-DD format (${BsDay.first.year}–${BsDay.last.year}).'),
   'invalidAd' => copy(
     ne: 'सन् १९००–२१०० भित्रको मान्य मिति YYYY-MM-DD ढाँचामा लेख्नुहोस्।',
     en: 'Enter a valid Gregorian date in YYYY-MM-DD format (1900–2100).'),
   'loadFailed' => copy(
     ne: 'पात्रो लोड गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
     en: 'Could not load this period. Try again.'),
   _ => null,
  };
 }
 String get _today {
  final date=nepalWallClock(DateTime.now());
  return '${date.year}-${date.month.toString().padLeft(2,'0')}-${date.day.toString().padLeft(2,'0')}';
 }
 @override
 void initState(){
  super.initState();
  _date.text=_today;
  if(widget.loadCurrentMonth){
   WidgetsBinding.instance.addPostFrameCallback((_){
    if(mounted) _load();
   });
  }
 }
 Future<void> _showToday() async {
  if(!checkCalendarSession() || _busy) return;
  setState(()=>_source='AD');
  await _load(view:'MONTH',date:_today);
 }
 @override
 void dispose(){_date.dispose();super.dispose();}
 void _clear(){if(!checkCalendarSession())return;_epoch++;setState((){_page=null;_errorKey=null;});}
  Future<void> _load({String? view, String? date, String? before}) async {
    if (!checkCalendarSession()) return;
    final epoch = ++_epoch;
    setState(() {
      _view = view ?? _view;
      _date.text = date ?? _date.text;
      _busy = true;
      _page = null;
      _errorKey = null;
    });
    final input = _date.text.trim();
    final bsDate = _source == 'BS' ? BsDay.parse(input) : null;
    final adDate = _source == 'AD' ? DateTime.tryParse(input) : null;
    if (_source == 'BS'
        ? bsDate == null
        : adDate == null ||
            adDate.year < 1900 ||
            adDate.year > 2100 ||
            adDate.toIso8601String().substring(0, 10) != input) {
      setState(() {
        _busy = false;
        _errorKey = _source == 'BS' ? 'invalidBs' : 'invalidAd';
      });
      return;
    }
    final query = Uri(queryParameters: {
      'source': _source,
      'view': _view,
      'date': bsDate?.iso ?? input,
      if (before != null) 'before': before
    }).query;
    try {
      final result =
          await widget.api.requestJson('/calendar/period?$query') as Map;
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _page = result);
      }
    } catch (_) {
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _errorKey = 'loadFailed');
      }
    } finally {
      if (epoch == _epoch && checkCalendarSession()) {
        setState(() => _busy = false);
      }
    }
  }

 @override
 Widget build(BuildContext context){
  final usesNepali = context.usesNepali;
  final copy = context.launchText;
  final errorMessage = _errorMessage(context);
  final items=(_page?['items'] as List?)??[];
  final groups=items.map((e)=>e['displayDate']??'UNDATED').toSet();
  return Scaffold(appBar:AppBar(title:Text(copy(ne:'पात्रो दृश्य',en:'Calendar views'))),body:!calendarSessionCurrent?Center(child:Text(calendarSessionChangedMessage(nepali:usesNepali))):ListView(padding:const EdgeInsets.all(16),children:[
   HeritageHeading(copy(ne:'पारिवारिक पात्रो',en:'Family calendar'), subtitle: copy(ne:'पारिवारिक कार्यक्रम र साझा परम्परा हेर्नुहोस्।',en:'Explore family events and shared traditions.'), icon: Icons.calendar_month_outlined),
   Padding(padding: const EdgeInsets.only(bottom:16), child: Text(copy(ne:'नेपाल समय · UTC+05:45। इस्वी र वि.सं. मितिहरू आ-आफ्नै पात्रोमा देखाइन्छन्।',en:'Nepal time · UTC+05:45. AD and BS dates are shown in their original calendar.'), style: const TextStyle(color:AppTheme.textMuted,fontSize:14))),
   if(_source=='BS') Text(copy(ne:'वि.सं. दिनहरू सङ्ख्यामा छन्; बार रूपान्तरण उपलब्ध छैन।',en:'BS days are numbered; weekday conversion is unavailable.')),
   DropdownButtonFormField<String>(isExpanded:true,initialValue:_source,key:ValueKey(_source),decoration:InputDecoration(labelText:copy(ne:'मिति स्रोत',en:'Date source')),items:['AD','BS'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:_busy?null:(v){if(!checkCalendarSession())return;_clear();setState((){_source=v!; _date.text=v=='BS' ? BsDay.today()?.iso ?? BsDay.first.iso : _today;});}),
   DropdownButtonFormField<String>(isExpanded:true,initialValue:_view,key:ValueKey(_view),decoration:InputDecoration(labelText:copy(ne:'पात्रो दृश्य',en:'Calendar view')),items:[DropdownMenuItem(value:'DAY',child:Text(copy(ne:'दिन',en:'Day'),overflow:TextOverflow.ellipsis)),DropdownMenuItem(value:'MONTH',child:Text(copy(ne:'महिना',en:'Month'),overflow:TextOverflow.ellipsis)),DropdownMenuItem(value:'AGENDA',child:Text(copy(ne:'कार्यसूची',en:'Agenda for month'),overflow:TextOverflow.ellipsis))],onChanged:_busy?null:(v){if(!checkCalendarSession())return;_clear();setState(()=>_view=v!);}),
   TextField(controller:_date,enabled:!_busy,decoration:InputDecoration(labelText:copy(ne:'स्रोत मिति · YYYY-MM-DD',en:'Source date (YYYY-MM-DD)')),onChanged:(_)=>_clear()),
   Wrap(children:[
    TextButton(onPressed:_busy?null:_showToday,child:Text(copy(ne:'आज',en:'Today'))),
    TextButton(onPressed:_busy?null:()=>_load(),child:Text(copy(ne:'पात्रो अवधि देखाउनुहोस्',en:'Show calendar period'))),
   ]),
   if(errorMessage!=null)Text(errorMessage,style:TextStyle(color:Theme.of(context).colorScheme.error)),
   if(_busy)const Center(child:CircularProgressIndicator()),
   if(_page!=null)...[
    Text(copy(
      ne:"${_periodText(context)}। सङ्ख्याले हाल उपलब्ध सबै कार्यक्रम समेट्छ; प्रत्येक पृष्ठमा बढीमा ५० कार्यक्रम हुन्छन्।",
      en:"${_periodText(context)}. Counts cover all currently accessible events; each event page contains at most 50.")),
    Wrap(children:[TextButton(onPressed:_page!['period']['previousDate']==null?null:(){if(checkCalendarSession() && !_busy && _page!=null)_load(date:_page!['period']['previousDate'] as String);},child:Text(copy(ne:'अघिल्लो पात्रो अवधि',en:'Previous calendar period'))),TextButton(onPressed:_page!['period']['nextDate']==null?null:(){if(checkCalendarSession() && !_busy && _page!=null)_load(date:_page!['period']['nextDate'] as String);},child:Text(copy(ne:'अर्को पात्रो अवधि',en:'Next calendar period')))]),
    if(_view=='MONTH') _monthGrid(context),
    if((_page!['undatedCount'] as int)>0)Text(copy(ne:"मिति नतोकेका तिथि: ${_page!['undatedCount']} कार्यक्रम। रूपान्तरण उपलब्ध छैन।",en:"Undated Tithi: ${_page!['undatedCount']} events. Conversion unavailable; these events are not assigned to a day.")),
    if(items.isEmpty)Text(copy(ne:'यस अवधिमा उपलब्ध कार्यक्रम छैनन्।',en:'No accessible events in this period.')),
    ...groups.map((group)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text(group=='UNDATED'?copy(ne:'मिति नतोकेका तिथि — रूपान्तरण उपलब्ध छैन',en:'Undated Tithi — conversion unavailable'):group as String),
     ...items.where((e)=>(e['displayDate']??'UNDATED')==group).map((e)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[TextButton(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>CalendarEventDetailScreen(api:widget.api,eventId:e['id'] as String))),child:Text(e['title'] as String)),Text(e['startsAt']!=null?formatNepalInstant(e['startsAt'] as String,nepali:usesNepali):e['solarDate']!=null?"${copy(ne:'वि.सं.',en:'BS')}: ${e['solarDate']}":"${copy(ne:'तिथि',en:'Tithi')}: ${e['tithiYearBs']} / ${e['tithiMonthBs']} · ${_pakshaText(context, e['tithiPaksha'])} ${e['tithiNumber']}"),Text('${_typeText(context, e['eventType'])} · ${e['lifecycleState'] == 'CANCELLED' ? copy(ne: 'रद्द भएको', en: 'Cancelled') : copy(ne: 'सक्रिय', en: 'Active')}'),if(e['description']!=null)Text(e['description'] as String)])))),
    ])),
    TextButton(onPressed:_busy?null:()=>_load(),child:Text(copy(ne:'पहिलो पात्रो पृष्ठ',en:'First calendar period page'))),
    TextButton(onPressed:_busy||_page!['nextBefore']==null?null:(){if(checkCalendarSession() && !_busy && _page!=null)_load(before:_page!['nextBefore'] as String);},child:Text(copy(ne:'थप कार्यक्रम',en:'More period events'))),
   ],
  ]));
 }
 String _periodText(BuildContext context) {
  final copy = context.launchText;
  final period = _page!['period'] as Map;
  final source = period['source'] == 'BS'
      ? copy(ne: 'वि.सं.', en: 'BS')
      : copy(ne: 'ई.सं.', en: 'AD');
  final view = switch (period['view']) {
    'DAY' => copy(ne: 'दिन', en: 'Day'),
    'MONTH' => copy(ne: 'महिना', en: 'Month'),
    _ => copy(ne: 'कार्यसूची', en: 'Agenda'),
  };
  return '$source · $view · ${period['date']}';
 }
 String _typeText(BuildContext context, Object? type) {
  final labels = calendarLabels(nepali: context.usesNepali);
  return switch (type) {
    'GENERAL_EVENT' => labels['generalEvent']!,
    'COMMUNITY_MEETING' => labels['communityMeeting']!,
    _ => context.launchText(ne: 'पारिवारिक कार्यक्रम', en: 'Family event'),
  };
 }
 String _pakshaText(BuildContext context, Object? paksha) => switch (paksha) {
  'SHUKLA' => context.launchText(ne: 'शुक्ल पक्ष', en: 'Shukla Paksha'),
  'KRISHNA' => context.launchText(ne: 'कृष्ण पक्ष', en: 'Krishna Paksha'),
  _ => '',
 };
 Widget _monthGrid(BuildContext context) {
  final copy = context.launchText;
  final days = _page!['days'] as List;
  final today = _source == 'AD' ? _today : null;
  final first = days.isEmpty ? null : DateTime.tryParse(days.first['date'].toString());
  final offset = _source == 'AD' && first != null ? first.weekday % 7 : 0;
  return Card(child: Padding(padding: const EdgeInsets.all(12), child: LayoutBuilder(builder:(context, constraints) {
   final width = (constraints.maxWidth - 24) / 7;
   return Column(children:[
    if(_source=='AD') Row(children:[for(final name in context.usesNepali ? const ['आ','सो','मं','बु','बि','शु','श'] : const ['S','M','T','W','T','F','S']) Expanded(child:Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(name,textAlign:TextAlign.center,style:const TextStyle(color:AppTheme.textMuted,fontSize:14))))]),
    Wrap(spacing:4,runSpacing:4,children:[
     for(var i=0;i<offset;i++) SizedBox(width:width,height:60),
     ...days.map((d)=>SizedBox(width:width, child:OutlinedButton(key:ValueKey('calendar-day-${d['date']}'),
      style:OutlinedButton.styleFrom(padding:const EdgeInsets.symmetric(vertical:10,horizontal:1),minimumSize:const Size(0,60),backgroundColor:(d['count'] as num)>0?AppTheme.softPeach:Colors.white),
      onPressed:()=>_load(view:'DAY',date:d['date'] as String),
      child:Column(children:[Text(localDigits('${int.parse(d['date'].toString().substring(8))}',nepali:context.usesNepali),style:const TextStyle(fontSize:14,fontWeight:FontWeight.w600)),if(d['date']==today) Text(copy(ne:'आज',en:'Today'),style:const TextStyle(fontSize:11,fontWeight:FontWeight.bold)),if(d['count'] is int && (d['count'] as int)>0) Text('•',semanticsLabel:copy(ne:"${d['count']} कार्यक्रम",en:"${d['count']} events"),style:const TextStyle(fontSize:14,height:1,color:AppTheme.sindoor))])))),
    ]),
   ]);
  })));
 }

}
