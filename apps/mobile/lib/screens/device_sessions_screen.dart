import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';

class DeviceSessionsScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  const DeviceSessionsScreen({super.key, required this.apiService});
  @override
  State<DeviceSessionsScreen> createState() => _DeviceSessionsScreenState();
}
class _DeviceSessionsScreenState extends State<DeviceSessionsScreen> {
  List<Map<String,dynamic>> _items=[];
  String? _next, _errorKey;
  bool _busy=false;
  int _epoch=0;
  String? _owner;
  String? _errorMessage(BuildContext context) {
    final copy = context.launchText;
    return switch (_errorKey) {
      'unavailable' => copy(ne: 'उपकरण सूची अनुपलब्ध छ।', en: 'Device list unavailable. Refresh to retry.'),
      'actionFailed' => copy(ne: 'कार्य पुष्टि भएन। सूची ताजा गर्नुहोस्।', en: 'Action unconfirmed. Refresh the list before retrying.'),
      'logoutAllFailed' => copy(ne: 'सबै सत्र बन्द भएको पुष्टि भएन।', en: 'Global logout unconfirmed.'),
      _ => null,
    };
  }
  @override
  void initState(){super.initState();_owner=widget.apiService.chatAccountId;_load();}
  bool _current(int epoch)=>mounted&&epoch==_epoch&&_owner!=null&&_owner==widget.apiService.chatAccountId;
  @override
  void dispose(){_epoch++;_items=[];super.dispose();}
  Future<void> _load([String? cursor]) async {
    final epoch=++_epoch;
    setState((){_items=[];_next=null;_errorKey=null;_busy=true;});
    try {
      if(_owner==null||_owner!=widget.apiService.chatAccountId){throw const FormatException('Account changed');}
      final data=await widget.apiService.requestJson('/auth/sessions${cursor==null?'':'?cursor=${Uri.encodeComponent(cursor)}'}',boundAccountId:_owner);
      if(data is! Map||data['items'] is! List){throw const FormatException('Invalid devices');}
      final items=List<Map<String,dynamic>>.from((data['items'] as List).map((item)=>Map<String,dynamic>.from(item as Map)));
      if(_current(epoch)){setState((){_items=items;_next=data['nextCursor'] as String?;});}
    } catch(_){if(mounted&&epoch==_epoch){setState((){_items=[];_errorKey='unavailable';});}}
    finally{if(mounted&&epoch==_epoch){setState((){_busy=false;if(_owner!=widget.apiService.chatAccountId){_items=[];_next=null;}});}}
  }
  Future<void> _revoke(String id) async {
    final copy = context.launchText;
    final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:Text(copy(ne:'साइन आउट गर्ने?',en:'Sign out device?')),
      content:Text(copy(ne:'यो अर्को उपकरणलाई फेरि साइन इन गर्नुपर्नेछ।',en:'The selected other device will need to sign in again.')),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(copy(ne:'रद्द',en:'Cancel'))),
        TextButton(onPressed:()=>Navigator.pop(context,true),child:Text(copy(ne:'पुष्टि',en:'Confirm sign out')))]));
    if(!mounted||confirmed!=true||_busy){return;}
    final epoch=++_epoch;setState((){_busy=true;_errorKey=null;});
    try {
      if(!_current(epoch)){throw const FormatException('Account changed');}
      await widget.apiService.requestJson('/auth/sessions/$id/revoke',method:'POST',boundAccountId:_owner);
      if(_current(epoch)){await _load();}
    } catch(_){if(mounted&&epoch==_epoch){setState((){_items=[];_next=null;_errorKey='actionFailed';});}}
    finally{if(mounted&&epoch==_epoch){setState((){_busy=false;if(_owner!=widget.apiService.chatAccountId){_items=[];_next=null;}});}}
  }
  Future<void> _logoutAll() async {
    if(_busy || _owner==null || _owner!=widget.apiService.chatAccountId) return;
    final copy = context.launchText;
    final generation=widget.apiService.pushSessionGeneration;
    final yes=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(title:Text(copy(ne:'सबै उपकरणबाट साइन आउट?',en:'Sign out everywhere?')),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(copy(ne:'रद्द',en:'Cancel'))),TextButton(onPressed:()=>Navigator.pop(context,true),child:Text(copy(ne:'सबै उपकरण पुष्टि',en:'Confirm all devices')))]));
    if(!mounted || yes!=true || _busy || widget.apiService.pushSessionGeneration!=generation) return;
    setState(()=>_busy=true);
    try { await widget.apiService.logoutAll(); if(mounted) Navigator.of(context).popUntil((route)=>route.isFirst); }
    catch(_) { if(mounted) setState(()=>_errorKey='logoutAllFailed'); }
    finally { if(mounted) setState(()=>_busy=false); }
  }
  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'मेरा उपकरणहरू',en:'My devices'))),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      OutlinedButton(key:const ValueKey('logout-all'),onPressed:_busy?null:_logoutAll,child:Text(copy(ne:'सबै उपकरणबाट साइन आउट',en:'Sign out everywhere'))),
      Text(copy(ne:'उपकरणका नाम ग्राहकले दिएको विवरण हुन्।',en:'Recorded device labels do not prove device identity.')),
      if(errorMessage!=null)Semantics(liveRegion:true,child:Text(errorMessage)),
      if(_busy)const Center(child:CircularProgressIndicator()),
      ElevatedButton(onPressed:_busy?null:()=>_load(),child:Text(copy(ne:'सूची ताजा गर्नुहोस्',en:'Refresh devices'))),
      for(final item in _items)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${item['platform']} — ${item['label']??copy(ne:'उपकरण',en:'Device')}'),Text('${copy(ne:'सुरु',en:'Created')}: ${item['createdAt']}'),Text('${copy(ne:'म्याद',en:'Expires')}: ${item['expiresAt']}'),
        if(item['isCurrent']==true)Text(copy(ne:'यो उपकरण',en:'This device'))
        else ElevatedButton(onPressed:_busy?null:()=>_revoke(item['id'] as String),child:Text(copy(ne:'साइन आउट गर्नुहोस्',en:'Sign out device'))),
      ]))),
      if(_next!=null)TextButton(onPressed:_busy?null:()=>_load(_next),child:Text(copy(ne:'अर्को पृष्ठ',en:'Next devices'))),
    ]));
  }
}
