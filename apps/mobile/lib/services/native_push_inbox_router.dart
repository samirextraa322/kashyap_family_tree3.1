import 'dart:async';
import 'family_code_join.dart';
import 'genealogy_api_service.dart';

/// The only thing navigation learns from a notification: what kind it is.
enum PushKind {
  other,
  chat,
  newEvent,
  eventCancelled,
  eventChanged,
  eventReply,
  eventReminder,
  birthday,
  linkRequest,
  requestConfirmed,
  notice,
  remembrance,
  eventPhotos,
  postComment,
  familyCodeJoin,
  familyJoin,
  familyCodeJoinApproved,
  familyCodeJoinEnded,
  familyCodeJoinChat,
  familyCodeJoinUndone,
}

/// Fixed wire codes from the server push-kinds.ts contract.
const _pushKinds = <String, PushKind>{
  'chat': PushKind.chat,
  'remembrance': PushKind.remembrance,
  'birthday': PushKind.birthday,
  'new_event': PushKind.newEvent,
  'event_cancelled': PushKind.eventCancelled,
  'event_changed': PushKind.eventChanged,
  'event_reply': PushKind.eventReply,
  'event_reminder': PushKind.eventReminder,
  'event_photos': PushKind.eventPhotos,
  'link_request': PushKind.linkRequest,
  'request_confirmed': PushKind.requestConfirmed,
  'family_join': PushKind.familyJoin,
  'family_code_join_undone': PushKind.familyCodeJoinUndone,
  'family_code_join': PushKind.familyCodeJoin,
  'family_code_join_approved': PushKind.familyCodeJoinApproved,
  'family_code_join_ended': PushKind.familyCodeJoinEnded,
  'family_code_join_chat': PushKind.familyCodeJoinChat,
  'post_comment': PushKind.postComment,
  'notice': PushKind.notice,
  'other': PushKind.other,
};

/// What the server writes on the lock screen, in the one language the member
/// chose, or in both ("Nepali / English") when it does not know which.
const _pushTexts = <(String, String, PushKind)>[
  ('नयाँ आवाज सन्देश',
      'New voice message', PushKind.chat),
  ('नयाँ सन्देश',
      'New message', PushKind.chat),
  ('आज परिवारमा जन्मदिन छ',
      'A family birthday today', PushKind.birthday),
  ('नयाँ पारिवारिक कार्यक्रम',
      'New family event', PushKind.newEvent),
  ('कार्यक्रम रद्द भयो',
      'An event was cancelled', PushKind.eventCancelled),
  ('कार्यक्रममा परिवर्तन',
      'An event changed', PushKind.eventChanged),
  ('कार्यक्रममा नयाँ जवाफ',
      'New reply to an event', PushKind.eventReply),
  ('कार्यक्रमको सम्झना',
      'Family event reminder', PushKind.eventReminder),
  ('कार्यक्रमको जवाफ दिनुहोस्',
      'Please reply to a family event', PushKind.eventReminder),
  ('कार्यक्रमका नयाँ फोटो',
      'New event photos', PushKind.eventPhotos),
  ('पारिवारिक सम्बन्धको अनुरोध',
      'Family connection update', PushKind.linkRequest),
  ('नातेदारले तपाईंको परिवारमा कसैलाई थप्न चाहन्छन्। कृपया हेर्नुहोस्।',
      'A relative wants to add someone to your family. Please check.', PushKind.linkRequest),
  ('तपाईंले पठाएको निम्तो कसैले खोल्नुभयो। कृपया हेर्नुहोस्।',
      'Someone opened your invitation. Please check.', PushKind.linkRequest),
  ('स्वागत छ! तपाईं परिवारमा जोडिनुभयो।',
      'Welcome! You have joined your family.', PushKind.linkRequest),
  ('तपाईंको निम्तोबारे जानकारी आएको छ।',
      'There is news about your invitation.', PushKind.linkRequest),
  ('निम्तो खोल्ने व्यक्तिले अझै तपाईंको जवाफ पर्खिरहनुभएको छ।',
      'Someone is still waiting for you to confirm your invitation.', PushKind.linkRequest),
  ('एक आफन्तले अझै तपाईंको जवाफ पर्खिरहनुभएको छ।',
      'A relative is still waiting for your answer.', PushKind.linkRequest),
  ('परिवारको एउटा खाताबारे हेर्नुपर्ने कुरा छ',
      'Please look at something about a family member’s account', PushKind.linkRequest),
  ('तपाईंको थपाइबारे जानकारी आएको छ',
      'There is news about your addition', PushKind.requestConfirmed),
  ('तपाईंको थप पुष्टि भयो',
      'Your addition was confirmed', PushKind.requestConfirmed),
  ('तपाईंको थप अझै पर्खिरहेको छ। कृपया हेर्नुहोस्।',
      'Your addition is still waiting. Please look.', PushKind.requestConfirmed),
  ('नयाँ सूचना',
      'New notice', PushKind.notice),
  ('परिवारमा सम्झनाको दिन आउँदै छ',
      'A family remembrance is coming up', PushKind.remembrance),
  ('तपाईंको पोस्टमा नयाँ टिप्पणी',
      'New comment on your post', PushKind.postComment),
  ('तपाईंको अनुरोध फेरि पर्खाइमा छ।',
      'Your approval was undone. Your request is waiting again.', PushKind.familyCodeJoinUndone),
  ('परिवारको कोडबाट जोडिन अनुरोध आएको छ।',
      'Someone asked to join with a family code.', PushKind.familyCodeJoin),
  ('तपाईंको अनुरोध स्वीकृत भएको छ।',
      'Your request to join has been approved.', PushKind.familyCodeJoinApproved),
  ('तपाईंको अनुरोधबारे जानकारी आएको छ।',
      'There is news about your request.', PushKind.familyCodeJoinEnded),
  ('तपाईंको अनुरोध समाप्त भएको छ।',
      'Your request to join has ended.', PushKind.familyCodeJoinEnded),
  ('नयाँ सन्देश आएको छ।',
      'You have a new message.', PushKind.familyCodeJoinChat),
];

