import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../services/calendar_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/oem_battery_service.dart';
import 'chat_screen.dart';
import 'my_change_requests_screen.dart';
import 'community_screen.dart';
import 'calendar_events_screen.dart';
import 'calendar_event_detail_screen.dart';
import 'oem_battery_checklist_screen.dart';
import 'person_search_screen.dart';
import 'official_notices_screen.dart';
import 'link_requests_screen.dart';

class NotificationInboxScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final Future<bool> Function()? onEnablePush;
  final Future<void> Function()? onDisablePush;
  final OemBatteryService? oemBatteryService;
  const NotificationInboxScreen({super.key, required this.apiService, this.onEnablePush, this.onDisablePush, this.oemBatteryService});
  @override
  State<NotificationInboxScreen> createState() => _NotificationInboxScreenState();
}

class _NotificationInboxScreenState extends State<NotificationInboxScreen> {
  late final OemBatteryService _oemService =
      widget.oemBatteryService ?? OemBatteryService();
  List<dynamic> _items=[];
  String? _cursor,_error;
  Map<String,dynamic>? _preferences;
  bool _loading=true,_busy=false;
  String? _pushStatusKey;

  String? _pushStatusText(BuildContext context) {
    final copy = context.launchText;
    return switch (_pushStatusKey) {
      'enabled' => copy(ne: 'उपकरण सूचना सक्रिय भयो', en: 'Device notifications enabled'),
      'notEnabled' => copy(
          ne: 'अहिले सक्रिय भएन। उपकरणको अनुमति जाँच गर्नुहोस् वा पछि फेरि प्रयास गर्नुहोस्।',
          en: 'Not enabled yet. Check device permission or try again later.',
        ),
      'unavailable' => copy(ne: 'उपकरण सूचना उपलब्ध छैन', en: 'Device notifications unavailable'),
      'disabled' => copy(ne: 'उपकरण सूचना बन्द भयो', en: 'Device notifications disabled'),
      'removeFailed' => copy(ne: 'बन्द भएको पुष्टि हुन सकेन', en: 'Could not confirm removal'),
      _ => null,
    };
  }

