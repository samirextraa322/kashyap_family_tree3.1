import '../widgets/app_dialog.dart';
import 'chat/chat_photo.dart';
import '../services/review_features.dart';
import 'dart:async';
import 'dart:math';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../services/genealogy_api_service.dart';
import '../services/last_seen.dart' show lastSeenCopy;
import '../services/chat_connection.dart';
import '../services/chat_outbox.dart';
import '../services/elder_answers.dart';
import '../services/voice_audio.dart';
import '../services/voice_controller.dart';
import '../widgets/draft_keeper.dart';
import '../widgets/my_birth_date.dart';
import '../widgets/elder_stories.dart';
import '../widgets/voice_message.dart';
import '../widgets/notification_invite.dart';
import '../models/person.dart';
import '../theme/app_theme.dart';
import 'chat_group_management_screen.dart';
import 'chat_search_screen.dart';
import 'new_message_screen.dart';
import 'social_membership.dart';
import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../localization/member_name.dart';
import 'blocked_people_screen.dart' show confirmBlockMember;
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../widgets/chat_parts.dart';
import '../widgets/heritage.dart';
import '../widgets/person_avatar.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../localization/chat_group_labels.dart';
import 'access_invite_screen.dart';
import 'calendar_event_detail_screen.dart';
import '../widgets/pull_to_refresh.dart';
import '../widgets/stale_notice.dart';
import '../widgets/look/quiet_loading.dart';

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
  String? initialQuestionId,
  String? storyQuestionId,
  String? storyQuestion,
}) async {
  try {
    final conversation = await _directConversation(api, personId, isCurrent);
    if (conversation == null) return;
    final profile = await api.getMyProfile();
    if (!isCurrent()) return;
    final user = profile['user'];
    final userId = profile['id'] ??
        profile['userId'] ??
        (user is Map ? user['id'] : null);
    if (userId is! String || userId.isEmpty) {
      throw const FormatException('Missing account ID');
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
          initialQuestionId: initialQuestionId,
          storyQuestionId: storyQuestionId,
          storyQuestion: storyQuestion,
        ),
      ),
    );
  } catch (error) {
    if (!context.mounted || !isCurrent()) return;
    if (isMessageRefusal(error)) {
      await showCannotMessageDialog(
        context: context,
        api: api,
        personId: personId,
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

/// The private conversation with [personId], joined and ready; null when the
/// session changed on the way.
Future<Map<String, dynamic>?> _directConversation(GenealogyApiService api,
    String personId, bool Function() isCurrent) async {
  final created = await api.requestJson(
    '/chat/conversations',
    method: 'POST',
    data: {'type': 'DIRECT', 'personId': personId},
    boundAccountId: api.chatAccountId,
  );
  if (!isCurrent()) return null;
  if (created is! Map) {
    throw const FormatException('Malformed conversation');
  }
  final conversation = Map<String, dynamic>.from(created);
  if (conversation['isParticipant'] != true && conversation['id'] is String) {
    await api.requestJson(
      '/chat/conversations/${conversation['id']}/join',
      method: 'POST',
      boundAccountId: api.chatAccountId,
    );
    if (!isCurrent()) return null;
  }
  return conversation;
}

Future<String?> directConversationId({
  required GenealogyApiService api,
  required String personId,
  required bool Function() isCurrent,
}) async {
  final conversation = await _directConversation(api, personId, isCurrent);
  if (conversation == null) return null;
  final id = conversation['id'];
  if (id is! String) throw const FormatException('Malformed conversation');
  return id;
}

/// The chat API refuses an ineligible recipient with 400, 403 or 404.
bool isMessageRefusal(Object error) =>
    error is ApiRequestException &&
    const {400, 403, 404}.contains(error.statusCode);

Future<void> showCannotMessageDialog({
  required BuildContext context,
  required GenealogyApiService api,
  required String personId,
  required bool Function() isCurrent,
}) async {
  final copy = context.launchText;
  // The server says what would help; without an answer nothing is claimed.
  final reach = await api.messageReach(personId);
  if (!context.mounted || !isCurrent()) return;
  final canInvite = reach == 'INVITE';
  final needsDate = reach == 'BIRTH_DATE';
  final next = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AppDialog(
      title: Text(
        copy(ne: 'सन्देश पठाउन मिल्दैन', en: 'Cannot message yet'),
      ),
      content: Text(
        canInvite
            ? copy(
                ne: 'यी व्यक्तिलाई अहिले सन्देश पठाउन मिल्दैन। उहाँलाई एपमा सामेल हुन निम्तो दिन सक्नुहुन्छ।',
                en: 'This person cannot be messaged yet. You can invite them to join.',
              )
            : needsDate
                ? copy(
                    ne: 'सन्देश पठाउन पहिले आफ्नो जन्म मिति थप्नुहोस्।',
                    en: 'To send messages, add your own birth date first.',
                  )
                : copy(
                    ne: 'यी व्यक्तिलाई अहिले यहाँबाट सन्देश पठाउन मिल्दैन।',
                    en: 'This person cannot be messaged from here just now.',
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(copy(ne: 'बन्द गर्नुहोस्', en: 'Close')),
        ),
        if (canInvite)
          FilledButton(
            key: const Key('cannot-message-invite'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              copy(ne: 'सामेल हुन निम्तो दिनुहोस्', en: 'Invite to join'),
            ),
          ),
        if (needsDate)
          FilledButton(
            key: const Key('cannot-message-birth-date'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(copy(ne: 'जन्म मिति थप्नुहोस्', en: 'Add birth date')),
          ),
      ],
    ),
  );
  if (next == true && context.mounted && isCurrent()) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => needsDate
            ? MyBirthDateScreen(api: api)
            : AccessInviteScreen(api: api),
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

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  List<Map<String, dynamic>> _conversations = [];
  final _query = TextEditingController();
  SocialAccess _access = SocialAccess.checking;
  DateTime? _staleAt;
  String? _error;
  bool _busy = false;
  String _userId = '';
  late final int _session;
  int _loadRevision = 0;
  // Nothing tells the phone that someone made a group or wrote first, so the
  // open list asks again by itself.
  static const _refreshEvery = Duration(seconds: 8);
  Timer? _refresher;
  bool _refreshing = false;
  bool _foreground = true;

  bool get _current => mounted &&
      widget.apiService.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.apiService.pushSessionGeneration;
    widget.apiService.sessionChanges.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _refresher = Timer.periodic(_refreshEvery, (_) => unawaited(_refresh()));
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) unawaited(_refresh());
  }

  /// Quietly: no spinner, and a failure keeps the list already on screen.
  Future<void> _refresh() async {
    if (!_current || !_foreground || _refreshing || _busy ||
        _staleAt != null ||
        _access != SocialAccess.admitted ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _refreshing = true;
    final revision = _loadRevision;
    try {
      final rows = await widget.apiService.requestJson('/chat/conversations',
          boundAccountId: widget.apiService.chatAccountId);
      if (!_current || revision != _loadRevision || rows is! List) return;
      // Most turns bring nothing new: the rows are not drawn again.
      if (jsonEncode(rows) == jsonEncode(_conversations)) return;
      setState(() {
        _conversations = rows.cast<Map<String, dynamic>>();
        _staleAt = null;
      });
    } catch (error) {
      final status = failureStatus(error);
      if (!_current || revision != _loadRevision) return;
      if (status == 401 || status == 403) {
        await widget.apiService.lastSeen.remove('/chat/conversations');
        await _load();
      }
      // Otherwise the next turn, or pulling down, asks again.
    } finally {
      _refreshing = false;
    }
  }

  void _sessionChanged() {
    setState(() {
      _access = SocialAccess.signedOut;
      _conversations = [];
      _userId = '';
      _staleAt = null;
      _error = null;
      _query.clear();
    });
  }

  @override
  void dispose() {
    widget.apiService.sessionChanges.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    _refresher?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    final api = widget.apiService;
    final revision = ++_loadRevision;
    if (api.authToken == null) {
      setState(() {
        _access = SocialAccess.signedOut;
        _error = null;
        _staleAt = null;
      });
      return;
    }
    setState(() {
      if (_conversations.isEmpty) _access = SocialAccess.checking;
      _error = null;
    });

    // Open at once from the last-seen copy while the server answers.
    if (_conversations.isEmpty) {
      final savedList = await api.lastSeen.get('/chat/conversations');
      final savedProfile = await api.lastSeen.get('/profile/me');
      if (!_current || revision != _loadRevision) return;
      final savedRows = savedList?.value;
      final savedUserId = savedProfile?.value is Map
          ? (savedProfile!.value as Map)['id'] ?? api.chatAccountId
          : api.chatAccountId;
      if (savedRows is List && savedUserId is String && savedUserId.isNotEmpty) {
        setState(() {
          _conversations = [
            for (final row in savedRows.whereType<Map>())
              Map<String, dynamic>.from(row),
          ];
          _userId = savedUserId;
          _access = SocialAccess.admitted;
        });
      }
    }

    try {
      // Neither needs the other, so both are asked at once.
      final listed = api.requestJson('/chat/conversations',
          boundAccountId: api.chatAccountId);
      final mine = api.getMyProfile()..ignore();
      final rows = await listed;
      if (!_current || revision != _loadRevision) return;
      final profile = await mine;
      if (!_current || revision != _loadRevision) return;
      final user = profile['user'];
      final id = profile['id'] ?? profile['userId'] ?? (user is Map ? user['id'] : null);
      if (id is! String || id.isEmpty) throw const FormatException('Missing account ID');
      setState(() {
        _conversations = (rows as List).cast<Map<String, dynamic>>();
        _userId = id;
        _access = SocialAccess.admitted;
        _staleAt = null;
      });
    } catch (error) {
      final status = failureStatus(error);
      final refused = status == 401 || status == 403 || status == 404;
      if (!refused && _conversations.isNotEmpty) {
        final saved = await api.lastSeen.get('/chat/conversations');
        if (!_current || revision != _loadRevision) return;
        setState(() {
          _staleAt = saved?.at ?? DateTime.now();
          _access = SocialAccess.admitted;
        });
        return;
      }
      var access = socialAccessFailure(error);
      if (!_current || revision != _loadRevision) return;
      if (access == SocialAccess.unknown) access = await readSocialMembership(api);
      if (!_current || revision != _loadRevision) return;
      setState(() {
        _conversations = [];
        _userId = '';
        _staleAt = null;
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
        setState(() => _error = friendlyError(error, nepali: context.usesNepali));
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
    final person = await Navigator.push<PersonSummary>(
      context,
      MaterialPageRoute(
          builder: (_) => NewMessageScreen(api: widget.apiService)),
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
        title: Text(
          context.launchText(ne: 'सन्देशहरू', en: 'Messages'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        actions: [
          if (admitted)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: PopupMenuButton<String>(
                enabled: !_busy,
                tooltip: context.launchText(
                    ne: 'समूह बनाउनुहोस्', en: 'Create a group'),
                onSelected: (value) {
                  if (value == 'private') {
                    _privateGroup();
                  } else {
                    _group();
                  }
                },
                icon: const AppIcon(AppGlyph.more),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'private',
                    child: Text(context.launchText(
                      ne: 'निजी समूह बनाउनुहोस्',
                      en: 'Create private group',
                    )),
                  ),
                  PopupMenuItem(
                    value: 'branch',
                    child: Text(context.launchText(
                      ne: 'परिवारको समूह बनाउनुहोस्',
                      en: 'Create family group',
                    )),
                  ),
                ],
              ),
            ),
        ],
      ),
      floatingActionButton: !admitted
          ? null
          // With words, like "Add event": a pencil alone has to be guessed.
          : Semantics(
              container: true,
              button: true,
              enabled: !_busy,
              label: compose,
              onTap: _busy ? null : _newMessage,
              excludeSemantics: true,
              child: FloatingActionButton.extended(
                key: const ValueKey('chat-new-message'),
                tooltip: compose,
                backgroundColor: AppTheme.sindoor,
                foregroundColor: Colors.white,
                onPressed: _busy ? null : _newMessage,
                icon: const AppIcon(AppGlyph.edit),
                label: Text(compose),
              ),
            ),
      body: _access == SocialAccess.checking
          ? const LoadingRows.page()
          : PullToRefresh(
              onRefresh: _busy ? () async {} : _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
                children: [
                  if (_access == SocialAccess.failed)
                    HeritageEmpty(
                      icon: AppGlyph.offline,
                      message: context.launchText(
                        ne: 'सन्देश लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                        en: 'Messages could not load. Please try again.',
                      ),
                      action: TextButton(style: context.redWords, 
                        onPressed: _load,
                        child: Text(context.launchText(
                            ne: 'फेरि प्रयास गर्नुहोस्',
                            en: 'Retry messages')),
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
                    if (_staleAt != null)
                      StaleNotice(
                        retryKey: 'chat-list',
                        savedAt: _staleAt!,
                        onRetry: _load,
                      ),
                    if (_error != null)
                      _buildListErrorBanner(context),
                    if (_conversations.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextField(
                          controller: _query,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            prefixIcon: Padding(
                              padding: const EdgeInsets.all(12),
                              child: AppIcon(
                                AppGlyph.search,
                                size: 20,
                                color: context.colors.muted,
                              ),
                            ),
                            // Large letters: the whole hint, and no room kept once typing.
                            hintMaxLines: 3,
                            maintainHintSize: false,
                            hintText: context.launchText(
                              ne: 'कुराकानी खोज्नुहोस्',
                              en: 'Search conversations',
                            ),
                          ),
                        ),
                      ),
                    if (matching.isEmpty)
                      HeritageEmpty(
                        icon: _conversations.isEmpty
                            ? AppGlyph.chat
                            : null,
                        message: _conversations.isEmpty
                            ? context.launchText(
                                ne: 'अहिलेसम्म सन्देश छैन। कसैलाई नमस्ते भन्नुहोस्।',
                                en: 'No messages yet. Say namaste to someone.',
                              )
                            : context.launchText(
                                ne: 'मिल्दो कुराकानी भेटिएन।',
                                en: 'No matching conversations.',
                              ),
                      ),
                    for (final conversation in matching)
                      _conversationTile(conversation, locale),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildListErrorBanner(BuildContext context) {
    final text = _error!.isEmpty
        ? context.launchText(
            ne: 'यो काम पूरा हुन सकेन। फेरि प्रयास गर्नुहोस्।',
            en: 'This action could not be completed. Please try again.',
          )
        : _error!;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.colors.softPeach,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(AppGlyph.warning, size: 20, color: context.colors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: context.colors.text),
            ),
          ),
        ],
      ),
    );
  }

  /// "You: See you there", "Sita: Photo"; the partner of a private chat needs no name.
  String _lastMessage(Map<dynamic, dynamic> last, {required bool group}) {
    final copy = context.launchText;
    final text = last['text']?.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    final body = switch (last['attachment'] is Map && isChatPhoto(last['attachment']['mimeType']) ? 'PHOTO' : last['kind']) {
      'VOICE' => copy(ne: 'आवाज सन्देश', en: 'Voice message'),
      'PHOTO' => text != null && !isPhotoPlaceholder(text) ? text : copy(ne: 'फोटो', en: 'Photo'),
      'FILE' => copy(ne: 'फाइल', en: 'File'),
      'EVENT' => copy(ne: 'कार्यक्रम', en: 'Event'),
      _ => text == null || text.isEmpty ? copy(ne: 'सन्देश', en: 'Message') : text,
    };
    final who = last['isMine'] == true
        ? copy(ne: 'तपाईं', en: 'You')
        : group
            ? memberName(last, 'senderName', nepali: context.usesNepali)
            : null;
    return who == null ? body : '$who: $body';
  }

  Widget _conversationTile(
      Map<String, dynamic> row, MaterialLocalizations locale) {
    final title = _conversationTitle(row, context.usesNepali);
    final unread = row['unreadCount'] as int? ?? 0;
    final last = row['lastMessage'] is Map ? row['lastMessage'] as Map : null;
    final date = DateTime.tryParse(
            (last?['createdAt'] ?? row['updatedAt'])?.toString() ?? '')
        ?.toLocal();
    final group = row['type'] != 'DIRECT';
    final description = row['description'] as String?;
    final join = row['isParticipant'] != true;
    final today = date != null && DateUtils.isSameDay(date, DateTime.now());
    final subtitle = join
        ? context.launchText(
            ne: 'परिवारको कुराकानीमा सामेल हुनुहोस्',
            en: 'Join the family conversation',
          )
        : last != null
            ? _lastMessage(last, group: group)
            : description?.isNotEmpty == true
            ? description!
            : group
                ? context.launchText(
                    ne: 'समूह कुराकानी', en: 'Group conversation')
                : context.launchText(
                    ne: 'निजी कुराकानी', en: 'Private conversation');
    // Large text on a narrow phone: name, then words, then time, each with the
    // whole line.
    final stacked = MediaQuery.textScalerOf(context).scale(16) > 20 &&
        MediaQuery.sizeOf(context).width < 480;
    final time = date == null
        ? null
        : Text(
            today
                ? friendlyClock(date, nepali: context.usesNepali)
                : DateUtils.isSameDay(
                        date, DateUtils.addDaysToDate(DateTime.now(), -1))
                    ? context.launchText(ne: 'हिजो', en: 'Yesterday')
                    : friendlyDate(date, nepali: context.usesNepali),
            style: Theme.of(context).textTheme.bodySmall,
          );
    final count = unread > 0
        ? Semantics(
            label: context.launchText(
              ne: 'नपढिएका सन्देश',
              en: 'Unread messages',
            ),
            child: Container(
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.sindoor,
                borderRadius: BorderRadius.circular(13),
              ),
              alignment: Alignment.center,
              child: Text(
                locale.formatDecimal(unread),
                // Gentle scaling so counts stay legible at large text sizes.
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ),
          )
        : null;
    final badge = row['isMuted'] == true
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            Semantics(
              label: context.launchText(ne: 'म्युट गरिएको', en: 'Muted'),
              child: AppIcon(AppGlyph.bellOff,
                  size: 16, color: context.colors.muted),
            ),
            if (count != null) ...[const SizedBox(width: 6), count],
          ])
        : count;
    return InkWell(
      onTap: _busy ? null : () => _run(() => _open(row)),
      borderRadius: BorderRadius.circular(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              group
                  ? Container(
                      // The same as a person's photo, so names start in line.
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: context.colors.field,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: AppIcon(
                        AppGlyph.people,
                        size: 22,
                        color: context.colors.text,
                      ),
                    )
                  : MemberAvatar(
                      api: widget.apiService,
                      photo: row['partnerPhoto'],
                      name: title,
                      decorative: true),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: stacked ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: stacked ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (stacked && (time != null || badge != null))
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (time != null) time,
                          if (badge != null) UnconstrainedBox(child: badge),
                        ],
                      ),
                  ],
                ),
              ),
              if (!stacked) ...[
                const SizedBox(width: 8),
                Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (time != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: time,
                      ),
                    if (badge != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: badge,
                      )
                    else if (date == null)
                      AppIcon(AppGlyph.next, color: context.colors.muted),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ChatConversationScreen extends StatefulWidget {
  final GenealogyApiService api;
  final Map conversation;
  final String userId;
  final String? initialDraft;
  final String? initialQuestionId;

  /// Set when the member came to tell a story on this question: their next
  /// words or voice can be kept as the answer, if they choose to.
  final String? storyQuestionId, storyQuestion;
  final String? initialTargetMessageId;
  final num? initialTargetSequence;
  /// The phone's recorder and player; tests pass a fake.
  final VoiceAudio? voiceAudio;
  const ChatConversationScreen({
    super.key,
    required this.api,
    required this.conversation,
    required this.userId,
    this.initialDraft,
    this.initialQuestionId,
    this.storyQuestionId,
    this.storyQuestion,
    this.initialTargetMessageId,
    this.initialTargetSequence,
    this.voiceAudio,
  });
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
  final _composerFocus=FocusNode();
  String? _pendingQuestionId;
  Set<String> _seenElderPrompts={};
  bool _keepSheetOpen=false;
  late final VoiceController _voice=VoiceController(widget.voiceAudio??NativeVoiceAudio());
  bool _voiceCapability=false;
  RecorderState _recorderShown=RecorderState.idle;
  VoiceHint? _hintShown;
  static const _files=MethodChannel('kashyap/chat_attachments');
  Map<String,String>? _attachment;
  late final ChatPhotos _photos = ChatPhotos(
    current: () => mounted && widget.api.chatAccountId == widget.userId && _draft.family.isCurrent,
    load: (id) => _draft.family.run(() => widget.api.downloadChatPhoto(widget.conversation['id'] as String, id, widget.userId)),
  );
  void _photoSessionChanged() {
    if (!mounted) return;
    if (!_photos.current()) { _photos.retain({}); _attachment = null; }
    setState(() {});
  }

  Map<dynamic,dynamic>? _replyTo;
  Map<String, dynamic>? _draftWords() => _text.text.trim().isEmpty ? null : {
      'content': _text.text,
      if (_replyTo != null) 'replyTo': {
        for (final key in ['id', 'senderUserId', 'senderName', 'senderNameNe', 'kind', 'content'])
          if (_replyTo![key] != null) key: _replyTo![key],
      },
      if (_pendingQuestionId != null) 'questionId': _pendingQuestionId,
    };
  late final DraftKeeper _draft = DraftKeeper(
    widget.api, 'chat:${widget.conversation['id']}', _draftWords,
  );

  Future<void> _restoreDraft() async {
    final kept = await _draft.read();
    if (!mounted || !_draft.family.isCurrent || kept == null ||
        _text.text.isNotEmpty || _replyTo != null || _pendingQuestionId != null) {
      return;
    }
    setState(() {
      _text.text = kept['content'] as String? ?? '';
      _replyTo = kept['replyTo'] is Map ? kept['replyTo'] as Map : null;
      _pendingQuestionId = kept['questionId'] as String?;
    });
  }
  late bool _isMuted=widget.conversation['isMuted']==true;
  /// Only one's own block: the other person's is never told.
  late bool _blockedByMe=widget.conversation['blockedByMe']==true;
  num? _initialLastReadSequence;
  bool _initializedReadBoundary=false;
  final _scrollController=ScrollController();
  bool _isAtBottom=true;
  int _newWhileScrolledUp=0;
  num _maxSeenSequence=0;
  bool _hasFirstSnapshot=false;
  final _messageKeys=<String,GlobalKey>{};
  String? _highlightedMessageId;
  Timer? _highlightTimer;
  bool _jumping=false;
  bool _pendingInitialTarget=false;
  bool _canLoadOlder=true,_loadingOlder=false;
  List<dynamic> _messages=[];
  DateTime? _staleAt;
  String? _error;
  // Markers for our own errors. They are translated in build, because some are
  // set from initState (no inherited widgets yet) and must follow the language.
  static const _storageError='\u0000storage',_accessEnded='\u0000accessEnded',_interrupted='\u0000interrupted';
  String _errorText(BuildContext context,String error)=>switch(error){
    _storageError=>chatOutboxLabels(nepali:context.usesNepali)['storage']!,
    _accessEnded=>context.launchText(ne:'अब यो कुराकानी खोल्न मिल्दैन।',en:'Conversation access has ended.'),
    _interrupted=>context.launchText(ne:'जडान टुट्यो। पुनः जोडिँदैछ…',en:'Connection interrupted. Reconnecting…'),
    _=>error,
  };
  String? _closedText;
  bool _live=false,_sending=false,_typing=false,_active=true;
  int _attempt=0,_epoch=0,_lastTyping=0;
  String get _path=>'/chat/conversations/${widget.conversation['id']}';
  GlobalKey _keyFor(String id)=>_messageKeys.putIfAbsent(id,GlobalKey.new);
  void _onScroll(){
    if(!_scrollController.hasClients)return;
    final pos=_scrollController.position;
    final atBottom=(pos.maxScrollExtent-pos.pixels)<=120;
    if(atBottom!=_isAtBottom||(atBottom&&_newWhileScrolledUp>0)){
      setState((){_isAtBottom=atBottom;if(atBottom)_newWhileScrolledUp=0;});
    }
  }
  /// The list's length is only an estimate until it is drawn, and the keyboard
  /// or a waiting message makes it shorter: someone at the newest stays there.
  bool _keepAtNewest(ScrollMetricsNotification notice){
    if(!_isAtBottom||_jumping||_pendingInitialTarget)return false;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_isAtBottom||_jumping||!_scrollController.hasClients)return;
      final position=_scrollController.position;
      if(position.isScrollingNotifier.value)return;
      if(position.maxScrollExtent-position.pixels>0.5)position.jumpTo(position.maxScrollExtent);
    });
    return false;
  }
  void _scrollToBottom({bool animate=true}){
    if(_newWhileScrolledUp>0||!_isAtBottom){
      setState((){_isAtBottom=true;_newWhileScrolledUp=0;});
    }
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_scrollController.hasClients)return;
      final target=_scrollController.position.maxScrollExtent;
      if(animate){
        unawaited(_scrollController.animateTo(target,duration:const Duration(milliseconds: 200),curve:Curves.easeOut).then((_){
          // Rows met on the way down can be taller than the list guessed.
          if(!mounted||!_scrollController.hasClients)return;
          final position=_scrollController.position;
          if(position.pixels==target&&position.maxScrollExtent>target)_scrollToBottom(animate:false);
        }));
      }else{
        _scrollController.jumpTo(target);
      }
    });
  }
  void _startReply(Map<dynamic,dynamic> m){
    if(m['isDeleted']==true)return;
    HapticFeedback.lightImpact();
    setState(()=>_replyTo=m);
    _draft.changed();
  }
  void _highlightMessage(String id){
    _highlightTimer?.cancel();
    setState(()=>_highlightedMessageId=id);
    _highlightTimer=Timer(const Duration(milliseconds:1600),(){
      if(mounted&&_highlightedMessageId==id){setState(()=>_highlightedMessageId=null);}
    });
  }
  /// The list only draws what is near the screen, so a loaded message may have
  /// no widget yet: move a screen at a time towards it until it does.
  Future<bool> _reveal(String id) async {
    final binding=WidgetsBinding.instance;
    for(var step=0;step<600;step++){
      binding.scheduleFrame();
      await binding.endOfFrame;
      if(!mounted||!_scrollController.hasClients)return false;
      final target=_messageKeys[id]?.currentContext;
      if(target!=null&&target.mounted){
        await Scrollable.ensureVisible(target,alignment:0.35,duration:const Duration(milliseconds: 200),curve:Curves.easeOut);
        _highlightMessage(id);
        return true;
      }
      final ids=[for(final m in _messages)if(m is Map)m['id']];
      final index=ids.indexOf(id);
      if(index<0)return false;
      final firstDrawn=ids.indexWhere((other)=>_messageKeys[other]?.currentContext!=null);
      final position=_scrollController.position;
      final up=firstDrawn<0||index<firstDrawn;
      final next=(position.pixels+(up?-1:1)*position.viewportDimension*0.8)
          .clamp(position.minScrollExtent,position.maxScrollExtent).toDouble();
      if(next==position.pixels)return false;
      _scrollController.jumpTo(next);
    }
    return false;
  }
  Future<void> _jumpToMessage(String messageId,[num? sequence]) async {
    if(_jumping)return;
    _jumping=true;
    try{
      var found=_messages.any((m)=>m is Map&&m['id']==messageId);
      if(!found&&sequence!=null&&sequence>0){
        final rows=await widget.api.requestJson('$_path/messages?around=${sequence.toInt()}',boundAccountId:widget.userId) as List;
        if(!mounted)return;
        final merged={for(final m in _messages)if(m is Map)m['id']:m,for(final m in rows)if(m is Map)m['id']:m};
        final sorted=merged.values.toList()..sort((a,b)=>(a['sequence'] as num).compareTo(b['sequence'] as num));
        setState(()=>_messages=sorted);
        found=sorted.any((m)=>m['id']==messageId);
      }
      var pages=0;
      while(!found&&_canLoadOlder&&_messages.isNotEmpty&&pages<10){
        pages++;
        final oldest=(_messages.first as Map)['sequence'];
        final rows=await widget.api.requestJson('$_path/messages?before=$oldest',boundAccountId:widget.userId) as List;
        if(!mounted)return;
        if(rows.isEmpty){setState(()=>_canLoadOlder=false);break;}
        final merged={for(final m in rows)if(m is Map)m['id']:m,for(final m in _messages)if(m is Map)m['id']:m};
        final sorted=merged.values.toList()..sort((a,b)=>(a['sequence'] as num).compareTo(b['sequence'] as num));
        setState((){_messages=sorted;if(rows.length<100)_canLoadOlder=false;});
        found=sorted.any((m)=>m['id']==messageId);
      }
      if(!mounted)return;
      if(!found){
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content:Text(context.launchText(ne:'सन्देश उपलब्ध छैन',en:'Message not available'))));
        return;
      }
      await _reveal(messageId);
      if(mounted)_onScroll();
    }catch(e){
      if(mounted){setState(()=>_error=friendlyError(e,nepali:context.usesNepali));}
    }finally{
      _jumping=false;
    }
  }
  @override
  void initState(){
    widget.api.sessionChanges.addListener(_photoSessionChanged);
    widget.api.familyPlaces.addListener(_photoSessionChanged);
    super.initState();
    if(widget.conversation['lastReadSequence'] is num){
      _initialLastReadSequence=widget.conversation['lastReadSequence'] as num;
      _initializedReadBoundary=true;
    }
    _pendingInitialTarget=widget.initialTargetMessageId!=null;
    _scrollController.addListener(_onScroll);
    _voice.addListener(_voiceChanged);
    final draft=widget.initialDraft;
    _pendingQuestionId=widget.initialQuestionId;
    if(draft!=null&&draft.isNotEmpty&&_text.text.isEmpty){
      _text.text=draft;
      _text.selection=TextSelection.collapsed(offset:draft.length);
    }
    _text.addListener(_draft.changed);
    if (_text.text.isNotEmpty) {
      _draft.changed();
    }
    unawaited(_restoreDraft());
    unawaited(_loadSeenPrompts());
    WidgetsBinding.instance.addObserver(this);
    _outboxSubscription=widget.api.chatOutbox.changes.listen((_)=>unawaited(_loadPending()));
    unawaited(_loadPending());
    widget.api.chatOutbox.start();
    unawaited(_loadSavedMessages());
    _connect();
    unawaited(_loadCallCapability());
  }

  /// Opens at once from the last-seen messages (up to 30) while connecting.
  Future<void> _loadSavedMessages() async {
    try {
      final saved = await widget.api.lastSeen.get('$_path/messages');
      if (!mounted || _messages.isNotEmpty || saved == null || saved.value is! List) return;
      final rows = (saved.value as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      if (rows.isEmpty) return;
      setState(() {
        _messages = rows;
        if (rows.last['sequence'] is num) _maxSeenSequence = rows.last['sequence'] as num;
      });
      if (!_pendingInitialTarget) _scrollToBottom(animate: false);
    } catch (_) {}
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
    if (!mounted || widget.api.pushSessionGeneration != session) return;
    if (caps.chatVoiceMessages) setState(() => _voiceCapability = true);
    if (!caps.chatCalls) return;
    setState(() => _callsCapability = true);
    _startCallPolling();
  }

  bool get _voiceAllowed => _voiceCapability && (NativeVoiceAudio.supported || widget.voiceAudio != null) &&
      widget.conversation['isParticipant'] != false && _error != _accessEnded;

  Future<void> _loadSeenPrompts() async {
    final seen = await readSeenElderPrompts();
    if (mounted) _seenElderPrompts = seen;
  }

  Future<void> _answerQuestionByVoice(Map<dynamic, dynamic> questionMessage) async {
    _startReply(questionMessage);
    if (!_voiceAllowed) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(context.launchText(
            ne: 'यो फोनमा आवाज रेकर्ड उपलब्ध छैन। लेखेर जवाफ दिन सक्नुहुन्छ।',
            en: 'Voice recording is not available on this phone. You can write your answer.',
          )),
        ));
      }
      return;
    }
    await _record();
  }

  void _answerQuestionByWrite(Map<dynamic, dynamic> questionMessage) {
    _startReply(questionMessage);
    _composerFocus.requestFocus();
  }

  bool _isElderQuestionCard(Map<dynamic, dynamic> m) =>
      m['isDeleted'] != true &&
      widget.conversation['type'] == 'DIRECT' &&
      m['senderUserId'] != widget.userId &&
      m['question'] is Map;

  /// The last message there was before the story, and whether it was offered.
  num? _storyAfter;
  bool _storyOffered = false;

  bool _isNewStory(Map<dynamic, dynamic> m) {
    final after = _storyAfter;
    final sequence = m['sequence'];
    final attachment = m['attachment'];
    return widget.storyQuestionId != null &&
        !_storyOffered &&
        after != null &&
        sequence is num &&
        sequence > after &&
        m['senderUserId'] == widget.userId &&
        m['isDeleted'] != true &&
        m['eventCard'] == null &&
        (attachment == null ||
            attachment is Map && attachment['mimeType'] == voiceMimeType);
  }

  /// The question an ordinary message answers: the last thing the other person
  /// sent, not answered yet. A greeting of a word or two is not an answer.
  Map<dynamic, dynamic>? _answeredInPassing(Map<dynamic, dynamic> m) {
    final after = _storyAfter;
    final sequence = m['sequence'];
    final attachment = m['attachment'];
    final voice =
        attachment is Map && attachment['mimeType'] == voiceMimeType;
    if (after == null ||
        sequence is! num ||
        sequence <= after ||
        m['replyTo'] != null ||
        m['eventCard'] != null ||
        attachment != null && !voice) {
      return null;
    }
    final words = '${m['content'] ?? ''}'.trim().split(RegExp(r'\s+'));
    if (!voice && words.length < 3) return null;
    for (final before in _messages.whereType<Map>().toList().reversed) {
      if ((before['sequence'] as num) >= sequence ||
          before['senderUserId'] == widget.userId) {
        continue;
      }
      return _isElderQuestionCard(before) &&
              (before['question'] as Map)['answeredByMe'] != true &&
              (before['question'] as Map)['id'] is String &&
              !_seenElderPrompts.contains('question:${before['id']}')
          ? before
          : null;
    }
    return null;
  }

  /// How far the server says this member has read; null before the first answer.
  num? _readTo;

  void _maybeAskKeepAnswer(List<dynamic> rows) {
    if (_keepSheetOpen || !mounted || widget.conversation['type'] != 'DIRECT') return;
    if (!_hasFirstSnapshot) return;
    for (final raw in rows.reversed) {
      if (raw is! Map) continue;
      if (raw['senderUserId'] != widget.userId || raw['isDeleted'] == true) continue;
      final story = _isNewStory(raw);
      final passing = story || raw['questionContext'] is Map
          ? null
          : _answeredInPassing(raw);
      final ctx = story || passing != null
          ? const <String, Object?>{}
          : raw['questionContext'];
      if (ctx is! Map || ctx['decided'] == true) continue;
      final id = raw['id'];
      if (id is! String || _seenElderPrompts.contains(id)) continue;
      _seenElderPrompts.add(id);
      unawaited(markElderPromptSeen(id));
      _keepSheetOpen = true;
      if (story) _storyOffered = true;
      if (passing != null) {
        final asked = 'question:${passing['id']}';
        _seenElderPrompts.add(asked);
        unawaited(markElderPromptSeen(asked));
      }
      final question = passing?['question'] as Map?;
      final askerName = memberName(ctx, 'askerName', nepali: context.usesNepali) ??
          memberName(widget.conversation, 'partnerName', nepali: context.usesNepali);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          if (!mounted) return;
          final chosen = await showElderKeepAnswerSheet(
            context: context,
            api: widget.api,
            answerMessageId: id,
            askerName: askerName,
            boundAccountId: widget.userId,
            storyQuestionId:
                story ? widget.storyQuestionId : question?['id'] as String?,
            questionText: question == null
                ? null
                : context.launchText(
                    ne: '${question['textNepali'] ?? ''}',
                    en: '${question['textEnglish'] ?? question['textNepali'] ?? ''}'),
          );
          if (mounted && chosen != null && question != null) {
            setState(() => question['answeredByMe'] = true);
          }
        } finally {
          _keepSheetOpen = false;
        }
      });
      return;
    }
  }

  // The page only rebuilds when the recorder changes; bubbles listen for themselves.
  void _voiceChanged() {
    if (!mounted) return;
    final hint = _voice.hint;
    if (hint != null && hint != _hintShown) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(hint == VoiceHint.tooShort
          ? context.launchText(ne: 'धेरै छोटो भयो। बोल्न अलि बढी समय लिनुहोस्।', en: 'That was too short. Speak a little longer.')
          : context.launchText(ne: 'रेकर्ड गर्न सकिएन। फेरि प्रयास गर्नुहोस्।', en: 'Could not record. Please try again.'))));
    }
    _hintShown = hint;
    if (_recorderShown != _voice.recorder || _voice.recorder == RecorderState.recording) {
      setState(() => _recorderShown = _voice.recorder);
    }
  }

  Future<void> _record() async {
    FocusScope.of(context).unfocus();
    final allowed = await confirmMicrophoneOnce(context);
    if (!allowed || !mounted) return;
    final result = await _voice.startRecording();
    if (mounted && result == VoiceStart.denied) await showMicrophoneRefused(context, _voice.audio);
  }

  Future<void> _sendVoice() async {
    final content = context.launchText(ne: 'आवाज सन्देश', en: 'Voice message');
    final recording = await _voice.takeForSending();
    if (recording == null || !mounted) return;
    final replyToId = _replyTo?['id'] as String?;
    setState(() => _sending = true);
    try {
      if (widget.api.chatAccountId != widget.userId) throw StateError('Message session changed');
      await widget.api.chatOutbox.enqueue(widget.conversation['id'] as String, content, attachment: {
        'mimeType': voiceMimeType,
        'dataBase64': base64Encode(recording.bytes),
        'durationSeconds': '${recording.seconds}',
      }, replyToMessageId: replyToId);
      markNotificationWorthyAct(widget.api);
      await _voice.discard();
      if (mounted) setState(() { _error = null; _replyTo = null; });
      unawaited(_pump());
    } catch (_) {
      // The recording stays on screen, so it can be sent again.
      if (mounted) setState(() => _error = _storageError);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleVoice(Map message) => _voice.toggle(message['id'] as String, () async =>
      (await widget.api.downloadChatAttachment(widget.conversation['id'] as String, message['id'] as String, widget.userId)).bodyBytes);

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
          ne: '${localDigits('${call['participantCount']}', nepali: true)} सहभागी',
          en: '${call['participantCount']} joined',
        ),
      'DECLINED' => copy(ne: 'अस्वीकृत', en: 'Declined'),
      'MISSED' => copy(ne: 'छुटेको', en: 'Missed'),
      _ => copy(ne: 'समाप्त', en: 'Ended'),
    };
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Column(children: [
      Text('$media · $label · ${offlineReview ? copy(ne: 'नमूना कल', en: 'Simulated call') : copy(ne: 'संकेत परीक्षण', en: 'Signaling test')}', textAlign: TextAlign.center),
      if (callError != null) Text(callError),
      if (open) Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
        if (offlineReview && ringing && joined) TextButton(style: context.redWords, 
          onPressed: _callBusy ? null : () => _refreshCall('JOIN'),
          child: Text(copy(ne: 'प्राप्तकर्ताले उठाएको नमूना', en: 'Simulate recipient answering')),
        ),
        if (!joined) FilledButton(
          onPressed: _callBusy ? null : () => _refreshCall('JOIN'),
          child: Text(ringing
              ? copy(ne: 'कल उठाउनुहोस्', en: 'Accept call')
              : copy(ne: 'कलमा सामेल हुनुहोस्', en: 'Join call')),
        ),
        if (ringing && !joined) TextButton(
          style: context.refusal,
          onPressed: _callBusy ? null : () => _refreshCall('DECLINE'),
          child: Text(copy(ne: 'कल अस्वीकार', en: 'Decline call')),
        ),
        if (joined) TextButton(style: context.redWords, 
          onPressed: _callBusy ? null : () => _refreshCall('LEAVE'),
          child: Text(widget.conversation['type'] == 'DIRECT'
              ? copy(ne: 'कल समाप्त', en: 'End call')
              : copy(ne: 'कल छोड्नुहोस्', en: 'Leave call')),
        ),
      ]),
    ]));
  }

  Future<void> _stop() async {_epoch++;_reconnect?.cancel();await _subscription?.cancel();await _connection?.close();_connection=null;}
  @override
  void dispose(){widget.api.sessionChanges.removeListener(_photoSessionChanged);widget.api.familyPlaces.removeListener(_photoSessionChanged);_photos.dispose();_closedText=_text.text;_draft.dispose();_highlightTimer?.cancel();_scrollController.dispose();_callPoll?.cancel();_active=false;_voice.removeListener(_voiceChanged);_voice.dispose();unawaited(_outboxSubscription?.cancel());WidgetsBinding.instance.removeObserver(this);unawaited(_stop());_composerFocus.dispose();_text.dispose();super.dispose();}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    _active=state==AppLifecycleState.resumed;
    if(_active){widget.api.chatOutbox.start();unawaited(_loadPending());_connect();_startCallPolling();}else{_callPoll?.cancel();widget.api.chatOutbox.stop();unawaited(_stop());if(state==AppLifecycleState.paused){unawaited(_voice.stopPlayback());}}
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
        widget.api.newsArrived();
        if(frame['type']=='authenticated'){connection.send({'type':'subscribe','conversationId':widget.conversation['id']});}
        if(frame['type']=='snapshot'&&frame['conversationId']==widget.conversation['id']){
          final incoming=(frame['messages'] as List).whereType<Map>().toList();
          final merged={for(final m in _messages)m['id']:m,for(final m in incoming)m['id']:m};
          final rows=merged.values.toList()..sort((a,b)=>(a['sequence'] as num).compareTo(b['sequence'] as num));
          var newlyArrivedOthers=0;
          var shouldAutoScroll=false;
          if(!_hasFirstSnapshot){
            if(!_initializedReadBoundary){
              final firstUnreadIdx=rows.indexWhere((m)=>m['senderUserId']!=widget.userId&&!(m['readByUserIds'] is List&&(m['readByUserIds'] as List).contains(widget.userId)));
              if(firstUnreadIdx>0){_initialLastReadSequence=rows[firstUnreadIdx-1]['sequence'] as num;}
              else if(firstUnreadIdx==0){_initialLastReadSequence=0;}
              _initializedReadBoundary=true;
            }
            if(rows.isNotEmpty){_maxSeenSequence=rows.last['sequence'] as num;shouldAutoScroll=!_pendingInitialTarget;}
            _storyAfter=rows.isEmpty?0:rows.last['sequence'] as num;
            _hasFirstSnapshot=true;
          }else{
            for(final m in incoming){
              final seq=m['sequence'] as num;
              if(seq>_maxSeenSequence){
                _maxSeenSequence=seq;
                if(m['senderUserId']!=widget.userId&&!_isAtBottom&&m['isDeleted']!=true){newlyArrivedOthers++;}
                else if(_isAtBottom){shouldAutoScroll=true;}
              }
            }
          }
          num readTo=_readTo??0;
          for(final m in rows){
            if(m['senderUserId']!=widget.userId&&m['readByUserIds'] is List&&(m['readByUserIds'] as List).contains(widget.userId)&&(m['sequence'] as num)>readTo){readTo=m['sequence'] as num;}
          }
          if(_readTo!=null&&readTo>_readTo!){widget.api.chatReads.value++;}
          _readTo=readTo;
          final wasInitialized=_hasFirstSnapshot;
          setState((){_messages=rows;_typing=(frame['typingUserIds'] as List).isNotEmpty;_live=true;_staleAt=null;_attempt=0;_error=null;_newWhileScrolledUp+=newlyArrivedOthers;});
          // Keep the last 30 messages (scrubbed by lastSeenCopy) for offline opening.
          unawaited(widget.api.lastSeen.put('$_path/messages',
            lastSeenCopy('$_path/messages', rows)));
          if(wasInitialized){_maybeAskKeepAnswer(incoming);}
          if(shouldAutoScroll){_scrollToBottom(animate:false);}
          if(_pendingInitialTarget){
            _isAtBottom=false;
            _pendingInitialTarget=false;
            unawaited(_jumpToMessage(widget.initialTargetMessageId!,widget.initialTargetSequence));
          }
          if(incoming.isNotEmpty){connection.send({'type':'delivered','messageIds':incoming.map((m)=>m['id']).toList()});if(_active&&ModalRoute.of(context)?.isCurrent!=false){connection.send({'type':'read','sequence':incoming.last['sequence']});}}
        }
      },onDone:(){if(!mounted||epoch!=_epoch){return;}setState(()=>_live=false);if(connection.closeCode==4403){setState(()=>_error=_accessEnded);}else{_retry();}},onError:(Object e){if(mounted&&epoch==_epoch){setState((){_live=false;_error=_interrupted;});_retry();}});
    }catch(e){
      if(!mounted||epoch!=_epoch)return;
      final status=failureStatus(e);
      if(status==403||status==404){
        unawaited(widget.api.lastSeen.forget(widget.conversation['id'] as String));
        setState((){_messages=[];_staleAt=null;_error=_accessEnded;});
        return;
      }
      final saved=await widget.api.lastSeen.get('$_path/messages');
      if(!mounted||epoch!=_epoch)return;
      setState((){
        if(saved!=null&&_messages.isNotEmpty){_staleAt=saved.at;_error=null;}
        else{_error=friendlyError(e, nepali: context.usesNepali);}
      });
      _retry();
    }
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
    try {
      await _draft.family.run(_sendInFamily);
    } catch (_) {
      if (mounted) {
        setState(() => _error = _storageError);
      }
    }
  }

  Future<void> _sendInFamily() async {
    final content=_text.text.trim();if(_sending||(content.isEmpty&&_attachment==null)){return;}
    HapticFeedback.lightImpact();
    final attachmentFallback = context.launchText(ne: 'संलग्न फाइल', en: 'Attachment');
    final sentText = _text.text;
    final draftStore = _draft.family.unsentWords;
    final replyToId=_replyTo?['id'] as String?;
    final questionId=_pendingQuestionId;
    setState(()=>_sending=true);
    try{
      if(widget.api.chatAccountId!=widget.userId){throw StateError('Message session changed');}
      await widget.api.chatOutbox.enqueue(widget.conversation['id'] as String,content.isEmpty?attachmentFallback:content,attachment:_attachment,replyToMessageId:replyToId,questionId:questionId);
      if (!_draft.family.available) return;
      markNotificationWorthyAct(widget.api);
      final current = mounted ? _text.text : (_closedText ?? sentText);
      final remaining = current.startsWith(sentText)
          ? current.substring(sentText.length) : current;
      _draft.cancel();
      Map<String, dynamic>? fallback;
      if (mounted) {
        setState(() {
          _error = null;
          _attachment = null;
          if (_replyTo?['id'] == replyToId) _replyTo = null;
          if (_pendingQuestionId == questionId) _pendingQuestionId = null;
        });
        _text.value = TextEditingValue(text: remaining,
            selection: TextSelection.collapsed(offset: remaining.length));
        if (remaining.trim().isNotEmpty) fallback = _draftWords();
        _scrollToBottom();
      }
      unawaited(draftStore
          .removeSent('chat:${widget.conversation['id']}',
              sentText: sentText,
              replyKey: 'replyTo',
              sentReplyId: replyToId,
              sentQuestionId: questionId,
              fallbackWhenAbsent: fallback)
          .then<void>((_) {}, onError: (Object _) {}));
      unawaited(_pump());
    }catch(e){if(mounted){setState(()=>_error=_storageError);}}
    finally{if(mounted){setState(()=>_sending=false);}}
  }
  Future<void> _queuedAction(QueuedChatMessage row,bool discard) async {
    if(discard){
      final outboxLabels = chatOutboxLabels(nepali: context.usesNepali);
      final cancelLabel = context.launchText(ne: 'रद्द', en: 'Cancel');
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AppDialog(title:Text(outboxLabels['confirmDiscard']!),content:Text(outboxLabels['discardNote']!),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:Text(cancelLabel)),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(outboxLabels['discard']!))]));
      if(confirmed!=true){return;}
    }
    try {if(discard){await widget.api.chatOutbox.discard(row.id);}else{await widget.api.chatOutbox.retry(row.id);unawaited(_pump());}}
    catch(e){if(mounted){setState(()=>_error=_storageError);}}
  }
  Future<void> _pickAttachment() async {
    final badFile = context.launchText(
      ne: '५ MB सम्मको PNG, JPEG, WebP वा PDF छान्नुहोस्।',
      en: 'Choose PNG, JPEG, WebP or PDF up to 5 MB.',
    );
    final badPhoto = context.launchText(
      ne: 'यो फोटो खोल्न सकिएन। अर्को छान्नुहोस्।',
      en: 'This photo could not be opened. Choose another.',
    );
    final picker = await showChatAttachSheet(context);
    if (picker == null || !mounted) return;
    final invalidPrefix = picker == 'pickPhoto' ? badPhoto : badFile;
    try{final value=await _files.invokeMapMethod<String,String>(picker);if(mounted&&value!=null&&widget.api.chatAccountId==widget.userId&&_draft.family.isCurrent){setState((){_attachment=Map<String,String>.from(value);_error=null;});}}
    catch(_){if(mounted){setState(()=>_error=invalidPrefix);}}
  }
  Future<void> _downloadAttachment(Map message) async {
    try{final response=await _draft.family.run(() => widget.api.downloadChatAttachment(widget.conversation['id'] as String,message['id'] as String,widget.userId));
      if(!mounted||widget.api.chatAccountId!=widget.userId||!_draft.family.isCurrent||!_messages.any((row) => row['id']==message['id'] && row['isDeleted']!=true && row['isHidden']!=true)){return;}
      await _files.invokeMethod('save',{'dataBase64':base64Encode(response.bodyBytes),'mimeType':message['attachment']['mimeType'],'fileName':message['attachment']['fileName']});
    }catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  }
  Future<void> _report(String messageId) async {
    final copy = context.launchText;
    final submittedMsg = copy(ne: 'उजुरी पठाइयो', en: 'Report submitted');
    var reason='';
    final submitted=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AppDialog(
      scrollable:true,
      title:Text(copy(ne:'उजुरी',en:'Report message')),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(copy(ne:'यो सन्देश र कारण समीक्षकलाई पठाइनेछ।',en:'This message and reason will be shared with a moderator.')),Text(copy(ne:'उजुरीको कारण',en:'Report reason')),TextField(minLines:2,maxLines:5,maxLength:1000,decoration:InputDecoration(hintText:copy(ne:'के भयो?',en:'What happened?')),onChanged:(value)=>update(()=>reason=value))]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(copy(ne:'रद्द',en:'Cancel'))),FilledButton(onPressed:reason.trim().isEmpty?null:()=>Navigator.pop(ctx,reason.trim()),child:Text(copy(ne:'पठाउनुहोस्',en:'Submit report')))])));
    if(submitted==null||!mounted){return;}
    try{await widget.api.requestJson('$_path/messages/$messageId/report',method:'POST',data:{'reason':submitted});if(mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(submittedMsg)));}}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  }
  Future<void> _older()async{
    if(_loadingOlder||_messages.isEmpty){return;}
    setState(()=>_loadingOlder=true);
    try{
      final rows=await widget.api.requestJson('$_path/messages?before=${_messages.first['sequence']}') as List;
      if(!mounted){return;}
      final merged={for(final m in rows)if(m is Map)m['id']:m,for(final m in _messages)if(m is Map)m['id']:m};
      setState((){
        _messages=merged.values.toList()..sort((a,b)=>(a['sequence'] as num).compareTo(b['sequence'] as num));
        // The server sends 100 at a time; fewer means the chat starts here.
        if(rows.length<100){_canLoadOlder=false;}
      });
    }
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
    finally{if(mounted){setState(()=>_loadingOlder=false);}}
  }
  Future<void> _action(String action)async{
    await _voice.stopAll();
    if(!mounted){return;}
    if(action=='Search'){
      final target=await Navigator.push<Map<String,dynamic>>(context,MaterialPageRoute(builder:(_)=>ChatSearchScreen(
        api:widget.api,
        conversationId:widget.conversation['id'] as String,
        conversationTitle:_conversationTitle(widget.conversation,context.usesNepali),
        userId:widget.userId,
      )));
      if(mounted&&target!=null&&target['id'] is String){
        await _jumpToMessage(target['id'] as String,target['sequence'] is num?target['sequence'] as num:null);
      }
      return;
    }
    if(action=='Mute'){
      final choice=await showChatMuteSheet(context,isMuted:_isMuted);
      if(choice==null||!mounted)return;
      try{
        final result=await widget.api.requestJson('$_path/mute',method:'POST',data:{'duration':choice},boundAccountId:widget.userId);
        if(mounted){
          final muted=result is Map&&result['isMuted']==true;
          setState(()=>_isMuted=muted);
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content:Text(muted
            ?context.launchText(ne:'सूचना बन्द गरियो',en:'Notifications muted')
            :context.launchText(ne:'सूचना फेरि खोलियो',en:'Notifications turned back on'))));
        }
      }catch(e){if(mounted){setState(()=>_error=friendlyError(e,nepali:context.usesNepali));}}
      return;
    }
    if(action=='Info'){await Navigator.push(context,MaterialPageRoute(builder:(_)=>ChatGroupManagementScreen(api:widget.api,conversationId:widget.conversation['id'] as String)));if(mounted&&_active&&_messages.isNotEmpty){_connection?.send({'type':'read','sequence':_messages.last['sequence']});}return;}
    final copy = context.launchText;
    final title = action == 'Leave'
        ? copy(ne: 'कुराकानी छोड्ने?', en: 'Leave this chat?')
            : action == 'Unblock'
            ? copy(ne: 'सन्देश फेरि खोल्ने?', en: 'Unblock messages?')
            : '$action conversation?';
    final confirmLabel = action == 'Leave'
        ? copy(ne: 'छोड्नुहोस्', en: 'Leave')
            : action == 'Unblock'
            ? copy(ne: 'फेरि खोल्नुहोस्', en: 'Unblock')
            : action;
    final partner=memberName(widget.conversation,'partnerName',nepali:context.usesNepali);
    final confirmed=action=='Block'?await confirmBlockMember(context,name:partner)
       : await showDialog<bool>(
          context: context,
          builder: (ctx) => AppDialog(
            scrollable: true,
            title: Text(title),
            content: action == 'Leave'
                ? Text(copy(
                    ne: 'तपाईं यहाँ पढ्न र लेख्न सक्नुहुने छैन। अरूका सन्देश मेटिँदैनन्।',
                    en: 'You can no longer read or write here. Other people’s messages stay.',
                  ))
                : null,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(copy(ne: 'रद्द', en: 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        );
    if(confirmed!=true){return;}
    try{await widget.api.requestJson('$_path/${action.toLowerCase()}',method:'POST');if(!mounted)return;
      if(action=='Leave'){Navigator.pop(context);}
      else{setState(()=>_blockedByMe=action=='Block');}}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  }
  String _eventCardRsvpLabel(BuildContext context, String rsvp) {
    return switch (rsvp) {
      'GOING' =>
        context.launchText(ne: 'तपाईंको जवाफ: जानेछु', en: 'Your reply: Going'),
      'MAYBE' =>
        context.launchText(ne: 'तपाईंको जवाफ: सायद', en: 'Your reply: Maybe'),
      'DECLINED' =>
        context.launchText(ne: 'तपाईंको जवाफ: जान सक्दिन', en: 'Your reply: Can’t go'),
      _ => context.launchText(ne: 'जवाफ बाँकी', en: 'Not replied yet'),
    };
  }

  Widget _buildEventCard(BuildContext context, Map<dynamic, dynamic> card) {
    if (card['available'] != true) {
      return Container(
        key: const ValueKey('chat-event-card-unavailable'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: context.colors.stone,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            AppIcon(AppGlyph.eventOff,
                size: 20, color: context.colors.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.launchText(
                  ne: 'कार्यक्रम उपलब्ध छैन',
                  en: 'Event unavailable',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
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

    return Material(
        key: eventId != null ? ValueKey('chat-event-card-$eventId') : null,
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: eventId == null || eventId.isEmpty
              ? null
              : () {
                  if (!mounted || widget.api.chatAccountId != widget.userId) {
                    return;
                  }
                  unawaited(_voice.stopAll());
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CalendarEventDetailScreen(
                      api: widget.api,
                      eventId: eventId,
                    ),
                  ));
                },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 44,
                      decoration: BoxDecoration(
                        color: context.colors.softPeach,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(20),
                          bottom: Radius.circular(12),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: AppIcon(
                        AppGlyph.event,
                        size: 20,
                        color: context.colors.accent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (eventId != null && eventId.isNotEmpty)
                      AppIcon(AppGlyph.next,
                          size: 20, color: context.colors.muted),
                  ],
                ),
                if (solarDate != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    context.bsText(solarDate),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (startsAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    friendlyEventDateTime(startsAt,
                        nepali: context.usesNepali,
                        includeYear: true,
                        dateOnly: card['isAllDay'] == true),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (yourTimeLine(startsAt,
                          nepali: context.usesNepali,
                          allDay: card['isAllDay'] == true)
                      case final mine?)
                    Text(mine, style: Theme.of(context).textTheme.bodySmall),
                ],
                if (solarDate == null && startsAt == null) ...[
                  const SizedBox(height: 4),
                  Text(
                    context.launchText(
                      ne: 'तिथिमा आधारित · मिति रूपान्तरण उपलब्ध छैन',
                      en: 'Tithi date',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (location != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '${context.launchText(ne: 'स्थान', en: 'Venue')}: $location',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (card['createdByUserId'] != null &&
                    card['createdByUserId'] == widget.userId &&
                    !const {'GOING', 'MAYBE', 'DECLINED'}.contains(myRsvp)) ...[
                  const SizedBox(height: 8),
                  SoftPill(
                    context.launchText(
                        ne: 'तपाईंको कार्यक्रम', en: 'Your event'),
                    background: context.colors.field,
                    foreground: context.colors.muted,
                  ),
                ] else if (myRsvp != null &&
                    !(card['createdByUserId'] != null &&
                        card['createdByUserId'] == widget.userId &&
                        myRsvp == 'INVITED')) ...[
                  const SizedBox(height: 8),
                  SoftPill(
                    _eventCardRsvpLabel(context, myRsvp),
                    background: context.colors.softPeach,
                    foreground: context.colors.accent,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
  }

  List<Widget> _buildMessages(BuildContext context) {
    final rows = _messages.whereType<Map>().toList();
    _photos.retain({for (final m in rows) if (m['isDeleted'] != true && m['isHidden'] != true && m['attachment'] is Map && isChatPhoto(m['attachment']['mimeType'])) m['id'] as String});
    final days = [for (final m in rows) chatDay(m)];
    final children = <Widget>[];
    final boundary = _initialLastReadSequence;
    var showedNewLine = false;
    DateTime? shownDay;
    for (var i = 0; i < rows.length; i++) {
      final day = days[i];
      final newDay = day != null && day != shownDay;
      if (newDay) {
        shownDay = day;
        children.add(ChatDaySeparator(day));
      }
      final seq = rows[i]['sequence'];
      if (!showedNewLine &&
          boundary != null &&
          rows[i]['senderUserId'] != widget.userId &&
          rows[i]['isDeleted'] != true &&
          seq is num &&
          seq > boundary) {
        showedNewLine = true;
        children.add(const ChatNewMessagesLine());
      }
      // A run is one person's messages in a row on one day.
      final sender = rows[i]['senderUserId'];
      final startsRun =
          i == 0 || newDay || rows[i - 1]['senderUserId'] != sender;
      final endsRun = i == rows.length - 1 ||
          rows[i + 1]['senderUserId'] != sender ||
          (days[i + 1] != null && days[i + 1] != shownDay);
      final showMeta = endsRun ||
          _metaLine(context, rows[i]) != _metaLine(context, rows[i + 1]);
      children.add(_buildMessageTile(context, rows[i],
          startsRun: startsRun, endsRun: endsRun, showMeta: showMeta));
    }
    return children;
  }

  Future<void> _removeMessage(String messageId) async {
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: Text(copy(ne: 'सन्देश हटाउने?', en: 'Remove this message?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(copy(ne: 'रद्द', en: 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    try {
      await widget.api.requestJson(
        '$_path/messages/$messageId',
        method: 'DELETE',
        boundAccountId: widget.userId,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error=friendlyError(e, nepali: context.usesNepali));
      }
    }
  }

  Future<void> _copyMessage(String content) async {
    final copied = context.launchText(ne: 'कपी गरियो', en: 'Copied');
    await Clipboard.setData(ClipboardData(text: content));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(copied)));
    }
  }

  /// Only what is allowed for this message today.
  List<ChatMessageAction> _messageActions(
      BuildContext context, Map<dynamic, dynamic> m) {
    if (m['isDeleted'] == true) {
      return const [];
    }
    final copy = context.launchText;
    final content = m['content'] is String ? m['content'] as String : '';
    final attachment = m['attachment'] is Map ? m['attachment'] as Map : null;
    final isVoice = attachment?['mimeType'] == voiceMimeType;
    return [
      ChatMessageAction(
        label: copy(ne: 'जवाफ दिनुहोस्', en: 'Reply'),
        icon: AppGlyph.reply,
        run: () => _startReply(m),
      ),
      if (content.isNotEmpty && !isVoice && !isVoicePlaceholder(content))
        ChatMessageAction(
          label: copy(ne: 'कपी गर्नुहोस्', en: 'Copy'),
          icon: AppGlyph.copy,
          run: () => _copyMessage(content),
        ),
      if (m['senderUserId'] == widget.userId)
        ChatMessageAction(
          label: copy(ne: 'सन्देश हटाउनुहोस्', en: 'Remove message'),
          icon: AppGlyph.bin,
          run: () => _removeMessage(m['id'] as String),
        )
      else
        ChatMessageAction(
          label: copy(ne: 'उजुरी', en: 'Report message'),
          icon: AppGlyph.flag,
          run: () => _report(m['id'] as String),
        ),
    ];
  }

  /// Time, and for own messages how far it got.
  String _metaLine(BuildContext context, Map<dynamic, dynamic> m) {
    final usesNepali = context.usesNepali;
    final wall = chatWallTime(m);
    final time =
        wall == null ? null : friendlyClock(wall, nepali: usesNepali);
    if (m['senderUserId'] != widget.userId) {
      return time ?? '';
    }
    bool reached(Object? ids) =>
        ids is List && ids.any((id) => id != widget.userId);
    final receipts = chatReceiptLabels(nepali: usesNepali);
    final receipt = reached(m['readByUserIds'])
        ? receipts['read']!
        : reached(m['deliveredToUserIds'])
            ? receipts['delivered']!
            : receipts['sent']!;
    return time == null ? receipt : '$time · $receipt';
  }

  Widget _buildBubbleContent(
      BuildContext context, Map<dynamic, dynamic> m) {
    final copy = context.launchText;
    if (m['isDeleted'] == true || m['isHidden'] == true) {
      return Text(
        copy(ne: 'सन्देश हटाइयो', en: 'Message removed'),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.colors.muted,
              fontStyle: FontStyle.italic,
            ),
      );
    }
    final content = m['content'] is String ? m['content'] as String : '';
    if(_isElderQuestionCard(m)){
      final q=m['question'] as Map;
      final qNe=q['textNepali'] is String?q['textNepali'] as String:'';
      final qEn=q['textEnglish'] is String&&(q['textEnglish'] as String).trim().isNotEmpty?q['textEnglish'] as String:qNe;
      final qText=content.trim().isNotEmpty?content.trim():copy(ne:qNe,en:qEn);
      return ElderQuestionChatCard(
        messageId:m['id'] as String,
        questionText:qText,
        answeredByMe:q['answeredByMe']==true,
        voiceAvailable:_voiceAllowed,
        onAnswerByVoice:()=>unawaited(_answerQuestionByVoice(m)),
        onWrite:()=>_answerQuestionByWrite(m),
      );
    }
    final attachment = m['attachment'] is Map ? m['attachment'] as Map : null;
    final isPhoto = isChatPhoto(attachment?['mimeType']);
    final isVoice = attachment?['mimeType'] == voiceMimeType && (NativeVoiceAudio.supported || widget.voiceAudio != null);
    final rawCard = m['eventCard'] is Map ? m['eventCard'] as Map : null;
    final rawReply = m['replyTo'] is Map ? m['replyTo'] as Map : null;
    // An event card is itself the bubble: no box around the box.
    final cardOnly = rawCard != null &&
        rawReply == null &&
        content.isEmpty &&
        attachment == null;
    if (cardOnly) return _buildEventCard(context, rawCard);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (rawReply != null) _buildReplyQuote(context, rawReply),
        if (!isPhoto && (content.isNotEmpty || rawCard == null) && !(isVoice && isVoicePlaceholder(content)))
          Text(
            content,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: context.colors.text,
                ),
          ),
        if (rawCard != null)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _buildEventCard(context, rawCard)),
        if (isVoice)
          VoiceBubble(
            voice: _voice,
            id: m['id'] as String,
            durationSeconds: attachment?['durationSeconds'] is int ? attachment!['durationSeconds'] as int : null,
            onToggle: () => _toggleVoice(m),
          )
        else if (isPhoto)
          ChatPhoto(key: ValueKey('chat-photo-${m['id']}'), photos: _photos,
            id: m['id'] as String,
            sender: memberName(m, 'senderName', nepali: context.usesNepali) ?? copy(ne: 'सदस्य', en: 'Member'),
            onLongPress: () => showChatMessageActions(context, _messageActions(context, m)),
            onOpen: (data) async {
              if (!_photos.current()) return;
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
                ChatPhotoViewer(bytes: data.bytes, onSave: () => _downloadAttachment(m),
                  api: widget.api, family: _draft.family,
                  changes: Listenable.merge([widget.api.sessionChanges, widget.api.familyPlaces, _photos]),
                  current: () => _photos.current() && _messages.any((row) => row['id'] == m['id'] && row['isDeleted'] != true && row['isHidden'] != true))));
              await MemoryImage(data.bytes).evict();
            }),
        if (isPhoto && !isPhotoPlaceholder(content)) Text(content),
        if (!isVoice && !isPhoto && m['attachment'] != null)
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: context.colors.accent,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(48, 48),
            ),
            onPressed: () => _downloadAttachment(m),
            icon: const AppIcon(AppGlyph.download, size: 18),
            label: Text(copy(ne: 'डाउनलोड', en: 'Download attachment')),
          ),
      ],
    );
  }

  String _replyPreview(BuildContext context, Map<dynamic, dynamic> reply) {
    final kind = reply['attachment'] is Map ? chatMessageKind(reply) : reply['kind']?.toString() ?? 'TEXT';
    final content = reply['content']?.toString();
    return chatQuotePreview(context,
      kind: kind == 'PHOTO' && !isPhotoPlaceholder(content ?? '') ? 'TEXT' : kind,
      content: content);
  }

  Widget _buildReplyQuote(BuildContext context, Map<dynamic, dynamic> reply) {
    final copy = context.launchText;
    final available = reply['available'] == true;
    if (!available) {
      return const ChatReplyQuoteCard(available: false);
    }
    final isOwn = reply['senderUserId'] == widget.userId;
    final who = isOwn
        ? copy(ne: 'तपाईं', en: 'You')
        : memberName(reply, 'senderName', nepali: context.usesNepali) ??
            copy(ne: 'सदस्य', en: 'Member');
    final preview = _replyPreview(context, reply);
    final targetId = reply['id']?.toString();
    final targetSeq = reply['sequence'] is num ? reply['sequence'] as num : null;
    return ChatReplyQuoteCard(
      available: true,
      senderLabel: who,
      previewText: preview,
      onTap: targetId == null || targetId.isEmpty
          ? null
          : () => unawaited(_jumpToMessage(targetId, targetSeq)),
    );
  }

  /// The bubble and its small time line. A long press opens the actions, which
  /// screen readers also get as custom actions.
  Widget _buildBubble(BuildContext context, Map<dynamic, dynamic> m,
      {required bool endsRun,
      required bool showMeta,
      required String? spokenName}) {
    final own = m['senderUserId'] == widget.userId;
    final actions = _messageActions(context, m);
    void openActions() {
      // Closing the sheet must not bring the keyboard up over the messages.
      FocusManager.instance.primaryFocus?.unfocus();
      HapticFeedback.mediumImpact();
      showChatMessageActions(context, actions);
    }

    const round = Radius.circular(20);
    const tail = Radius.circular(6);
    final meta = _metaLine(context, m);
    final highlighted = _highlightedMessageId == m['id'];
    final cardOnly = m['isDeleted'] != true &&
        (_isElderQuestionCard(m) ||
            (m['eventCard'] is Map &&
                m['replyTo'] is! Map &&
                m['attachment'] is! Map &&
                '${m['content'] ?? ''}'.isEmpty));
    final baseColor =
        own && !cardOnly ? context.colors.softPeach : context.colors.stone;
    final bubbleColor = highlighted
        ? Color.alphaBlend(
            context.colors.accent.withValues(alpha: 0.22),
            baseColor,
          )
        : baseColor;
    return Semantics(
      container: true,
      label: spokenName,
      onLongPress: actions.isEmpty ? null : openActions,
      customSemanticsActions: {
        for (final action in actions)
          CustomSemanticsAction(label: action.label): action.run,
      },
      child: ChatSwipeToReply(
        enabled: m['isDeleted'] != true,
        onReply: () => _startReply(m),
        child: Column(
          crossAxisAlignment:
              own ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              key: ValueKey('chat-message-${m['id']}'),
              excludeFromSemantics: true,
              onLongPress: actions.isEmpty ? null : openActions,
              child: AnimatedContainer(
                key: _keyFor(m['id'] as String),
                duration: const Duration(milliseconds: 200),
                padding: cardOnly
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: bubbleColor,
                  borderRadius: BorderRadius.only(
                    topLeft: round,
                    topRight: round,
                    bottomLeft: !own && endsRun ? tail : round,
                    bottomRight: own && endsRun ? tail : round,
                  ),
                ),
                child: _buildBubbleContent(context, m),
              ),
            ),
            if (showMeta && meta.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
                child: Text(meta, style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageTile(BuildContext context, Map<dynamic, dynamic> m,
      {required bool startsRun,
      required bool endsRun,
      required bool showMeta}) {
    final copy = context.launchText;
    final own = m['senderUserId'] == widget.userId;
    final group = widget.conversation['type'] != 'DIRECT';
    final who = own
        ? copy(ne: 'तपाईं', en: 'You')
        : memberName(m, 'senderName', nepali: context.usesNepali) ??
            copy(ne: 'सदस्य', en: 'Member');
    final showName = group && !own && startsRun;
    return Padding(
      padding: EdgeInsets.only(bottom: endsRun ? 12 : 3),
      child: Row(
        mainAxisAlignment:
            own ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (group && !own) ...[
            SizedBox(
              width: 34,
              child: endsRun
                  ? ExcludeSemantics(
                      child: MemberAvatar(
                          api: widget.api,
                          photo: m['senderPhoto'],
                          name: who,
                          size: 34))
                  : null,
            ),
            const SizedBox(width: 9),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.8,
              ),
              child: Column(
                crossAxisAlignment:
                    own ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showName)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 3),
                      child: Text(
                        who,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  // A screen reader hears who wrote it even without the name.
                  _buildBubble(context, m,
                      endsRun: endsRun,
                      showMeta: showMeta,
                      spokenName: showName ? null : who),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingTile(
    BuildContext context,
    QueuedChatMessage row,
    Map<String, String> outboxLabels,
  ) {
    if (!_photos.current()) return const SizedBox.shrink();
    final failed = row.state == 'failed';
    final behind = !failed && _pending
        .takeWhile((other) => other.id != row.id)
        .any((other) => other.state != 'failed' && other.attempts > 0);
    final status = row.failureStatus;
    final statusText = outboxLabels[failed
        ? switch (status) {
            400 || 409 || 413 => 'refused',
            403 || 404 => 'notAllowed',
            _ => status != null && status >= 500 ? 'server' : 'failed',
          }
        : behind
            ? 'behind'
            : row.attempts > 0
                ? 'waiting'
                : 'queued']!;
    return Padding(
      key: ValueKey('queued-${row.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.85,
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 8),
          decoration: BoxDecoration(
            color: failed ? context.colors.softPeach : context.colors.stone,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (row.replyToMessageId != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(AppGlyph.reply,
                          size: 14, color: context.colors.muted),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          context.launchText(ne: 'जवाफ', en: 'Replying'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: context.colors.muted),
                        ),
                      ),
                    ],
                  ),
                ),
              if (isChatPhoto(row.attachment?['mimeType']))
                ChatLocalPhoto(dataBase64: row.attachment!['dataBase64']!, width: 128, height: 96),
              if (!isChatPhoto(row.attachment?['mimeType']) || !isPhotoPlaceholder(row.content)) Text(
                row.attachment?['mimeType'] == voiceMimeType
                    ? '${context.launchText(ne: 'आवाज सन्देश', en: 'Voice message')} · ${voiceClock(context, int.parse(row.attachment!['durationSeconds']!))}'
                    : row.content,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.colors.text,
                    ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  AppIcon(
                    failed ? AppGlyph.warning : AppGlyph.clock,
                    size: 18,
                    color: failed ? context.colors.accent : context.colors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      statusText,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: failed ? context.colors.accent : context.colors.muted,
                            fontWeight:
                                failed ? FontWeight.w600 : FontWeight.w400,
                          ),
                    ),
                  ),
                  if (!failed) ...[
                    IconButton(
                      tooltip: outboxLabels['retry'],
                      constraints:
                          const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: () => _queuedAction(row, false),
                      icon: AppIcon(AppGlyph.refresh,
                          size: 20, color: context.colors.text),
                    ),
                    IconButton(
                      tooltip: outboxLabels['discard'],
                      constraints:
                          const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: () => _queuedAction(row, true),
                      icon: AppIcon(AppGlyph.close,
                          size: 20, color: context.colors.muted),
                    ),
                  ],
                ],
              ),
              if (failed)
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton(
                      key: ValueKey('queued-retry-${row.id}'),
                      style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
                      onPressed: () => _queuedAction(row, false),
                      child: Text(outboxLabels['again']!),
                    ),
                    TextButton(
                      key: ValueKey('queued-remove-${row.id}'),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: () => _queuedAction(row, true),
                      child: Text(outboxLabels['removeShort']!),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// In place of the box, for the one who blocked.
  Widget _blockedLine(BuildContext context) {
    final copy = context.launchText;
    final name = memberName(widget.conversation, 'partnerName',
        nepali: context.usesNepali);
    return SafeArea(
      top: false,
      child: Padding(
        key: const Key('chat-blocked-line'),
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            name == null
                ? copy(
                    ne: 'तपाईंले यो व्यक्तिलाई रोक्नुभएको छ।',
                    en: 'You blocked this person.')
                : copy(
                    ne: 'तपाईंले $name लाई रोक्नुभएको छ।',
                    en: 'You blocked $name.'),
            textAlign: TextAlign.center,
          ),
          TextButton(style: context.redWords, 
            key: const Key('chat-unblock'),
            onPressed: () => _action('Unblock'),
            child: Text(copy(ne: 'फेरि खोल्नुहोस्', en: 'Unblock')),
          ),
        ]),
      ),
    );
  }

  Widget _buildComposer(BuildContext context) {
    if (_blockedByMe) return _blockedLine(context);
    final copy = context.launchText;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.background,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 14, 12),
          child: _voice.recorder != RecorderState.idle
              ? VoiceRecorderBar(voice: _voice, sending: _sending, onSend: _sendVoice)
              : Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: copy(ne: 'संलग्न फाइल', en: 'Attach file'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: _sending ? null : _pickAttachment,
                icon: AppIcon(AppGlyph.clip, color: context.colors.text),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: _composerFocus,
                  maxLength: 4000,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: copy(ne: 'सन्देश लेख्नुहोस्', en: 'Write a message'),
                    // Large words on a small phone take a second line, not "…".
                    hintMaxLines: MediaQuery.textScalerOf(context).scale(16) > 24 ? 3 : 1,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal:
                          MediaQuery.textScalerOf(context).scale(16) > 24 ? 12 : 20,
                      vertical: 13,
                    ),
                  ),
                  onChanged: (_) {
                    final now = DateTime.now().millisecondsSinceEpoch;
                    if (_live && now - _lastTyping > 1500) {
                      _lastTyping = now;
                      _connection?.send({'type': 'typing'});
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              // Typing redraws this button only, never the messages.
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _text,
                builder: (context, typed, _) {
                  final empty = typed.text.trim().isEmpty;
                  final canSend =
                      !_sending && (!empty || _attachment != null);
                  if (_voiceAllowed && !_sending && empty && _attachment == null) {
                    return IconButton(
                      key: const Key('voice-record'),
                      tooltip: copy(ne: 'आवाज सन्देश रेकर्ड गर्नुहोस्', en: 'Record voice message'),
                      onPressed: _record,
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.sindoor,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(50, 50),
                      ),
                      icon: const AppIcon(AppGlyph.mic, size: 24),
                    );
                  }
                  return IconButton(
                    tooltip: copy(ne: 'सन्देश पठाउनुहोस्', en: 'Send message'),
                    onPressed: canSend ? _send : null,
                    style: IconButton.styleFrom(
                      backgroundColor: canSend ? AppTheme.sindoor : context.colors.field,
                      disabledBackgroundColor: context.colors.field,
                      foregroundColor: Colors.white,
                      disabledForegroundColor: context.colors.muted,
                      minimumSize: const Size(50, 50),
                    ),
                    icon: const AppIcon(AppGlyph.send, size: 22),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildConversationAppBar(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final groupLabels = chatGroupLabels(nepali: usesNepali);
    final memberCount = widget.conversation['memberCount'];
    final subtitleText = memberCount is num
        ? copy(ne: '${context.bsNumber(memberCount.toInt())} जना', en: '${memberCount.toInt()} people')
        : null;
    final canPop = Navigator.maybeOf(context)?.canPop() == true;
    final direct = widget.conversation['type'] == 'DIRECT';
    final title = _conversationTitle(widget.conversation, usesNepali);
    return AppBar(
      titleSpacing: canPop ? 4 : 20,
      // Two lines of large text need more room than the usual bar.
      toolbarHeight: MediaQuery.textScalerOf(context)
          .scale(kToolbarHeight)
          .clamp(kToolbarHeight, 92),
      title: Row(children: [
        if (direct) ...[
          ExcludeSemantics(
            child: MemberAvatar(
                api: widget.api,
                photo: widget.conversation['partnerPhoto'],
                name: title,
                size: 38),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_isMuted) ...[
                const SizedBox(width: 6),
                Semantics(
                  label: copy(ne: 'म्युट गरिएको', en: 'Muted'),
                  child: AppIcon(
                    AppGlyph.bellOff,
                    size: 18,
                    color: context.colors.muted,
                  ),
                ),
              ],
            ],
          ),
          if (subtitleText != null) Text(
            subtitleText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      )),
      ]),
      actions: [
        if (_callsEnabled) ...[
          IconButton(
            tooltip:
                copy(ne: 'भ्वाइस कल सुरु गर्नुहोस्', en: 'Start voice call'),
            onPressed: _callBusy ? null : () => _refreshCall('START', 'VOICE'),
            icon: AppIcon(AppGlyph.phone, color: context.colors.text),
          ),
          IconButton(
            tooltip:
                copy(ne: 'भिडियो कल सुरु गर्नुहोस्', en: 'Start video call'),
            onPressed: _callBusy ? null : () => _refreshCall('START', 'VIDEO'),
            icon: AppIcon(AppGlyph.video, color: context.colors.text),
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: PopupMenuButton<String>(
            tooltip: copy(ne: 'कुराकानी विकल्पहरू', en: 'Conversation options'),
            onSelected: _action,
            icon: const AppIcon(AppGlyph.more),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'Search',
                child: Text(copy(
                  ne: 'सन्देश खोज्नुहोस्',
                  en: 'Search messages',
                )),
              ),
              PopupMenuItem(
                value: 'Mute',
                child: Text(_isMuted
                    ? copy(
                        ne: 'सूचना फेरि खोल्नुहोस्',
                        en: 'Turn notifications back on',
                      )
                    : copy(
                        ne: 'म्युट गर्नुहोस्',
                        en: 'Mute notifications',
                      )),
              ),
              if (widget.conversation['type'] != 'DIRECT')
                PopupMenuItem(
                  value: 'Info',
                  child: Text(groupLabels['info']!),
                ),
              PopupMenuItem(
                value: 'Leave',
                child: Text(copy(
                  ne: 'कुराकानी छोड्नुहोस्',
                  en: 'Leave conversation',
                )),
              ),
              if (widget.conversation['type'] == 'DIRECT')
                PopupMenuItem(
                  value: _blockedByMe
                      ? 'Unblock'
                      : 'Block',
                  child: Text(_blockedByMe
                      ? copy(
                          ne: 'सन्देश फेरि खोल्नुहोस्', en: 'Unblock messages')
                      : copy(ne: 'सन्देश रोक्नुहोस्', en: 'Block messages')),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final outboxLabels = chatOutboxLabels(nepali: context.usesNepali);
    return Scaffold(
      appBar: _buildConversationAppBar(context),
      body: Column(
        children: [
          if (_callsEnabled) _callStatus(context),
          if (!_live && _error != _accessEnded)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                child: Text(
                  copy(ne: 'जोडिँदैछ…', en: 'Connecting…'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          if (_staleAt != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: StaleNotice(
                retryKey: 'chat-messages-${widget.conversation['id']}',
                savedAt: _staleAt!,
                onRetry: _connect,
              ),
            ),
          if (_error != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.colors.softPeach,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  AppIcon(AppGlyph.warning,
                      size: 18, color: context.colors.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorText(context, _error!),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: context.colors.text),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                NotificationListener<ScrollMetricsNotification>(
                  onNotification: _keepAtNewest,
                  child: ListView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  children: [
                    if (_messages.length >= 100 && _canLoadOlder)
                      Center(
                        child: TextButton(style: context.redWords, 
                          key: const ValueKey('chat-older'),
                          onPressed: _loadingOlder ? null : _older,
                          child: Text(copy(
                            ne: 'पुराना सन्देश लोड गर्नुहोस्',
                            en: 'Load earlier messages',
                          )),
                        ),
                      ),
                    ..._buildMessages(context),
                  ],
                )),
                if (_hasFirstSnapshot && _messages.isEmpty && _pending.isEmpty)
                  Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        copy(
                          ne: 'अहिलेसम्म कुनै सन्देश छैन। पहिलो नमस्ते भन्नुहोस्।',
                          en: 'No messages yet. Say namaste.',
                        ),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
                if (!_isAtBottom)
                  Positioned(
                    right: 14,
                    bottom: 12,
                    child: ChatJumpToNewestButton(
                      count: _newWhileScrolledUp,
                      onPressed: _scrollToBottom,
                    ),
                  ),
              ],
            ),
          ),
          if (_pending.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: _attachment == null ? 180 : 120),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final row in _pending)
                    _buildPendingTile(context, row, outboxLabels),
                ],
              ),
            ),
          if (widget.storyQuestion != null && !_storyOffered)
            Container(
              key: const Key('composer-story-question'),
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: context.colors.marigoldSoft,
                borderRadius: BorderRadius.circular(16),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 96),
                child: SingleChildScrollView(
                  child: Text(
                    '“${widget.storyQuestion}”',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: context.colors.marigoldInk),
                  ),
                ),
              ),
            ),
          if (_pendingQuestionId != null)
            Container(
              key: const Key('composer-linked-question'),
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: context.colors.marigoldSoft,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(AppGlyph.chat,
                          size: 16, color: context.colors.marigoldInk),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          copy(ne: 'पारिवारिक प्रश्न', en: 'Family question'),
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: context.colors.marigoldInk,
                                    fontWeight: FontWeight.w600,
                                  ),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _pendingQuestionId = null);
                      _draft.changed();
                    },
                    child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
                  ),
                ],
              ),
            ),
          if (_attachment != null && _photos.current())
            Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: context.colors.stone,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  if (isChatPhoto(_attachment?['mimeType']))
                    ChatLocalPhoto(dataBase64: _attachment!['dataBase64']!, width: 72, height: 72)
                  else AppIcon(AppGlyph.clip, size: 18, color: context.colors.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: isChatPhoto(_attachment?['mimeType'])
                        ? const SizedBox.shrink()
                        : Text(
                            _attachment?['fileName'] ??
                                copy(ne: 'फाइल छानियो', en: 'Attachment selected'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                  ),
                  // The same cross as on the answered message below.
                  IconButton(
                    key: const ValueKey('chat-attachment-clear'),
                    tooltip: copy(ne: 'हटाउनुहोस्', en: 'Clear attachment'),
                    onPressed: () => setState(() => _attachment = null),
                    icon: const AppIcon(AppGlyph.close, size: 20),
                  ),
                ],
              ),
            ),
          if (_typing)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  copy(
                    ne: 'कोही लेख्दै हुनुहुन्छ…',
                    en: 'Someone is typing…',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          if (_replyTo != null)
            ChatReplyComposerBar(
              senderLabel: _replyTo!['senderUserId'] == widget.userId
                  ? copy(ne: 'तपाईं', en: 'You')
                  : memberName(_replyTo!, 'senderName',
                          nepali: context.usesNepali) ??
                      copy(ne: 'सदस्य', en: 'Member'),
              previewText: _replyPreview(context, {..._replyTo!, 'kind': chatMessageKind(_replyTo!)}),
              onCancel: () {
                setState(() => _replyTo = null);
                _draft.changed();
              },
            ),
          _buildComposer(context),
        ],
      ),
    );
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
    return AppDialog(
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
