import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'native_push_lifecycle.dart';
import 'native_push_inbox_router.dart';

// These are Firebase app identifiers, not server credentials. They must match
// the approved native bundle/application IDs before enabling push on a device.
const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
const _appId = String.fromEnvironment('FIREBASE_APP_ID');
const _senderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

bool get firebasePushConfigured => !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) &&
    _apiKey.isNotEmpty && _appId.isNotEmpty && _senderId.isNotEmpty && _projectId.isNotEmpty;

class FirebasePushSource implements PushTokenSource, PushInboxEventSource, PushKindSource, PushDeliveryIdSource {
  Future<void>? _initialization;
  PushKind _opened = PushKind.other;
  PushKind _arrived = PushKind.other;
  String? _openedDeliveryId;
  String? _arrivedDeliveryId;

  @override
  PushKind get openedKind => _opened;
  @override
  PushKind get arrivedKind => _arrived;
  @override
  String? get openedDeliveryId => _openedDeliveryId;
  @override
  String? get arrivedDeliveryId => _arrivedDeliveryId;

  Future<void> _initialize() async {
    if (!firebasePushConfigured) { throw StateError('Push is not configured'); }
    _initialization ??= Firebase.initializeApp(options: const FirebaseOptions(
      apiKey: _apiKey, appId: _appId, messagingSenderId: _senderId, projectId: _projectId,
    )).then<void>((_) {});
    try { await _initialization; }
    catch (_) { _initialization = null; rethrow; }
  }

  @override
  Future<bool> permissionGranted({bool request = false}) async {
    await _initialize();
    final messaging = FirebaseMessaging.instance;
    final settings = request
        ? await messaging.requestPermission(alert: true, badge: true, sound: true)
        : await messaging.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> currentToken() async {
    await _initialize();
    // APNs registration is asynchronous. Retry on the next app resume if it
    // has not arrived; never call getToken ahead of APNs on Apple platforms.
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        await FirebaseMessaging.instance.getAPNSToken() == null) { return null; }
    await FirebaseMessaging.instance.setAutoInitEnabled(true);
    return FirebaseMessaging.instance.getToken();
  }

  @override
  Stream<String> get tokenChanges => FirebaseMessaging.instance.onTokenRefresh;

  @override
  Future<bool> initialOpen() async {
    await _initialize();
    final message = await FirebaseMessaging.instance.getInitialMessage();
    if (message == null) { return false; }
    _opened = pushKindOf(message.notification?.body, code: message.data['kind']);
    _openedDeliveryId = pushDeliveryIdOf(message.data['deliveryId']);
    return true;
  }

  // Reduce to the kind of update and opaque deliveryId at the SDK boundary:
  // no title, body, or other data map keys go further.
  @override
  Stream<void> get opened => FirebaseMessaging.onMessageOpenedApp.map<void>((message) {
    _opened = pushKindOf(message.notification?.body, code: message.data['kind']);
    _openedDeliveryId = pushDeliveryIdOf(message.data['deliveryId']);
  });

  @override
  Stream<void> get foreground => FirebaseMessaging.onMessage.map<void>((message) {
    _arrived = pushKindOf(message.notification?.body, code: message.data['kind']);
    _arrivedDeliveryId = pushDeliveryIdOf(message.data['deliveryId']);
  });

  @override
  Future<void> stop() async {
    if (_initialization != null) {
      await _initialize();
      await FirebaseMessaging.instance.setAutoInitEnabled(false);
    }
  }
}
