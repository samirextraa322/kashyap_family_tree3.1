import 'package:flutter/material.dart';
import 'community/community_format.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';

class CommentCasesScreen extends StatefulWidget {
 final GenealogyApiService api; final String postId;
 const CommentCasesScreen({super.key,required this.api,required this.postId});
 @override
 State<CommentCasesScreen> createState()=>_CommentCasesScreenState();
}
class _CommentCasesScreenState extends State<CommentCasesScreen>{
 Map? _page; String? _error; bool _busy=false;
 @override
 void initState(){super.initState();_load();}
 Future<void> _load([String? before]) async {
  setState(()=>_busy=true);
  try {final page=await widget.api.requestJson('/community/posts/${widget.postId}/comment-reports${before==null?'':'?before=${Uri.encodeComponent(before)}'}');if(mounted){setState((){_page=page as Map;_error=null;});}}
  catch(e){if(mounted){setState((){_page=null;_error=friendlyError(e, nepali: context.usesNepali);});}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 Future<void> _review(Map c,String decision) async {
  final result=await Navigator.push<Map>(context,MaterialPageRoute(builder:(_)=>const CommentReportEditor(review:true)));
  if(!mounted||result==null){return;}
  setState(()=>_busy=true);
  try{await widget.api.requestJson('/community/posts/${widget.postId}/comment-reports/${c['sequence']}/review',method:'POST',data:{'decision':decision,'notes':result['reason']});if(mounted){await _load();}}
  catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 Future<void> _restore(Map c) async {
  final result=await Navigator.push<Map>(context,MaterialPageRoute(builder:(_)=>const CommentReportEditor(restoration:true)));
  if(!mounted||result==null){return;}
  setState(()=>_busy=true);
  try{await widget.api.requestJson('/community/posts/${widget.postId}/comments/${c['commentId']}/restore',method:'POST',data:{'version':c['moderationVersion'],'reason':result['reason']});if(mounted){await _load();}}
  catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 @override
 Widget build(BuildContext context){
  final copy = context.launchText;
  return Scaffold(appBar:AppBar(title:Text(copy(ne:'टिप्पणी रिपोर्ट प्रकरणहरू',en:'Comment report cases'))),body:ListView(padding:const EdgeInsets.all(16),children:[
  if(_error!=null)Text(_error!),
  ...((_page?['items'] as List?) ?? []).map<Widget>((c)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(c['content']),Text('${communityReportText(c['category'],nepali:context.usesNepali)} · ${c['reason']}'),Text([communityStatusText(c['status'],nepali:context.usesNepali),if(c['reviewNotes']!=null)'${c['reviewNotes']}'].join(' · ')),if(c['removed']==true)Text(copy(ne:'यो टिप्पणी हटाइएको छ',en:'This comment has been removed')),if(c['canRestore']==true)TextButton(onPressed:_busy?null:()=>_restore(c as Map),child:Text(copy(ne:'टिप्पणी पुनर्स्थापना',en:'Restore comment'))),if(c['status']=='OPEN'&&c['removed']!=true)Wrap(children:[TextButton(onPressed:_busy?null:()=>_review(c as Map,'KEEP'),child:Text(copy(ne:'टिप्पणी राख्नुहोस्',en:'Keep comment'))),TextButton(onPressed:_busy?null:()=>_review(c as Map,'REMOVE'),child:Text(copy(ne:'रिपोर्ट गरिएको टिप्पणी हटाउनुहोस्',en:'Remove reported comment')))])])))),
  TextButton(onPressed:_busy?null:()=>_load(),child:Text(copy(ne:'पछिल्ला टिप्पणी प्रकरणहरू',en:'Latest comment cases'))),
  TextButton(onPressed:_busy||_page?['nextBefore']==null?null:()=>_load(_page!['nextBefore'] as String),child:Text(copy(ne:'पुराना टिप्पणी प्रकरणहरू',en:'Older comment cases'))),
 ]));
 }
}
class CommentReportEditor extends StatefulWidget {
 final bool review; final bool restoration;
 const CommentReportEditor({super.key,this.review=false,this.restoration=false});
 @override
 State<CommentReportEditor> createState()=>_CommentReportEditorState();
}
class _CommentReportEditorState extends State<CommentReportEditor>{
 final _reason=TextEditingController();String _category='OTHER';
 @override
 void dispose(){_reason.dispose();super.dispose();}
 @override
 Widget build(BuildContext context){
  final copy = context.launchText;
  return Scaffold(appBar:AppBar(title:Text(widget.restoration?copy(ne:'टिप्पणी पुनर्स्थापना',en:'Restore comment'):widget.review?copy(ne:'टिप्पणी प्रकरण समीक्षा',en:'Review comment case'):copy(ne:'टिप्पणी रिपोर्ट',en:'Report comment'))),body:ListView(padding:const EdgeInsets.all(16),children:[
  if(!widget.review&&!widget.restoration)DropdownButtonFormField<String>(isExpanded: true, initialValue:_category,decoration:InputDecoration(labelText:copy(ne:'रिपोर्ट प्रकार',en:'Report category')),items:['ABUSE','PRIVACY','SPAM','OTHER'].map((c)=>DropdownMenuItem(value:c,child:Text(communityReportText(c,nepali:context.usesNepali)))).toList(),onChanged:(v)=>setState(()=>_category=v!)),
  TextField(controller:_reason,maxLength:1000,onChanged:(_)=>setState((){}),decoration:InputDecoration(labelText:widget.restoration?copy(ne:'पुनर्स्थापनाको कारण',en:'Restoration reason'):widget.review?copy(ne:'समीक्षा टिप्पणी',en:'Review notes'):copy(ne:'रिपोर्टको कारण',en:'Comment report reason'))),
  FilledButton(onPressed:_reason.text.trim().length<5?null:()=>Navigator.pop(context,{'reason':_reason.text.trim(),if(!widget.review&&!widget.restoration)'category':_category}),child:Text(widget.restoration?copy(ne:'पुनर्स्थापना पुष्टि',en:'Confirm restoration'):widget.review?copy(ne:'समीक्षा पठाउनुहोस्',en:'Submit review'):copy(ne:'रिपोर्ट पठाउनुहोस्',en:'Submit comment report'))),
 ]));
 }
}
