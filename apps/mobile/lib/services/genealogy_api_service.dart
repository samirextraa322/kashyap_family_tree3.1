import 'review_features.dart';
import 'family_places.dart';
import 'family_local_store.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/person.dart';
import '../models/tree_node.dart';
import 'session_store.dart';
import 'chat_connection.dart';
import 'chat_outbox.dart';
import 'voice_audio.dart';
import 'api_endpoint_config.dart';
import 'article_writing.dart';
import 'unsent_words.dart';
import 'family_sending.dart';
import 'event_rsvp_outbox.dart';
import 'last_seen.dart';
import 'photo_disk_cache.dart';
import 'join_invitation.dart';
import 'json_decode.dart';
import 'sign_in_draft.dart';
import 'qr_join.dart';
import 'temp_sweep.dart';
import 'server_wait.dart';
import 'page_memory.dart';

class ApiRequestException implements Exception {
  const ApiRequestException(this.statusCode, this.message,
      {this.errorCode,
      this.reason,
      this.rowKey,
      this.after,
      this.retryAfterSeconds});

  final int statusCode;
  final String message;
  final String? errorCode;

  /// Optional structured refusal reason (e.g. `NO_OTHER_CONFIRMING_ACCOUNT`).
  final String? reason;

  /// The row of a family sending that was refused.
  final String? rowKey;

  /// ISO time from when a refused action (such as a reminder) may be tried again.
  final String? after;

  /// Parsed Retry-After header (seconds), when present on 429 responses.
  final int? retryAfterSeconds;

  @override
  String toString() => 'Exception: $message';
}

class GenealogyApiService {
  final String baseUrl;
  String? _authToken;
  String? _refreshToken;
  /// Chosen and saved before asking for a renewal, so a lost reply can be asked for again.
  String? _nextRefreshToken;
  final http.Client _client;
  final SessionStore _sessionStore;
  final ChatOutboxStore _chatOutboxStore;
  final LastSeenStore _lastSeenStore;
  final PhotoDiskStore _photoDiskStore;
  final EventRsvpOutboxStore _eventRsvpOutboxStore;
  final ArticleDraftStore _articleDraftStore;
  final FamilyDraftStore _familyDraftStore;
  final UnsentWordsStore _unsentWordsStore;
  late final FamilyPlaces familyPlaces = FamilyPlaces(
      store: _familyPlacesStore, server: baseUrl)
        ..addListener(_familyChanged);
  final FamilyPlacesStore _familyPlacesStore;
  final _phoneData = <String, _FamilyPhoneData>{};
  final Object _familyZone = Object();
  final Set<String> _personalChats = {};
  final _responseChecks = Expando<void Function()>();
  late final _lastSeenPartitions = FamilyLocalStore(
      read: _lastSeenStore.read,
      write: _lastSeenStore.write,
      clear: _lastSeenStore.clear);
  late final _rsvpPartitions = FamilyLocalStore(
      read: _eventRsvpOutboxStore.read,
      write: _eventRsvpOutboxStore.write,
      clear: _eventRsvpOutboxStore.clear);
  late final _articlePartitions = FamilyLocalStore(
      read: _articleDraftStore.read,
      write: _articleDraftStore.write,
      clear: _articleDraftStore.clear);
  late final _draftPartitions = FamilyLocalStore(
      read: _familyDraftStore.read,
      write: _familyDraftStore.write,
      clear: _familyDraftStore.clear);
  late final _wordsPartitions = FamilyLocalStore(
      read: _unsentWordsStore.read,
      write: _unsentWordsStore.write,
      clear: _unsentWordsStore.clear);
  late final _chatPartitions = FamilyLocalStore(
      read: _chatOutboxStore.read,
      write: _chatOutboxStore.write,
      clear: _chatOutboxStore.clear);
  List<FamilyLocalStore> get _partitions => [
        _lastSeenPartitions,
        _rsvpPartitions,
        _articlePartitions,
        _draftPartitions,
        _wordsPartitions,
        _chatPartitions
      ];

  String? get _requestFamily {
    final binding = Zone.current[_familyZone] as _FamilyBinding?;
    return binding == null ? familyPlaces.chosenFamilyId : binding.familyId;
  }

  _FamilyPhoneData get _phone {
    final binding = Zone.current[_familyZone] as _FamilyBinding?;
    if (binding != null &&
        (binding.account != chatAccountId ||
            binding.generation != _sessionGeneration)) {
      throw StateError('Family operation session changed');
    }
    final family = _requestFamily;
    final slot = familyPlaces.slot(family);
    return _phoneData.putIfAbsent(
        '$_sessionGeneration|$chatAccountId|$slot|${familyPlaces.revisionOf(family)}',
        () => _FamilyPhoneData(this, chatAccountId, family, slot));
  }

  LastSeenCache get lastSeen => _phone.lastSeen;
  PhotoDiskCache get photoDiskCache => _phone.photos;
  EventRsvpOutbox get eventRsvpOutbox => _phone.rsvps;
  ArticleDrafts get articleDrafts => _phone.articles;
  FamilyDraft get familyDraft => _phone.draft;
  UnsentWords get unsentWords => _phone.words;

  /// Capture this before an async operation (pagination, uploads or draft sends).
  /// Every nested request and local-store lookup keeps that source family.
  Future<T> withFamily<T>(
      String familyId, Future<T> Function() work) {
    final account = chatAccountId;
    if (!familyPlaces.contains(familyId) || familyPlaces.ended(familyId)) {
      throw StateError('Family place unavailable');
    }
    return runZoned(() async {
      final result = await work();
      if (chatAccountId != account || familyPlaces.ended(familyId)) {
        throw StateError('Family place changed');
      }
      return result;
    }, zoneValues: {
      _familyZone: _FamilyBinding(familyId, account: chatAccountId, generation: _sessionGeneration)
    });
  }

  /// Retain this with a page, draft, cursor or pending upload before awaiting.
  FamilyOperation captureFamily() => FamilyOperation._(
      this, _requestFamily, chatAccountId, _sessionGeneration);

  /// Retain a scope for one known family without changing the selected family.
  FamilyOperation captureFamilyFor(String familyId) {
    if (!familyPlaces.contains(familyId) || familyPlaces.ended(familyId)) {
      throw StateError('Family place unavailable');
    }
    return FamilyOperation._(
        this, familyId, chatAccountId, _sessionGeneration);
  }
  /// Account operations such as personal direct chat have no selected family.
  Future<T> withAccount<T>(Future<T> Function() work) =>
      runZoned(work, zoneValues: {
        _familyZone: _FamilyBinding(null,
            accountWide: true,
            account: chatAccountId,
            generation: _sessionGeneration)
      });

  void _familyChanged() {
    if (_disposed) return;
    pageMemory.forget();
    _asking.clear();
    for (final data in _phoneData.values) {
      if (data.familyId != null && (familyPlaces.ended(data.familyId!) || familyPlaces.invalidatedFamilyIds.contains(data.familyId))) {
        data.chat.stop();
        data.rsvps.stop();
      }
    }
    for (final family in {...familyPlaces.endedFamilyIds, ...familyPlaces.invalidatedFamilyIds}) {
      final slot = familyPlaces.slot(family);
      unawaited(FamilyPhotoStore(_photoDiskStore,
    slot,
    () => false).clear() );
      for (final store in _partitions) {
        unawaited(store.remove(slot));
      }
    }var removedIntent = false;
    bool endedIntent(Map<String,
    dynamic>? pending) =>
        pending != null &&
        _intentFamily(pending) != null &&
        (familyPlaces.ended(_intentFamily(pending)!) || familyPlaces.invalidatedFamilyIds.contains(_intentFamily(pending)));
      if (endedIntent(_pendingCalendarCreate)) {
      _pendingCalendarCreate = null;
      removedIntent = true;
    }
    if (endedIntent(_pendingProfileClaim)) {
      _pendingProfileClaim = null;
      removedIntent = true;
    }
    if (endedIntent(_pendingDispute)) {
      _pendingDispute = null;
      removedIntent = true;
    }
    if (removedIntent && _authToken != null && _refreshToken != null) {
      unawaited(
          _persistCalendarCreate(_sessionGeneration).catchError((Object _) {}));
    }_localDataCleared.value++;
  }

  /// The invitation link this phone was opened with.
  final JoinInvitation joinInvitation;
  /// Where signing in was left.
  final SignInDraftStore signInDraft;
  Future<bool>? _refreshing;
  int _sessionGeneration = 0;
  final ValueNotifier<int> _sessionChanges = ValueNotifier<int>(0);
  final ValueNotifier<int> _localDataCleared = ValueNotifier<int>(0);
  bool _disposed = false;
  bool _pushRemovalPending = false;
  Map<String,dynamic>? _pendingCalendarCreate;
  bool _calendarCreateBusy = false;
  Map<String, dynamic>? _pendingProfileClaim;
  bool _profileClaimBusy = false;
  Map<String,dynamic>? _pendingDispute;
  bool _disputeBusy = false;
  Future<void> _sessionStorageWork = Future<void>.value();
  void Function()? onSessionExpired;
  /// Why the server ended the last sign-in; null when the person left themselves.
  String? get sessionEndReason => _sessionEndReason;
  String? _sessionEndReason;

  /// The e-mail this session was signed in with, kept beside its tokens.
  String? _signInEmail;
  void Function()? onMfaRequired;
  void Function()? onAccountDeleted;

