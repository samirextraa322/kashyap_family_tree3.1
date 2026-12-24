import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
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
  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    return Scaffold(appBar:AppBar(
      leading: Navigator.maybeOf(context)?.canPop() == true
          ? IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybeOf(context)?.pop(),
              icon: const AppIcon(AppGlyph.back, size: 24),
            )
          : null,
      title:Text(copy(ne:'परिवार बस्ने ठाउँ',en:'Family areas')),
    ),
    body:_loading?const LoadingRows.page():PullToRefresh(onRefresh:_load,label:copy(ne:'नक्सा फेरि लोड गर्नुहोस्',en:'Refresh map'),child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(20),children:[
      Text(copy(ne:'यहाँ घरको ठेगाना होइन, नजिकको ठाउँ मात्र देखिन्छ। फोनको लोकेसन चाहिँदैन।',en:'Shows general areas only, not home addresses. Your phone location is not used.')),
      const SizedBox(height: 12),
      if(_error!=null)Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),decoration:BoxDecoration(color:context.colors.softPeach,borderRadius:BorderRadius.circular(14)),child:Text(_error!,style:Theme.of(context).textTheme.bodySmall?.copyWith(color:context.colors.accent))),
      TextField(controller:_district,decoration:InputDecoration(labelText:copy(ne:'जिल्ला खोज्नुहोस्',en:'Search district')),onSubmitted:(_)=>_load()),
      const SizedBox(height: 4),
      Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed:_load,child:Text(copy(ne:'देखाउनुहोस्',en:'Show areas')))),
      const SizedBox(height: 8),
      if(_points.isNotEmpty)ClipRRect(borderRadius:BorderRadius.circular(18),child:SizedBox(height:240,child:InteractiveViewer(minScale:1,maxScale:4,child:CustomPaint(painter:_LocalityPainter(_points,context.colors),child:const SizedBox.expand())))),
      if(_points.isEmpty)Padding(padding:const EdgeInsets.all(16),child:Text(copy(ne:'अहिलेसम्म कुनै ठाउँ साझा गरिएको छैन।',en:'No areas shared with you yet.'))),
      const SizedBox(height: 8),
      ..._points.map((p)=>ListTile(contentPadding:EdgeInsets.zero,leading:AppIcon(AppGlyph.pin,color:context.colors.accent),title:Text((p['title']??p['district']).toString()),subtitle:Text('${p['municipality']??''} · ${p['district']} · ${p['totalHouseholds']??copy(ne:'अनुमानित स्थान',en:'Approximate area')}'))),
      const SizedBox(height: 12),
      if(widget.apiService.authToken!=null)FilledButton(onPressed:_edit,child:Text(copy(ne:'आफ्नो ठाउँ राख्नुहोस्',en:'Choose my area'))),
      if(_mine!=null)...[const SizedBox(height:12),Text('${copy(ne:'समीक्षा स्थिति',en:'Review status')}: ${_statusText(context,_mine!['status'])}'),if(_mine!['review_reason']!=null)Text(_mine!['review_reason'] as String),if(_mine!['map_consent']==true)TextButton(onPressed:_withdraw,child:Text(copy(ne:'मेरो ठाउँ हटाउनुहोस्',en:'Remove my area')))],
    ])));
  }
}
class _LocalityPainter extends CustomPainter {
  final List points;
  final AppColors colors;
  _LocalityPainter(this.points,this.colors);
  @override
  void paint(Canvas canvas,Size size){
    final grid=Paint()..color=colors.outline..strokeWidth=1;
    canvas.drawRect(Offset.zero&size,Paint()..color=colors.stone);
    for(double x=0;x<size.width;x+=40){canvas.drawLine(Offset(x,0),Offset(x,size.height),grid);}
    for(double y=0;y<size.height;y+=40){canvas.drawLine(Offset(0,y),Offset(size.width,y),grid);}
    final lats=points.map((p)=>(p['approxLatitude'] as num).toDouble()).toList()..sort();
    final lngs=points.map((p)=>(p['approxLongitude'] as num).toDouble()).toList()..sort();
    final minLat=lats.first-.2,maxLat=lats.last+.2,minLng=lngs.first-.2,maxLng=lngs.last+.2;
    for(final p in points){final at=Offset(20+((p['approxLongitude'] as num)-minLng)/(maxLng-minLng)*(size.width-40),size.height-20-((p['approxLatitude'] as num)-minLat)/(maxLat-minLat)*(size.height-40));canvas.drawCircle(at,9,Paint()..color=AppTheme.sindoor);canvas.drawCircle(at,3,Paint()..color=Colors.white);}
  }
  @override
  bool shouldRepaint(covariant _LocalityPainter old)=>old.points!=points||old.colors!=colors;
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
  void initState(){super.initState();final r=widget.record;if(r!=null){for(final k in ['title','district','municipality']){_fields[k]!.text=r[k].toString();}_fields['latitude']!.text=r['approx_latitude']?.toString()??'';_fields['longitude']!.text=r['approx_longitude']?.toString()??'';_visibility=r['visibility'] as String;_consent=r['map_consent']==true;_protected=r['protected_location']==true;}}
  @override
  void dispose(){for(final c in _fields.values){c.dispose();}super.dispose();}
  Future<void> _save()async{
    if(!_form.currentState!.validate()){return;}setState(()=>_busy=true);
    try{await widget.api.requestJson('/map/mine',method:'PUT',data:{for(final k in ['title','district','municipality'])k:_fields[k]!.text.trim(),'latitude':double.tryParse(_fields['latitude']!.text),'longitude':double.tryParse(_fields['longitude']!.text),'visibility':_visibility,'mapConsent':_consent,'protectedLocation':_protected,'version':widget.record?['version']??0});if(mounted){Navigator.pop(context);}}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
    finally{if(mounted){setState(()=>_busy=false);}}
  }
  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'आफ्नो स्थान',en:'Your household locality'))),body:Form(key:_form,child:ListView(padding:const EdgeInsets.all(16),children:[
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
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
    FilledButton(onPressed:_busy?null:_save,child:Text(copy(ne:'स्थान सुरक्षित गर्नुहोस्',en:'Save household locality'))),
  ])));
  }
}
