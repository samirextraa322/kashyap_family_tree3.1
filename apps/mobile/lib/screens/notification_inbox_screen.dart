import 'dart:async';
import 'family_group_screen.dart';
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
import 'community/community_comments_screen.dart' show openCommunityPost;
import 'community_screen.dart';
import 'calendar_events_screen.dart';
import 'calendar_event_detail_screen.dart';
import 'person_search_screen.dart';
import 'my_claims_screen.dart';
import 'family_events_screen.dart';
import 'our_roots_screen.dart';
import 'person_detail_screen.dart';
import 'new_family/distant_join_flows.dart';
import 'official_notices_screen.dart';
import 'push_destination.dart';
import '../services/native_push_inbox_router.dart' show PushKind;
import 'link_requests_screen.dart';
import 'member_disputes_screen.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/look/quiet_loading.dart';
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
  bool _loadInFlight=false;

  @override
  void initState(){super.initState();_load();}
  Future<void> _load({bool older=false}) async {
    if (_loadInFlight) return;
    if(older && _cursor==null)return;
    _loadInFlight=true;
    setState((){_loading=true;_error=null;});
    try {
      final page=await widget.apiService.requestJson('/notifications${older?'?cursor=${Uri.encodeQueryComponent(_cursor!)}':''}') as Map<String,dynamic>;
      if(mounted){setState((){_items=older?[..._items,...(page['items'] as List)]:page['items'] as List;
        _cursor=page['nextCursor'] as String?;});}
    } catch(_){if(mounted)setState(()=>_error='load');}
    finally{_loadInFlight=false;if(mounted)setState(()=>_loading=false);}
  }

  Future<void> _open(Map notice) async {
    if (_busy) return;
    setState((){_busy=true;_error=null;});
    try {
      // The page opens at once; marking it read must not hold it up or stop it.
      unawaited(_readNotice(notice));
      final target=notice['destination'];
      final remembered=const {'REMEMBRANCE','BIRTHDAY'}.contains(notice['category'])?notice['personId']:null;
      // Taken back or answered: the line says so, and there is no page to open.
      if(notice['settled']==true){}
      // A notice about one household branch opens that branch.
      else if(notice['branch'] is Map){
        final page=await branchNoticePage(widget.apiService,notice['branch']);
        if(!mounted)return;
        await Navigator.push(context,MaterialPageRoute(builder:page??(_)=>FamilyGroupScreen(api:widget.apiService)));
      }
      // Joining through a shared ancestor: all requests, or the big family.
      else if('${notice['action']}'.startsWith('FAMILY_JOIN_')||'${notice['action']}'.startsWith('FAMILY_GROUP_')){
        final page=await joinNoticePage(widget.apiService,joinId:notice['joinId'],familyId:notice['familyId'],group:'${notice['action']}'.startsWith('FAMILY_GROUP_'));
        if(!mounted)return;
        await Navigator.push(context,MaterialPageRoute(builder:page));
      }
      // Waiting requests are answered under "To review" on My family.
      else if(notice['action']=='FAMILY_ADD_FOR_ADMIN'||notice['action']=='JOIN_CLAIM_FOR_ADMIN'||notice['action']=='UNPLACED_MEMBER_WAITING'||notice['action']=='DISTANT_SECOND_YES_ANSWERED'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>FamilyGroupScreen(api:widget.apiService)));}
      else if(notice['action']=='DISTANT_SECOND_YES_NEEDED'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>SecondYesFlowScreen(api:widget.apiService)));}
      // A family admin decides on the admin website; this app has no page for it.
      else if(notice['action']=='FAMILY_SAFETY_LATER_JOINS'){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.launchText(ne:'यसको निर्णय एडमिन वेबसाइट खोलेर गर्नुहोस्।',en:'Open the admin website to decide this.'))));}
      else if('${notice['action']}'.startsWith('CULTURE_ARTICLE_')){await Navigator.push(context,MaterialPageRoute(builder:(_)=>OurRootsScreen(api:widget.apiService,learnFirst:true)));}
      else if(remembered is String){await Navigator.push(context,MaterialPageRoute(builder:(_)=>PersonDetailScreen(apiService:widget.apiService,personId:remembered)));}
      else if(target=='/community'&&notice['postId'] is String){await openCommunityPost(context,widget.apiService,notice['postId'] as String);}
      else if(target=='/community'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>CommunityScreen(apiService:widget.apiService)));}
      else if(target=='/chat'){
        final page=await _chatPage(notice['conversationId']);
        if(!mounted)return;
        await Navigator.push(context,MaterialPageRoute(builder:page));
      }
      else if(notice['category']=='BIRTHDAY'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>FamilyEventsScreen(api:widget.apiService,showBackButton:true)));}
      else if(target=='/calendar'){
        final eventId=notice['calendarEventId'];
        final validId=eventId is String&&RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$').hasMatch(eventId);
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>validId
          ?CalendarEventDetailScreen(api:widget.apiService,eventId:eventId,
              showPhotos:notice['action']=='CALENDAR_EVENT_PHOTOS_ADDED')
          :CalendarEventsScreen(apiService:widget.apiService)));
      }
      else if(target=='/broadcasts'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>OfficialNoticesScreen(
        apiService:widget.apiService, initialNoticeId:notice['broadcastId'] is String?notice['broadcastId'] as String:null)));}
      else if(target=='/change-requests'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>MyChangeRequestsScreen(api:widget.apiService)));}
      else if(target=='/family'||target=='/distant-join'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>FamilyGroupScreen(api:widget.apiService)));}
      // The same page as the phone's own notice opens: the chat, the waiting
      // page of the person who asked, or My family for an admin.
      else if(target=='/family-code-join'){
        final page=await pushDestination(widget.apiService,switch(notice['action']){
          'FAMILY_CODE_JOIN_CHAT_MESSAGE'=>PushKind.familyCodeJoinChat,
          'FAMILY_CODE_JOIN_UNDONE'=>PushKind.familyCodeJoinUndone,
          'FAMILY_CODE_JOIN_ENDED'||'FAMILY_CODE_JOIN_DECLINED'=>PushKind.familyCodeJoinEnded,
          _=>PushKind.familyCodeJoin,
        });
        if(!mounted)return;
        if(page!=null){await Navigator.push(context,MaterialPageRoute(builder:page));}
      }
      else if(target=='/link-requests'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>LinkRequestsScreen(api:widget.apiService)));}
      else if(target=='/claims'){
        // Own-request outcomes use the existing ownership-checked list.
        // Reviewer and dispute notices still require a separate workflow.
        const ownOutcomes={'CLAIM_SUBMITTED','CLAIM_RESUBMITTED','CLAIM_CORRECTION_REQUESTED',
          'CLAIM_TIER2_CORRECTION_REQUIRED','CLAIM_TIER2_REJECTED','CLAIM_WITHDRAWN','CLAIM_APPROVED_AND_LINKED'};
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>ownOutcomes.contains(notice['action'])
          ?MyClaimsScreen(api:widget.apiService):PersonSearchScreen(apiService:widget.apiService)));
      }
    } catch(_){if(mounted)setState(()=>_error='open');}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _readNotice(Map notice) async {
    try {
      final result = await widget.apiService.requestJson(
          '/notifications/${notice['id']}/read', method: 'POST');
      if (!mounted) return;
      setState(() {
        _items = _items.map((item) => item['id'] == notice['id']
            ? {...(item as Map), 'readAt': result is Map ? result['readAt'] ?? true : true}
            : item).toList();
      });
    } catch (_) {
      // Read receipts fail quietly; the notice simply stays unread.
    }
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
      'load' => copy(ne: 'सूचनाहरू लोड गर्न सकिएन।', en: 'Could not load notifications.'),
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

  /// Who or what the line is about: a face where a person is named, otherwise
  /// a quiet tile with the kind of news.
  Widget _tile(BuildContext context, Map notice, String? subject) {
    final category = notice['category'];
    if (subject != null && (category == 'CHAT' || category == 'REMEMBRANCE')) {
      return HeritageAvatar(
          name: subject,
          size: 44,
          deceased: category == 'REMEMBRANCE',
          decorative: true);
    }
    final glyph = switch (category) {
      'EVENT' || 'BIRTHDAY' => AppGlyph.event,
      'CHAT' => AppGlyph.chat,
      'REMEMBRANCE' => AppGlyph.diyo,
      'COMMUNITY' => AppGlyph.post,
      'BROADCAST' => AppGlyph.bell,
      _ => AppGlyph.user,
    };
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: context.colors.field, borderRadius: BorderRadius.circular(12)),
      child: AppIcon(glyph, size: 24, color: context.colors.text),
    );
  }

  /// One line of news. New ones carry a red dot; "Mark unread" waits behind a
  /// long press.
  Widget _row(BuildContext context, Map notice) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final unread = notice['readAt'] == null;
    final rawSubject = notice[usesNepali ? 'subjectNe' : 'subjectEn'] ?? notice['subject'];
    final subject = rawSubject is String && rawSubject.trim().isNotEmpty ? rawSubject.trim() : null;
    final message = notificationMessage(notice, nepali: usesNepali);
    final text = Theme.of(context).textTheme;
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
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _tile(context, notice, subject),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (subject != null) Text(subject, style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
              Text(message, style: subject == null
                ? text.bodyLarge?.copyWith(fontWeight: unread ? FontWeight.w600 : null)
                : text.bodyLarge),
              if (notice['createdAt'] is String)
                Text(friendlyRelative(notice['createdAt'], nepali: usesNepali),
                  style: text.bodySmall?.copyWith(color: context.colors.muted)),
              if (notice['action'] == 'RELATIVE_JOINED' && notice['personId'] is String) TextButton(
                key: ValueKey('notice-not-right-${notice['id']}'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 48)),
                onPressed: _busy ? null : () => Navigator.push(context, MaterialPageRoute<void>(
                  builder: (_) => MemberDisputesScreen(api: widget.apiService, personId: notice['personId'] as String))),
                child: Text(copy(ne: 'यो ठीक होइन?', en: 'Not right?'))),
            ])),
            SizedBox(width: 20, height: 28, child: unread
              ? Align(alignment: AlignmentDirectional.centerEnd, child: Container(
                  key: ValueKey('unread-dot-${notice['id']}'), width: 8, height: 8,
                  decoration: BoxDecoration(color: context.colors.accent, shape: BoxShape.circle),
                  child: Semantics(label: copy(ne: 'नयाँ', en: 'New'))))
              : null),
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
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Semantics(header: true, child: Text(title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(color: context.colors.muted)))),
          for (final row in rows) _row(context, row),
        ],
    ];
  }

  @override
  Widget build(BuildContext context){
    final copy = context.launchText;
    final errorText = _errorText(context);
    return Scaffold(appBar:AppBar(title:Text(copy(ne:'सूचनाहरू',en:'Notifications')),actions:[
      PopupMenuButton<VoidCallback>(
        key: const ValueKey('notification-menu'),
        tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
        icon: const AppIcon(AppGlyph.more, size: 24),
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          if (_items.any((n) => (n as Map)['readAt'] == null))
            PopupMenuItem(value: () => _mark('/notifications/read-all'), enabled: !_busy,
              child: Text(copy(ne: 'सबै पढियो', en: 'Mark all read'))),
          PopupMenuItem(value: () => Navigator.push(context, MaterialPageRoute<void>(
              builder: (_) => OfficialNoticesScreen(apiService: widget.apiService))),
            child: Text(copy(ne: 'व्यवस्थापकका सूचना', en: 'Official notices'))),
          PopupMenuItem(key: const ValueKey('notification-settings'), value: _openSettings,
            child: Text(copy(ne: 'सूचना सेटिङ', en: 'Notification settings'))),
        ]),
    ]),body:PullToRefresh(onRefresh:_load,label:copy(ne:'सूचनाहरू पुनः लोड गर्नुहोस्',en:'Refresh notifications'),child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.symmetric(vertical:8),children:[
      if(errorText!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:Text(errorText,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(_error=='load')TextButton(key:const Key('notice-retry'),
        style:TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize:const Size(48,48)),onPressed:_loading?null:_load,
        child:Text(copy(ne:'फेरि प्रयास गर्नुहोस्',en:'Try again'))),
      if(_items.isEmpty&&!_loading&&_error==null)Padding(padding:const EdgeInsets.all(16),child:HeritageEmpty(icon:AppGlyph.bell,
        message:copy(ne:'अहिलेसम्म सूचना छैन।',en:'No notifications yet.'))),
      ..._grouped(context),
      if(_cursor!=null)TextButton(style: context.redWords, onPressed:_loading||_busy?null:()=>_load(older:true),child:Text(copy(ne:'पुराना सूचनाहरू',en:'Load older'))),
      if(_loading)const LoadingRows(count: 5),
    ])));
  }
}
