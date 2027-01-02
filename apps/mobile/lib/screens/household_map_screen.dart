import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/throw_away_question.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/look/quiet_loading.dart';

class HouseholdMapScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  const HouseholdMapScreen({super.key,required this.apiService});
  @override
  State<HouseholdMapScreen> createState()=>_HouseholdMapState();
}
class _HouseholdMapState extends State<HouseholdMapScreen> {
  final _district=TextEditingController();
  List<dynamic> _points=[];
  Map<String,dynamic>? _mine;
  String? _error;
  bool _loading=true;
  @override
  void initState(){super.initState();_load();}
  @override
  void dispose(){_district.dispose();super.dispose();}
  Future<void> _load()async{
    try{
      final response=await widget.apiService.requestJson('/map/households${_district.text.trim().isEmpty?'':'?district=${Uri.encodeQueryComponent(_district.text.trim())}'}');
      final mine=widget.apiService.authToken==null?null:await widget.apiService.requestJson('/map/mine');
      if(mounted){setState((){_points=response['data'] as List;_mine=mine as Map<String,dynamic>?;_error=null;_loading=false;});}
    }catch(e){if(mounted){setState((){_error=friendlyError(e, nepali: context.usesNepali);_loading=false;});}}
  }
  Future<void> _edit()async{
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>_HouseholdEditor(api:widget.apiService,record:_mine)));
    if(mounted){await _load();}
  }
  Future<void> _withdraw()async{
    try{await widget.apiService.requestJson('/map/mine',method:'DELETE');await _load();}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  }
  String _statusText(BuildContext context, Object? status) {
    final copy = context.launchText;
    return switch (status) {
      'PENDING' => copy(ne: 'समीक्षा बाँकी', en: 'Waiting for review'),
      'APPROVED' => copy(ne: 'स्वीकृत', en: 'Approved'),
      'REJECTED' => copy(ne: 'अस्वीकृत', en: 'Rejected'),
      'WITHDRAWN' => copy(ne: 'फिर्ता लिइएको', en: 'Withdrawn'),
      _ => copy(ne: 'अवस्था उपलब्ध छैन', en: 'Status unavailable'),
    };
  }
  String? _clean(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  bool _samePlace(String a, String b) =>
      a.toLowerCase() == b.toLowerCase();

  String _householdUnit(BuildContext context, num count) {
    final nepali = context.usesNepali;
    final digits = localDigits(
      count == count.roundToDouble() ? '${count.toInt()}' : '$count',
      nepali: nepali,
    );
    if (nepali) return '$digits घरपरिवार';
    return count == 1 ? '$digits household' : '$digits households';
  }

  List<MapEntry<String, List<Map<String, dynamic>>>> _groupedPoints(
      BuildContext context) {
    final fallback = context.launchText(
      ne: 'जिल्ला उल्लेख छैन',
      en: 'District unavailable',
    );
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final raw in _points) {
      if (raw is! Map) continue;
      final point = Map<String, dynamic>.from(raw);
      final district = _clean(point['district']) ?? fallback;
      (groups[district] ??= []).add(point);
    }
    return groups.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
  }

  Widget _areaRow(
    BuildContext context,
    String district,
    Map<String, dynamic> point,
  ) {
    final copy = context.launchText;
    final title = _clean(point['title']);
    final municipality = _clean(point['municipality']);
    final count =
        point['totalHouseholds'] is num ? point['totalHouseholds'] as num : null;
    final String primary;
    final List<String> details;
    if (title != null && !_samePlace(title, district)) {
      primary = title;
      details = [
        if (municipality != null &&
            !_samePlace(municipality, title) &&
            !_samePlace(municipality, district))
          municipality,
        if (count != null) _householdUnit(context, count),
      ];
    } else if (municipality != null && !_samePlace(municipality, district)) {
      primary = municipality;
      details = [
        if (count != null) _householdUnit(context, count),
      ];
    } else if (count != null) {
      primary = _householdUnit(context, count);
      details = [copy(ne: 'अनुमानित स्थान', en: 'Approximate area')];
    } else {
      primary = title ?? municipality ?? district;
      details = [copy(ne: 'अनुमानित स्थान', en: 'Approximate area')];
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: AppIcon(AppGlyph.pin, color: context.colors.accent),
      title: Text(primary),
      subtitle: details.isEmpty ? null : Text(details.join(' · ')),
    );
  }

  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    final groups = _groupedPoints(context);
    return Scaffold(appBar:AppBar(
      title:Text(copy(ne:'परिवार बस्ने ठाउँ',en:'Family areas')),
    ),
    body:_loading?const LoadingRows.page():PullToRefresh(onRefresh:_load,label:copy(ne:'नक्सा फेरि लोड गर्नुहोस्',en:'Refresh map'),child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(20),children:[
      Text(copy(ne:'यहाँ घरको ठेगाना होइन, नजिकको ठाउँ मात्र देखिन्छ। फोनको लोकेसन चाहिँदैन।',en:'Shows general areas only, not home addresses. Your phone location is not used.')),
      const SizedBox(height: 12),
      if(_error!=null)Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),decoration:BoxDecoration(color:context.colors.softPeach,borderRadius:BorderRadius.circular(14)),child:Text(_error!,style:Theme.of(context).textTheme.bodySmall?.copyWith(color:context.colors.accent))),
      TextField(controller:_district,decoration:InputDecoration(labelText:copy(ne:'जिल्ला खोज्नुहोस्',en:'Search district')),onSubmitted:(_)=>_load()),
      const SizedBox(height: 4),
      Align(alignment: AlignmentDirectional.centerStart, child: TextButton(style: context.redWords, onPressed:_load,child:Text(copy(ne:'देखाउनुहोस्',en:'Show areas')))),
      const SizedBox(height: 8),
      if(groups.isEmpty)Padding(padding:const EdgeInsets.all(16),child:Text(copy(ne:'अहिलेसम्म कुनै ठाउँ साझा गरिएको छैन।',en:'No areas shared with you yet.'))),
      for (final group in groups) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(
            [
              group.key,
              if (group.value.length > 1 &&
                  group.value.every((p) => p['totalHouseholds'] is num))
                _householdUnit(
                  context,
                  group.value.fold<num>(
                    0,
                    (sum, p) => sum + (p['totalHouseholds'] as num),
                  ),
                ),
            ].join(' · '),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final point in group.value)
                _areaRow(context, group.key, point),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      if(widget.apiService.authToken!=null)FilledButton(onPressed:_edit,child:Text(copy(ne:'आफ्नो ठाउँ राख्नुहोस्',en:'Choose my area'))),
      if(_mine!=null)...[const SizedBox(height:12),Text('${copy(ne:'समीक्षा स्थिति',en:'Review status')}: ${_statusText(context,_mine!['status'])}'),if(_mine!['review_reason']!=null)Text(_mine!['review_reason'] as String),if(_mine!['map_consent']==true)TextButton(onPressed:_withdraw,child:Text(copy(ne:'मेरो ठाउँ हटाउनुहोस्',en:'Remove my area')))],
    ])));
  }
}
class _HouseholdEditor extends StatefulWidget {
  final GenealogyApiService api;final Map<String,dynamic>? record;
  const _HouseholdEditor({required this.api,this.record});
  @override
  State<_HouseholdEditor> createState()=>_HouseholdEditorState();
}
class _HouseholdEditorState extends State<_HouseholdEditor>{
  final _form=GlobalKey<FormState>();
  final _fields={for(final key in ['title','district','municipality','latitude','longitude'])key:TextEditingController()};
  String _visibility='PRIVATE';bool _consent=false,_protected=false,_busy=false;String? _error;
  @override
  void initState(){super.initState();final r=widget.record;if(r!=null){for(final k in ['title','district','municipality']){_fields[k]!.text=r[k].toString();}_fields['latitude']!.text=r['approx_latitude']?.toString()??'';_fields['longitude']!.text=r['approx_longitude']?.toString()??'';_visibility=r['visibility'] as String;_consent=r['map_consent']==true;_protected=r['protected_location']==true;}_opened;}
  @override
  void dispose(){for(final c in _fields.values){c.dispose();}super.dispose();}
  late final String _opened=_now();
  String _now()=>[for(final c in _fields.values)c.text,_visibility,'$_consent','$_protected'].join('\n');
  Future<void> _save()async{
    // A box that needs attention is brought into view; it may be far up.
    final invalid=_form.currentState!.validateGranularly();
    if(invalid.isNotEmpty){await Scrollable.ensureVisible(invalid.first.context,alignment:.1);return;}
    setState((){_busy=true;_error=null;});
    try{await widget.api.requestJson('/map/mine',method:'PUT',data:{for(final k in ['title','district','municipality'])k:_fields[k]!.text.trim(),'latitude':double.tryParse(_fields['latitude']!.text),'longitude':double.tryParse(_fields['longitude']!.text),'visibility':_visibility,'mapConsent':_consent,'protectedLocation':_protected,'version':widget.record?['version']??0});if(mounted){Navigator.pop(context);}}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
    finally{if(mounted){setState(()=>_busy=false);}}
  }
  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    return AskBeforeThrowingAway(typed:()=>_now()!=_opened,child:Scaffold(appBar:AppBar(title:Text(copy(ne:'आफ्नो स्थान',en:'Your household locality'))),body:Form(key:_form,child:SingleChildScrollView(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(copy(ne:'जोडिएको वयस्क प्रोफाइल र स्वतन्त्र समीक्षा आवश्यक छ। सुरक्षित गर्नुअघि अक्षांश र देशान्तर ०.१° मा गोल गरिन्छ।',en:'A linked adult profile and independent review are required. Coordinates are rounded to 0.1° before saving.')),
    ...['title','district','municipality'].map((k)=>TextFormField(controller:_fields[k],decoration:InputDecoration(labelText:k=='title'?copy(ne:'घरपरिवार शीर्षक',en:'Household title'):k=='district'?copy(ne:'जिल्ला',en:'District'):copy(ne:'नगरपालिका / गाउँपालिका',en:'Municipality')),maxLength:k=='title'?150:100,validator:(v)=>v==null||v.trim().isEmpty?copy(ne:'आवश्यक छ',en:'Required'):null)),
    ...['latitude','longitude'].map((k)=>TextFormField(controller:_fields[k],keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:true),decoration:InputDecoration(labelText:k=='latitude'?copy(ne:'स्थान अक्षांश',en:'Locality latitude'):copy(ne:'स्थान देशान्तर',en:'Locality longitude')),validator:(v){if(!_consent){return null;}final n=double.tryParse(v??'');return n==null||!n.isFinite||n.abs()>(k=='latitude'?90:180)?copy(ne:'मान्य मान प्रविष्ट गर्नुहोस्',en:'Enter a valid coordinate'):null;})),
    DropdownButtonFormField<String>(isExpanded:true,initialValue:_visibility,decoration:InputDecoration(labelText:copy(ne:'स्थान दर्शक समूह',en:'Location audience')),items:['PRIVATE','IMMEDIATE_FAMILY','BRANCH','VERIFIED_COMMUNITY','PUBLIC_AGGREGATE'].map((v)=>DropdownMenuItem(value:v,child:Text(switch (v) {
      'PRIVATE' => copy(ne:'म मात्र',en:'Only me'),
      'IMMEDIATE_FAMILY' => copy(ne:'नजिकको परिवार',en:'Immediate family'),
      'BRANCH' => copy(ne:'मेरो शाखा',en:'My branch'),
      'VERIFIED_COMMUNITY' => copy(ne:'प्रमाणित समुदाय',en:'Verified community'),
      _ => copy(ne:'सार्वजनिक (जोडिएको सङ्ख्या मात्र)',en:'Public (totals only)'),
    }))).toList(),onChanged:(v)=>setState(()=>_visibility=v!)),
    CheckboxListTile(value:_consent,onChanged:(v)=>setState(()=>_consent=v!),title:Text(copy(ne:'म छानिएको समूहलाई आफ्नो अनुमानित स्थान देखाउन सहमत छु।',en:'I consent to showing my generalized locality to the selected audience.'))),
    CheckboxListTile(value:_protected,onChanged:(v)=>setState(()=>_protected=v!),title:Text(copy(ne:'यो स्थान सुरक्षित र लुकाएर राख्नुहोस्।',en:'Keep this location protected and hidden.'))),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    FilledButton(onPressed:_busy?null:_save,child:Text(copy(ne:'स्थान सुरक्षित गर्नुहोस्',en:'Save household locality'))),
  ])))));
  }
}
