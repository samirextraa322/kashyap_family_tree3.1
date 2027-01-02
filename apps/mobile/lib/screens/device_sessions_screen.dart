import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/look_parts.dart';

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
      'unavailable' => copy(ne: 'फोन र यन्त्रको सूची खोल्न सकिएन।', en: 'Device list unavailable. Refresh to retry.'),
      'actionFailed' => copy(ne: 'कार्य पुष्टि भएन। सूची ताजा गर्नुहोस्।', en: 'That may not have worked. Refresh the list to check.'),
      'logoutAllFailed' => copy(ne: 'सबै फोन र यन्त्रबाट साइन आउट भयो कि भएन थाहा भएन।', en: 'We could not sign out every device. Please try again.'),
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
    setState((){if(cursor==null){_items=[];_next=null;}_errorKey=null;_busy=true;});
    try {
      if(_owner==null||_owner!=widget.apiService.chatAccountId){throw const FormatException('Account changed');}
      final data=await widget.apiService.requestJson('/auth/sessions${cursor==null?'':'?cursor=${Uri.encodeComponent(cursor)}'}',boundAccountId:_owner);
      if(data is! Map||data['items'] is! List){throw const FormatException('Invalid devices');}
      final items=List<Map<String,dynamic>>.from((data['items'] as List).map((item)=>Map<String,dynamic>.from(item as Map)));
      if(_current(epoch)){setState((){_items=[if(cursor!=null)..._items,...items.where((i)=>i['isCurrent']==true),...items.where((i)=>i['isCurrent']!=true)];_next=data['nextCursor'] as String?;});}
    } catch(_){if(mounted&&epoch==_epoch){setState((){if(cursor==null)_items=[];_errorKey='unavailable';});}}
    finally{if(mounted&&epoch==_epoch){setState((){_busy=false;if(_owner!=widget.apiService.chatAccountId){_items=[];_next=null;}});}}
  }
  Future<void> _revoke(String id) async {
    final copy = context.launchText;
    final confirmed=await showDialog<bool>(context:context,builder:(context)=>AppDialog(scrollable:true,
      title:Text(copy(ne:'साइन आउट गर्ने?',en:'Sign out device?')),
      content:Text(copy(ne:'यो अर्को उपकरणलाई फेरि साइन इन गर्नुपर्नेछ।',en:'The selected other device will need to sign in again.')),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(copy(ne:'रद्द',en:'Cancel'))),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(copy(ne:'पुष्टि',en:'Confirm sign out')))]));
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
    final yes=await showDialog<bool>(context:context,builder:(context)=>AppDialog(scrollable:true,title:Text(copy(ne:'सबै उपकरणबाट साइन आउट?',en:'Sign out everywhere?')),
      content:Text(copy(ne:'यो फोन पनि साइन आउट हुन्छ। फेरि साइन इन गर्नुपर्नेछ। यो फोनका नपठाइएका सन्देश र मस्यौदा हट्छन्।',en:'This phone signs out too. You must sign in again. Unsent messages and drafts on this phone are removed.')),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(copy(ne:'रद्द',en:'Cancel'))),FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(copy(ne:'सबै फोनबाट साइन आउट',en:'Sign out everywhere')))]));
    if(!mounted || yes!=true || _busy || widget.apiService.pushSessionGeneration!=generation) return;
    setState(()=>_busy=true);
    try { await widget.apiService.logoutAll(); if(mounted) Navigator.of(context).popUntil((route)=>route.isFirst); }
    catch(_) { if(mounted) setState(()=>_errorKey='logoutAllFailed'); }
    finally { if(mounted) setState(()=>_busy=false); }
  }
  String _deviceName(BuildContext context, Map<String,dynamic> item) {
    final copy = context.launchText;
    final platform = item['platform']?.toString().toLowerCase();
    if (item['isCurrent'] == true) {
      return platform == 'web'
          ? copy(ne: 'यो वेब ब्राउजर', en: 'This web browser')
          : platform == 'android' || platform == 'ios'
              ? copy(ne: 'यो फोन', en: 'This phone')
              : copy(ne: 'यो उपकरण', en: 'This device');
    }
    return switch (platform) {
      'web' => copy(ne: 'वेब ब्राउजर', en: 'Web browser'),
      'android' => copy(ne: 'एन्ड्रोइड फोन', en: 'Android phone'),
      'ios' => copy(ne: 'आइफोन', en: 'iPhone'),
      _ => copy(ne: 'उपकरण', en: 'Device'),
    };
  }
  Widget _device(BuildContext context, Map<String, dynamic> item) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final label = item['label'];
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: item['isCurrent'] == true
            ? context.colors.softPeach
            : context.colors.stone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _deviceName(context, item),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (label is String && label.trim().isNotEmpty) Text(label),
          const SizedBox(height: 4),
          Text(
            '${copy(ne: 'साइन इन', en: 'Signed in')}: ${friendlyDateTime(item['authenticatedAt'] ?? item['createdAt'], nepali: nepali)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            '${copy(ne: 'म्याद', en: 'Ends')}: ${friendlyDateTime(item['expiresAt'], nepali: nepali)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (item['isCurrent'] != true) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                  backgroundColor: context.colors.raised),
              onPressed: _busy ? null : () => _revoke(item['id'] as String),
              child: Text(copy(ne: 'साइन आउट गर्नुहोस्', en: 'Sign out device')),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final errorMessage = _errorMessage(context);
    final destructive = Theme.of(context).colorScheme.error;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'मेरा फोन र यन्त्र', en: 'My devices')),
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 28)),
          children: [
            Text(
              copy(
                ne: 'यी फोनमा तपाईंको खाता खुला छ। नचिनेको फोन देखिए साइन आउट गर्नुहोस्।',
                en: 'Your account is open on these phones. Sign out any phone you do not know.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (errorMessage != null)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: context.colors.softPeach,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    errorMessage,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: context.colors.accent),
                  ),
                ),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(16),
                child: LoadingRows(count: 2),
              ),
            for (final item in _items) _device(context, item),
            if (_next != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(style: context.redWords, 
                  onPressed: _busy ? null : () => _load(_next),
                  child: Text(copy(ne: 'अर्को पृष्ठ', en: 'Next devices')),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(style: context.redWords, 
                onPressed: _busy ? null : () => _load(),
                child:
                    Text(copy(ne: 'फेरि लोड गर्नुहोस्', en: 'Refresh')),
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton(
              key: const ValueKey('logout-all'),
              style: OutlinedButton.styleFrom(
                foregroundColor: destructive,
                minimumSize: const Size.fromHeight(50),
              ),
              onPressed: _busy ? null : _logoutAll,
              child: Text(
                copy(
                  ne: 'सबै फोनबाट साइन आउट',
                  en: 'Sign out everywhere',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
