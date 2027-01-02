import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../localization/policy_labels.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

class PolicyAcknowledgementsScreen extends StatefulWidget {
 final GenealogyApiService api;
 const PolicyAcknowledgementsScreen({super.key,required this.api});
 @override
 State<PolicyAcknowledgementsScreen> createState()=>_PolicyAcknowledgementsScreenState();
}
class _PolicyAcknowledgementsScreenState extends State<PolicyAcknowledgementsScreen>{
 List<dynamic> _documents=[];
 final Set<String> _checked={};
 String? _errorKey;
 /// The document whose confirmation did not go through.
 Object? _failedId;
 bool _busy=false,_expired=false;
 int _epoch=0;
 late final int _generation;
 late final GenealogyApiService _api;
 bool get _current=>mounted&&!_expired&&identical(widget.api,_api)&&widget.api.authToken!=null&&widget.api.pushSessionGeneration==_generation;
 @override
 void initState(){super.initState();_api=widget.api;_generation=widget.api.pushSessionGeneration;widget.api.sessionChanges.addListener(_changed);_load();}
 void _changed(){if(!_current&&mounted){setState((){_expired=true;_epoch++;_documents=[];_checked.clear();_busy=false;_errorKey='sessionChanged';});}}
 @override
 void didUpdateWidget(covariant PolicyAcknowledgementsScreen oldWidget){super.didUpdateWidget(oldWidget);_changed();}
 @override
 void dispose(){_api.sessionChanges.removeListener(_changed);_epoch++;super.dispose();}
 Future<void> _load()async{
  if(!_current){return;}
  final epoch=++_epoch;setState((){_busy=true;_errorKey=null;_documents=[];});
  try{final result=await widget.api.requestJson('/me/policies') as Map;
   if(_current&&epoch==_epoch){setState(()=>_documents=result['documents'] as List);}
  }catch(_){if(_current&&epoch==_epoch){setState(()=>_errorKey='unavailable');}}
  finally{if(_current&&epoch==_epoch){setState(()=>_busy=false);}}
 }
 /// A tick stands only for the very words it was put on.
 String _tick(dynamic d)=>'${d['id']} ${d['contentHash']}';
 Future<void> _accept(Map d)async{
  if(!_current||_busy||!_checked.contains(_tick(d))||d['acceptedAt']!=null){return;}
  final epoch=++_epoch;setState((){_busy=true;_errorKey=null;});
  try{await widget.api.requestJson('/me/policies/acknowledgements',method:'POST',data:{'documentId':d['id'],'contentHash':d['contentHash'],'accepted':true});
   if(_current&&epoch==_epoch){await _load();}
  }catch(_){if(_current&&epoch==_epoch){setState((){_errorKey='unconfirmed';_failedId=d['id'];});}}
  finally{if(_current&&epoch==_epoch){setState(()=>_busy=false);}}
 }
 Widget _errorBox(BuildContext context,Map<String,String> labels)=>Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: context.colors.softPeach,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Semantics(liveRegion:true,child:Text(labels[_errorKey]!, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.accent))),
  );
 @override
 Widget build(BuildContext context){
  final usesNepali = context.usesNepali;
  final labels = policyLabels(nepali: usesNepali);
  return Scaffold(appBar:AppBar(
    title:Text(labels['title']!),
  ),body:PullToRefresh(onRefresh: () async { if (_current && !_busy) await _load(); }, label: labels['reload']!, child: ListView(
 physics: const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(20),children:[
  if(_errorKey!=null&&(_errorKey!='unconfirmed'||!_documents.any((d)=>d['id']==_failedId&&d['acceptedAt']==null)))_errorBox(context,labels),
  if(_busy)const BusyLine(),
  if(_current&&!_busy&&_errorKey==null&&_documents.isEmpty)
    HeritageEmpty(icon: AppGlyph.shield, message: labels['noApprovedPolicy']!),
  for(final d in _documents)SoftCard(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
   Text('${(usesNepali ? d['titleNe'] : d['titleEn']) ?? d['titleEn'] ?? d['titleNe']}',style:Theme.of(context).textTheme.titleMedium),
   const SizedBox(height:8),
   Text(((usesNepali ? d['bodyNe'] : d['bodyEn']) ?? d['bodyEn'] ?? d['bodyNe']) as String),
   const SizedBox(height:8),
   if(d['acceptedAt']!=null)Text("${labels['acknowledged']}: ${friendlyDateTime(d['acceptedAt'], nepali: usesNepali)}", style: Theme.of(context).textTheme.bodySmall) else ...[
    CheckboxListTile(contentPadding:EdgeInsets.zero,value:_checked.contains(_tick(d)),onChanged:!_current||_busy?null:(value){if(!_current||_busy){return;}setState((){if(value==true){_checked.add(_tick(d));}else{_checked.remove(_tick(d));}});},title:Text(labels['select']!)),
    const SizedBox(height:8),
    if(_errorKey=='unconfirmed'&&_failedId==d['id'])_errorBox(context,labels),
    FilledButton(onPressed:!_current||_busy||!_checked.contains(_tick(d))?null:()=>_accept(d as Map),child:Text(labels['confirm']!)),
   ],
  ]))),
 ]),));
 }
}
