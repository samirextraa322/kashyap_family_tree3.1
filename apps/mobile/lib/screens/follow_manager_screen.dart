import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/heritage.dart';

class FollowManagerScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  const FollowManagerScreen({super.key,required this.apiService});
  @override State<FollowManagerScreen> createState()=>_FollowManagerScreenState();
}
class _FollowManagerScreenState extends State<FollowManagerScreen> {
  final _search=TextEditingController();
  List<dynamic> _follows=[],_branches=[];
  List<PersonSummary> _people=[];
  String? _branch,_error;
  int _generation=3;
  String _group='PARENTS';
  bool _busy=false;
  final Map<String,PersonSummary> _names={};
  @override void initState(){super.initState();_load();}
  @override void dispose(){_search.dispose();super.dispose();}
  Future<void> _load() async {
    try{
      final follow=await widget.apiService.requestJson('/notifications/follows') as List;
      final branches=await widget.apiService.requestJson('/genealogy/branches') as List;
      if(mounted){setState((){_follows=follow;_branches=branches;_error=null;});}
      await _loadNames(follow);
    }catch(_){if(mounted){setState(()=>_error='failed');}}
  }
  /// Best effort: a followed person the member can no longer see stays unnamed.
  Future<void> _loadNames(List follows) async {
    for(final raw in follows){
      final id=(raw as Map)['personId'];
      if(raw['targetType']!='PERSON'||id is! String||_names.containsKey(id))continue;
      try{
        final detail=await widget.apiService.getPerson(id);
        if(!mounted)return;
        setState(()=>_names[id]=detail);
      }catch(_){}
    }
  }
  Future<void> _act(Future<void> Function() fn) async {
    setState((){_busy=true;_error=null;});
    try{await fn();await _load();}catch(_){if(mounted){setState(()=>_error='failed');}}
    finally{if(mounted){setState(()=>_busy=false);}}
  }
  Future<void> _add(Map<String,dynamic> body)=>_act(() async {
    await widget.apiService.requestJson('/notifications/follows',method:'POST',data:body);
  });
  String _groupText(BuildContext context, Object? group) {
    final copy = context.launchText;
    return switch (group) {
      'PARENTS' => copy(ne:'अभिभावक',en:'Parents'),
      'CHILDREN' => copy(ne:'सन्तान',en:'Children'),
      'SPOUSES' => copy(ne:'जीवनसाथी',en:'Spouses'),
      'SIBLINGS' => copy(ne:'दाजुभाइ-दिदीबहिनी',en:'Brothers and sisters'),
      _ => copy(ne:'परिवार',en:'Family'),
    };
  }
  String _branchName(BuildContext context, Object? id) {
    for(final item in _branches){
      final b=item as Map;
      if(b['id']==id){
        return (b[context.usesNepali?'nameNepali':'nameEnglish']??b['nameNepali']??b['nameEnglish'])?.toString()??'';
      }
    }
    return '';
  }
  String _followText(BuildContext context, Map f) {
    final copy = context.launchText;
    final branch = _branchName(context, f['branchId']);
    switch (f['targetType']) {
      case 'PERSON':
        final person = _names[f['personId']];
        return '${copy(ne:'व्यक्ति',en:'Person')}: ${person?.displayName(context.usesNepali) ?? copy(ne:'नाम उपलब्ध छैन',en:'Name unavailable')}';
      case 'IMMEDIATE_FAMILY':
        return copy(ne:'नजिकको परिवार',en:'Immediate family');
      case 'RELATIONSHIP_GROUP':
        return _groupText(context, f['relationshipGroup']);
      case 'BRANCH':
      case 'GENERATION':
        final title = copy(ne:'शाखा',en:'Branch');
        return branch.isEmpty ? title : '$title: $branch';
      default:
        return copy(ne:'अनुसरण',en:'Following');
    }
  }
  @override Widget build(BuildContext context){
    final copy = context.launchText;
    final usesNepali = context.usesNepali;
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'अनुसरण',en:'Following'))),
    body:RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_error!=null)Text(copy(ne:'अनुसरण अद्यावधिक हुन सकेन। फेरि प्रयास गर्नुहोस्।',en:'Following could not be updated. Please try again.'),style:TextStyle(color:Theme.of(context).colorScheme.error)),
      Text(copy(ne:'व्यक्ति, परिवार, शाखा वा पुस्ताको स्वीकृत परिवर्तनका सूचनाहरू लिनुहोस्।',en:'Receive notices for approved changes to a person, family, branch or generation.')),
      const SizedBox(height:12),
      TextField(controller:_search,decoration:InputDecoration(labelText:copy(ne:'व्यक्ति खोज्नुहोस्',en:'Find person')),onSubmitted:(_)=>_act(() async {
        final people=await widget.apiService.searchPersons(query:_search.text);
        if(mounted){setState(()=>_people=people);}
      })),
      ElevatedButton(onPressed:_busy?null:()=>_act(() async {
        final people=await widget.apiService.searchPersons(query:_search.text);
        if(mounted){setState(()=>_people=people);}
      }),child:Text(copy(ne:'व्यक्ति खोज्नुहोस्',en:'Search people'))),
      ..._people.map((p){
        final preferred = usesNepali ? p.primaryNameNepali : p.primaryNameEnglish;
        final fallback = usesNepali ? p.primaryNameEnglish : p.primaryNameNepali;
        final label = (preferred != null && preferred.trim().isNotEmpty) ? preferred : (fallback?.trim().isNotEmpty == true ? fallback! : copy(ne:'सदस्य',en:'Member'));
        return ListTile(title:Text(label),
          trailing:const Icon(Icons.person_add),onTap:_busy?null:()=>_add({'targetType':'PERSON','personId':p.id}));
      }),
      const Divider(),
      ListTile(title:Text(copy(ne:'नजिकको परिवार',en:'Immediate family')),trailing:const Icon(Icons.add),
        onTap:_busy?null:()=>_add({'targetType':'IMMEDIATE_FAMILY'})),
      DropdownButtonFormField<String>(isExpanded:true,initialValue:_group,decoration:InputDecoration(labelText:copy(ne:'सम्बन्ध समूह',en:'Relationship group')),
        items:['PARENTS','CHILDREN','SPOUSES','SIBLINGS'].map((g)=>DropdownMenuItem(value:g,child:Text(_groupText(context,g)))).toList(),
        onChanged:(v)=>setState(()=>_group=v??_group)),
      TextButton(onPressed:_busy?null:()=>_add({'targetType':'RELATIONSHIP_GROUP','relationshipGroup':_group}),child:Text(copy(ne:'सम्बन्ध समूह अनुसरण',en:'Follow group'))),
      const Divider(),
      DropdownButtonFormField<String>(isExpanded:true,initialValue:_branch,decoration:InputDecoration(labelText:copy(ne:'शाखा',en:'Branch')),
        items:_branches.map((item){final b=item as Map;return DropdownMenuItem<String>(value:b['id'].toString(),child:Text((usesNepali ? b['nameNepali'] : b['nameEnglish'])?.toString()??b['nameNepali']?.toString()??b['code'].toString()));}).toList(),
        onChanged:(v)=>setState(()=>_branch=v)),
      TextButton(onPressed:_busy||_branch==null?null:()=>_add({'targetType':'BRANCH','branchId':_branch}),child:Text(copy(ne:'शाखा अनुसरण',en:'Follow branch'))),
      Wrap(spacing:16,crossAxisAlignment:WrapCrossAlignment.center,children:[Text(copy(ne:'पुस्ता',en:'Generation')),DropdownButton<int>(value:_generation,
        items:List.generate(100,(i)=>DropdownMenuItem(value:i+1,child:Text('${i+1}'))),onChanged:(v)=>setState(()=>_generation=v??_generation)),
        TextButton(onPressed:_busy||_branch==null?null:()=>_add({'targetType':'GENERATION','branchId':_branch,'generation':_generation}),child:Text(copy(ne:'अनुसरण',en:'Follow')))]),
      const Divider(),Text(copy(ne:'अनुसरण गरिएका',en:'Following'),style:const TextStyle(fontWeight:FontWeight.bold)),
      if(_follows.isEmpty)HeritageEmpty(icon:Icons.notifications_none,
        message:copy(ne:'तपाईंले अहिलेसम्म कसैलाई अनुसरण गर्नुभएको छैन। माथिबाट व्यक्ति, परिवार वा शाखा छान्नुहोस्।',en:'You are not following anyone yet. Choose a person, family or branch above.')),
      ..._follows.map((raw){final f=raw as Map;return ListTile(title:Text(_followText(context,f)),
        subtitle:f['generation']==null?null:Text(copy(ne:'पुस्ता ${f['generation']}',en:'Generation ${f['generation']}')),
        trailing:IconButton(tooltip:copy(ne:'अनुसरण हटाउनुहोस्',en:'Unfollow'),icon:const Icon(Icons.remove_circle_outline),onPressed:_busy?null:()=>_act(() async {
          await widget.apiService.requestJson('/notifications/follows/${f['id']}',method:'DELETE');
        })));}),
    ])));
  }
}