  GenealogyApiService({
    this.baseUrl = mobileApiBaseUrl,
    http.Client? client,
    SessionStore? sessionStore,
    ChatOutboxStore? chatOutboxStore,
    LastSeenStore? lastSeenStore,
    PhotoDiskStore? photoDiskStore,
    EventRsvpOutboxStore? eventRsvpOutboxStore,
    ArticleDraftStore? articleDraftStore,
    JoinInvitationStore? joinInvitationStore,
    SignInDraftStore? signInDraftStore,
    FamilyDraftStore? familyDraftStore,
    UnsentWordsStore? unsentWordsStore,
  FamilyPlacesStore? familyPlacesStore,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
        _familyPlacesStore = familyPlacesStore ??
            (client == null
                ? SecureFamilyPlacesStore()
                : MemoryFamilyPlacesStore()),
        _unsentWordsStore = unsentWordsStore ??
           (client == null ? SecureUnsentWordsStore() : MemoryUnsentWordsStore()),
       _familyDraftStore = familyDraftStore ??
           (client == null ? SecureFamilyDraftStore() : MemoryFamilyDraftStore()),
       signInDraft = signInDraftStore ??
           (client == null ? SecureSignInDraftStore() : MemorySignInDraftStore()),
       joinInvitation = JoinInvitation(joinInvitationStore ??
           (client == null ? SecureJoinInvitationStore() : MemoryJoinInvitationStore())),
       _lastSeenStore = lastSeenStore ??
           (client == null ? SecureLastSeenStore() : MemoryLastSeenStore()),
       _photoDiskStore = photoDiskStore ??
           (client == null ? FilePhotoDiskStore() : MemoryPhotoDiskStore()),
       _eventRsvpOutboxStore = eventRsvpOutboxStore ??
           (client == null
               ? SecureEventRsvpOutboxStore()
               : MemoryEventRsvpOutboxStore()),
       _articleDraftStore = articleDraftStore ??
           (client == null ? SecureArticleDraftStore() : MemoryArticleDraftStore()),
       _client = client ?? http.Client(),
       _sessionStore = sessionStore ?? SecureSessionStore(),
       _chatOutboxStore = chatOutboxStore ?? SecureChatOutboxStore() {
    if (!isUsableApiEndpoint(baseUrl)) {
      throw const FormatException('Mobile API endpoint unavailable');
    }
    // Read messages: a count asked for before now is already old.
    chatReads.addListener(_asking.clear);
  }

  final DateTime Function() _now;
  late final PageMemory pageMemory = PageMemory(now: _now);

  /// Questions on their way to the server, by everything that shapes the
  /// answer. A second one asked at the same moment shares the first.
  final _asking = <String, Future<http.Response>>{};
  static const _sameMoment = Duration(milliseconds: 500);

  /// Requests that change nothing Home, Events, News or the elder card show:
  /// this phone's registration for alerts, marks on the notices list, and
  /// looking up who an invitation would reach. The app sends some by itself.
  /// Anything not named here counts as a change.
  static final _changesNoPage = <(String, RegExp)>[
    ('PUT', RegExp(r'^/notifications/push-registration$')),
    ('DELETE', RegExp(r'^/notifications/push-registration$')),
    ('POST', RegExp(r'^/notifications/[^/]+/(read|unread)$')),
    ('POST', RegExp(r'^/notifications/read-all$')),
    ('POST', RegExp(r'^/calendar/events/preview$')),
  ];

  bool _leavesPages(String method, Uri uri) {
    final base = Uri.parse(baseUrl).path;
    if (!uri.path.startsWith(base)) return false;
    final path = uri.path.substring(base.length);
    return _changesNoPage
        .any((known) => known.$1 == method && known.$2.hasMatch(path));
  }

  /// A push or a live chat message has arrived: an answer asked for before it
  /// may not tell of it, so the next question is sent anew. After a push the
  /// pages also forget what they showed.
  void newsArrived({bool push = false}) {
    _asking.clear();
    if (push) pageMemory.changed();
  }
  final serverWait = ServerWait();
  DateTime? _lastAnswer;
  Duration get _patience {
    final last = _lastAnswer;
    return last == null || _now().difference(last) > const Duration(minutes: 10)
        ? const Duration(seconds: 80)
        : const Duration(seconds: 20);
  }

  /// Starts a sleeping server while the first page opens. Sends nothing about
  /// the person, and a failure changes nothing.
  static Future<void> wakeServer() async {
    try {
      await http.get(Uri.parse('$mobileApiBaseUrl/health')).timeout(const Duration(seconds: 80));
    } catch (_) {
      // The next real request reports the problem.
    }
  }

  int _advanceSessionGeneration() {
    _pendingCalendarCreate = null;
    _personalChats.clear();
    _pendingProfileClaim = null;
    _pendingDispute = null;
    _clearCapabilities();
    pageMemory.forget();
    _asking.clear();
    final generation = ++_sessionGeneration;
    if (!_disposed) { _sessionChanges.value = generation; }
    return generation;
  }

  void setAuthToken(String? token) {
    _advanceSessionGeneration();
    for (final data in _phoneData.values) {
      data.chat.stop();
    data.rsvps.stop();
    }
    _authToken = token;
    familyPlaces.accountChanged(chatAccountId);
    _refreshToken = null;
    _nextRefreshToken = null;
    _pushRemovalPending = false;
  }

  String? get authToken => _authToken;

  /// Someone is signed in on this phone, even while the server cannot be reached.
  bool get hasSession => _authToken != null && _refreshToken != null;
  int get pushSessionGeneration => _sessionGeneration;
  Listenable get sessionChanges => _sessionChanges;

  /// Fires whenever cached family data (including in-memory photo caches) must
  /// be dropped without signing out (e.g. half-approved access ended).
  Listenable get localDataCleared => _localDataCleared;

  /// Goes up when the server has noted that this member read chat messages.
  final ValueNotifier<int> chatReads = ValueNotifier<int>(0);
  bool get pushRemovalPending => _pushRemovalPending;

  Map<String, dynamic> _storedSession(String access, String refresh, {required bool removalPending, bool includeCalendar = true, bool includeProfileClaim = true, bool includeDispute = true}) => {
    'accessToken': access, 'refreshToken': refresh,
    if (_nextRefreshToken != null && refresh == _refreshToken) 'nextRefreshToken': _nextRefreshToken,
    if (removalPending) 'pushRemovalPending': true,
    if (_signInEmail != null) 'signInEmail': _signInEmail,
    if (includeCalendar && _pendingCalendarCreate != null) 'pendingCalendarCreate': _pendingCalendarCreate,
    if (includeProfileClaim && _pendingProfileClaim != null) 'pendingProfileClaim': _pendingProfileClaim,
    if (includeDispute && _pendingDispute != null) 'pendingDispute': _pendingDispute,
  };

  /// So that an admin signed out by the hour finds the address filled in.
  Future<void> rememberSignInEmail(String email) {
    final generation = _sessionGeneration;
    return _serializeSessionStorage(() async {
      if (generation != _sessionGeneration || _authToken == null || _refreshToken == null) return;
      _signInEmail = email;
      await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!, removalPending: _pushRemovalPending)));
    });
  }

  /// The flag shares the secure credential record and its serialized writes.
  /// Rotation retains it; accepting a replacement native session clears it.
  Future<void> rememberPushRemoval(int generation) {
    if (generation != _sessionGeneration || _authToken == null) {
      throw StateError('Push session changed');
    }
    _pushRemovalPending = true; // Stop reconciliation even if storage fails.
    return _persistPushRemoval(true, generation);
  }

  Future<void> confirmPushRemoval(int generation) => _persistPushRemoval(false, generation);

  Future<void> _persistPushRemoval(bool pending, int generation) => _serializeSessionStorage(() async {
    if (generation != _sessionGeneration || _authToken == null) {
      throw StateError('Push session changed');
    }
    // Injected bearer-only sessions have no restorable credential record.
    // Do not overwrite secure storage with a non-restorable token pair.
    if (_refreshToken != null) {
      try {
        await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!, removalPending: pending)));
      } catch (_) { throw StateError('Push preference storage unavailable'); }
    }
    if (generation != _sessionGeneration || _authToken == null) {
      throw StateError('Push session changed');
    }
    _pushRemovalPending = pending; // Clearing requires a confirmed durable write.
  });

  // This subject scopes encrypted local intent, not server authorization. Every
  // send still authenticates and checks current permissions in the API.
  String? get chatAccountId {
    try {
      final parts=_authToken?.split('.');
      if(parts==null||parts.length!=3){return null;}
      final value=json.decode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      return value is Map&&value['sub'] is String?value['sub'] as String:null;
    } catch(_){return null;}
  }
  ChatOutbox get chatOutbox => _phone.chat;

  ChatOutbox _makeChatOutbox(ChatOutboxStore store, String?Function() owner,
          String?Function() family) =>
      ChatOutbox(store:store,server:Uri.parse(baseUrl).toString(),
    currentOwner:owner,send:(message,owner) => _inSourceFamily(family(), () async {
      if(message.attachment?['mimeType']==voiceMimeType){return _sendVoice(message,owner);}
      final response=await _send('POST',Uri.parse('$baseUrl/chat/conversations/${message.conversationId}/${message.attachment == null ? 'messages' : 'attachments'}'),
        boundAccountId:owner,body:json.encode({'content':message.content,'clientMessageId':message.id,
          if(message.replyToMessageId!=null)'replyToMessageId':message.replyToMessageId,
          if(message.questionId!=null)'questionId':message.questionId,
          ...?message.attachment}));
      if(response.statusCode<200||response.statusCode>=300){throw ChatSendFailure(response.statusCode);}
      final value=json.decode(response.body);
      if(value is! Map||value['id'] is! String){throw const FormatException('Invalid committed message response');}
    }));

  T _inSourceFamilySync<T>(String? family, T Function() work) =>
      runZoned(work, zoneValues: {
        _familyZone: _FamilyBinding(family,
            account: chatAccountId, generation: _sessionGeneration)
      });

  Future<T> _inSourceFamily<T>(String? family, Future<T> Function() work) =>
      runZoned(work, zoneValues: {
        _familyZone: _FamilyBinding(family,
            account: chatAccountId, generation: _sessionGeneration)
      });

  /// Voice messages use the signed upload intent (ADR-0011): ask, upload the
  /// bytes, then attach. A retry uploads again; the server matches the same file
  /// to the same message, so nothing is sent twice.
  Future<void> _sendVoice(QueuedChatMessage message, String owner) async {
    final attachment = message.attachment!;
    final bytes = base64Decode(attachment['dataBase64']!);
    final conversation = '$baseUrl/chat/conversations/${message.conversationId}';
    Map accepted(http.Response response) {
      if (response.statusCode < 200 || response.statusCode >= 300) { throw ChatSendFailure(response.statusCode); }
      final value = json.decode(response.body);
      if (value is! Map) { throw const FormatException('Invalid upload response'); }
      return value;
    }
    final intent = accepted(await _send('POST', Uri.parse('$conversation/attachment-intents'), boundAccountId: owner,
      body: json.encode({'mimeType': voiceMimeType, 'byteSize': bytes.length, 'durationSeconds': int.parse(attachment['durationSeconds']!)})));
    final id = intent['intentId'], target = intent['upload'] is Map ? intent['upload']['url'] : null;
    if (id is! String || target is! String || !target.startsWith('/') || target.startsWith('//') || target.contains(r'\')) {
      throw const FormatException('Invalid upload response');
    }
    accepted(await _send('PUT', Uri.parse(baseUrl).resolve(target),
        boundAccountId: owner,
        bytes: bytes,
        headers: {'Content-Type': voiceMimeType}));
    final sent =
        accepted(await _send('POST', Uri.parse('$conversation/attachments'),
            boundAccountId: owner,
            body: json.encode({
              'content': message.content,
              'clientMessageId': message.id,
              'intentId': id,
              if (message.replyToMessageId != null)
                'replyToMessageId': message.replyToMessageId,
              if (message.questionId != null) 'questionId': message.questionId
            })));
    if (sent['id'] is! String) {
      throw const FormatException('Invalid committed message response');
    }
  }

  Future<void> _acceptSession(Map<String, dynamic> data,
      {bool replacement = false}) async {
    final generation = _sessionGeneration;
    final access = data['accessToken'];
    final refresh = data['refreshToken'];
    if (access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty) {
      throw const FormatException('Invalid native authentication response');
    }
    await _serializeSessionStorage(() async {
      if (generation != _sessionGeneration) {
        throw StateError('Session changed before storage');
      }
      // A new sign-in may be another person's.
      if (replacement) _signInEmail = null;
      await _sessionStore.write(json.encode(_storedSession(access, refresh,
        removalPending: !replacement && _pushRemovalPending, includeCalendar: !replacement, includeProfileClaim: !replacement, includeDispute: !replacement)));
      if (generation != _sessionGeneration) { throw StateError('Session changed during storage'); }
      // Requests may have begun with the prior access token while sign-in was
      // pending. Activation is a second boundary, separate from token rotation.
      if (replacement) {
        await lastSeen.clear();
        await photoDiskCache.clear();
        await eventRsvpOutbox.clear();
        if (generation != _sessionGeneration) { throw StateError('Session changed during storage'); }
        _advanceSessionGeneration(); _pushRemovalPending = false;
      }
      _authToken = access;
      familyPlaces.accountChanged(chatAccountId);
      _refreshToken = refresh;
      _nextRefreshToken = null;
      // Reading them removes the ones another account left here.
      if (replacement) { unawaited(articleDrafts.get(null)); unawaited(familyDraft.read()); unawaited(unsentWords.read('post')); }
    });
  }

  Future<void> _serializeSessionStorage(Future<void> Function() work) {
    final pending = _sessionStorageWork.then((_) => work());
    // Keep the queue usable after a failed write; the caller still sees failure.
    _sessionStorageWork = pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return pending;
  }

  Future<bool> restoreSession() async {
    final generation = _advanceSessionGeneration();
    await _sessionStorageWork;
    final saved = await _sessionStore.read();
    if (generation != _sessionGeneration) { throw StateError('Session changed during restore'); }
    if (saved == null) { return false; }
    try {
      final data = json.decode(saved);
      if (data is! Map<String, dynamic> || data['accessToken'] is! String || data['refreshToken'] is! String || (data['refreshToken'] as String).isEmpty ||
          (data.containsKey('pushRemovalPending') && data['pushRemovalPending'] is! bool)) {
        throw const FormatException('Invalid saved session');
      }
      // Fence work begun during the asynchronous persisted-session read.
      _advanceSessionGeneration();
      _authToken = data['accessToken'] as String;
      familyPlaces.accountChanged(chatAccountId);
      _refreshToken = data['refreshToken'] as String;
      final next = data['nextRefreshToken'];
      _nextRefreshToken = next is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(next) ? next : null;
      _signInEmail = data['signInEmail'] is String ? data['signInEmail'] as String : null;
      _pushRemovalPending = data['pushRemovalPending'] == true;
      final pending = data['pendingCalendarCreate'];
      if (pending != null) {
        if (pending is! Map<String,dynamic> || pending['server'] != baseUrl ||
            pending['owner'] != chatAccountId || pending['body'] is! Map<String,dynamic> ||
            pending['key'] is! String || !RegExp(r'^[a-f0-9-]{36}$').hasMatch(pending['key'] as String)) {
          throw const FormatException('Invalid pending calendar creation');
        }
        _pendingCalendarCreate = pending;
      }
      if (data.containsKey('pendingProfileClaim')) {
        final claim = data['pendingProfileClaim'];
        if (claim is! Map<String, dynamic> ||
            claim.length != (claim.containsKey('familyId') ? 5 : 4 ) ||
            (claim.containsKey('familyId') && claim['familyId'] is! String) ||
            !claim.keys.toSet().containsAll({'key', 'owner', 'server', 'body'}) ||
            claim['server'] != baseUrl ||
            claim['owner'] is! String || (claim['owner'] as String).isEmpty ||
            claim['owner'] != chatAccountId ||
            claim['key'] is! String || !_claimCreationKey.hasMatch(claim['key'] as String) ||
            claim['body'] is! Map<String, dynamic>) {
          throw const FormatException('Invalid pending profile claim');
        }
        _validateProfileClaimBody(claim['body'] as Map<String, dynamic>);
        _pendingProfileClaim = claim;
      }
      if (data.containsKey('pendingDispute')) {
        final pending = data['pendingDispute'];
        if (pending is! Map<String,dynamic> || pending.length != (pending.containsKey('familyId') ? 5 : 4 ) ||
            (pending.containsKey('familyId') &&
                pending['familyId'] is! String) ||
            !pending.keys.toSet().containsAll({'key','owner','server','body'}) ||
            pending['owner'] is! String || (pending['owner'] as String).isEmpty ||
            pending['owner'] != chatAccountId || pending['server'] != baseUrl ||
            pending['key'] is! String || !_claimCreationKey.hasMatch(pending['key'] as String) ||
            pending['body'] is! Map<String,dynamic>) { throw const FormatException('Unavailable pending dispute'); }
        _validateDisputeBody(pending['body'] as Map<String,dynamic>);
        _pendingDispute = pending;
      }
      // With something to show, the app opens now and the sleeping server is
      // asked in the background. A refusal still wipes everything.
      if (await lastSeen.get('/profile/me') != null && _refreshToken != null) {
        unawaited(_refreshSession().then<void>((_) {}, onError: (Object _) {}));
        return true;
      }
      return await _refreshSession();
    } on FormatException {
      await _clearSession();
      return false;
    }
  }

  Future<void> _clearSession({String? endedBecause}) async {
    final generation = _advanceSessionGeneration();
    _sessionEndReason = endedBecause;
    // Only the hourly admin sign-out fills the address in again. Signing out by
    // hand, and every other end, leaves the box empty.
    final email = _signInEmail;
    _signInEmail = null;
    final draft = endedBecause == 'ADMIN_LIMIT' && email != null
        ? signInDraft
            .write(SignInDraft(destination: email, email: true, forgot: false).encode())
            .catchError((Object _) {})
        : null;
    unawaited(NativeVoiceAudio.releaseAll());
    _authToken = null;
    _refreshToken = null;
    _nextRefreshToken = null;
    _pushRemovalPending = false;
    final wiped = clearLocalFamilyData();
    final swept = sweepTemporaryCopies();
    try {
      await _serializeSessionStorage(() => _sessionStore.clear());
      await Future.wait([wiped, swept]);
      await familyPlaces.clear();
      await draft;
    }
    finally {
      if (generation == _sessionGeneration) {
        try { await chatOutbox.clear(); }
        finally { if (generation == _sessionGeneration) { onSessionExpired?.call(); } }
      }
    }
  }

  /// Clears every locally cached copy of family content (last seen, photos,
  /// RSVPs, queued chat messages, and temporary files) without signing out.
  Future<void> clearLocalFamilyData() async {
    pageMemory.forget();
    _asking.clear();
    if (!_disposed) {
      _localDataCleared.value++;
    }
    for (final data in _phoneData.values) {
      data.chat.stop();
      data.rsvps.stop();
    }
    await Future.wait([
      for (final data in _phoneData.values) ...[
        data.lastSeen.clear(),
      data.photos.clear(),
      data.rsvps.clear(),
        data.chat.clear(),
        data.articles.clear(),
        data.draft.clear(),
        data.words.clear()
      ],
      for (final store in _partitions) store.clearAll(),
      _photoDiskStore.clear(),
      sweepTemporaryCopies(),
      ]);
    _phoneData.clear();
  }

  Future<bool> _refreshSession() async {
    if (_refreshing != null) { return _refreshing!; }
    final pending = _rotateSession();
    _refreshing = pending;
    try {
      return await pending;
    } finally {
      _refreshing = null;
    }
  }

  Future<bool> _rotateSession() async {
    final generation = _sessionGeneration;
    if (_nextRefreshToken == null) {
      final random = Random.secure();
      _nextRefreshToken = List.generate(32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await _serializeSessionStorage(() async {
        if (generation != _sessionGeneration) { throw StateError('Session changed during refresh'); }
        await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!, removalPending: _pushRemovalPending)));
      });
      if (generation != _sessionGeneration) { throw StateError('Session changed during refresh'); }
    }
    final response = await serverWait.run(() async {
      if (generation != _sessionGeneration) { throw StateError('Session changed during refresh'); }
      final request = http.Request('POST', Uri.parse('$baseUrl/auth/native/refresh'))
        ..headers['Content-Type'] = 'application/json'
        ..body = json.encode({'refreshToken': _refreshToken, 'nextRefreshToken': _nextRefreshToken});
      final result = await _client.send(request);
      if (!const {502, 503, 504}.contains(result.statusCode)) _lastAnswer = _now();
      return serverWait.run(() => http.Response.fromStream(result),
          timeout: const Duration(seconds: 20));
    }, replay: true, timeout: _patience);
    if (!const {502, 503, 504}.contains(response.statusCode)) _lastAnswer = _now();
    if (generation != _sessionGeneration) { throw StateError('Session changed during refresh'); }
    if (response.statusCode == 401 || response.statusCode == 403) {
      var why = 'ENDED';
      try {
        final said = json.decode(response.body);
        if (said is Map) {
          if (said['reason'] is String) { why = said['reason'] as String; }
          else if (said['errorCode'] == 'AUTH_1007') { why = 'CLOSED'; }
        }
      } on FormatException { /* The plain line is enough. */ }
      await _clearSession(endedBecause: why);
      return false;
    }
    if (response.statusCode != 200) { throw Exception('Session refresh failed (${response.statusCode})'); }
    await _acceptSession(json.decode(response.body) as Map<String, dynamic>);
    return true;
  }

  static final _requestLifetime = Object();

  /// Keep page-owned retries from sending again after that page leaves. Only
  /// while [action] runs: what it starts for later, such as Home after a
  /// sign-in, outlives the page and is never held back.
  Future<T> whileRequestActive<T>(bool Function() active, Future<T> Function() action) async {
    var running = true;
    bool mayAsk() => !running || active();
    try {
      return await runZoned(action, zoneValues: {_requestLifetime: mayAsk});
    } finally {
      running = false;
    }
  }

  Future<http.Response> _send(String method, Uri uri,
      {String? body,
      bool authenticated = true,
      String? boundAccountId,
      int? boundSessionGeneration,
      Map<String, String>? headers,
      List<int>? bytes,
      bool offUiThread = false,
      String? familyId,
      bool accountWide = false}) {
    Future<http.Response> ask() => _sendNow(method, uri,
        body: body,
        authenticated: authenticated,
        boundAccountId: boundAccountId,
        boundSessionGeneration: boundSessionGeneration,
        headers: headers,
        bytes: bytes,
        offUiThread: offUiThread,
        familyId: familyId,
        accountWide: accountWide);
    if (method != 'GET') {
      // A change: what was asked before it may answer with the old state, and
      // so may what pages remember. Asking how people are related changes
      // nothing.
      if (!uri.path.endsWith('/genealogy/relations')) {
        _asking.clear();
        if (!_leavesPages(method, uri)) pageMemory.changed();
      }
      return ask();
    }
    // A page that may leave keeps its own request; so does anything unusual.
    if (!authenticated ||
        body != null ||
        headers != null ||
        bytes != null ||
        boundSessionGeneration != null ||
        Zone.current[_requestLifetime] != null ||
        (boundAccountId != null && boundAccountId != chatAccountId)) {
      return ask();
    }
    final binding = Zone.current[_familyZone] as _FamilyBinding?;
    final key = '$_sessionGeneration|${binding == null ? 'page' : binding.accountWide ? 'account' : 'family'}'
        '|${familyId ?? (binding == null ? familyPlaces.chosenFamilyId : binding.familyId)}'
        '|${familyPlaces.epoch}|$accountWide|$uri';
    final waiting = _asking[key];
    if (waiting != null) return waiting;
    final asked = ask();
    _asking[key] = asked;
    void forgetIt() {
      if (identical(_asking[key], asked)) _asking.remove(key);
    }

    // Only a moment: a later tap on "try again" asks the server anew.
    final moment = Timer(_sameMoment, forgetIt);
    void done() {
      moment.cancel();
      forgetIt();
    }

    asked.then<void>((_) => done(), onError: (Object _) => done());
    return asked;
  }

  Future<http.Response> _sendNow(String method, Uri uri, {String? body, bool authenticated = true, String? boundAccountId, int? boundSessionGeneration, Map<String, String>? headers, List<int>? bytes, bool offUiThread = false,
      String? familyId,
      bool accountWide = false}) async {
    // Rotation preserves this generation; replacement sign-in, restore and
    // clearing do not. Never replay an older user's request in a new session.
    final binding = Zone.current[_familyZone] as _FamilyBinding?;
    final requestGeneration = boundSessionGeneration ?? (authenticated ? binding?.generation ?? _sessionGeneration : null);
    final path = uri.path.substring(Uri.parse(baseUrl).path.length);
    // Undo is a person-confirmed action: even a gateway refusal never replays it.
    final branchUndo = method == 'POST' &&
        RegExp(r'^/family-branch-changes/[^/]+/undo$').hasMatch(path);
    final routeFamily =
        RegExp(r'^/families/([^/]+)(?:/|$)').firstMatch(path)?.group(1);
    final namedFamily = routeFamily == 'mine' ? null : routeFamily;
    final sourceFamily = familyId ??
        namedFamily ??
        (binding == null ? familyPlaces.chosenFamilyId : binding.familyId);
    final familyRequest = authenticated &&
        !accountWide &&
        binding?.accountWide != true &&
        !_accountPath(path);
    final scoped = familyPlaces.usesScope && familyRequest;
    final familyEpoch = familyPlaces.epoch;
    final followsSelection = familyRequest &&
        familyId == null &&
        namedFamily == null &&
        binding == null;
    final phone = _inSourceFamilySync(sourceFamily, () => _phone);
    void checkFamily() {
      if (scoped && (sourceFamily == null || familyPlaces.ended(sourceFamily))) {
        throw StateError('Family place unavailable');
      }
      if (followsSelection &&
          familyPlaces.usesScope &&
          familyEpoch != familyPlaces.epoch) {
        throw StateError('Family changed during request');
      }
    }

    void checkSession() {
      if (requestGeneration != null && _sessionGeneration != requestGeneration) {
        throw StateError('Session changed during request');
      }
    }
    final active = Zone.current[_requestLifetime] as bool Function()?;
    Future<http.Response> send(Map<String, String> requestHeaders) async {
      if (active != null && !active()) throw StateError('Request page ended');
      checkSession();
      checkFamily();
      if(boundAccountId!=null&&chatAccountId!=boundAccountId){throw StateError('Message session changed');}
      final request = http.Request(method, uri);
      request.headers.addAll(requestHeaders);
      if (body != null) { request.body = body; }
      if (bytes != null) { request.bodyBytes = bytes; }
      // A five-minute recording needs longer than a text message on a slow link.
      final result = await _client.send(request);
      if (!const {502, 503, 504}.contains(result.statusCode)) _lastAnswer = _now();
      return serverWait.run(() => http.Response.fromStream(result),
          timeout: const Duration(seconds: 20));
    }
    final tokenUsed = _authToken;
    // A routing proof permits unchanged text writes; binary uploads stay single-send.
    Future<http.Response> waitForSend() {
      // Freeze each attempt group; a successful 401 rotation starts a new group
      // with the fresh token, while gateway retries keep identical headers.
      final requestHeaders = <String, String>{
        ...(authenticated ? _headers : {'Content-Type': 'application/json'}),
        ...?headers,
        if (scoped && sourceFamily != null) 'x-family-id': sourceFamily,
      };
      return serverWait.run(() => send(requestHeaders),
          replay: method == 'GET' || method == 'HEAD',
          replayUnreceived: bytes == null && !branchUndo,
          timeout: bytes == null ? _patience : const Duration(seconds: 90));
    }
    var response = await waitForSend();
    checkSession();
    checkFamily();
    if(boundAccountId!=null&&chatAccountId!=boundAccountId){throw StateError('Message session changed');}
    if (authenticated && response.statusCode == 401 && _refreshToken != null) {
      if (_authToken != tokenUsed || await _refreshSession()) { response = await waitForSend(); }
    }
    checkSession();
    checkFamily();
    if (scoped &&
        (response.statusCode == 403 || response.statusCode == 404) &&
        const {
          'FAMILY_NOT_CHOSEN',
          'FAMILY_CONTEXT_INVALID',
          'FAMILY_PLACE_ENDED',
          'FAMILY_MEMBERSHIP_ENDED'
        }.contains(_errorCode(response.body))) {
      await familyPlaces.end(sourceFamily!);
      throw StateError('Family place unavailable');
    }
    if (authenticated &&
        response.statusCode >= 200 &&
        response.statusCode < 300) {
      if (path == '/families/mine') {
        await familyPlaces.acceptDirectory(json.decode(response.body));
      }
      final leaving =
          RegExp(r'^/families/([^/]+)/(leave|unlink)$').firstMatch(path);
      if (leaving != null && method == 'POST') {
        await familyPlaces.end(leaving.group(1)!);
      }
    }
    if (authenticated && response.statusCode == 401 && _authToken != null) { await _clearSession(endedBecause: 'ENDED'); }
    if (authenticated && response.statusCode == 403) {
      try {
        final value = json.decode(response.body);
        if (value is Map && value['errorCode'] == 'MFA_REQUIRED') { onMfaRequired?.call(); }
      } on FormatException { /* Non-JSON denials remain ordinary errors. */ }
    }
    if (authenticated) {
      final generation = _sessionGeneration;
      await _inSourceFamily(sourceFamily,
          () => _remember(method, uri, response, offUiThread, phone));
      checkFamily();
      if (generation != _sessionGeneration) { throw StateError('Session changed during request'); }
    }
    _responseChecks[response] = () {
      checkSession();
      checkFamily();
    };
    return response;
  }

  bool _accountPath(String path) {
    final conversation =
        RegExp(r'^/chat/conversations/([^/]+)(/|$)').firstMatch(path)?.group(1);
    if (conversation != null && _personalChats.contains(conversation)) {
      return true;
    }
    if (path.startsWith('/auth/') || path == '/capabilities') return true;
    if (RegExp(
            r'^/me/(home|events|families|preferences|policies|export|sessions|delete|delete-challenge)(/|$)')
        .hasMatch(path)) {
      return true;
    }
    if (RegExp(
            r'^/profile/(preferences|policies|sessions|export|delete|delete-challenge)(/|$)')
        .hasMatch(path)) {
      return true;
    }
    if (path == '/families' || path == '/families/mine') return true;
    if (RegExp(r'^/families/[^/]+/(leave|unlink|members/[^/]+)$')
        .hasMatch(path)) {
      return true;
    }
    if (RegExp(r'^/relative-invitations/(open|answer|withdraw|progress)$')
        .hasMatch(path)) {
      return true;
    }
    return path.startsWith('/family-code-join/') &&
        !path.startsWith('/family-code-join/admin');
  }

  final _gonePosts = StreamController<String>.broadcast(sync: true);
  final _dropPhotos = StreamController<String>.broadcast(sync: true);

  /// Posts this viewer may no longer see, for the pages that show them.
  Stream<String> get gonePosts => _gonePosts.stream;

  /// Posts whose photos must leave the memory of this phone.
  Stream<String> get droppedPostPhotos => _dropPhotos.stream;

  /// Removes every copy of a post this phone keeps: its words, its photos and,
  /// when it is [gone] for this viewer, the post on the open pages.
  Future<void> forgetPost(String postId, {bool gone = true}) async {
    _dropPhotos.add(postId);
    if (gone) _gonePosts.add(postId);
    pageMemory.forget();
    await photoDiskCache.forget(postId);
    if (gone) await lastSeen.forget(postId);
  }

  /// Keeps the answers a screen can draw again later, and drops at once what
  /// the server now refuses.
  Future<void> _remember(String method, Uri uri, http.Response response, bool offUiThread, _FamilyPhoneData phone) async {
    final lastSeen = phone.lastSeen;
    final photoDiskCache = phone.photos;
    final eventRsvpOutbox = phone.rsvps;
    final full = uri.toString();
    if (!full.startsWith(baseUrl)) { return; }
    // An empty query leaves a bare '?' behind.
    final path = normalizeLastSeenKey(
        full.substring(baseUrl.length).replaceFirst(RegExp(r'\?$'), ''));
    try {
      final status = response.statusCode;
      // Refused: no page may show what it remembered.
      if (method == 'GET' &&
          (status == 403 ||
              status == 404 &&
                  (path == '/profile/me' ||
                      (lastSeenSubject(path) ?? postSubject(path)) != null))) {
        pageMemory.forget();
      }
      if (status == 403 || status == 404) {
        final refused = response.body.isEmpty ? null : _errorCode(response.body);
        if (refused == 'MFA_REQUIRED') { await lastSeen.remove('/auth/mfa/status'); return; }
        final subject = lastSeenSubject(path);
        if (subject != null) {
          await lastSeen.forget(subject);
          await photoDiskCache.forget(subject);
        } else if (postSubject(path) case final post?) {
          // Only 404 hides a post; 403 may just mean "not yours to change".
          if (status == 404 || method == 'GET') {
            await forgetPost(post, gone: refusesWholePost(path));
          }
        } else if (method == 'GET' && path == '/profile/me') {
          // No longer this person here: nothing of theirs stays.
          await Future.wait([lastSeen.clear(), photoDiskCache.clear(), eventRsvpOutbox.clear()]);
        } else if (method == 'GET' && keepsLastSeen(path)) {
          await lastSeen.remove(path);
        }
      } else if (method == 'GET' && status == 200 && keepsLastSeen(path)) {
        final copy = lastSeenCopy(path, offUiThread
          ? await decodeJsonMaybeCompute(response.body)
          : json.decode(response.body));
        if (path == '/profile/me' && copy is Map) {
          // Taken off a place in the tree, or moved to another one: what this
          // phone kept about the former family goes.
          final before = (await lastSeen.get(path))?.value;
          if (before is Map && before['personId'] is String && before['personId'] != copy['personId']) {
            pageMemory.forget();
            _asking.clear();
            await Future.wait([lastSeen.clear(), photoDiskCache.clear(), eventRsvpOutbox.clear()]);
          }
        }
        if (copy == null) { await lastSeen.remove(path); }
        else { await lastSeen.put(path, copy); }
      }
    } catch (_) { /* The copy is a convenience, never a reason to fail. */ }
  }

  String? _errorCode(String body) {
    try {
      final value = json.decode(body);
      return value is Map && value['errorCode'] is String ? value['errorCode'] as String : null;
    } on FormatException {
      return null;
    }
  }

  /// Deletion is confirmed only by a valid response for this exact session.
  /// False when this phone stays signed in, because the account could not sign in again to cancel.
  Future<bool> deleteOwnAccount({required String challengeId, required String otp}) async {
    final generation = _sessionGeneration;
    final result = await requestJson('/me/delete', method: 'POST',
      data: {'challengeId': challengeId, 'otp': otp});
    if (generation != _sessionGeneration) { throw StateError('Session changed'); }
    if (result is! Map || result['success'] != true || result['genealogyPreserved'] != true ||
        result['deletedAt'] is! String || DateTime.tryParse(result['deletedAt'] as String) == null) {
      throw const FormatException('Deletion outcome unconfirmed');
    }
    if (result['staySignedIn'] == true) return false;
    unawaited(joinInvitation.forget());
    unawaited(articleDrafts.clear());
    unawaited(familyDraft.clear());
    unawaited(unsentWords.clear());
    await _clearSession();
    if (_sessionGeneration != generation + 1 || _authToken != null) {
      throw StateError('Session changed');
    }
    onAccountDeleted?.call();
    return true;
  }

  Future<void> logoutAll() async {
    final generation = _sessionGeneration;
    final result = await requestJson('/auth/logout-all',method:'POST',data:{});
    if (generation != _sessionGeneration) throw StateError('Session changed');
    if (result is! Map || result['success'] != true || result['revokedCount'] is! int || result['revokedCount'] < 0) {
      throw const FormatException('Global logout outcome unconfirmed');
    }
    unawaited(joinInvitation.forget());
    unawaited(articleDrafts.clear());
    unawaited(familyDraft.clear());
    unawaited(unsentWords.clear());
    await _clearSession();
  }

  Future<void> logout() async {
    final generation = _sessionGeneration;
    // Signing out by hand: no address is left behind, however this ends.
    _signInEmail = null;
    for (final data in _phoneData.values) {
      data.chat.stop();
    data.rsvps.stop();
    }
    unawaited(joinInvitation.forget());
    unawaited(articleDrafts.clear());
    unawaited(familyDraft.clear());
    unawaited(unsentWords.clear());
    try {
      if (_refreshing != null) { await _refreshing; }
      if (generation != _sessionGeneration) { throw StateError('Session changed during logout'); }
      final response = await _send('POST', Uri.parse('$baseUrl/auth/logout'),
        authenticated: false, body: json.encode({'refreshToken': _refreshToken}));
      if (response.statusCode != 200) { throw Exception('Logout failed (${response.statusCode})'); }
    } finally {
      if (generation == _sessionGeneration) { await _clearSession(); }
    }
  }

  void dispose() {
    if (_disposed) { return; }
    _disposed = true;
    _advanceSessionGeneration(); // Fence requests without notifying unmounting widgets.
    _sessionChanges.dispose();
    _localDataCleared.dispose();
    capabilitiesChanges.dispose();
    chatReads.dispose();
    joinInvitation.dispose();
    for (final data in _phoneData.values) {
      data.chat.dispose();
    data.rsvps.dispose();
    }
    familyPlaces.dispose();
    serverWait.dispose();
    _client.close();
  }

  Map<String, String> get _headers {
    final headers = {'Content-Type': 'application/json'};
    if (_authToken != null) {
      headers['Authorization'] = 'Bearer $_authToken';
    }
    return headers;
  }

  /// Keeps the server's code, so the sign-in page can say what happened.
  ApiRequestException _refused(http.Response response, String what) {
    String? code;
    try {
      final body = json.decode(response.body);
      code = body is Map ? body['errorCode'] as String? : null;
    } catch (_) {
      // A proxy may answer with a page instead.
    }
    return ApiRequestException(response.statusCode, '$what (${response.statusCode})',
        errorCode: code);
  }

  Future<Map<String, dynamic>> requestOtp(String phoneNumber) async {
    final uri = Uri.parse('$baseUrl/auth/otp/request');
    final body = json.encode({'phoneNumber': phoneNumber});
    final response = await _send('POST', uri, body: body, authenticated: false);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return json.decode(response.body);
    } else {
      throw _refused(response, 'OTP request failed');
    }
  }

  Future<Map<String, dynamic>> requestEmailOtp(String email, {bool link = false}) async {
    final response = await _send('POST', Uri.parse('$baseUrl/auth/email/${link ? 'link/request' : 'request'}'),
      body: json.encode({'email': email}), authenticated: link);
    if (response.statusCode != 200) {
      throw _refused(response, 'Email code request failed');
    }
    return json.decode(response.body) as Map<String, dynamic>;
  }

  /// Null once the email is added; else the day from which it counts.
  Future<DateTime?> verifyEmailLink(String otpSessionId, String code) async {
    final said = await requestJson('/auth/email/link/verify', method: 'POST',
      data: {'otpSessionId': otpSessionId, 'code': code}, boundAccountId: chatAccountId);
    return said is Map ? DateTime.tryParse('${said['waitingUntil']}') : null;
  }

  Future<String> verifyOtp(String otpSessionId, String code, {String? platform, bool email = false}) async {
    final generation = _advanceSessionGeneration();
    final uri = Uri.parse(email ? '$baseUrl/auth/email/native/verify' : '$baseUrl/auth/native/verify');
    final body = json.encode({
      'otpSessionId': otpSessionId, 'code': code,
      'deviceInfo': {'deviceId': 'mobile-${DateTime.now().microsecondsSinceEpoch}',
        'platform': platform ?? (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'), 'appVersion': '1.0.0'},
    });
    final response = await _send('POST', uri, body: body, authenticated: false);
    if (generation != _sessionGeneration) { throw StateError('Session changed during sign-in'); }
    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = json.decode(response.body);
      await _acceptSession(data as Map<String, dynamic>, replacement: true);
      return _authToken!;
    } else {
      throw _refused(response, 'OTP verification failed');
    }
  }

  /// Whether this server lets a signed-out phone join by a relative's code.
  /// Off, unreachable and unknown all answer no.
  Future<bool> qrSignInOffered() async {
    try {
      final response = await _send('GET', Uri.parse('$baseUrl/qr-join'), authenticated: false);
      return response.statusCode == 200 && (json.decode(response.body) as Map)['on'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Whether the server takes relative invitations, asked before signing in:
  /// the route turns a stranger away (401) while on and is not there (404)
  /// while off.
  Future<bool> relativeInvitesOffered() async {
    try {
      final response = await _send(
          'GET', Uri.parse('$baseUrl/relative-invitations'),
          authenticated: false);
      return response.statusCode == 401;
    } catch (_) {
      return false;
    }
  }

  /// What a scanned code is for. The secret goes in the body only.
  Future<Object?> openQrCode(String token) async {
    final signedIn = authToken != null;
    final response = await _send('POST', Uri.parse('$baseUrl/qr-join/${signedIn ? 'member/open' : 'open'}'),
      body: json.encode({'token': token}), authenticated: signedIn);
    return _decodeJson(response);
  }

  /// "Yes, this is me." Only asks: the relative must say the numbers match.
  Future<QrRequest> askQrCode(String token, {bool ofAge = false}) async {
    final signedIn = authToken != null;
    final response = await _send('POST', Uri.parse('$baseUrl/qr-join/${signedIn ? 'member/ask' : 'ask'}'),
      body: json.encode({'token': token, if (ofAge) 'ofAge': true}), authenticated: signedIn);
    return QrRequest.parse(_decodeJson(response));
  }

  /// Whether the relative said yes. If so this signs the phone in, or joins the account that is signed in.
  Future<bool> finishQrCode(String secret, {String? platform}) async {
    if (authToken != null) {
      final said = await requestJson('/qr-join/member/finish', method: 'POST', data: {'requestToken': secret});
      if (said is! Map || said['status'] != 'JOINED') return false;
      await lastSeen.clear();
      joinedByCode.value++;
      return true;
    }
    final before = _sessionGeneration;
    final response = await _send('POST', Uri.parse('$baseUrl/qr-join/finish'), authenticated: false, body: json.encode({
      'requestToken': secret,
      'deviceInfo': {
        'deviceId': 'mobile-${DateTime.now().microsecondsSinceEpoch}',
        'platform': platform ?? 'android',
        'appVersion': '1.0.0',
      },
    }));
    if (before != _sessionGeneration) { throw StateError('Session changed during sign-in'); }
    final said = _decodeJson(response);
    if (said is! Map || said['status'] != 'JOINED') return false;
    _advanceSessionGeneration();
    await _acceptSession(said['session'] as Map<String, dynamic>, replacement: true);
    return true;
  }

  /// Tells the server this phone stopped waiting, so the relative's screen can close the number.
  Future<void> stopQrCode(String secret) async {
    final signedIn = authToken != null;
    await _send('POST', Uri.parse('$baseUrl/qr-join/${signedIn ? 'member/stop' : 'stop'}'),
      body: json.encode({'requestToken': secret}), authenticated: signedIn);
  }

  /// The account has a place now that it started a family: saved pages from
  /// before it are dropped, and Home is built again.
  Future<void> familyStarted() async {
    await lastSeen.clear();
    joinedByCode.value++;
  }

  /// Goes up when this signed-in account was given its place by a code.
  final ValueNotifier<int> joinedByCode = ValueNotifier<int>(0);

  /// Goes up when a flow asks the main shell to switch to the Tree tab.
  final ValueNotifier<int> treeTabRequests = ValueNotifier<int>(0);
  String? _pendingTreePersonId;
  int _pendingTreeSession = -1;

  /// Requests that the main app shell switch to the Tree tab for [personId].
  void requestTreeTab(String personId) {
    if (personId.isEmpty) return;
    _pendingTreePersonId = personId;
    _pendingTreeSession = _sessionGeneration;
    if (!_disposed) { treeTabRequests.value++; }
  }

  /// Returns and clears the pending Tree tab target for the current session.
  String? takePendingTreeTab() {
    final id = _pendingTreePersonId;
    final session = _pendingTreeSession;
    _pendingTreePersonId = null;
    _pendingTreeSession = -1;
    if (id == null || session != _sessionGeneration) return null;
    return id;
  }

  Future<String> signInWithPassword(String email, String password, {String? platform}) async {
    final generation = _advanceSessionGeneration();
    final uri = Uri.parse('$baseUrl/auth/email/password/login');
    final body = json.encode({
      'email': email,
      'password': password,
      'deviceInfo': {
        'deviceId': 'mobile-${DateTime.now().microsecondsSinceEpoch}',
        'platform': platform ?? (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'),
        'appVersion': '1.0.0',
      },
    });
    final response = await _send('POST', uri, body: body, authenticated: false);
    if (generation != _sessionGeneration) { throw StateError('Session changed during sign-in'); }
    if (response.statusCode == 200 || response.statusCode == 201) {
      final data = json.decode(response.body);
      await _acceptSession(data as Map<String, dynamic>, replacement: true);
      return _authToken!;
    } else {
      throw ApiRequestException(
        response.statusCode,
        'Password sign-in failed (${response.statusCode})',
      );
    }
  }

  Future<({bool available, bool set})> emailPasswordStatus() async {
    final data = await requestJson('/auth/email/password') as Map<String, dynamic>;
    return (available: data['available'] == true, set: data['set'] == true);
  }

  Future<void> setEmailPassword(String password, {String? currentPassword}) async {
    await requestJson(
      '/auth/email/password',
      method: 'POST',
      data: {
        'password': password,
        if (currentPassword != null) 'currentPassword': currentPassword,
      },
      boundAccountId: chatAccountId,
    );
  }

  Future<Capabilities>? _capabilities;
  Capabilities? _capabilitiesValue;
  String? _capabilitiesEtag;
  DateTime? _capabilitiesFetchedAt;
  String? _capabilitiesAccountId;
  String? _capabilitiesFamilyId;
  int _capabilitiesGeneration = -1;
  bool _capabilitiesRefreshing = false;

  /// Increments when a background refresh produces different capabilities.
  final ValueNotifier<int> capabilitiesChanges = ValueNotifier<int>(0);

  void _clearCapabilities() {
    _capabilities = null;
    _capabilitiesValue = null;
    _capabilitiesEtag = null;
    _capabilitiesFetchedAt = null;
    _capabilitiesAccountId = null;
    _capabilitiesFamilyId = null;
    _capabilitiesGeneration = -1;
    _capabilitiesRefreshing = false;
  }

  bool _capabilitiesScopeMatches(
      int generation, String? account, String? family) =>
      _capabilitiesGeneration == generation &&
      _capabilitiesAccountId == account &&
      (_capabilitiesFamilyId == null ||
          family == null ||
          _capabilitiesFamilyId == family);

  /// Server-driven capabilities for the current session (ADR-0010). Cached per
  /// session, signed-in account, and chosen family; a failed initial lookup
  /// reports everything off and is retried next time.
  Future<Capabilities> capabilities() {
    if (authToken == null) return Future.value(Capabilities.none);
    final generation = _sessionGeneration;
    final account = chatAccountId;
    final family = familyPlaces.chosenFamilyId;
    final cached = _capabilities;
    if (cached != null && _capabilitiesScopeMatches(generation, account, family)) {
      if (_capabilitiesFamilyId == null && family != null) {
        _capabilitiesFamilyId = family;
      }
      return cached;
    }
    _clearCapabilities();
    _capabilitiesGeneration = generation;
    _capabilitiesAccountId = account;
    _capabilitiesFamilyId = family;
    late final Future<Capabilities> request;
    request = () async {
      final response = await _send('GET', Uri.parse('$baseUrl/capabilities'));
      _responseChecks[response]?.call();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiRequestException(
            response.statusCode, 'Request failed (${response.statusCode})');
      }
      final body = response.body.isEmpty ? null : json.decode(response.body);
      final currentFamily = familyPlaces.chosenFamilyId;
      final stillMatches = generation == _sessionGeneration &&
          chatAccountId == account &&
          (family == null || currentFamily == family);
      final parsed = Capabilities.fromServer(body);
      if (stillMatches) {
        await familyPlaces
            .capability(body is Map && body['severalFamilies'] == true);
        if (body is Map) await familyPlaces.acceptVersions(body['places']);
        if (generation == _sessionGeneration &&
            chatAccountId == account &&
            (family == null || familyPlaces.chosenFamilyId == family)) {
          _capabilitiesEtag = response.headers['etag'];
          _capabilitiesFetchedAt = _now();
          _capabilitiesValue = parsed;
          _capabilitiesFamilyId ??= familyPlaces.chosenFamilyId;
        }
      }
      if (generation != _sessionGeneration ||
          chatAccountId != account ||
          (family != null && familyPlaces.chosenFamilyId != family)) {
        return Capabilities.none;
      }
      return parsed;
    }().catchError((Object _) {
      if (identical(_capabilities, request) &&
          _capabilitiesGeneration == generation) {
        _capabilities = null;
        _capabilitiesValue = null;
        _capabilitiesEtag = null;
        _capabilitiesFetchedAt = null;
      }
      return Capabilities.none;
    });
    return _capabilities = request;
  }

  /// Revalidates `/capabilities` in the background when the cached answer is
  /// older than [maxAge] (or belongs to a different chosen family), sending
  /// `If-None-Match` when available. Never blocks a screen; failures keep the
  /// previous answer untouched.
  Future<void> refreshCapabilitiesIfStale({
    Duration maxAge = const Duration(minutes: 5),
  }) async {
    if (authToken == null || _capabilitiesRefreshing) return;
    final generation = _sessionGeneration;
    final account = chatAccountId;
    final family = familyPlaces.chosenFamilyId;
    final sameScope = _capabilitiesScopeMatches(generation, account, family);
    final switchedFamily = _capabilitiesGeneration == generation &&
        _capabilitiesAccountId == account &&
        _capabilitiesFamilyId != null &&
        family != null &&
        _capabilitiesFamilyId != family;
    if (!switchedFamily) {
      if (!sameScope || _capabilitiesFetchedAt == null) return;
      if (_now().difference(_capabilitiesFetchedAt!) <= maxAge) return;
    }
    final etag = switchedFamily ? null : _capabilitiesEtag;
    _capabilitiesRefreshing = true;
    try {
      final response = await _send(
        'GET',
        Uri.parse('$baseUrl/capabilities'),
        headers: {
          if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
        },
      );
      _responseChecks[response]?.call();
      if (generation != _sessionGeneration ||
          chatAccountId != account ||
          (family != null && familyPlaces.chosenFamilyId != family)) {
        return;
      }
      if (response.statusCode == 304) {
        if (!switchedFamily) {
          _capabilitiesFetchedAt = _now();
        }
        return;
      }
      if (response.statusCode != 200) return;
      final body = response.body.isEmpty ? null : json.decode(response.body);
      final parsed = Capabilities.fromServer(body);
      await familyPlaces
          .capability(body is Map && body['severalFamilies'] == true);
      if (body is Map) await familyPlaces.acceptVersions(body['places']);
      if (generation != _sessionGeneration ||
          chatAccountId != account ||
          (family != null && familyPlaces.chosenFamilyId != family)) {
        return;
      }
      final previous = switchedFamily ? null : _capabilitiesValue;
      _capabilitiesGeneration = generation;
      _capabilitiesAccountId = account;
      _capabilitiesFamilyId = family ?? familyPlaces.chosenFamilyId;
      _capabilitiesEtag = response.headers['etag'] ?? (switchedFamily ? null : _capabilitiesEtag);
      _capabilitiesFetchedAt = _now();
      _capabilitiesValue = parsed;
      _capabilities = Future.value(parsed);
      if (!_disposed && previous != parsed) {
        capabilitiesChanges.value++;
      }
    } catch (_) {
      // Keep the old capabilities answer on any refresh failure.
    } finally {
      if (generation == _sessionGeneration) {
        _capabilitiesRefreshing = false;
      }
    }
  }

  Future<dynamic> requestJson(String path, {String method = 'GET', Map<String, dynamic>? data, String? boundAccountId}) async {
    final response = await _send(method, Uri.parse('$baseUrl$path'),
      body: data == null ? null : json.encode(data), boundAccountId: boundAccountId);
    if(boundAccountId!=null&&chatAccountId!=boundAccountId){throw StateError('Request session changed');}
    return _decodeJson(response);
  }

  /// Like [requestJson], forwarding explicit headers such as `x-family-id` on
  /// aggregate account routes like `/me/events`.
  Future<dynamic> requestJsonWithHeaders(String path,
      {String method = 'GET',
      Map<String, dynamic>? data,
      String? boundAccountId,
      Map<String, String>? headers}) async {
    final response = await _send(method, Uri.parse('$baseUrl$path'),
        body: data == null ? null : json.encode(data),
        boundAccountId: boundAccountId,
        headers: headers);
    if (boundAccountId != null && chatAccountId != boundAccountId) {
      throw StateError('Request session changed');
    }
    return _decodeJson(response);
  }

  /// Like [requestJson] for GET responses, decoding payloads over 20 KB via
  /// [compute] so large Home answers do not stall the opening animation.
  Future<dynamic> requestJsonLarge(String path, {String? boundAccountId}) async {
    final epoch = familyPlaces.epoch;
    final generation = _sessionGeneration;
    final response = await _send('GET', Uri.parse('$baseUrl$path'),
      boundAccountId: boundAccountId, offUiThread: true);
    if (boundAccountId != null && chatAccountId != boundAccountId) {
      throw StateError('Request session changed');
    }
    final decoded = await decodeJsonMaybeCompute(response.body);
    if (generation != _sessionGeneration ||
        (!_accountPath(Uri.parse(path).path) &&
            Zone.current[_familyZone] == null &&
            familyPlaces.usesScope &&
            epoch != familyPlaces.epoch)) {
      throw StateError('Family or session changed during decoding');
    }
    return _unwrapDecoded(response, decoded);
  }

  /// POST whose retries carry the same Idempotency-Key.
  Future<dynamic> postIdempotent(String path, {required String idempotencyKey, required Map<String, dynamic> data}) async =>
    _decodeJson(await _send('POST', Uri.parse('$baseUrl$path'),
      body: json.encode(data), headers: {'Idempotency-Key': idempotencyKey}));

  dynamic _decodeJson(http.Response response) {
    final decoded = response.body.isEmpty ? null : json.decode(response.body);
    return _unwrapDecoded(response, decoded);
  }

  dynamic _unwrapDecoded(http.Response response, dynamic decoded) {
    _responseChecks[response]?.call();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final rawRetry = response.headers['retry-after'];
      final retryAfter = rawRetry == null ? null : int.tryParse(rawRetry.trim());
      throw ApiRequestException(
        response.statusCode,
        (decoded is Map ? decoded['message'] : null)?.toString() ??
            'Request failed (${response.statusCode})',
        errorCode: decoded is Map
            ? (decoded['errorCode'] ?? decoded['code'])?.toString()
            : null,
        reason: decoded is Map && decoded['reason'] is String
            ? decoded['reason'] as String
            : null,
        rowKey: decoded is Map ? decoded['rowKey'] as String? : null,
        after: decoded is Map && decoded['after'] is String
            ? decoded['after'] as String
            : null,
        retryAfterSeconds: retryAfter,
      );
    }
    void rememberPersonal(Object? row) {
      if (row is Map && row['type'] == 'DIRECT' && row['id'] is String) {
        _personalChats.add(row['id'] as String);
      }
    }

    if (decoded is List) {
      for (final row in decoded) {
        rememberPersonal(row);
      }
    } else {
      rememberPersonal(decoded);
    }
    return decoded;
  }

  String? _intentFamily(Map<String, dynamic> pending) =>
      pending['familyId'] as String? ?? familyPlaces.legacyFamilyId;

  bool get hasPendingCalendarCreate => _pendingCalendarCreate != null;

  Future<void> _persistCalendarCreate(int generation) => _serializeSessionStorage(() async {
    if (generation != _sessionGeneration || _authToken == null) { throw StateError('Session changed'); }
    // Native sessions persist the intent beside their credentials, before HTTP.
    // Legacy access-token-only callers keep an in-memory identity only.
    if (_refreshToken != null) {
      await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!, removalPending: _pushRemovalPending)));
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
    }
  });

  Future<dynamic> createCalendarEvent([Map<String,dynamic>? body]) async {
    if (_authToken == null || _calendarCreateBusy) { throw StateError('Calendar creation unavailable'); }
    final generation = _sessionGeneration;
    _calendarCreateBusy = true;
    try {
      if (_pendingCalendarCreate == null) {
        if (body == null) { throw StateError('No pending creation'); }
        final random = Random.secure();
        final bytes = List<int>.generate(16, (_) => random.nextInt(256));
        bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
        final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
        final key = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
        _pendingCalendarCreate = {'key':key, 'owner':chatAccountId, 'server':baseUrl,
          'body':json.decode(json.encode(body)),
          if (_requestFamily != null) 'familyId': _requestFamily
        };
      }
      // An unresolved create is immutable. Resolve its outcome before another
      // draft, including after navigation, process restoration or token rotation.
      final pending = _pendingCalendarCreate!;
      await _persistCalendarCreate(generation);
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
      final result = await _inSourceFamily(
          _intentFamily(pending),
          () => requestJson('/calendar/events', method:'POST', boundAccountId:pending['owner'] as String?, data:{
        ...(pending['body'] as Map<String,dynamic>), 'creationKey':pending['key'],
      }));
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
      if (result is! Map || result['id'] is! String) { throw const FormatException('Invalid creation acknowledgement'); }
      await _confirmCalendarCreate(pending, generation);
      return result;
    } finally { _calendarCreateBusy = false; }
  }

  Future<void> _confirmCalendarCreate(Map<String,dynamic> pending, int generation) => _serializeSessionStorage(() async {
    if (generation != _sessionGeneration || _authToken == null || _pendingCalendarCreate?['key'] != pending['key']) {
      throw StateError('Session changed');
    }
    // Keep memory pending during the write: a queued/concurrent credential
    // refresh must not drop an intent whose durable cleanup is unconfirmed.
    if (_refreshToken != null) {
      await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!, removalPending:_pushRemovalPending, includeCalendar:false)));
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
    }
    _pendingCalendarCreate = null;
  });

  Future<String> resolveCalendarCreate() async {
    if (_authToken == null || _calendarCreateBusy || _pendingCalendarCreate == null) { throw StateError('Calendar resolution unavailable'); }
    final generation = _sessionGeneration;
    final pending = _pendingCalendarCreate!;
    _calendarCreateBusy = true;
    try {
      await _persistCalendarCreate(generation);
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
      final result = await _inSourceFamily(
          _intentFamily(pending),
          () => requestJson('/calendar/events/creation-resolution', method:'POST', boundAccountId:pending['owner'] as String?, data:{
        ...(pending['body'] as Map<String,dynamic>), 'creationKey':pending['key'],
      }));
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
      if (result is! Map || !['CREATED','ABANDONED'].contains(result['outcome']) ||
          (result['outcome'] == 'CREATED' && result['eventId'] is! String)) {
        throw const FormatException('Invalid resolution acknowledgement');
      }
      await _confirmCalendarCreate(pending, generation);
      return result['outcome'] as String;
    } finally { _calendarCreateBusy = false; }
  }

  bool get hasPendingProfileClaim => _pendingProfileClaim != null;
  String? get pendingProfileClaimTargetId =>
      (_pendingProfileClaim?['body'] as Map<String, dynamic>?)?['targetPersonId'] as String?;

  static final _claimCreationKey = RegExp(
      r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$');

  // The secure record may contain only the initial claim contract. It cannot
  // restore routes, credentials, arbitrary metadata, or an editable retry body.
  static void _validateProfileClaimBody(Map<String, dynamic> body) {
    const fields = {'targetPersonId', 'relationshipDescription', 'statementOfTruth',
      'knownFamilyMembers', 'evidenceAttachments'};
    bool text(dynamic value, int maximum, {bool empty = false}) =>
        value is String && value.length <= maximum && (empty || value.trim().isNotEmpty);
    if (body.keys.any((key) => !fields.contains(key)) ||
        !text(body['targetPersonId'], 128) ||
        !text(body['relationshipDescription'], 2000) ||
        body['statementOfTruth'] != true) {
      throw const FormatException('Invalid profile claim body');
    }
    if (body.containsKey('knownFamilyMembers')) {
      final members = body['knownFamilyMembers'];
      if (members is! List || members.length > 100 || members.any((member) => !text(member, 200, empty: true))) {
        throw const FormatException('Invalid profile claim family references');
      }
    }
    if (body.containsKey('evidenceAttachments')) {
      final attachments = body['evidenceAttachments'];
      final seen = <String>{};
      const types = {'family_photo', 'event_invitation', 'elder_voucher',
        'address_receipt', 'clan_record', 'other'};
      if (attachments is! List || attachments.length > 5) {
        throw const FormatException('Invalid profile claim evidence');
      }
      for (final attachment in attachments) {
        if (attachment is! Map<String, dynamic> ||
            attachment.keys.any((key) => !{'mediaAssetId', 'documentType', 'description'}.contains(key)) ||
            !text(attachment['mediaAssetId'], 128) ||
            !types.contains(attachment['documentType']) ||
            !seen.add(attachment['mediaAssetId'] as String) ||
            (attachment.containsKey('description') && !text(attachment['description'], 1000, empty: true))) {
          throw const FormatException('Invalid profile claim evidence');
        }
      }
    }
    if (utf8.encode(json.encode(body)).length > 32768) {
      throw const FormatException('Profile claim intent exceeds limit');
    }
  }

  /// Persist an account/API-bound immutable identity before native HTTP. A
  /// pending creation must be retried explicitly, never replaced by a new draft.
  /// Bearer-only legacy/test sessions retain memory state until replacement.
  Future<Map<String, dynamic>> createProfileClaim(Map<String, dynamic> body) async {
    if (_authToken == null || _profileClaimBusy || _pendingProfileClaim != null) {
      throw StateError('Profile claim creation unavailable');
    }
    // JSON copy detaches nested lists/maps from the caller before any await.
    final copied = json.decode(json.encode(body)) as Map<String, dynamic>;
    _validateProfileClaimBody(copied);
    if (_refreshToken != null && (chatAccountId == null || chatAccountId!.isEmpty)) {
      throw StateError('Profile claim account unavailable');
    }
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final key = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    _pendingProfileClaim = {'key': key, 'owner': chatAccountId, 'server': baseUrl, 'body': copied,
      if (_requestFamily != null) 'familyId': _requestFamily
    };
    return retryPendingProfileClaim();
  }

  Future<Map<String, dynamic>> retryPendingProfileClaim() => _sendPendingProfileClaim(resolving:false);

  /// Explicitly recover a recorded claim or permanently close its unused retry
  /// identity. This never cancels/deletes an already recorded claim.
  Future<Map<String, dynamic>> resolvePendingProfileClaim() => _sendPendingProfileClaim(resolving:true);

  Future<Map<String, dynamic>> _sendPendingProfileClaim({required bool resolving}) async {
    if (_authToken == null || _profileClaimBusy || _pendingProfileClaim == null) {
      throw StateError('Profile claim retry unavailable');
    }
    final generation = _sessionGeneration;
    final pending = _pendingProfileClaim!;
    if (pending['server'] != baseUrl || pending['owner'] != chatAccountId) {
      throw StateError('Profile claim session changed');
    }
    _profileClaimBusy = true;
    try {
      await _serializeSessionStorage(() async {
        if (generation != _sessionGeneration || _authToken == null) { throw StateError('Session changed'); }
        if (_refreshToken != null) {
          await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!, removalPending: _pushRemovalPending)));
          if (generation != _sessionGeneration) { throw StateError('Session changed'); }
        }
      });
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
      final body = pending['body'] as Map<String, dynamic>;
      final result = await _inSourceFamily(
          _intentFamily(pending),
          () => requestJson(resolving ? '/claims/creation-resolution' : '/claims',
          method: 'POST', boundAccountId: pending['owner'] as String?,
          data: {...body, 'creationKey': pending['key']}));
      if (generation != _sessionGeneration) { throw StateError('Session changed'); }
      if (resolving) {
        if (result is! Map<String,dynamic>) {
          throw const FormatException('Invalid profile claim resolution');
        }
        final outcome = result['outcome'];
        final created = outcome == 'CREATED' && result.length == 2 &&
            result['claimId'] is String && (result['claimId'] as String).trim().isNotEmpty &&
            (result['claimId'] as String).length <= 128;
        final abandoned = outcome == 'ABANDONED' && result.length == 1;
        if (!created && !abandoned) {
          throw const FormatException('Invalid profile claim resolution');
        }
      } else if (result is! Map<String, dynamic> || result['id'] is! String || (result['id'] as String).isEmpty ||
          (result.containsKey('targetPersonId') && result['targetPersonId'] != body['targetPersonId'])) {
        throw const FormatException('Invalid profile claim acknowledgement');
      }
      await _serializeSessionStorage(() async {
        if (generation != _sessionGeneration || _authToken == null || _pendingProfileClaim?['key'] != pending['key']) {
          throw StateError('Session changed');
        }
        // Preserve memory until durable cleanup succeeds. Refresh/push/calendar
        // writes share this queue and cannot resurrect or discard this intent.
        if (_refreshToken != null) {
          await _sessionStore.write(json.encode(_storedSession(_authToken!, _refreshToken!,
              removalPending: _pushRemovalPending, includeProfileClaim: false)));
          if (generation != _sessionGeneration) { throw StateError('Session changed'); }
        }
        _pendingProfileClaim = null;
      });
      return result;
    } finally { _profileClaimBusy = false; }
  }

  static final _disputeId = RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',caseSensitive:false);
  bool get hasPendingDispute => _pendingDispute != null;
  String? get pendingDisputePersonId => (_pendingDispute?['body'] as Map<String,dynamic>?)?['targetPersonId'] as String?;

  static void _validateDisputeBody(Map<String,dynamic> body) {
    if (body.keys.any((key) => !{'targetPersonId','reason','evidenceAttachments'}.contains(key)) ||
        body['targetPersonId'] is! String || !_disputeId.hasMatch(body['targetPersonId'] as String) ||
        body['reason'] is! String || (body['reason'] as String).trim().isEmpty || (body['reason'] as String).length > 4000) {
      throw const FormatException('Unavailable dispute details');
    }
    final evidence = body['evidenceAttachments'];
    if (body.containsKey('evidenceAttachments')) {
      if (evidence is! List || evidence.length > 5) throw const FormatException('Unavailable dispute evidence');
      final ids = <String>{};
      for (final item in evidence) {
        if (item is! Map || item.length != 2 || item['mediaAssetId'] is! String ||
            !_disputeId.hasMatch(item['mediaAssetId'] as String) || !ids.add(item['mediaAssetId'] as String) ||
            !{'family_photo','event_invitation','clan_record'}.contains(item['documentType'])) {
          throw const FormatException('Unavailable dispute evidence');
        }
      }
    }
  }

  Future<Map<String,dynamic>> submitMemberDispute(Map<String,dynamic> body) async {
    if (_authToken == null || chatAccountId == null || _disputeBusy || _pendingDispute != null) throw StateError('Dispute unavailable');
    final copied = json.decode(json.encode(body)) as Map<String,dynamic>;
    _validateDisputeBody(copied);
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2,'0')).join();
    final key = '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    _pendingDispute = {'key':key,'owner':chatAccountId,'server':baseUrl,'body':copied,
      if (_requestFamily != null) 'familyId': _requestFamily
    };
    return retryMemberDispute();
  }

  Future<Map<String,dynamic>> retryMemberDispute() => _sendPendingDispute(resolving:false);
  Future<Map<String,dynamic>> resolveMemberDispute() => _sendPendingDispute(resolving:true);
  Future<Map<String,dynamic>> _sendPendingDispute({required bool resolving}) async {
    if (_authToken == null || _disputeBusy || _pendingDispute == null) throw StateError('Dispute retry unavailable');
    final generation = _sessionGeneration, pending = _pendingDispute!;
    if (pending['owner'] != chatAccountId || pending['server'] != baseUrl) throw StateError('Session changed');
    _disputeBusy = true;
    try {
      await _serializeSessionStorage(() async {
        if (generation != _sessionGeneration || _authToken == null) throw StateError('Session changed');
        if (_refreshToken != null) await _sessionStore.write(json.encode(_storedSession(_authToken!,_refreshToken!,removalPending:_pushRemovalPending)));
        if (generation != _sessionGeneration) throw StateError('Session changed');
      });
      final body = pending['body'] as Map<String,dynamic>;
      final result = await _inSourceFamily(
          _intentFamily(pending),
          () => requestJson('/claims/people/${body['targetPersonId']}/${resolving ? 'dispute-resolution' : 'dispute'}', method:'POST',
        boundAccountId:pending['owner'] as String, data:{'submissionKey':pending['key'],'reason':body['reason'],
          if (body.containsKey('evidenceAttachments')) 'evidenceAttachments':body['evidenceAttachments']}));
      if (generation != _sessionGeneration) throw StateError('Session changed');
      final abandoned=resolving&&result is Map&&result.length==1&&result['outcome']=='ABANDONED';
      final saved=resolving&&result is Map?result['dispute']:result;
      final created=!resolving||(result is Map&&result.length==2&&result['outcome']=='CREATED');
      if (!abandoned && (!created || saved is! Map<String,dynamic> || saved['id'] is! String || !_disputeId.hasMatch(saved['id'] as String) ||
          saved['targetPersonId'] != body['targetPersonId'] || !{'OPEN','UNDER_REVIEW','DISMISSED','RESOLVED'}.contains(saved['status']))) {
        throw const FormatException('Unconfirmed dispute');
      }
      await _serializeSessionStorage(() async {
        if (generation != _sessionGeneration || _authToken == null || _pendingDispute?['key'] != pending['key']) throw StateError('Session changed');
        if (_refreshToken != null) await _sessionStore.write(json.encode(_storedSession(_authToken!,_refreshToken!,removalPending:_pushRemovalPending,includeDispute:false)));
        if (generation != _sessionGeneration) throw StateError('Session changed');
        _pendingDispute = null;
      });
      return result;
    } finally { _disputeBusy = false; }
  }

  // SDK permission and token acquisition are separate from this authenticated
  // transport. Never persist or include provider credentials in error messages.
  Future<dynamic> _pushRegistration(String method, {Map<String, String>? data}) async {
    if (_authToken == null || _authToken!.isEmpty) {
      throw StateError('Push registration requires a session');
    }
    final response = await _send(method, Uri.parse('$baseUrl/notifications/push-registration'),
      body: data == null ? null : json.encode(data), boundSessionGeneration: _sessionGeneration);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Push registration failed (${response.statusCode})');
    }
    try {
      return response.body.isEmpty ? null : json.decode(response.body);
    } on FormatException {
      throw const FormatException('Invalid push registration response');
    }
  }

  Future<Map<String, dynamic>?> getNotificationDeliveryTarget(
    String deliveryId, {
    int? boundSessionGeneration,
    String? boundAccountId,
  }) async {
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    ).hasMatch(deliveryId)) {
      return null;
    }
    final response = await _send(
      'GET',
      Uri.parse('$baseUrl/notifications/deliveries/$deliveryId/target'),
      boundAccountId: boundAccountId,
      boundSessionGeneration: boundSessionGeneration,
    );
    if (boundSessionGeneration != null &&
        boundSessionGeneration != _sessionGeneration) {
      throw StateError('Session changed during request');
    }
    if (boundAccountId != null && chatAccountId != boundAccountId) {
      throw StateError('Request session changed');
    }
    final decoded = _decodeJson(response);
    return decoded is Map<String, dynamic>
        ? decoded
        : (decoded is Map ? Map<String, dynamic>.from(decoded) : null);
  }

  Future<dynamic> registerPushToken(String token, {String? platform}) {
    final resolved = platform ?? (defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID');
    if (!RegExp(r'^[A-Za-z0-9_:.-]{16,500}$').hasMatch(token) || !['ANDROID', 'IOS'].contains(resolved)) {
      throw const FormatException('Invalid push registration');
    }
    final language = pushLanguage;
    return _pushRegistration('PUT', data: {
      'token': token,
      'platform': resolved,
      if (language != null) 'language': language,
    });
  }

  /// The language chosen in the app, for phone alerts. Null until one is chosen.
  String? pushLanguage;

  Future<dynamic> currentPushRegistration() => _pushRegistration('GET');

  Future<dynamic> removePushRegistration() => _pushRegistration('DELETE');

  Future<void> uploadCommunityReel({
    required String owner,
    required int session,
    required String uploadId,
    required String caption,
    required bool commentsEnabled,
    required Uint8List video,
    required void Function(double) onProgress,
  }) async {
    await getMyProfile();
    final token = _authToken;
    if (token == null || chatAccountId != owner || pushSessionGeneration != session) {
      throw StateError('Sign in again to upload this reel');
    }
    final request = _ReelUploadRequest(Uri.parse('$baseUrl/community/reels'), onProgress)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token'
      ..fields.addAll({
        'uploadId': uploadId,
        'caption': caption,
        'commentsEnabled': commentsEnabled.toString(),
      })
      ..files.add(http.MultipartFile.fromBytes('video', video, filename: 'reel.mp4'));
    final response = await _client.send(request).then(http.Response.fromStream).timeout(const Duration(minutes: 3));
    if (chatAccountId != owner || pushSessionGeneration != session) {
      throw StateError('Sign in again to check this upload');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final details = response.headers['content-type']?.contains('application/json') == true
          ? json.decode(response.body)
          : null;
      throw StateError(details is Map && details['message'] is String
          ? details['message'] as String
          : 'Reel upload failed (${response.statusCode})');
    }
  }

  Future<Uint8List> downloadCommunityReel(String id, String owner) async {
    final response = await _send(
      'GET', Uri.parse('$baseUrl/community/reels/$id/video'), boundAccountId: owner,
    );
    if (response.statusCode != 200) {
      throw StateError('Reel unavailable (${response.statusCode})');
    }
    return response.bodyBytes;
  }

  Future<dynamic> communityMedia(String path,String owner,{String method='GET',Map<String,dynamic>? data}) async {
    final response=await _send(method,Uri.parse('$baseUrl/community$path'),body:data==null?null:json.encode(data),boundAccountId:owner);
    if(response.statusCode<200||response.statusCode>=300){throw ApiRequestException(response.statusCode, 'Community image request failed (${response.statusCode})');}
    return method=='GET'?response:json.decode(response.body);
  }

  /// The smaller copy of a chat photo. The server makes it a little after the
  /// photo was sent (503 until then): the photo itself is shown meanwhile.
  Future<Uint8List> downloadChatPhoto(String conversationId, String messageId, String owner) async {
    final response = await _send('GET', Uri.parse('$baseUrl/chat/conversations/$conversationId/messages/$messageId/attachment?variant=display'), boundAccountId: owner);
    if (response.statusCode == 200) return response.bodyBytes;
    if (response.statusCode != 503) throw ApiRequestException(response.statusCode, 'Chat photo unavailable');
    final original = await _send('GET', Uri.parse('$baseUrl/chat/conversations/$conversationId/messages/$messageId/attachment'), boundAccountId: owner);
    if (original.statusCode != 200) throw ApiRequestException(original.statusCode, 'Chat photo unavailable');
    return original.bodyBytes;
  }

  /// The file of a reported chat message, for the one who decides the report.
  /// A photo's smaller copy may not be made yet (503): the photo itself then.
  Future<Uint8List> downloadReportedAttachment(String reportId, String owner,
      {bool photo = false}) async {
    final path = '$baseUrl/chat/reports/${Uri.encodeComponent(reportId)}/attachment';
    var response = await _send(
        'GET', Uri.parse(photo ? '$path?variant=display' : path),
        boundAccountId: owner);
    if (photo && response.statusCode == 503) {
      response = await _send('GET', Uri.parse(path), boundAccountId: owner);
    }
    if (response.statusCode != 200) {
      throw ApiRequestException(response.statusCode, 'Attachment unavailable');
    }
    return response.bodyBytes;
  }

  Future<http.Response> downloadChatAttachment(String conversationId,String messageId,String owner) async {
    final response=await _send('GET',Uri.parse('$baseUrl/chat/conversations/$conversationId/messages/$messageId/attachment'),boundAccountId:owner);
    if(response.statusCode!=200){throw Exception('Attachment unavailable (${response.statusCode})');}
    return response;
  }

  /// Fetches a short-lived signed audio URL for a kept elder answer and
  /// downloads its bytes with the current session.
  Future<http.Response> downloadElderAnswerAudio(String answerId, String owner) async {
    final urlResp = await _send('GET', Uri.parse('$baseUrl/elder-answers/$answerId/audio-url'), boundAccountId: owner);
    if (urlResp.statusCode != 200) { throw Exception('Story audio unavailable (${urlResp.statusCode})'); }
    final data = json.decode(urlResp.body);
    final target = data is Map ? data['url'] : null;
    if (target is! String || !target.startsWith('/elder-answers/')) { throw const FormatException('Invalid audio link'); }
    final response = await _send('GET', Uri.parse(baseUrl).resolve(target), boundAccountId: owner);
    if (response.statusCode != 200) { throw Exception('Story audio unavailable (${response.statusCode})'); }
    return response;
  }

  Future<ChatConnection> openChatConnection() async {
    // A real authenticated request rotates an expired native session before the socket opens.
    await getMyProfile();
    final token = _authToken;
    if (token == null) { throw StateError('Sign in for messaging'); }
    return NativeChatConnection.connect(baseUrl, token);
  }

  // Bilingual search
  Future<List<PersonSummary>> searchPersons({
    String? query,
    String? branchId,
    int? generation,
    int page = 1,
    int limit = 20,
  }) async {
    final params = {
      if (query != null && query.isNotEmpty) 'query': query,
      if (branchId != null && branchId.isNotEmpty) 'branchId': branchId,
      if (generation != null) 'generation': generation.toString(),
      'page': page.toString(),
      'limit': limit.toString(),
    };

    final uri = Uri.parse('$baseUrl/genealogy/search').replace(queryParameters: params);
    final response = await _send('GET', uri);

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      final items = (data['items'] as List)
          .map((item) => PersonSummary.fromJson(item))
          .toList();
      return items;
    } else {
      throw Exception('Search failed (${response.statusCode})');
    }
  }

  // Get person profile details
  Future<PersonDetail> getPerson(String id) async {
    final uri = Uri.parse('$baseUrl/genealogy/people/$id');
    final response = await _send('GET', uri);

    if (response.statusCode == 200) {
      final data = await decodeJsonMaybeCompute(response.body);
      _responseChecks[response]?.call();
      return PersonDetail.fromJson(data);
    } else {
      throw Exception('Could not load details');
    }
  }

  /// "These two may be the same person": only the reviewers are told. Returns
  /// `SENT`, `ALREADY_WAITING` or `ALREADY_CHECKED`.
  Future<String> reportSamePerson(String first, String second,
      {String note = ''}) async {
    final response = await _send(
        'POST', Uri.parse('$baseUrl/genealogy/duplicates/reports'),
        body: json.encode({
          'personAId': first,
          'personBId': second,
          if (note.isNotEmpty) 'note': note,
        }));
    return (_decodeJson(response) as Map<String, dynamic>)['outcome'] as String;
  }

  // Get Interactive tree
  Future<TreeNode> getTree(String id, {int ancestors = 2, int descendants = 2}) async {
    final uri = Uri.parse(
        '$baseUrl/genealogy/people/$id/tree?ancestorGenerations=$ancestors&descendantGenerations=$descendants');
    final response = await _send('GET', uri);

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      return TreeNode.fromJson(data);
    } else {
      throw TreeLoadFailed(response.statusCode);
    }
  }

  /// The children recorded for [id] whom this account may see, from the
  /// smallest tree around them. Offline it is what was last seen.
  Future<Set<String>> recordedChildren(String id) async {
    final path = '/genealogy/people/$id/tree?ancestorGenerations=1&descendantGenerations=1';
    final phone = _phone;
    final epoch = familyPlaces.epoch, generation = _sessionGeneration;
    Object? body;
    try {
      body = await requestJson(path);
    } catch (_) {
      if (epoch != familyPlaces.epoch || generation != _sessionGeneration) {
        rethrow;
      }
      final saved = await phone.lastSeen.get(path);
      if (saved == null) rethrow;
      body = saved.value;
    }
    final children = body is Map ? body['children'] : null;
    return {
      if (children is List)
        for (final child in children)
          if (child is Map && child['id'] is String) child['id'] as String,
    };
  }

  // Milestone 4: Profile Claims
  Future<Map<String, dynamic>> submitProfileClaim({
    required String targetPersonId,
    required String relationshipDescription,
    bool statementOfTruth = true,
    List<Map<String, dynamic>>? evidenceAttachments,
  }) async {
    final uri = Uri.parse('$baseUrl/claims');
    final body = json.encode({
      'targetPersonId': targetPersonId,
      'relationshipDescription': relationshipDescription,
      'statementOfTruth': statementOfTruth,
      if (evidenceAttachments != null) 'evidenceAttachments': evidenceAttachments,
    });
    final response = await _send('POST', uri, body: body);
    if (response.statusCode == 201 || response.statusCode == 200) {
      return json.decode(response.body);
    } else {
      final err = json.decode(response.body);
      throw Exception(err['message'] ?? 'Claim submission failed');
    }
  }

  // Milestone 4: Genealogy Change Requests
  Future<Map<String, dynamic>> submitChangeRequest({
    required String targetPersonId,
    String? waitsForRequestId,
    required String type,
    required Map<String, dynamic> proposedChanges,
    required String reason,
    List<String> evidenceAssetIds = const [],
    String? clientRequestId,
  }) async {
    final uri = Uri.parse('$baseUrl/change-requests');
    final body = json.encode({
      if (waitsForRequestId == null)
        'targetPersonId': targetPersonId
      else
        'waitsForRequestId': waitsForRequestId,
      'type': type,
      'proposedChanges': proposedChanges,
      'reason': reason,
      if (evidenceAssetIds.isNotEmpty) 'evidenceAssetIds': evidenceAssetIds,
      if (clientRequestId != null) 'clientRequestId': clientRequestId,
    });
    final response = await _send('POST', uri, body: body);
    if (response.statusCode == 201 || response.statusCode == 200) {
      return json.decode(response.body);
    } else {
      Object? err;
      try {
        err = json.decode(response.body);
      } catch (_) {}
      throw ApiRequestException(
          response.statusCode,
          err is Map && err['message'] is String
              ? err['message'] as String
              : 'Change request submission failed',
          errorCode: err is Map && err['errorCode'] is String
              ? err['errorCode'] as String
              : null);
    }
  }

  // Milestone 4: Calendar Events
  /// What may be offered for a person: MESSAGE, BIRTH_DATE, INVITE or NONE.
  /// Null when the server could not say.
  Future<String?> messageReach(String personId) async {
    try {
      final result = await requestJson(
          '/chat/reach/${Uri.encodeComponent(personId)}',
          boundAccountId: chatAccountId);
      final action = result is Map ? result['action'] : null;
      return const {'MESSAGE', 'BIRTH_DATE', 'INVITE', 'NONE'}.contains(action)
          ? action as String
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Events whose day is over, newest first.
  Future<List<dynamic>> getPastCalendarEvents() async {
    final result = await requestJson('/calendar/events?when=past',
        boundAccountId: chatAccountId);
    if (result is! List) throw const FormatException('Malformed event list');
    return result;
  }

  Future<List<dynamic>> getCalendarEvents({int? yearBs, int? monthBs}) async {
    final params = {
      if (yearBs != null) 'yearBs': yearBs.toString(),
      if (monthBs != null) 'monthBs': monthBs.toString(),
    };
    final uri = Uri.parse('$baseUrl/calendar/events').replace(queryParameters: params);
    final response = await _send('GET', uri);
    if (response.statusCode == 200) {
      return json.decode(response.body) as List<dynamic>;
    } else {
      throw Exception('Could not load calendar events');
    }
  }

  Future<Map<String, dynamic>> getCalendarEvent(String id) async {
    final result = await requestJson('/calendar/events/${Uri.encodeComponent(id)}');
    if (result is! Map || result['id'] != id || result['title'] is! String) {
      throw const FormatException('Invalid calendar event response');
    }
    return Map<String, dynamic>.from(result);
  }

  /// Who answered an event. Only its organizer or a manager may read it.
  /// Adds guests (from a checked preview) and removes others from an event
  /// that is already published.
  Future<void> changeCalendarGuests(String id,
      {Map<String, dynamic>? add, List<String> removePersonIds = const []}) async {
    await requestJson('/calendar/events/${Uri.encodeComponent(id)}/guests',
        method: 'POST',
        data: {...?add, 'removePersonIds': removePersonIds});
  }

  /// Asks those who have not replied; returns how many were asked.
  Future<int> remindCalendarGuests(String id) async {
    final result = await requestJson(
        '/calendar/events/${Uri.encodeComponent(id)}/remind',
        method: 'POST');
    return result is Map && result['sent'] is int ? result['sent'] as int : 0;
  }

  Future<Map<String, dynamic>> getCalendarEventRoster(String id) async {
    final result = await requestJson('/calendar/events/${Uri.encodeComponent(id)}/roster');
    if (result is! Map ||
        result['eventId'] != id ||
        result['people'] is! List ||
        (result['people'] as List).any((row) =>
            row is! Map ||
            row['displayName'] is! String ||
            row['response'] is! String)) {
      throw const FormatException('Invalid event roster response');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<List<Map<String, dynamic>>> getCalendarEventHistory(String id) async {
    final result = await requestJson('/calendar/events/${Uri.encodeComponent(id)}/history');
    if (result is! List || result.any((row) => row is! Map || row['version'] is! int || row['action'] is! String)) {
      throw const FormatException('Invalid calendar history response');
    }
    return result.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<Map<String, dynamic>> listEventPhotos(
    String eventId,
    String owner, {
    String? before,
  }) async {
    final encodedEvent = Uri.encodeComponent(eventId);
    final query = before == null || before.isEmpty
        ? ''
        : '?before=${Uri.encodeQueryComponent(before)}';
    final result = await requestJson(
      '/calendar/events/$encodedEvent/photos$query',
      boundAccountId: owner,
    );
    if (result is! Map || result['items'] is! List) {
      throw const FormatException('Invalid event photos response');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<String> uploadEventPhoto(
    String eventId,
    String owner, {
    required String clientUploadId,
    required String mimeType,
    required String dataBase64,
  }) async {
    final result = await requestJson(
      '/calendar/events/${Uri.encodeComponent(eventId)}/photos',
      method: 'POST',
      boundAccountId: owner,
      data: {
        'clientUploadId': clientUploadId,
        'mimeType': mimeType,
        'dataBase64': dataBase64,
      },
    );
    if (result is! Map || result['id'] is! String) {
      throw const FormatException('Invalid event photo upload response');
    }
    return result['id'] as String;
  }

  Future<http.Response> downloadEventPhoto(
    String eventId,
    String photoId,
    String owner, {
    required String variant,
  }) =>
      _send(
        'GET',
        Uri.parse(
          '$baseUrl/calendar/events/${Uri.encodeComponent(eventId)}/photos/${Uri.encodeComponent(photoId)}?variant=${Uri.encodeQueryComponent(variant)}',
        ),
        boundAccountId: owner,
      );

  /// A big family's picture; [path] comes from `JoinApi.picturePath`.
  Future<Uint8List> downloadGroupPicture(String path, String owner) async {
    final response =
        await _send('GET', Uri.parse('$baseUrl$path'), boundAccountId: owner);
    if (response.statusCode != 200) {
      throw ApiRequestException(response.statusCode, 'Picture unavailable');
    }
    return response.bodyBytes;
  }

  /// The picture of a published article. [version] only names the copy kept on
  /// the phone; the server always sends the published one.
  Future<http.Response> downloadArticlePicture(
    String articleId,
    String version,
    String owner, {
    required String variant,
  }) =>
      _send(
        'GET',
        Uri.parse(
          '$baseUrl/cultural/content/published/${Uri.encodeComponent(articleId)}/picture?variant=${Uri.encodeQueryComponent(variant)}',
        ),
        boundAccountId: owner,
      );

  Future<void> deleteEventPhoto(
    String eventId,
    String photoId,
    String owner,
  ) async {
    final result = await requestJson(
      '/calendar/events/${Uri.encodeComponent(eventId)}/photos/${Uri.encodeComponent(photoId)}',
      method: 'DELETE',
      boundAccountId: owner,
    );
    if (result is! Map || result['success'] != true) {
      throw const FormatException('Photo removal was not confirmed');
    }
  }

  Future<Map<String, dynamic>> getMyProfile() async {
    final response = await _send('GET', Uri.parse('$baseUrl/profile/me'));
    if (response.statusCode != 200) { throw Exception('Profile load failed (${response.statusCode})'); }
    final value = await decodeJsonMaybeCompute(response.body) ;
    _responseChecks[response]?.call();
    return value as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> completePersonalProfile({
    required String fullName,
    required String nameLanguage,
    required String calendar,
    required String birthDate,
    String? fatherName,
    String? motherName,
    String? gender,
  }) async {
    final result = await requestJson('/profile/onboarding', method: 'POST', data: {
      if (gender != null) 'gender': gender,
      'fullName': fullName,
      'nameLanguage': nameLanguage,
      'birthDate': {'calendar': calendar, 'value': birthDate},
      if (fatherName != null && fatherName.isNotEmpty) 'fatherName': fatherName,
      if (motherName != null && motherName.isNotEmpty) 'motherName': motherName,
    });
    if (result is! Map || result['onboarding'] is! Map ||
        result['onboarding']['completed'] != true) {
      throw const FormatException('Profile save was not confirmed');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String,dynamic>> profilePhotoRequest(String path,String owner,{String method='GET',Map<String,dynamic>? data}) async {
    final response=await _send(method,Uri.parse('$baseUrl/profile$path'),boundAccountId:owner,body:data==null?null:json.encode(data));
    final result=json.decode(response.body);
    if(response.statusCode<200||response.statusCode>=300){throw Exception(result is Map?result['message']??'Photo request failed':'Photo request failed');}
    return Map<String,dynamic>.from(result as Map);
  }
  Future<Uint8List> downloadFamilyPicture(String familyId, String url) =>
      withFamily(familyId, () async {
        final uri = Uri.parse('$baseUrl/').resolve(url);
        final expected = Uri.parse('$baseUrl/families/$familyId/picture');
        if (uri.origin != expected.origin || uri.path != expected.path) {
          throw const FormatException('Family picture unavailable');
        }
        final response = await captureFamily().run(() => _send('GET', uri, boundAccountId: chatAccountId));
        if (response.statusCode != 200) throw StateError('Family picture unavailable');
        return response.bodyBytes;
      });

  Future<http.Response> downloadProfilePhoto(String assetId,String owner) async {
    final response=await _send('GET',Uri.parse('$baseUrl/profile/media/$assetId?variant=thumbnail'),boundAccountId:owner);
    if(response.statusCode!=200){throw Exception('Photo unavailable');}return response;
  }

  /// A relative's thumbnail. The server checks permission every time and
  /// answers 404 for anything the viewer may not see.
  Future<http.Response> downloadPersonPhoto(String personId, String owner) =>
      _send(
          'GET',
          Uri.parse(
              '$baseUrl/genealogy/people/${Uri.encodeComponent(personId)}/photo'),
          boundAccountId: owner);

  /// [seenVersion] is the event version on screen: the server refuses a reply to
  /// a time or venue that has since changed.
  Future<void> rsvpEvent(
    String eventId,
    String response, {
    String? onBehalfOfPersonId,
    int? seenVersion,
    int? partySize,
    bool clearPartySize = false,
  }) async {
    final payload = <String, dynamic>{
      'response': response,
      if (onBehalfOfPersonId != null) 'onBehalfOfPersonId': onBehalfOfPersonId,
      if (seenVersion != null) 'seenVersion': seenVersion,
      if (clearPartySize)
        'partySize': null
      else if (partySize != null)
        'partySize': partySize,
    };
    final result = await _send(
      'POST',
      Uri.parse('$baseUrl/calendar/events/${Uri.encodeComponent(eventId)}/rsvp'),
      body: json.encode(payload),
      boundAccountId: chatAccountId,
    );
    if (result.statusCode != 200 && result.statusCode != 201) {
      String message = 'RSVP failed (${result.statusCode})';
      String? errorCode;
      try {
        final decoded = json.decode(result.body);
        if (decoded is Map) {
          final rawMsg = decoded['message'];
          if (rawMsg is String && rawMsg.trim().isNotEmpty) {
            message = rawMsg.trim();
          }
          final rawCode = decoded['errorCode'];
          if (rawCode is String && rawCode.trim().isNotEmpty) {
            errorCode = rawCode.trim();
          }
        }
      } catch (_) {}
      throw ApiRequestException(result.statusCode, message, errorCode: errorCode);
    }
  }

  /// Bumped when a notice about some event reaches the open app.
  final ValueNotifier<int> eventNotices = ValueNotifier<int>(0);

  // Milestone 4: Update Profile Details & Privacy
  Future<Map<String, dynamic>> updateProfilePrivacy({
    required String profileVisibility,
    required String contactVisibility,
    required String addressVisibility,
  }) async {
    final uri = Uri.parse('$baseUrl/profile/privacy');
    final body = json.encode({
      'profileVisibility': profileVisibility,
      'contactVisibility': contactVisibility,
      'addressVisibility': addressVisibility,
    });
    final response = await _send('PUT', uri, body: body);
    if (response.statusCode == 200) {
      return json.decode(response.body);
    } else {
      throw Exception('Could not update privacy settings');
    }
  }

  Future<Map<String, dynamic>> updateProfileDetails({
    String? occupation,
    String? education,
    String? biography,
    String? currentAddress,
    Map<String, Object>? privacy,
  }) async {
    final uri = Uri.parse('$baseUrl/profile/profile');
    final body = json.encode({
      if (occupation != null) 'occupation': occupation,
      if (education != null) 'education': education,
      if (biography != null) 'biography': biography,
      if (currentAddress != null) 'currentAddress': currentAddress,
      if (privacy != null) 'privacy': privacy,
    });
    final response = await _send('PATCH', uri, body: body);
    if (response.statusCode == 200) {
      return json.decode(response.body);
    } else {
      throw Exception('Could not update profile details');
    }
  }
}

class _ReelUploadRequest extends http.MultipartRequest {
  _ReelUploadRequest(Uri url, this.onProgress) : super('POST', url);

  final void Function(double) onProgress;

  @override
  http.ByteStream finalize() {
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(super.finalize().map((chunk) {
      sent += chunk.length;
      onProgress(sent / total);
      return chunk;
    }));
  }
}

/// A tree request the server refused, with its status.
class TreeLoadFailed implements Exception {
  const TreeLoadFailed(this.status);

  final int status;

  @override
  String toString() => 'Could not load tree';
}
class _FamilyBinding {
  const _FamilyBinding(this.familyId,
      {required this.account,
      required this.generation,
      this.accountWide = false});
  final String? account;
  final int generation;
  final String? familyId;
  final bool accountWide;
}

class _FamilyPhoneData {
  _FamilyPhoneData(this.api, this.account, this._familyId, this.slot)
      : generation = api._sessionGeneration,
        revision = api.familyPlaces.revisionOf(_familyId);
  final int generation, revision;
  final GenealogyApiService api;
  final String? account, _familyId;
  final String slot;
  String? get familyId => _familyId ?? api.familyPlaces.legacyFamilyId;
  bool get valid =>
      api.chatAccountId == account &&
      (api._sessionGeneration == generation || (api._disposed && api._sessionGeneration == generation + 1)) &&
      api.familyPlaces.revisionOf(familyId) == revision &&
      (familyId == null || !api.familyPlaces.ended(familyId!));
  String? owner() => valid ? account : null;
  FamilyTextStore partition(FamilyLocalStore store) =>
      store.partition(slot, valid: () => valid);
  late final lastSeen = LastSeenCache(
      store: partition(api._lastSeenPartitions),
      server: api.baseUrl,
      owner: owner);
  late final photos = PhotoDiskCache(
      store: FamilyPhotoStore(api._photoDiskStore, slot, () => valid),
      server: api.baseUrl,
      owner: owner);
  late final articles = ArticleDrafts(
      store: partition(api._articlePartitions),
      server: api.baseUrl,
      owner: owner);
  late final draft = FamilyDraft(
      store: partition(api._draftPartitions),
      server: api.baseUrl,
      owner: owner);
  late final words = UnsentWords(
      store: partition(api._wordsPartitions),
      server: api.baseUrl,
      owner: owner);
  late final chat = api._makeChatOutbox(
      partition(api._chatPartitions), owner, () => familyId);
  late final rsvps = EventRsvpOutbox(
    store: partition(api._rsvpPartitions),
    server: api.baseUrl,
    currentOwner: owner,
    send: (item, account) => api._inSourceFamily(familyId, () async {
      try {
        await api.rsvpEvent(item.eventId, item.response,
            onBehalfOfPersonId: item.onBehalfOfPersonId,
            seenVersion: item.seenVersion,
            partySize: item.partySize,
            clearPartySize: item.clearPartySize);
      } on ApiRequestException catch (e) {
        throw EventRsvpSendFailure(e.statusCode, errorCode: e.errorCode);
      }
    }),
    onForbidden: (id) async {
      await lastSeen.forget(id);
      await photos.forget(id);
    },
  );
}

/// A source scope that survives selection changes, but never an account change
/// or an ended membership. Authorization still belongs to the server.
class FamilyOperation {
  FamilyOperation._(this._api, this._family, this._account, this._generation)
      : _revision = _api.familyPlaces.revisionOf(_family);
  final int _revision;
  final GenealogyApiService _api;
  final String? _family, _account;
  final int _generation;
  String? get familyId => _family ?? _api.familyPlaces.legacyFamilyId;
  bool get _valid =>
      _api.chatAccountId == _account &&
      _api._sessionGeneration == _generation &&
      _api.familyPlaces.revisionOf(familyId) == _revision &&
      (familyId == null || !_api.familyPlaces.ended(familyId!));
  bool get available => _valid;
  bool get isCurrent =>
      _valid &&
      (!_api.familyPlaces.usesScope ||
          familyId == _api.familyPlaces.chosenFamilyId);
  UnsentWords get unsentWords =>
      _api._inSourceFamilySync(familyId, () => _api.unsentWords);
  LastSeenCache get lastSeen =>
      _api._inSourceFamilySync(familyId, () => _api.lastSeen);
  EventRsvpOutbox get eventRsvpOutbox =>
      _api._inSourceFamilySync(familyId, () => _api.eventRsvpOutbox);
  Future<T> run<T>(Future<T> Function() work) async {
    if (!_valid) throw StateError('Family operation unavailable');
    final value = await _api._inSourceFamily(familyId, work);
    if (!_valid) throw StateError('Family operation changed');
    return value;
  }
}
