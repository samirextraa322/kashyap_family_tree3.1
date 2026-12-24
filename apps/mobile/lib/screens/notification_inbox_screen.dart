import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../services/friendly_time.dart';
import '../localization/notification_text.dart';
import '../widgets/heritage.dart';
import 'notification_settings_screen.dart';
import '../services/genealogy_api_service.dart';
import '../services/oem_battery_service.dart';
import 'chat_screen.dart';
import 'my_change_requests_screen.dart';
import 'community_screen.dart';
import 'calendar_events_screen.dart';
import 'calendar_event_detail_screen.dart';
import 'person_search_screen.dart';
import 'official_notices_screen.dart';
import 'link_requests_screen.dart';
import '../widgets/look/app_icon.dart';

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
  List<dynamic> _items=[];
  String? _cursor,_error;
  bool _loading=true,_busy=false;

  @override
  void initState(){super.initState();_load();}
  Future<void> _load({bool older=false}) async {
    if(older && _cursor==null)return;
    setState((){_loading=true;_error=null;});
    try {
      final page=await widget.apiService.requestJson('/notifications${older?'?cursor=${Uri.encodeQueryComponent(_cursor!)}':''}') as Map<String,dynamic>;
      if(mounted){setState((){_items=older?[..._items,...(page['items'] as List)]:page['items'] as List;
        _cursor=page['nextCursor'] as String?;});}
    } catch(_){if(mounted)setState(()=>_error='load');}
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
    } catch(_){if(mounted)setState(()=>_error='open');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _mark(String path) async {
    try {await widget.apiService.requestJson(path,method:'POST');await _load();}
    catch(_){if(mounted)setState(()=>_error='mark');}
  }

  void _openSettings() {
    Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>NotificationSettingsScreen(
      apiService:widget.apiService,onEnablePush:widget.onEnablePush,onDisablePush:widget.onDisablePush,
      oemBatteryService:widget.oemBatteryService)));
  }

  String? _errorText(BuildContext context) {
    final copy = context.launchText;
    return switch (_error) {
      'load' => copy(ne: 'सूचनाहरू लोड गर्न सकिएन। तल तानेर फेरि प्रयास गर्नुहोस्।', en: 'Could not load notifications. Pull down to try again.'),
      'open' => copy(ne: 'सूचना खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।', en: 'Could not open this notification. Please try again.'),
      'mark' => copy(ne: 'परिवर्तन सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।', en: 'The change was not saved. Please try again.'),
      _ => null,
    };
  }

  Widget _card(BuildContext context, Map notice) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final unread = notice['readAt']==null;
    final subject = notice['subject'];
    final message = notificationMessage(notice, nepali: usesNepali);
    return Card(color:unread?context.colors.softPeach:context.colors.surface,child:ListTile(
      contentPadding:const EdgeInsets.symmetric(horizontal:16,vertical:12),
      leading:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:unread?context.colors.surface:context.colors.stone,borderRadius:BorderRadius.circular(15)),
        child:AppIcon(AppGlyph.bell,color:unread?context.colors.accent:context.colors.muted,filled:unread)),
      title:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(subject is String && subject.trim().isNotEmpty) Text(subject.trim(),style:const TextStyle(fontWeight:FontWeight.bold)),
        Text(message,style:TextStyle(fontWeight:unread?FontWeight.w600:FontWeight.normal)),
      ]),
      subtitle:Padding(padding:const EdgeInsets.only(top:8),child:Wrap(spacing:8,children:[
        if(unread) Text(copy(ne:'नयाँ',en:'New'),style:const TextStyle(fontWeight:FontWeight.bold)),
        if(notice['createdAt'] is String) Text(friendlyRelative(notice['createdAt'],nepali:usesNepali)),
      ])),
      trailing:unread?null:IconButton(tooltip:copy(ne:'नपढिएको बनाउनुहोस्',en:'Mark unread'),icon:const Icon(Icons.mark_email_unread),
        onPressed:_busy?null:()=>_mark('/notifications/${notice['id']}/unread')),
      onTap:_busy?null:()=>_open(notice),));
  }

  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    final errorText = _errorText(context);
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'सूचनाहरू',en:'Notifications')),actions:[
      IconButton(tooltip:copy(ne:'सूचनाहरू पुनः लोड गर्नुहोस्',en:'Refresh notifications'),onPressed:_busy?null:()=>_load(),icon:const Icon(Icons.refresh)),
      IconButton(key:const ValueKey('notification-settings'),tooltip:copy(ne:'सूचना सेटिङ',en:'Notification settings'),onPressed:_openSettings,icon:const Icon(Icons.settings_outlined)),
    ]),body:RefreshIndicator(onRefresh:_load,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
      if(errorText!=null)Text(errorText,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_items.any((n)=>(n as Map)['readAt']==null))
        TextButton(onPressed:_busy?null:()=>_mark('/notifications/read-all'),child:Text(copy(ne:'सबै पढियो',en:'Mark all read'))),
      if(_items.isEmpty&&!_loading&&_error==null)HeritageEmpty(icon:Icons.notifications_none,
        message:copy(ne:'अहिलेसम्म सूचना छैन।',en:'No notifications yet.')),
      ..._items.map((raw)=>_card(context,raw as Map)),
      if(_cursor!=null)TextButton(onPressed:_loading||_busy?null:()=>_load(older:true),child:Text(copy(ne:'पुराना सूचनाहरू',en:'Load older'))),
      if(_loading)const Center(child:CircularProgressIndicator()),
    ])));
  }
}
