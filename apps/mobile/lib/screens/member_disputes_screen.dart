import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/genealogy_api_service.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/localized_counter.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/throw_away_question.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

const _disputeLabelsNe = <String, String>{
  'title': 'गलत व्यक्ति जोडिएको',
  'reason': 'तपाईंलाई कसरी थाहा भयो?',
  'confirm': 'यो जाँचका लागि पठाउन चाहन्छु',
  'submit': 'जाँचका लागि पठाउनुहोस्',
  'retry': 'फेरि पठाउनुहोस्',
  'resolve': 'यो सन्देश हटाउनुहोस्',
  'closeConfirm':
      'यो नपठाई हटाउन चाहन्छु। पहिले नै पुगेको भए जाँच जारी रहन्छ।',
  'refresh': 'फेरि लोड गर्नुहोस्',
  'older': 'पुराना हेर्नुहोस्',
  'unavailable':
      'पुग्यो कि पुगेन थाहा भएन। फेरि पठाउनुहोस् वा फेरि लोड गर्नुहोस्।',
};

const _disputeLabelsEn = <String, String>{
  'title': 'Wrong person linked',
  'reason': 'How do you know?',
  'confirm': 'I want this to be checked',
  'submit': 'Send to be checked',
  'retry': 'Send again',
  'resolve': 'Remove this message',
  'closeConfirm':
      'Remove it without sending. If it already arrived, it will still be checked.',
  'refresh': 'Refresh',
  'older': 'Show older',
  'unavailable': 'That may not have been sent. Try again or refresh.',
};

Map<String, String> disputeLabels({bool nepali = false}) =>
    nepali ? _disputeLabelsNe : _disputeLabelsEn;

const _disputeStatusesNe = <String, String>{
  'OPEN': 'समीक्षा बाँकी',
  'UNDER_REVIEW': 'समीक्षामा',
  'DISMISSED': 'जोडाइ ठीक रहेछ',
  'RESOLVED': 'जोडाइ गलत रहेछ',
};

const _disputeStatusesEn = <String, String>{
  'OPEN': 'Waiting to be checked',
  'UNDER_REVIEW': 'Being checked',
  'DISMISSED': 'The link was right',
  'RESOLVED': 'The link was wrong',
};

Map<String, String> disputeStatuses({bool nepali = false}) =>
    nepali ? _disputeStatusesNe : _disputeStatusesEn;

