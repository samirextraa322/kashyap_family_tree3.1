import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../services/calendar_time.dart';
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
import 'person_detail_screen.dart';
import 'official_notices_screen.dart';
import 'link_requests_screen.dart';
import 'member_disputes_screen.dart';
import '../widgets/pull_to_refresh.dart';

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
      final remembered=notice['category']=='REMEMBRANCE'?notice['personId']:null;
      if(remembered is String){await Navigator.push(context,MaterialPageRoute(builder:(_)=>PersonDetailScreen(apiService:widget.apiService,personId:remembered)));}
      else if(target=='/community'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>CommunityScreen(apiService:widget.apiService)));}
      else if(target=='/chat'){
        final page=await _chatPage(notice['conversationId']);
        if(!mounted)return;
        await Navigator.push(context,MaterialPageRoute(builder:page));
      }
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

  /// The chat the line is about; the list of chats when it cannot be found.
  Future<WidgetBuilder> _chatPage(Object? conversationId) async {
    final api=widget.apiService,account=widget.apiService.chatAccountId;
    if(conversationId is String&&account!=null){
      final rows=await api.requestJson('/chat/conversations',boundAccountId:account);
      for(final row in (rows as List).whereType<Map>()){
        if(row['id']==conversationId&&row['isParticipant']==true){
          return (_)=>ChatConversationScreen(api:api,conversation:row,userId:account);
        }
      }
    }
    return (_)=>ChatScreen(apiService:api);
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

  Future<void> _unreadMenu(Map notice) async {
    final label = context.launchText(ne: 'नपढिएको बनाउनुहोस्', en: 'Mark unread');
    final chosen = await showModalBottomSheet<bool>(context: context, builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(label), minTileHeight: 56, onTap: () => Navigator.pop(sheet, true)),
      ])));
    if (chosen == true && mounted) await _mark('/notifications/${notice['id']}/unread');
  }

  /// One slim line of the inbox: unread is bold with a red dot; "Mark unread"
  /// waits behind a long press.
  Widget _row(BuildContext context, Map notice) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final unread = notice['readAt'] == null;
    final rawSubject = notice[usesNepali ? 'subjectNe' : 'subjectEn'] ?? notice['subject'];
    final subject = rawSubject is String && rawSubject.trim().isNotEmpty ? rawSubject.trim() : null;
    final message = notificationMessage(notice, nepali: usesNepali);
    final text = Theme.of(context).textTheme;
    final weight = unread ? FontWeight.w700 : FontWeight.w400;
    final unreadLabel = copy(ne: 'नपढिएको बनाउनुहोस्', en: 'Mark unread');
    return Semantics(
      customSemanticsActions: {
        if (!unread) CustomSemanticsAction(label: unreadLabel): () => _mark('/notifications/${notice['id']}/unread'),
      },
      child: InkWell(
        key: ValueKey('notice-${notice['id']}'),
        onTap: _busy ? null : () => _open(notice),
        onLongPress: _busy || unread ? null : () => _unreadMenu(notice),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 20, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 20, child: unread
              ? Padding(padding: EdgeInsets.only(top: MediaQuery.textScalerOf(context).scale(16) * 0.75 - 5), child: Center(child: Container(
                  key: ValueKey('unread-dot-${notice['id']}'), width: 8, height: 8,
                  decoration: BoxDecoration(color: context.colors.accent, shape: BoxShape.circle),
                  child: Semantics(label: copy(ne: 'नयाँ', en: 'New')))))
              : null),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (subject != null) Text(subject, style: text.bodyLarge?.copyWith(fontWeight: weight)),
              Text(message, style: subject == null
                ? text.bodyLarge?.copyWith(fontWeight: weight)
                : text.bodyMedium?.copyWith(fontWeight: unread ? FontWeight.w600 : FontWeight.w400)),
              if (notice['createdAt'] is String) Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(friendlyRelative(notice['createdAt'], nepali: usesNepali),
                  style: text.bodySmall?.copyWith(color: context.colors.muted))),
              if (notice['action'] == 'RELATIVE_JOINED' && notice['personId'] is String) TextButton(
                key: ValueKey('notice-not-right-${notice['id']}'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
                onPressed: _busy ? null : () => Navigator.push(context, MaterialPageRoute<void>(
                  builder: (_) => MemberDisputesScreen(api: widget.apiService, personId: notice['personId'] as String))),
                child: Text(copy(ne: 'यो ठीक होइन?', en: 'Not right?'))),
            ])),
          ]),
        ),
      ),
    );
  }

  /// Rows under "Today" and "Earlier", by the date in Nepal.
  List<Widget> _grouped(BuildContext context) {
    final copy = context.launchText;
    final now = nepalWallClock(DateTime.now().toUtc());
    bool isToday(Map notice) {
      final at = DateTime.tryParse('${notice['createdAt']}');
      if (at == null) return false;
      final wall = nepalWallClock(at.toUtc());
      return wall.year == now.year && wall.month == now.month && wall.day == now.day;
    }
    final notices = _items.cast<Map>();
    return [
      for (final (title, rows) in [
        (copy(ne: 'आज', en: 'Today'), notices.where(isToday).toList()),
        (copy(ne: 'पहिलेका', en: 'Earlier'), notices.where((n) => !isToday(n)).toList()),
      ])
        if (rows.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 14, 20, 2),
            child: Semantics(header: true, child: Text(title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(color: context.colors.muted)))),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 28, color: context.colors.outline),
            _row(context, rows[i]),
          ],
        ],
    ];
  }

  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    final errorText = _errorText(context);
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'सूचनाहरू',en:'Notifications')),actions:[
      IconButton(key:const ValueKey('notification-settings'),tooltip:copy(ne:'सूचना सेटिङ',en:'Notification settings'),onPressed:_openSettings,icon:const Icon(Icons.settings_outlined)),
    ]),body:PullToRefresh(onRefresh:_load,label:copy(ne:'सूचनाहरू पुनः लोड गर्नुहोस्',en:'Refresh notifications'),child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.symmetric(vertical:8),children:[
      if(errorText!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:Text(errorText,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(_items.any((n)=>(n as Map)['readAt']==null))
        Align(alignment:AlignmentDirectional.centerEnd,child:Padding(padding:const EdgeInsets.symmetric(horizontal:8),
          child:TextButton(onPressed:_busy?null:()=>_mark('/notifications/read-all'),child:Text(copy(ne:'सबै पढियो',en:'Mark all read'))))),
      if(_items.isEmpty&&!_loading&&_error==null)Padding(padding:const EdgeInsets.all(16),child:HeritageEmpty(icon:Icons.notifications_none,
        message:copy(ne:'अहिलेसम्म सूचना छैन।',en:'No notifications yet.'))),
      ..._grouped(context),
      if(_cursor!=null)TextButton(onPressed:_loading||_busy?null:()=>_load(older:true),child:Text(copy(ne:'पुराना सूचनाहरू',en:'Load older'))),
      if(_loading)const Center(child:CircularProgressIndicator()),
    ])));
  }
}