/// The server sends one fixed line per kind (`push-text.ts`), never a name or
/// a title. Anything unrecognised opens the inbox.
PushKind pushKindOf(String? body, {Object? code}) {
  if (code is String && _pushKinds.containsKey(code)) return _pushKinds[code]!;
  if (body == null) return PushKind.other;
  for (final (nepali, english, kind) in _pushTexts) {
    if (body == nepali || body == english || body.endsWith('/ $english')) {
      return kind;
    }
  }
  return PushKind.other;
}

/// Accepts only an opaque delivery UUID from a push data payload.
String? pushDeliveryIdOf(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  ).hasMatch(trimmed)
      ? trimmed
      : null;
}

/// A source which can also say what kind the last tap and arrival were.
abstract class PushKindSource {
  PushKind get openedKind;
  PushKind get arrivedKind;
}

/// A source which can also supply the opaque deliveryId of the last tap and arrival.
abstract class PushDeliveryIdSource {
  String? get openedDeliveryId;
  String? get arrivedDeliveryId;
}

/// Provider messages are reduced to signals before reaching navigation.
abstract class PushInboxEventSource {
  Future<bool> initialOpen();
  Stream<void> get opened;
  Stream<void> get foreground;
}

/// Retains at most one tap for the current session while its MFA gate loads.
/// No provider payload, credential or private destination is retained here.
class NativePushInboxRouter {
  final GenealogyApiService api;
  final PushInboxEventSource source;
  StreamSubscription<void>? _opened;
  StreamSubscription<void>? _foreground;
  void Function()? _openInbox;
  void Function()? _prompt;
  int? _bindingGeneration;
  int? _pendingGeneration;
  PushKind _kind = PushKind.other;
  String? _deliveryId;
  int? _deliveryGeneration;
  bool _started = false;
  bool _closed = false;

  NativePushInboxRouter(this.api, this.source);

  bool _current(int? generation) => !_closed && generation != null &&
      api.authToken != null && generation == api.pushSessionGeneration;

