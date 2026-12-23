import '../services/review_features.dart';
import 'dart:async';
import 'dart:math';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../services/genealogy_api_service.dart';
import '../services/chat_connection.dart';
import '../services/chat_outbox.dart';
import '../models/person.dart';
import '../theme/app_theme.dart';
import 'chat_group_management_screen.dart';
import 'social_membership.dart';
import '../localization/launch_copy.dart';
import '../localization/member_name.dart';
import '../services/calendar_time.dart';
import '../widgets/heritage.dart';
import '../localization/chat_group_labels.dart';
import 'access_invite_screen.dart';
import 'calendar_event_detail_screen.dart';

/// Opens (or creates) a direct conversation with [personId] and pushes
/// [ChatConversationScreen] with an optional [initialDraft] placed in the
/// message box without sending. If the server refuses, explains in plain words
/// that this person cannot be messaged yet and offers Invite. Any other failure
/// (no network, server error) only asks to try again.
Future<void> openDirectChatWithPerson({
  required BuildContext context,
  required GenealogyApiService api,
  required String personId,
  required bool Function() isCurrent,
  String? initialDraft,
}) async {
  try {
    final created = await api.requestJson(
      '/chat/conversations',
      method: 'POST',
      data: {'type': 'DIRECT', 'personId': personId},
      boundAccountId: api.chatAccountId,
    );
    if (!isCurrent()) return;
    if (created is! Map) {
      throw const FormatException('Malformed conversation');
    }
    final profile = await api.getMyProfile();
    if (!isCurrent()) return;
    final user = profile['user'];
    final userId = profile['id'] ??
        profile['userId'] ??
        (user is Map ? user['id'] : null);
    if (userId is! String || userId.isEmpty) {
      throw const FormatException('Missing account ID');
    }
    final conversation = Map<String, dynamic>.from(created);
    if (conversation['isParticipant'] != true &&
        conversation['id'] is String) {
      await api.requestJson(
        '/chat/conversations/${conversation['id']}/join',
        method: 'POST',
        boundAccountId: api.chatAccountId,
      );
      if (!isCurrent()) return;
    }
    if (!context.mounted || !isCurrent()) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChatConversationScreen(
          api: api,
          conversation: {...conversation, 'isParticipant': true},
          userId: userId,
          initialDraft: initialDraft,
        ),
      ),
    );
  } catch (error) {
    if (!context.mounted || !isCurrent()) return;
    // The chat API refuses an ineligible recipient with 400, 403 or 404.
    if (error is ApiRequestException &&
        const {400, 403, 404}.contains(error.statusCode)) {
      await showCannotMessageDialog(
        context: context,
        api: api,
        isCurrent: isCurrent,
      );
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(context.launchText(
          ne: 'कुराकानी खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
          en: 'Could not open the chat. Please try again.',
        )),
      ));
    }
  }
}

Future<void> showCannotMessageDialog({
  required BuildContext context,
  required GenealogyApiService api,
  required bool Function() isCurrent,
}) async {
  final copy = context.launchText;
  final invite = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        copy(ne: 'सन्देश पठाउन मिल्दैन', en: 'Cannot message yet'),
      ),
      content: Text(
        copy(
          ne: 'यी व्यक्तिलाई अहिले सन्देश पठाउन मिल्दैन। उहाँलाई एपमा सामेल हुन निम्तो दिन सक्नुहुन्छ।',
          en: 'This person cannot be messaged yet. You can invite them to join.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(copy(ne: 'बन्द गर्नुहोस्', en: 'Close')),
        ),
        FilledButton(
          key: const Key('cannot-message-invite'),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(
            copy(ne: 'सामेल हुन निम्तो दिनुहोस्', en: 'Invite to join'),
          ),
        ),
      ],
    ),
  );
  if (invite == true && context.mounted && isCurrent()) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AccessInviteScreen(api: api),
      ),
    );
  }
}

/// Private chats are titled by the other person; the server sends no name when it may not be shown.
String _conversationTitle(Map<dynamic, dynamic> row, bool nepali) => row['type'] == 'DIRECT'
    ? memberName(row, 'partnerName', nepali: nepali) ??
        (nepali ? 'निजी कुराकानी' : 'Private conversation')
    : row['title'] as String;

class ChatScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final VoidCallback? onFindFamily, onSignIn;
  const ChatScreen({
    super.key,
    required this.apiService,
    this.onFindFamily,
    this.onSignIn,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Map<String, dynamic>> _conversations = [];
  final _query = TextEditingController();
  SocialAccess _access = SocialAccess.checking;
  String? _error;
  bool _busy = false;
  String _userId = '';
  late final int _session;
  int _loadRevision = 0;

  bool get _current => mounted &&
      widget.apiService.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.apiService.pushSessionGeneration;
    widget.apiService.sessionChanges.addListener(_sessionChanged);
    _load();
  }

  void _sessionChanged() {
    setState(() {
      _access = SocialAccess.signedOut;
      _conversations = [];
      _userId = '';
      _error = null;
      _query.clear();
    });
  }

  @override
  void dispose() {
    widget.apiService.sessionChanges.removeListener(_sessionChanged);
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    final api = widget.apiService;
    final revision = ++_loadRevision;
    setState(() {
      _access = api.authToken == null ? SocialAccess.signedOut : SocialAccess.checking;
      _error = null;
    });
    if (_access == SocialAccess.signedOut) return;

    try {
      final rows = await api.requestJson('/chat/conversations',
          boundAccountId: api.chatAccountId);
      if (!_current || revision != _loadRevision) return;
      final profile = await api.getMyProfile();
      if (!_current || revision != _loadRevision) return;
      final user = profile['user'];
      final id = profile['id'] ?? profile['userId'] ?? (user is Map ? user['id'] : null);
      if (id is! String || id.isEmpty) throw const FormatException('Missing account ID');
      setState(() {
        _conversations = (rows as List).cast<Map<String, dynamic>>();
        _userId = id;
        _access = SocialAccess.admitted;
      });
    } catch (error) {
      var access = socialAccessFailure(error);
      if (!_current || revision != _loadRevision) return;
      if (access == SocialAccess.unknown) access = await readSocialMembership(api);
      if (!_current || revision != _loadRevision) return;
      setState(() {
        _conversations = [];
        _userId = '';
        _access = access;
      });
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (!_current || _busy || _access != SocialAccess.admitted) return;
    setState(() { _busy = true; _error = null; });
    try {
      await operation();
    } catch (error) {
      if (!_current) return;
      final access = socialAccessFailure(error);
      if (access == SocialAccess.unknown || access == SocialAccess.signedOut) {
        await _load();
      } else {
        setState(() => _error = error is ApiRequestException ? error.message : '');
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _open(Map conversation) async {
    final api = widget.apiService;
    if (!_current) return;
    if (conversation['isParticipant'] != true) {
      await api.requestJson('/chat/conversations/${conversation['id']}/join',
          method: 'POST', boundAccountId: api.chatAccountId);
    }
    if (!mounted || !_current) return;
    await Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => ChatConversationScreen(
        api: api,
        conversation: {...conversation, 'isParticipant': true},
        userId: _userId,
      ),
    ));
    if (_current) await _load();
  }

  Future<void> _newMessage() => _run(() async {
    final person = await showDialog<PersonSummary>(
      context: context,
      builder: (_) => _MessageRecipientDialog(api: widget.apiService),
    );
    if (person == null || !_current) return;
    await _create({'type': 'DIRECT', 'personId': person.id});
  });

  Future<void> _create(Map<String, dynamic> details) async {
    final api = widget.apiService;
    final conversation = await api.requestJson('/chat/conversations',
        method: 'POST', data: details, boundAccountId: api.chatAccountId);
    if (_current) await _open(conversation as Map);
  }

  Future<void> _privateGroup() => _run(() async {
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => PrivateChatGroupDialog(api: widget.apiService),
    );
    if (selected != null && _current) await _create(selected);
  });

  Future<void> _group() => _run(() async {
    final branches = await widget.apiService.requestJson('/genealogy/branches') as List;
    if (!mounted || !_current) return;
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ChatGroupDialog(branches: branches),
    );
    if (selected != null && _current) await _create(selected);
  });

  @override
  Widget build(BuildContext context) {
    final admitted = _access == SocialAccess.admitted;
    final query = _query.text.trim().toLowerCase();
    final matching = _conversations.where((row) =>
        [_conversationTitle(row, context.usesNepali), row['partnerNameNepali'], row['partnerNameEnglish']]
            .any((name) => name is String && name.toLowerCase().contains(query)));
    final locale = MaterialLocalizations.of(context);
    final purpose = context.launchText(
      ne: 'प्रमाणित सदस्यसँग निजी सन्देश पठाउनुहोस् र पारिवारिक समूहमा कुराकानी गर्नुहोस्।',
      en: 'Send private messages to eligible members and join family conversations.',
    );
    final compose = context.launchText(ne: 'नयाँ सन्देश', en: 'New message');
    return Scaffold(
      appBar: AppBar(
        title: Text(context.launchText(ne: 'सन्देशहरू', en: 'Messages')),
        actions: [
          if (admitted) PopupMenuButton<String>(
            enabled: !_busy,
            tooltip: context.launchText(ne: 'समूह बनाउनुहोस्', en: 'Create a group'),
            onSelected: (value) {
              if (value == 'private') {
                _privateGroup();
              } else {
                _group();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'private', child: Text(context.launchText(
                ne: 'निजी समूह बनाउनुहोस्', en: 'Create private group',
              ))),
              PopupMenuItem(value: 'branch', child: Text(context.launchText(
                ne: 'शाखाको समूह बनाउनुहोस्', en: 'Create branch group',
              ))),
            ],
          ),
          IconButton(
            tooltip: locale.refreshIndicatorSemanticLabel,
            onPressed: _busy || _access == SocialAccess.checking ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: !admitted ? null : FloatingActionButton(
        tooltip: compose,
        onPressed: _busy ? null : _newMessage,
        child: const Icon(Icons.edit_outlined),
      ),
      body: _access == SocialAccess.checking
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _busy ? () async {} : _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                children: [
                  if (_access == SocialAccess.failed)
                    HeritageEmpty(
                      icon: Icons.cloud_off_outlined,
                      message: context.launchText(
                        ne: 'सन्देश लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                        en: 'Messages could not load. Please try again.',
                      ),
                      action: TextButton(
                        onPressed: _load,
                        child: Text(context.launchText(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry messages')),
                      ),
                    )
                  else if (!admitted)
                    SocialMembershipCard(
                      api: widget.apiService,
                      access: _access,
                      purpose: purpose,
                      onRefresh: _load,
                      onFindFamily: widget.onFindFamily,
                      onSignIn: widget.onSignIn,
                    )
                  else ...[
                    if (_error != null) Text(
                      _error!.isEmpty ? context.launchText(
                        ne: 'यो काम पूरा हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                        en: 'This action could not be completed. Please try again.',
                      ) : _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                    if (_conversations.isNotEmpty) TextField(
                      controller: _query,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: context.launchText(ne: 'कुराकानी खोज्नुहोस्', en: 'Search conversations'),
                      ),
                    ),
                    if (matching.isEmpty) HeritageEmpty(
                      icon: Icons.chat_bubble_outline,
                      message: _conversations.isEmpty
                          ? context.launchText(
                            ne: 'अहिलेसम्म कुनै कुराकानी छैन। परिवारका सदस्यलाई पहिलो सन्देश पठाउनुहोस्।',
                            en: 'No conversations yet. Start with a message to an eligible family member.',
                          )
                          : context.launchText(ne: 'मिल्दो कुराकानी भेटिएन।', en: 'No matching conversations.'),
                    ),
                    for (final conversation in matching)
                      _conversationTile(conversation, locale),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _conversationTile(Map<String, dynamic> row, MaterialLocalizations locale) {
    final title = _conversationTitle(row, context.usesNepali);
    final unread = row['unreadCount'] as int? ?? 0;
    final date = DateTime.tryParse(row['updatedAt']?.toString() ?? '')?.toLocal();
    final group = row['type'] != 'DIRECT';
    final description = row['description'] as String?;
    final join = row['isParticipant'] != true;
    final today = date != null && DateUtils.isSameDay(date, DateTime.now());
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: ListTile(
        leading: group
            ? const CircleAvatar(child: Icon(Icons.groups_outlined))
            : HeritageAvatar(name: title, size: 44),
        title: Text(title, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(
          join ? context.launchText(ne: 'शाखाको कुराकानीमा सामेल हुनुहोस्', en: 'Join branch conversation')
              : description?.isNotEmpty == true ? description!
              : group ? context.launchText(ne: 'समूह कुराकानी', en: 'Group conversation')
              : context.launchText(ne: 'निजी कुराकानी', en: 'Private conversation'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (date != null) Text(
              today ? locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))
                  : locale.formatShortDate(date),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            if (unread > 0) Semantics(
              label: context.launchText(ne: 'नपढिएका सन्देश', en: 'Unread messages'),
              child: Badge(label: Text(locale.formatDecimal(unread))),
            ) else if (date == null) const Icon(Icons.chevron_right),
          ],
        ),
        onTap: _busy ? null : () => _run(() => _open(row)),
      ),
    );
  }
}

class _MessageRecipientDialog extends StatefulWidget {
  const _MessageRecipientDialog({required this.api});
  final GenealogyApiService api;

  @override
  State<_MessageRecipientDialog> createState() => _MessageRecipientDialogState();
}

class _MessageRecipientDialogState extends State<_MessageRecipientDialog> {
  late final int _session;
  final _query = TextEditingController();
  List<PersonSummary>? _results;
  bool _loading = false, _failed = false;

  @override
  void initState() {
    super.initState();
    // Capture the session before the dialog can receive any interaction.
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    if (mounted && widget.api.pushSessionGeneration != _session) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (_loading || query.isEmpty || widget.api.pushSessionGeneration != _session) return;
    setState(() { _loading = true; _failed = false; _results = null; });
    try {
      final results = await widget.api.searchPersons(query: query);
      if (mounted && widget.api.pushSessionGeneration == _session) {
        setState(() => _results = results);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(context.launchText(ne: 'नयाँ सन्देश', en: 'New message')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.launchText(
          ne: 'नामबाट खोज्नुहोस्। गोपनीयता र सदस्यता अनुसार मात्र सन्देश पठाउन मिल्छ।',
          en: 'Search by name. Messaging availability depends on privacy and membership.',
        )),
        TextField(
          controller: _query,
          enabled: !_loading,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            labelText: context.launchText(ne: 'सदस्यको नाम', en: 'Member name'),
          ),
        ),
        TextButton(onPressed: _loading ? null : _search, child: Text(
          context.launchText(ne: 'खोज्नुहोस्', en: 'Search people'),
        )),
        if (_loading) const LinearProgressIndicator(),
        if (_failed) Text(context.launchText(
          ne: 'खोज लोड भएन। फेरि प्रयास गर्नुहोस्।',
          en: 'Search could not load. Please try again.',
        )),
        if (_results?.isEmpty == true) Text(context.launchText(
          ne: 'मिल्दो नाम भेटिएन।',
          en: 'No matching names.',
        )),
        for (final person in _results ?? const <PersonSummary>[])
          ListTile(
            title: Text(context.usesNepali || person.primaryNameEnglish == null
                ? person.primaryNameNepali : person.primaryNameEnglish!),
            onTap: () => Navigator.of(context).pop(person),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
      ),
    ],
  );
}

class ChatConversationScreen extends StatefulWidget {
  final GenealogyApiService api;
  final Map conversation;
  final String userId;
  final String? initialDraft;
  const ChatConversationScreen({super.key,required this.api,required this.conversation,required this.userId,this.initialDraft});
  @override
  State<ChatConversationScreen> createState()=>_ChatConversationState();
}
class _ChatConversationState extends State<ChatConversationScreen> with WidgetsBindingObserver {
  ChatConnection? _connection;
  StreamSubscription<Map<String,dynamic>>? _subscription;
  StreamSubscription<void>? _outboxSubscription;
  List<QueuedChatMessage> _pending=[];
  Timer? _reconnect;
  final _text=TextEditingController();
  static const _files=MethodChannel('kashyap/chat_attachments');
  Map<String,String>? _attachment;
  List<dynamic> _messages=[];
  String? _error;
  // Markers for our own errors. They are translated in build, because some are
  // set from initState (no inherited widgets yet) and must follow the language.
  static const _storageError='\u0000storage',_accessEnded='\u0000accessEnded',_interrupted='\u0000interrupted';
  String _errorText(BuildContext context,String error)=>switch(error){
    _storageError=>chatOutboxLabels(nepali:context.usesNepali)['storage']!,
    _accessEnded=>context.launchText(ne:'यो कुराकानीमा पहुँच समाप्त भयो।',en:'Conversation access has ended.'),
    _interrupted=>context.launchText(ne:'जडान टुट्यो। पुनः जोडिँदैछ…',en:'Connection interrupted. Reconnecting…'),
    _=>error,
  };
  bool _live=false,_sending=false,_typing=false,_active=true;
  int _attempt=0,_epoch=0,_lastTyping=0;
  String get _path=>'/chat/conversations/${widget.conversation['id']}';
  @override
  void initState(){
    super.initState();
    final draft=widget.initialDraft;
    if(draft!=null&&draft.isNotEmpty&&_text.text.isEmpty){
      _text.text=draft;
      _text.selection=TextSelection.collapsed(offset:draft.length);
    }
    WidgetsBinding.instance.addObserver(this);
    _outboxSubscription=widget.api.chatOutbox.changes.listen((_)=>unawaited(_loadPending()));
    unawaited(_loadPending());
    widget.api.chatOutbox.start();
    _connect();
    unawaited(_loadCallCapability());
  }
  @override
  void didUpdateWidget(covariant ChatConversationScreen oldWidget){
    super.didUpdateWidget(oldWidget);
    final draft=widget.initialDraft;
    if(oldWidget.initialDraft!=draft&&draft!=null&&draft.isNotEmpty&&_text.text.isEmpty){
      _text.text=draft;
      _text.selection=TextSelection.collapsed(offset:draft.length);
    }
  }
  bool _callsCapability = false;
  bool get _callsEnabled => _callsCapability &&
      widget.conversation['isParticipant'] == true &&
      const ['DIRECT', 'GROUP', 'FAMILY_BRANCH'].contains(widget.conversation['type']);
  Timer? _callPoll;
  Map? _call;
  bool _callBusy = false;
  String? _callErrorKey;

  Future<void> _loadCallCapability() async {
    final session = widget.api.pushSessionGeneration;
    final caps = await widget.api.capabilities();
    if (!mounted || widget.api.pushSessionGeneration != session || !caps.chatCalls) return;
    setState(() => _callsCapability = true);
    _startCallPolling();
  }

  void _startCallPolling() {
    if (!_callsEnabled) return;
    _callPoll?.cancel();
    unawaited(_refreshCall());
    _callPoll = Timer.periodic(const Duration(seconds: 4), (_) => unawaited(_refreshCall()));
  }

  Future<void> _refreshCall([String? action, String? media]) async {
    if (!_active || _callBusy) return;
    final owner = widget.api.chatAccountId;
    final session = widget.api.pushSessionGeneration;
    if (owner == null) return;
    setState(() => _callBusy = true);
    try {
      final response = await widget.api.requestJson(
        '$_path/call',
        method: action == null ? 'GET' : 'POST',
        boundAccountId: owner,
        data: action == null ? null : {
          'action': action,
          if (media != null) 'media': media,
          if (action != 'START') 'callId': _call?['id'],
        },
      );
      if (mounted && _active && session == widget.api.pushSessionGeneration) {
        setState(() { _call = response['call'] as Map?; _callErrorKey = null; });
      }
    } catch (_) {
      if (mounted && _active && session == widget.api.pushSessionGeneration) {
        setState(() {
          if (action == null) _call = null;
          _callErrorKey = 'signalingUnavailable';
        });
      }
    } finally {
      if (mounted) setState(() => _callBusy = false);
    }
  }

  Widget _callStatus(BuildContext context) {
    final copy = context.launchText;
    final callError = _callErrorKey == 'signalingUnavailable'
        ? copy(ne: 'कल सेवा उपलब्ध छैन', en: 'Call signaling unavailable')
        : null;
    final call = _call;
    if (call == null) return callError == null ? const SizedBox.shrink() : Text(callError);
    final state = call['state'];
    final ringing = state == 'RINGING';
    final open = ringing || state == 'ACTIVE';
    final joined = call['joined'] == true;
    final media = call['media'] == 'VIDEO'
        ? copy(ne: 'भिडियो', en: 'Video')
        : copy(ne: 'आवाज', en: 'Voice');
    final label = switch (state) {
      'RINGING' => call['startedByMe'] == true
          ? copy(ne: 'घण्टी बज्दैछ', en: 'Ringing')
          : copy(ne: 'आउँदै गरेको कल', en: 'Incoming call'),
      'ACTIVE' => copy(
          ne: '${call['participantCount']} सहभागी',
          en: '${call['participantCount']} joined',
        ),
      'DECLINED' => copy(ne: 'अस्वीकृत', en: 'Declined'),
      'MISSED' => copy(ne: 'छुटेको', en: 'Missed'),
      _ => copy(ne: 'समाप्त', en: 'Ended'),
    };
    return Column(children: [
      Text('$media · $label · ${offlineReview ? copy(ne: 'नमूना कल', en: 'Simulated call') : copy(ne: 'संकेत परीक्षण', en: 'Signaling test')}'),
      if (callError != null) Text(callError),
      if (open) Wrap(children: [
        if (offlineReview && ringing && joined) TextButton(
          onPressed: _callBusy ? null : () => _refreshCall('JOIN'),
          child: Text(copy(ne: 'प्राप्तकर्ताले उठाएको नमूना', en: 'Simulate recipient answering')),
        ),
        if (!joined) TextButton(
          onPressed: _callBusy ? null : () => _refreshCall('JOIN'),
          child: Text(ringing
              ? copy(ne: 'कल उठाउनुहोस्', en: 'Accept call')
              : copy(ne: 'कलमा सामेल हुनुहोस्', en: 'Join call')),
        ),
        if (ringing && !joined) TextButton(
          onPressed: _callBusy ? null : () => _refreshCall('DECLINE'),
          child: Text(copy(ne: 'कल अस्वीकार', en: 'Decline call')),
        ),
        if (joined) TextButton(
          onPressed: _callBusy ? null : () => _refreshCall('LEAVE'),
          child: Text(widget.conversation['type'] == 'DIRECT'
              ? copy(ne: 'कल समाप्त', en: 'End call')
              : copy(ne: 'कल छोड्नुहोस्', en: 'Leave call')),
        ),
      ]),
    ]);
  }

  Future<void> _stop() async {_epoch++;_reconnect?.cancel();await _subscription?.cancel();await _connection?.close();_connection=null;}
  @override
  void dispose(){_callPoll?.cancel();_active=false;widget.api.chatOutbox.stop();unawaited(_outboxSubscription?.cancel());WidgetsBinding.instance.removeObserver(this);unawaited(_stop());_text.dispose();super.dispose();}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    _active=state==AppLifecycleState.resumed;
    if(_active){widget.api.chatOutbox.start();unawaited(_loadPending());_connect();_startCallPolling();}else{_callPoll?.cancel();widget.api.chatOutbox.stop();unawaited(_stop());}
  }
  void _retry(){if(!mounted||!_active){return;}_reconnect?.cancel();_reconnect=Timer(Duration(seconds:min(30,1<<min(5,_attempt++))),_connect);}
  Future<void> _connect() async {
    await _stop();final epoch=_epoch;
    if(!mounted||!_active){return;}
    try{
      final connection=await widget.api.openChatConnection();
      if(!mounted||!_active||epoch!=_epoch){await connection.close();return;}_connection=connection;
      _subscription=connection.frames.listen((frame){
        if(!mounted||epoch!=_epoch){return;}
        if(frame['type']=='authenticated'){connection.send({'type':'subscribe','conversationId':widget.conversation['id']});}
        if(frame['type']=='snapshot'&&frame['conversationId']==widget.conversation['id']){
          final merged={for(final m in _messages)m['id']:m,for(final m in frame['messages'] as List)m['id']:m};
          final rows=merged.values.toList()..sort((a,b)=>(a['sequence'] as num).compareTo(b['sequence'] as num));
          setState((){_messages=rows;_typing=(frame['typingUserIds'] as List).isNotEmpty;_live=true;_attempt=0;_error=null;});
          final received=frame['messages'] as List;
          if(received.isNotEmpty){connection.send({'type':'delivered','messageIds':received.map((m)=>m['id']).toList()});if(_active&&ModalRoute.of(context)?.isCurrent!=false){connection.send({'type':'read','sequence':received.last['sequence']});}}
        }
      },onDone:(){if(!mounted||epoch!=_epoch){return;}setState(()=>_live=false);if(connection.closeCode==4403){setState(()=>_error=_accessEnded);}else{_retry();}},onError:(Object e){if(mounted&&epoch==_epoch){setState((){_live=false;_error=_interrupted;});_retry();}});
    }catch(e){if(mounted&&epoch==_epoch){setState(()=>_error=e.toString());_retry();}}
  }
  Future<void> _loadPending() async {
    try {
      if(widget.api.chatAccountId!=widget.userId){throw StateError('Message session changed');}
      final rows=await widget.api.chatOutbox.list();
      if(mounted){setState((){_pending=rows.where((r)=>r.conversationId==widget.conversation['id']).toList();if(widget.api.chatOutbox.lastError!=null){_error=_storageError;}});}
    }catch(e){if(mounted){setState((){_pending=[];_error=_storageError;});}}
  }
  Future<void> _pump() async {
    try {await widget.api.chatOutbox.pump();}
    catch(e){if(mounted){setState(()=>_error=_storageError);}}
  }
  Future<void> _send() async {
    final content=_text.text.trim();if(content.isEmpty&&_attachment==null){return;}
    final attachmentFallback = context.launchText(ne: 'संलग्न फाइल', en: 'Attachment');
    setState(()=>_sending=true);
    try{
      if(widget.api.chatAccountId!=widget.userId){throw StateError('Message session changed');}
      await widget.api.chatOutbox.enqueue(widget.conversation['id'] as String,content.isEmpty?attachmentFallback:content,attachment:_attachment);
      if(mounted){_text.clear();setState((){_error=null;_attachment=null;});}
      unawaited(_pump());
    }catch(e){if(mounted){setState(()=>_error=_storageError);}}
    finally{if(mounted){setState(()=>_sending=false);}}
  }
  Future<void> _queuedAction(QueuedChatMessage row,bool discard) async {
    if(discard){
      final outboxLabels = chatOutboxLabels(nepali: context.usesNepali);
      final cancelLabel = context.launchText(ne: 'रद्द', en: 'Cancel');
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(outboxLabels['confirmDiscard']!),content:Text(outboxLabels['discardNote']!),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:Text(cancelLabel)),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(outboxLabels['discard']!))]));
      if(confirmed!=true){return;}
    }
    try {if(discard){await widget.api.chatOutbox.discard(row.id);}else{await widget.api.chatOutbox.retry(row.id);unawaited(_pump());}}
    catch(e){if(mounted){setState(()=>_error=_storageError);}}
  }
  Future<void> _pickAttachment() async {
    final invalidPrefix = context.launchText(
      ne: '५ MB सम्मको PNG, JPEG, WebP वा PDF छान्नुहोस्।',
      en: 'Choose PNG, JPEG, WebP or PDF up to 5 MB.',
    );
    try{final value=await _files.invokeMapMethod<String,String>('pick');if(mounted&&value!=null&&widget.api.chatAccountId==widget.userId){setState((){_attachment=Map<String,String>.from(value);_error=null;});}}
    catch(e){if(mounted){setState(()=>_error='$invalidPrefix $e');}}
  }
  Future<void> _downloadAttachment(Map message) async {
    try{final response=await widget.api.downloadChatAttachment(widget.conversation['id'] as String,message['id'] as String,widget.userId);
      if(!mounted||widget.api.chatAccountId!=widget.userId){return;}
      await _files.invokeMethod('save',{'dataBase64':base64Encode(response.bodyBytes),'mimeType':message['attachment']['mimeType'],'fileName':message['attachment']['fileName']});
    }catch(e){if(mounted){setState(()=>_error=e.toString());}}
  }
  Future<void> _report(String messageId) async {
    final copy = context.launchText;
    final submittedMsg = copy(ne: 'उजुरी पठाइयो', en: 'Report submitted');
    var reason='';
    final submitted=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:Text(copy(ne:'उजुरी',en:'Report message')),
      content:Column(mainAxisSize:MainAxisSize.min,children:[Text(copy(ne:'यो सन्देश र कारण समीक्षकलाई पठाइनेछ।',en:'This message and reason will be shared with a moderator.')),TextField(maxLength:1000,decoration:InputDecoration(labelText:copy(ne:'उजुरीको कारण',en:'Report reason')),onChanged:(value)=>update(()=>reason=value))]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(copy(ne:'रद्द',en:'Cancel'))),FilledButton(onPressed:reason.trim().isEmpty?null:()=>Navigator.pop(ctx,reason.trim()),child:Text(copy(ne:'पठाउनुहोस्',en:'Submit report')))])));
    if(submitted==null||!mounted){return;}
    try{await widget.api.requestJson('$_path/messages/$messageId/report',method:'POST',data:{'reason':submitted});if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(submittedMsg)));}}
    catch(e){if(mounted){setState(()=>_error=e.toString());}}
  }
  Future<void> _older()async{
    try{final rows=await widget.api.requestJson('$_path/messages?before=${_messages.first['sequence']}') as List;if(mounted){setState(()=>_messages=[...rows,..._messages]);}}
    catch(e){if(mounted){setState(()=>_error=e.toString());}}
  }
  Future<void> _action(String action)async{
    if(action=='Info'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>ChatGroupManagementScreen(api:widget.api,conversationId:widget.conversation['id'] as String)));if(mounted&&_active&&_messages.isNotEmpty){_connection?.send({'type':'read','sequence':_messages.last['sequence']});}return;}
    final copy = context.launchText;
    final title = action == 'Leave'
        ? copy(ne: 'कुराकानी छोड्ने?', en: 'Leave conversation?')
        : action == 'Block'
            ? copy(ne: 'सन्देश रोक्ने?', en: 'Block conversation?')
            : '$action conversation?';
    final confirmLabel = action == 'Leave'
        ? copy(ne: 'छोड्नुहोस्', en: 'Leave')
        : action == 'Block'
            ? copy(ne: 'रोक्नुहोस्', en: 'Block')
            : action;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:Text(copy(ne:'रद्द',en:'Cancel'))),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(confirmLabel))]));
    if(confirmed!=true){return;}
    try{await widget.api.requestJson('$_path/${action.toLowerCase()}',method:'POST');if(mounted){Navigator.pop(context);}}
    catch(e){if(mounted){setState(()=>_error=e.toString());}}
  }
  String _eventCardRsvpLabel(BuildContext context, String rsvp) {
    return switch (rsvp) {
      'GOING' =>
        context.launchText(ne: 'मेरो उपस्थिति: जानेछु', en: 'My RSVP: Going'),
      'MAYBE' =>
        context.launchText(ne: 'मेरो उपस्थिति: सम्भवतः', en: 'My RSVP: Maybe'),
      'DECLINED' =>
        context.launchText(ne: 'मेरो उपस्थिति: जान्न', en: 'My RSVP: Declined'),
      _ => '${context.launchText(ne: 'मेरो उपस्थिति', en: 'My RSVP')}: $rsvp',
    };
  }

  Widget _buildEventCard(BuildContext context, Map<dynamic, dynamic> card) {
    if (card['available'] != true) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Card(
          key: const ValueKey('chat-event-card-unavailable'),
          elevation: 0,
          color: AppTheme.fieldBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: const BorderSide(color: AppTheme.outline),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                const Icon(Icons.event_busy_outlined,
                    size: 18, color: AppTheme.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.launchText(
                      ne: 'कार्यक्रम उपलब्ध छैन',
                      en: 'Event unavailable',
                    ),
                    style: const TextStyle(color: AppTheme.textMuted),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final eventId =
        card['eventId'] is String ? card['eventId'] as String : null;
    final title =
        card['title'] is String && (card['title'] as String).trim().isNotEmpty
            ? (card['title'] as String).trim()
            : context.launchText(ne: 'कार्यक्रम', en: 'Event');
    final solarDate = card['solarDate'] is String &&
            (card['solarDate'] as String).trim().isNotEmpty
        ? (card['solarDate'] as String).trim()
        : null;
    final startsAt = card['startsAt'] is String &&
            (card['startsAt'] as String).trim().isNotEmpty
        ? (card['startsAt'] as String).trim()
        : null;
    final location = card['location'] is String &&
            (card['location'] as String).trim().isNotEmpty
        ? (card['location'] as String).trim()
        : null;
    final myRsvp =
        card['myRsvp'] is String && (card['myRsvp'] as String).trim().isNotEmpty
            ? (card['myRsvp'] as String).trim()
            : null;

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Card(
        key: eventId != null ? ValueKey('chat-event-card-$eventId') : null,
        elevation: 0,
        color: AppTheme.warmCream,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: AppTheme.outline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: eventId == null || eventId.isEmpty
              ? null
              : () {
                  if (!mounted || widget.api.chatAccountId != widget.userId) {
                    return;
                  }
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CalendarEventDetailScreen(
                      api: widget.api,
                      eventId: eventId,
                    ),
                  ));
                },
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.event_outlined,
                        size: 18, color: AppTheme.heritageBrown),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (eventId != null && eventId.isNotEmpty)
                      const Icon(Icons.chevron_right,
                          size: 18, color: AppTheme.textMuted),
                  ],
                ),
                if (solarDate != null) ...[
                  const SizedBox(height: 4),
                  Text('${context.launchText(ne: 'वि.सं.', en: 'BS')}: $solarDate'),
                ],
                if (startsAt != null) ...[
                  const SizedBox(height: 4),
                  Text(formatNepalInstant(startsAt, nepali: context.usesNepali)),
                ],
                if (solarDate == null && startsAt == null) ...[
                  const SizedBox(height: 4),
                  Text(
                    context.launchText(
                      ne: 'तिथिमा आधारित · मिति रूपान्तरण उपलब्ध छैन',
                      en: 'Tithi-based · date conversion unavailable',
                    ),
                  ),
                ],
                if (location != null) ...[
                  const SizedBox(height: 4),
                  Text(
                      '${context.launchText(ne: 'स्थान', en: 'Location')}: $location'),
                ],
                if (myRsvp != null) ...[
                  const SizedBox(height: 4),
                  Text(_eventCardRsvpLabel(context, myRsvp)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageTile(BuildContext context, Map<dynamic, dynamic> m) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final receipts = chatReceiptLabels(nepali: usesNepali);
    final deleted = m['isDeleted'] == true;
    final own = m['senderUserId'] == widget.userId;
    final content = m['content'] is String ? m['content'] as String : '';
    final rawCard =
        !deleted && m['eventCard'] is Map ? m['eventCard'] as Map : null;
    final readBy = m['readByUserIds'] is List
        ? m['readByUserIds'] as List
        : const <dynamic>[];
    final deliveredTo = m['deliveredToUserIds'] is List
        ? m['deliveredToUserIds'] as List
        : const <dynamic>[];
    final receipt = own && readBy.any((id) => id != widget.userId)
        ? receipts['read']
        : own && deliveredTo.any((id) => id != widget.userId)
            ? receipts['delivered']
            : receipts['sent'];
    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .88,
        child: Card(
          color: own ? AppTheme.softPeach : Colors.white,
          child: ListTile(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (deleted)
                  Text(copy(ne: 'सन्देश हटाइयो', en: 'Message removed'))
                else ...[
                  if (content.isNotEmpty || rawCard == null) Text(content),
                  if (rawCard != null) _buildEventCard(context, rawCard),
                  if (m['attachment'] != null)
                    TextButton(
                      onPressed: () => _downloadAttachment(m),
                      child: Text(copy(ne: 'डाउनलोड', en: 'Download attachment')),
                    ),
                ],
              ],
            ),
            subtitle: Text('${own ? copy(ne: 'तपाईं', en: 'You') : copy(ne: 'सदस्य', en: 'Member')} · $receipt'),
            trailing: own && !deleted
                ? IconButton(
                    tooltip: copy(ne: 'सन्देश हटाउनुहोस्', en: 'Remove message'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      try {
                        await widget.api.requestJson(
                          '$_path/messages/${m['id']}',
                          method: 'DELETE',
                        );
                      } catch (e) {
                        if (mounted) {
                          setState(() => _error = e.toString());
                        }
                      }
                    },
                  )
                : !own && !deleted
                    ? IconButton(
                        tooltip: copy(ne: 'उजुरी', en: 'Report message'),
                        icon: const Icon(Icons.flag_outlined),
                        onPressed: () => _report(m['id'] as String),
                      )
                    : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context){
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final groupLabels = chatGroupLabels(nepali: usesNepali);
    final outboxLabels = chatOutboxLabels(nepali: usesNepali);
    return Scaffold(appBar:AppBar(title:Text(_conversationTitle(widget.conversation,context.usesNepali),maxLines:1,overflow:TextOverflow.ellipsis),actions:[
    if (_callsEnabled) ...[
      IconButton(tooltip:copy(ne:'भ्वाइस कल सुरु गर्नुहोस्',en:'Start voice call'),onPressed:_callBusy?null:()=>_refreshCall('START','VOICE'),icon:const Icon(Icons.call)),
      IconButton(tooltip:copy(ne:'भिडियो कल सुरु गर्नुहोस्',en:'Start video call'),onPressed:_callBusy?null:()=>_refreshCall('START','VIDEO'),icon:const Icon(Icons.videocam)),
    ],
    PopupMenuButton<String>(tooltip:copy(ne:'कुराकानी विकल्पहरू',en:'Conversation options'),onSelected:_action,itemBuilder:(_)=>[if(widget.conversation['type']!='DIRECT')PopupMenuItem(value:'Info',child:Text(groupLabels['info']!)),PopupMenuItem(value:'Leave',child:Text(copy(ne:'कुराकानी छोड्नुहोस्',en:'Leave conversation'))),if(widget.conversation['type']=='DIRECT')PopupMenuItem(value:'Block',child:Text(copy(ne:'सन्देश रोक्नुहोस्',en:'Block messages')))])]),
    body:Column(children:[
      if (_callsEnabled) _callStatus(context),
      Text(_live?copy(ne:'जोडिएको',en:'Live'):copy(ne:'जोडिँदैछ…',en:'Connecting…')),if(_error!=null)Text(_errorText(context,_error!),style:const TextStyle(color:Colors.red)),
      Expanded(child:ListView(padding:const EdgeInsets.all(16),children:[
        if(_messages.length>=100)TextButton(onPressed:_older,child:Text(copy(ne:'पुराना सन्देश लोड गर्नुहोस्',en:'Load earlier messages'))),
        for (final m in _messages)
          if (m is Map) _buildMessageTile(context, m),
      ])),
      if(_pending.isNotEmpty)ConstrainedBox(constraints:const BoxConstraints(maxHeight:160),child:ListView(shrinkWrap:true,children:_pending.map((row)=>ListTile(key:ValueKey('queued-${row.id}'),title:Text(row.content),subtitle:Text(row.state=='failed'?outboxLabels['failed']!:outboxLabels['queued']!),trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(tooltip:outboxLabels['retry'],onPressed:()=>_queuedAction(row,false),icon:const Icon(Icons.refresh)),IconButton(tooltip:outboxLabels['discard'],onPressed:()=>_queuedAction(row,true),icon:const Icon(Icons.close))]))).toList())),
      if(_attachment!=null)Row(children:[Expanded(child:Text(copy(ne:'संलग्न फाइल चयन गरियो',en:'Attachment selected'))),TextButton(onPressed:()=>setState(()=>_attachment=null),child:Text(copy(ne:'हटाउनुहोस्',en:'Clear attachment')))]),
      if(_typing)Text(copy(ne:'कोही लेख्दै हुनुहुन्छ…',en:'Someone is typing…')),
      SafeArea(top:false,child:Padding(padding:const EdgeInsets.all(12),child:Row(crossAxisAlignment:CrossAxisAlignment.end,children:[IconButton(tooltip:copy(ne:'संलग्न फाइल',en:'Attach file'),onPressed:_sending?null:_pickAttachment,icon:const Icon(Icons.attach_file)),Expanded(child:TextField(controller:_text,maxLength:4000,minLines:1,maxLines:4,decoration:InputDecoration(labelText:copy(ne:'सन्देश',en:'Your message')),onChanged:(_){setState((){});final now=DateTime.now().millisecondsSinceEpoch;if(_live&&now-_lastTyping>1500){_lastTyping=now;_connection?.send({'type':'typing'});}})),IconButton(tooltip:copy(ne:'सन्देश पठाउनुहोस्',en:'Send message'),onPressed:_sending||(_text.text.trim().isEmpty&&_attachment==null)?null:_send,icon:const Icon(Icons.send))])),
      ),
    ]));
  }
}