class MemberDisputesScreen extends StatefulWidget {
  final GenealogyApiService api;
  final String? personId;
  const MemberDisputesScreen({super.key,required this.api,this.personId});
  @override
  State<MemberDisputesScreen> createState()=>_MemberDisputesScreenState();
}
class _MemberDisputesScreenState extends State<MemberDisputesScreen> {
  late final GenealogyApiService _api;
  late final int _generation;
  final _reason=TextEditingController();
  final _scroll=ScrollController();
  final _evidence=<Map<String,dynamic>>[];
  bool _expired=false,_loading=false,_saving=false,_uploading=false,_confirm=false,_notice=false,_closeConfirmed=false;
  String? _errorKey,_cursor,_resultNoticeKey;
  String _type='family_photo';
  List<Map<String,dynamic>> _items=[];
  bool get _current=>mounted&&!_expired&&identical(widget.api,_api)&&_api.authToken!=null&&_api.pushSessionGeneration==_generation;
  bool get _editable=>_current&&!_saving&&!_uploading&&!_api.hasPendingDispute;
  @override
  void initState(){super.initState();_api=widget.api;_generation=_api.pushSessionGeneration;_api.sessionChanges.addListener(_changed);_load();}
  void _changed(){if(mounted&&!_current)setState((){_expired=true;_items=[];_evidence.clear();_reason.clear();_cursor=_errorKey=_resultNoticeKey=null;_confirm=_notice=_closeConfirmed=false;});}
  @override
  void didUpdateWidget(covariant MemberDisputesScreen oldWidget){super.didUpdateWidget(oldWidget);if(!identical(oldWidget.api,widget.api)||oldWidget.personId!=widget.personId){_expired=true;_changed();}}
  Future<void> _load([String? cursor])async{
    if(!_current||_loading||_saving||_uploading)return;
    setState((){_loading=true;_items=[];_cursor=null;_errorKey=null;});
    try{
      final data=await _api.requestJson(Uri(path:'/claims/disputes/mine',queryParameters:cursor==null?null:{'cursor':cursor}).toString());
      if(!_current)return;
      if(data is! Map||data['items'] is! List||(data['items'] as List).length>100||(data['nextCursor']!=null&&data['nextCursor'] is! String))throw const FormatException('Unavailable dispute history');
      final rows=<Map<String,dynamic>>[];
      for(final value in data['items']){
        if(value is! Map||value['id'] is! String||value['reason'] is! String||!disputeStatuses().containsKey(value['status'])||
          (value['resolutionNotes']!=null&&value['resolutionNotes'] is! String)){throw const FormatException('Unavailable dispute state');}
        rows.add(Map<String,dynamic>.from(value));
      }
      setState((){_items=rows;_cursor=data['nextCursor'] as String?;});
    }catch(_){if(_current)setState(()=>_errorKey='unavailable');}
    finally{if(_current)setState(()=>_loading=false);}
  }
  Future<void> _upload()async{
    if(!_editable||!_notice||_evidence.length>=5)return;
    setState((){_uploading=true;_errorKey=null;});
    final category=_type;
    try{
      final file=await const MethodChannel('kashyap/chat_attachments').invokeMapMethod<String,dynamic>('pickProfile');
      if(!_current||file==null)return;
      if(!['image/jpeg','image/png','image/webp'].contains(file['mimeType'])||file['dataBase64'] is! String||(file['dataBase64'] as String).length>13981016)throw const FormatException('Unavailable image');
      final data=await _api.requestJson('/me/claim-evidence',method:'POST',data:{'mimeType':file['mimeType'],'dataBase64':file['dataBase64'],'documentType':category,'evidenceNoticeAccepted':true});
      if(!_current)return;
      if(data is! Map||data['mediaAssetId'] is! String||!RegExp(r'^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[1-5][a-fA-F0-9]{3}-[89abAB][a-fA-F0-9]{3}-[a-fA-F0-9]{12}$').hasMatch(data['mediaAssetId'])||data['quarantineStatus']!='CLEAN'||data['documentType']!=category||_evidence.any((e)=>e['mediaAssetId']==data['mediaAssetId']))throw const FormatException('Unconfirmed evidence');
      setState(()=>_evidence.add({'mediaAssetId':data['mediaAssetId'],'documentType':category}));
    }catch(_){if(_current)setState(()=>_errorKey='uploadFailed');}
    finally{if(_current)setState(()=>_uploading=false);}
  }
  Future<void> _submit()async{
    if(!_current||_saving||_loading||_uploading)return;
    final retry=_api.hasPendingDispute;
    if(!retry&&(!_confirm||widget.personId==null||_reason.text.trim().isEmpty||_reason.text.length>4000))return;
    // Close the keyboard so the outcome at the top of the page is visible.
    FocusManager.instance.primaryFocus?.unfocus();
    setState((){_saving=true;_errorKey=null;_resultNoticeKey=null;});
    var confirmed=false;
    try{
      if(retry){await _api.retryMemberDispute();}
      else{await _api.submitMemberDispute({'targetPersonId':widget.personId,'reason':_reason.text.trim(),
        if(_evidence.isNotEmpty)'evidenceAttachments':_evidence.map((e)=>Map<String,dynamic>.from(e)).toList()});}
      if(!_current)return;
      confirmed=true;_reason.clear();_evidence.clear();_confirm=_notice=false;
    }catch(_){if(_current)setState(()=>_errorKey='unavailable');}
    finally{if(_current){setState(()=>_saving=false);_showOutcome();if(confirmed)await _load();}}
  }
  Future<void> _resolve()async{
    if(!_current||_saving||_loading||_uploading||!_closeConfirmed||!_api.hasPendingDispute)return;
    setState((){_saving=true;_errorKey=null;_resultNoticeKey=null;});var confirmed=false;
    try{
      final result=await _api.resolveMemberDispute();if(!_current)return;
      confirmed=true;_reason.clear();_evidence.clear();_confirm=_notice=_closeConfirmed=false;
      _resultNoticeKey=result['outcome']=='ABANDONED'?'abandoned':'recovered';
    }catch(_){if(_current)setState(()=>_errorKey='unavailable');}
    finally{if(_current){setState(()=>_saving=false);_showOutcome();if(confirmed)await _load();}}
  }
  // The error, notice and recovery buttons are at the top; the send button is further down.
  void _showOutcome()=>WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_scroll.hasClients)_scroll.jumpTo(0);});
  @override
  void dispose(){_api.sessionChanges.removeListener(_changed);_reason.dispose();_scroll.dispose();_evidence.clear();super.dispose();}
  @override
  Widget build(BuildContext context){
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final labels = disputeLabels(nepali: usesNepali);
    final statuses = disputeStatuses(nepali: usesNepali);
    final cLabels = claimLabels(nepali: usesNepali);
    final errorMessage = _errorKey == 'uploadFailed'
        ? cLabels['uploadFailed']
        : (_errorKey == null ? null : labels[_errorKey]);
    final noticeMessage = _resultNoticeKey == 'abandoned'
        ? copy(ne: 'सन्देश हटाइयो। केही पठाइएको छैन।', en: 'The message was removed. Nothing was sent.')
        : _resultNoticeKey == 'recovered'
            ? copy(ne: 'तपाईंको सन्देश पहिले नै पुगेको रहेछ।', en: 'Your message had already arrived.')
            : null;
    final evidenceTypes = {
      'family_photo': copy(ne: 'पारिवारिक फोटो', en: 'Family photo'),
      'event_invitation': copy(ne: 'कार्यक्रम निमन्त्रणा', en: 'Event invitation'),
      'clan_record': copy(ne: 'पारिवारिक अभिलेख', en: 'Family record'),
    };
    const gap = SizedBox(height: 16);
    // A photo that did not go is said beside the photo button.
    final uploadFailed = _errorKey == 'uploadFailed' && widget.personId != null && !_api.hasPendingDispute;
    Widget errorBox(String errorMessage) => Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),decoration:BoxDecoration(color:context.colors.softPeach,borderRadius:BorderRadius.circular(16)),child:Semantics(liveRegion:true,child:Text(errorMessage,style:Theme.of(context).textTheme.bodySmall?.copyWith(color:context.colors.accent))));
    return AskBeforeThrowingAway(
      typed:()=>_current&&!_api.hasPendingDispute&&(_reason.text.trim().isNotEmpty||_evidence.isNotEmpty),
      child:Scaffold(appBar:AppBar(
      title:Text(labels['title']!),
      actions: [
        IconButton(
          tooltip: labels['refresh'],
          icon: const AppIcon(AppGlyph.refresh),
          onPressed: _loading || _saving || _uploading || !_current ? null : () => _load(),
        ),
      ],
    ),
    body:!_current?Center(child:Text(cLabels['session']!)):SingleChildScrollView(controller:_scroll,padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(_loading||_saving||_uploading)const Padding(padding:EdgeInsets.only(bottom:12),child:BusyLine()),
      if(errorMessage!=null&&!uploadFailed)errorBox(errorMessage),
      if(noticeMessage!=null)Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),decoration:BoxDecoration(color:context.colors.green.withValues(alpha:0.1),borderRadius:BorderRadius.circular(16)),child:Semantics(liveRegion:true,child:Text(noticeMessage,style:Theme.of(context).textTheme.bodySmall?.copyWith(color:context.colors.green)))),
      if(_api.hasPendingDispute)...[
        FilledButton(onPressed:_saving||_loading||_uploading?null:_submit,child:Text(labels['retry']!)),
        const SizedBox(height: 8),
        CheckboxListTile(key:const ValueKey('dispute-close-confirm'),contentPadding:EdgeInsets.zero,value:_closeConfirmed,onChanged:_saving||_loading||_uploading?null:(value){if(_current)setState(()=>_closeConfirmed=value??false);},title:Text(labels['closeConfirm']!)),
        const SizedBox(height: 8),
        OutlinedButton(onPressed:_closeConfirmed&&!_saving&&!_loading&&!_uploading?_resolve:null,child:Text(labels['resolve']!)),
        gap,
      ],
      if(widget.personId!=null&&!_api.hasPendingDispute)...[
        Text(copy(ne:'यो प्रोफाइल गलत मानिसको खातामा जोडिएको छ?',en:'Is this profile linked to the wrong person?'),style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:8),
        Text(copy(ne:'हामीलाई भन्नुहोस्। परिवारको अर्को जिम्मेवार व्यक्तिले जाँच गर्नुहुन्छ। निर्णय नभएसम्म केही बदलिँदैन।',en:'Tell us. Another trusted person will check it. Nothing changes until they decide.')),
        gap,
        TextField(key:const ValueKey('dispute-reason'),controller:_reason,enabled:_editable,maxLength:4000,buildCounter:localizedCounter,maxLines:3,decoration:InputDecoration(labelText:labels['reason'])),
        gap,
        Text(copy(ne:'फोटो पठाउने (ऐच्छिक)',en:'Add a photo (optional)'),style:Theme.of(context).textTheme.titleMedium),
        const SizedBox(height:8),
        Text(cLabels['notice']!,style:Theme.of(context).textTheme.bodySmall),
        CheckboxListTile(key:const ValueKey('dispute-evidence-notice'),contentPadding:EdgeInsets.zero,value:_notice,onChanged:_editable?(value){if(_editable)setState(()=>_notice=value??false);}:null,title:Text(cLabels['noticeCheck']!)),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(isExpanded: true, initialValue:_type,decoration:InputDecoration(labelText:cLabels['evidenceCategory']),items:[
          for(final type in evidenceTypes.entries)DropdownMenuItem(value:type.key,child:Text(type.value)),
        ],onChanged:_editable?(value){if(_editable&&value!=null)setState(()=>_type=value);}:null),
        const SizedBox(height:12),
        if(uploadFailed&&errorMessage!=null)errorBox(errorMessage),
        OutlinedButton(onPressed:_editable&&_notice&&_evidence.length<5?_upload:null,child:Text(cLabels['upload']!)),
        for(final item in _evidence)ListTile(contentPadding:EdgeInsets.zero,title:Text('${evidenceTypes[item['documentType']]}'),trailing:IconButton(tooltip:cLabels['remove'],onPressed:_editable?(){if(_editable)setState(()=>_evidence.remove(item));}:null,icon:const AppIcon(AppGlyph.removeCircle))),
        const SizedBox(height: 8),
        CheckboxListTile(key:const ValueKey('dispute-confirm'),contentPadding:EdgeInsets.zero,value:_confirm,onChanged:_editable?(value){if(_editable)setState(()=>_confirm=value??false);}:null,title:Text(labels['confirm']!)),
        const SizedBox(height: 12),
        FilledButton(onPressed:_editable&&_confirm&&!_loading?_submit:null,child:Text(labels['submit']!)),
        gap,
      ],
      for(final item in _items)SoftCard(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(statuses[item['status']]!,style:Theme.of(context).textTheme.titleMedium),
        const SizedBox(height:4),
        Text(item['reason'] as String),
        if(item['resolutionNotes']!=null)...[const SizedBox(height:4),Text(item['resolutionNotes'] as String,style:Theme.of(context).textTheme.bodySmall)],
      ]))),
      if(_cursor!=null)...[const SizedBox(height:12),OutlinedButton(onPressed:_loading||_saving||_uploading?null:()=>_load(_cursor),child:Text(labels['older']!))],
    ]))));
  }
}