  /// Call once after the launch session restoration settles, even signed out.
  /// This consumes a cold-launch tap without carrying it into a later sign-in.
  /// The kind of the tap being opened now; read it inside `openInbox`.
  PushKind get openedKind => _kind;

  /// The opaque deliveryId of the tap being opened now, bound to the session that received it.
  String? get openedDeliveryId => _current(_deliveryGeneration) ? _deliveryId : null;

  /// The kind of the message which just arrived; read it inside `prompt`.
  PushKind get arrivedKind {
    final from = source;
    return from is PushKindSource ? (from as PushKindSource).arrivedKind : PushKind.other;
  }

  /// The opaque deliveryId of the message which just arrived; read it inside `prompt`.
  String? get arrivedDeliveryId {
    final from = source;
    return from is PushDeliveryIdSource ? (from as PushDeliveryIdSource).arrivedDeliveryId : null;
  }

  void showing(PushKind kind) => _kind = kind;

  PushKind get _sourceKind {
    final from = source;
    return from is PushKindSource ? (from as PushKindSource).openedKind : PushKind.other;
  }

  String? get _sourceDeliveryId {
    final from = source;
    return from is PushDeliveryIdSource ? (from as PushDeliveryIdSource).openedDeliveryId : null;
  }

  Future<void> start() async {
    if (_started || _closed) { return; }
    _started = true;
    final generation = api.authToken == null ? null : api.pushSessionGeneration;
    try {
      _opened = source.opened.listen((_) {
        api.newsArrived(push: true);
        _tap(api.authToken == null ? null : api.pushSessionGeneration);
      }, onError: (Object _) {});
      _foreground = source.foreground.listen((_) {
        api.newsArrived(push: true);
        if (_current(_bindingGeneration)) {
          // An open event page reads itself again.
          if (const {PushKind.newEvent, PushKind.eventCancelled, PushKind.eventChanged,
              PushKind.eventReply}.contains(arrivedKind)) {
            api.eventNotices.value++;
          }
          if (const {
            PushKind.familyCodeJoin,
            PushKind.familyCodeJoinApproved,
            PushKind.familyCodeJoinEnded,
            PushKind.familyCodeJoinChat,
            PushKind.familyCodeJoinUndone,
          }.contains(arrivedKind)) {
            familyCodeJoinStatusPulse.value++;
          }
          _prompt?.call();
        }
      }, onError: (Object _) {});
      final opened = await source.initialOpen().timeout(const Duration(seconds: 10));
      if (opened) {
        api.newsArrived(push: true);
        _tap(generation);
      }
    } catch (_) { /* Ordinary startup remains available without provider events. */ }
  }

  void _tap(int? generation) {
    if (!_current(generation)) { return; }
    _kind = _sourceKind;
    _deliveryId = _sourceDeliveryId;
    _deliveryGeneration = generation;
    if (_bindingGeneration == generation && _openInbox != null) {
      _openInbox!();
    } else {
      _pendingGeneration = generation;
    }
  }

  /// Attach only from the child of the completed authenticator gate.
  void Function() attach({required void Function() openInbox, required void Function() prompt}) {
    final generation = api.authToken == null ? null : api.pushSessionGeneration;
    _bindingGeneration = generation;
    _openInbox = openInbox;
    _prompt = prompt;
    if (_current(generation) && _pendingGeneration == generation) {
      _pendingGeneration = null;
      openInbox();
    } else {
      _pendingGeneration = null;
      if (!_current(_deliveryGeneration)) {
        _deliveryId = null;
        _deliveryGeneration = null;
      }
    }
    return () {
      if (identical(_openInbox, openInbox)) {
        _bindingGeneration = null;
        _openInbox = null;
        _prompt = null;
      }
    };
  }

  Future<void> close() async {
    _closed = true;
    _pendingGeneration = null;
    _bindingGeneration = null;
    _deliveryId = null;
    _deliveryGeneration = null;
    _openInbox = null;
    _prompt = null;
    await _opened?.cancel();
    await _foreground?.cancel();
  }
}