class _ChatGroupDialog extends StatefulWidget {
  final List branches;
  const _ChatGroupDialog({required this.branches});
  @override
  State<_ChatGroupDialog> createState()=>_ChatGroupDialogState();
}
class _ChatGroupDialogState extends State<_ChatGroupDialog> {
  final _name=TextEditingController();
  String? _branch;
  @override
  void dispose(){_name.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    return AlertDialog(
    title:Text(copy(ne:'शाखा समूह',en:'Branch group')),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(
        initialValue: _branch,
        isExpanded: true,
        decoration: InputDecoration(labelText: copy(ne: 'शाखा', en: 'Branch')),
        items: widget.branches.map((branch) => DropdownMenuItem<String>(
          value: branch['id'] as String,
          child: Text(
            ((usesNepali ? (branch['nameNepali'] ?? branch['name_nepali']) : (branch['nameEnglish'] ?? branch['name_english'])) ?? branch['nameNepali'] ?? branch['name_nepali'] ?? branch['code']).toString(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        )).toList(),
        onChanged: (value) => setState(() => _branch = value),
      ),
      TextField(controller:_name,maxLength:150,onChanged:(_)=>setState((){}),decoration:InputDecoration(labelText:copy(ne:'समूह शीर्षक',en:'Group title'))),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(copy(ne:'रद्द',en:'Cancel'))),FilledButton(onPressed:_branch==null||_name.text.trim().isEmpty?null:()=>Navigator.pop(context,{'type':'FAMILY_BRANCH','branchId':_branch,'title':_name.text.trim()}),child:Text(copy(ne:'बनाउनुहोस्',en:'Create')))]);
  }
}