  @override
  void initState(){super.initState();_load();}
  Future<void> _load({bool older=false}) async {
    if(older && _cursor==null)return;
    setState((){_loading=true;_error=null;});
    try {
      final page=await widget.apiService.requestJson('/notifications${older?'?cursor=${Uri.encodeQueryComponent(_cursor!)}':''}') as Map<String,dynamic>;
      final prefs=older?_preferences:await widget.apiService.requestJson('/notifications/preferences') as Map<String,dynamic>;
      if(mounted){setState((){_items=older?[..._items,...(page['items'] as List)]:page['items'] as List;
        _cursor=page['nextCursor'] as String?;_preferences=prefs;});}
    } catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_loading=false);}
  }

  Future<void> _open(Map notice) async {
    setState((){_busy=true;_error=null;});
    try {
      await widget.apiService.requestJson('/notifications/${notice['id']}/read',method:'POST');
      if(!mounted)return;
      final target=notice['destination'];
      if(target=='/community'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>CommunityScreen(apiService:widget.apiService)));}
      else if(target=='/chat'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>ChatScreen(apiService:widget.apiService)));}
      else if(target=='/calendar'){
        final eventId=notice['calendarEventId'];
        final validId=eventId is String&&RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$').hasMatch(eventId);
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>validId
          ?CalendarEventDetailScreen(api:widget.apiService,eventId:eventId)
          :CalendarEventsScreen(apiService:widget.apiService)));
      }
      else if(target=='/broadcasts'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>OfficialNoticesScreen(
        apiService:widget.apiService, initialNoticeId:notice['broadcastId'] is String?notice['broadcastId'] as String:null)));}
      else if(target=='/change-requests'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>MyChangeRequestsScreen(api:widget.apiService)));}
      else if(target=='/link-requests'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>LinkRequestsScreen(api:widget.apiService)));}
      else if(target=='/claims'){
        // Notifications intentionally omit private person IDs. Let the member
        // select an authorized person before opening a governed workflow.
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>PersonSearchScreen(apiService:widget.apiService)));
      }
      await _load();
    } catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _openOemChecklist() async {
    if (!mounted || defaultTargetPlatform != TargetPlatform.android) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => OemBatteryChecklistScreen(service: _oemService),
      ),
    );
  }

  Future<void> _preference(String key,bool value) async {
    setState(()=>_busy=true);
    try {final prefs=await widget.apiService.requestJson('/notifications/preferences',method:'PATCH',data:{key:value});
      if(mounted)setState(()=>_preferences=prefs as Map<String,dynamic>);}
    catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  @override
  Widget build(BuildContext context){
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final pushStatus = _pushStatusText(context);
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'सूचनाहरू',en:'Notifications')),actions:[
      IconButton(tooltip:copy(ne:'सूचनाहरू पुनः लोड गर्नुहोस्',en:'Refresh notifications'),onPressed:_busy?null:()=>_load(),icon:const Icon(Icons.refresh)),
    ]),body:RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_error!=null)Text(_error!,style:const TextStyle(color:Colors.red)),
      if(widget.onEnablePush != null) ...[
        Text(copy(ne:'उपकरण सूचना',en:'Device notifications')),
        Wrap(spacing: 8, children: [
          OutlinedButton(onPressed:_busy?null:() async {
            setState(() { _busy=true; _pushStatusKey=null; });
            try { final enabled=await widget.onEnablePush!();
              if(!mounted) return;
              setState(()=>_pushStatusKey=enabled?'enabled':'notEnabled');
              if (enabled && defaultTargetPlatform == TargetPlatform.android) {
                final alreadyShown = await _oemService.hasShownChecklist();
                if (!alreadyShown && mounted) {
                  await _oemService.markChecklistShown();
                  await _openOemChecklist();
                }
              }
            } catch (_) { if(mounted) { setState(()=>_pushStatusKey='unavailable'); } }
            finally { if(mounted) { setState(()=>_busy=false); } }
          },child:Text(copy(ne:'उपकरण सूचना खोल्नुहोस्',en:'Enable'))),
          if(widget.onDisablePush != null) OutlinedButton(onPressed:_busy?null:() async {
            setState(() { _busy=true; _pushStatusKey=null; });
            try { await widget.onDisablePush!();
              if(mounted) { setState(()=>_pushStatusKey='disabled'); }
            } catch (_) { if(mounted) { setState(()=>_pushStatusKey='removeFailed'); } }
            finally { if(mounted) { setState(()=>_busy=false); } }
          },child:Text(copy(ne:'उपकरण सूचना बन्द गर्नुहोस्',en:'Disable'))),
        ]),
        if(pushStatus!=null)Text(pushStatus),
      ],
      if(defaultTargetPlatform == TargetPlatform.android)
        ListTile(
          key: const ValueKey('oem-battery-checklist-tile'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.battery_saver_outlined),
          title: Text(copy(
            ne: 'पृष्ठभूमि सूचना जाँचसूची',
            en: 'Background notification checklist',
          )),
          subtitle: Text(copy(
            ne: 'रिमाइन्डर समयमै आउन ब्याट्री सेटिङ जाँच गर्नुहोस्',
            en: 'Keep reminders reliable on this device',
          )),
          trailing: const Icon(Icons.chevron_right),
          onTap: _busy ? null : _openOemChecklist,
        ),
      if(_preferences!=null)ExpansionTile(title:Text(copy(ne:'सूचना प्राथमिकताहरू',en:'Preferences')),children:[
        for(final item in <(String,String)>[
          ('inAppEnabled',copy(ne:'इन एप सूचना',en:'In app')),('workflowEnabled',copy(ne:'दाबी र संशोधन',en:'Workflows')),
          ('chatEnabled',copy(ne:'सन्देश',en:'Messages')),('familyEventsEnabled',copy(ne:'कार्यक्रम',en:'Events'))])
          SwitchListTile(title:Text(item.$2),value:_preferences![item.$1]==true,
            onChanged:_busy?null:(v)=>_preference(item.$1,v)),
      ]),
      TextButton(onPressed:_busy?null:() async {try{await widget.apiService.requestJson('/notifications/read-all',method:'POST');await _load();}
        catch(e){if(mounted)setState(()=>_error=e.toString());}},child:Text(copy(ne:'सबै पढियो',en:'Mark all read'))),
      if(_items.isEmpty&&!_loading)Text(copy(ne:'अहिलेसम्म सूचना छैन।',en:'No notifications yet.')),
      ..._items.map((raw){final n=raw as Map;return Card(color:n['readAt']==null?const Color(0xFFFFF3E5):Colors.white,child:ListTile(
        contentPadding:const EdgeInsets.symmetric(horizontal:16,vertical:12),
        leading:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:AppTheme.softPeach,borderRadius:BorderRadius.circular(8)),child:Icon(n['readAt']==null?Icons.notifications_active_outlined:Icons.notifications_none)),
        title:Text(n['message']?.toString()??''),subtitle:Padding(padding:const EdgeInsets.only(top:8),child:Text(n['createdAt'] is String?formatNepalInstant(n['createdAt'] as String,nepali:usesNepali):'')),
        trailing:n['readAt']!=null?IconButton(tooltip:copy(ne:'नपढिएको बनाउनुहोस्',en:'Mark unread'),icon:const Icon(Icons.mark_email_unread),onPressed:_busy?null:() async {
          try {await widget.apiService.requestJson('/notifications/${n['id']}/unread',method:'POST');await _load();}
          catch(e){if(mounted){setState(()=>_error=e.toString());}}
        }):null,
        onTap:_busy?null:()=>_open(n),));}),
      if(_cursor!=null)TextButton(onPressed:_loading||_busy?null:()=>_load(older:true),child:Text(copy(ne:'पुराना सूचनाहरू',en:'Load older'))),
      if(_loading)const Center(child:CircularProgressIndicator()),
    ])));
  }
}
