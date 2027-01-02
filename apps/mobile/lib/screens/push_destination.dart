import 'package:flutter/material.dart';

import '../services/family_code_join.dart';
import '../services/genealogy_api_service.dart';
import '../services/native_push_inbox_router.dart';
import 'branches/branch_detail_screen.dart';
import 'calendar_event_detail_screen.dart';
import 'chat_screen.dart';
import 'community/community_comments_screen.dart';
import 'family_code_join/family_code_chat_screen.dart';
import 'family_code_join/half_approved_shell.dart';
import 'family_events_screen.dart';
import 'family_group_screen.dart';
import 'joins/big_family_screen.dart';
import 'joins/join_detail_screen.dart';
import 'joins/joins_screen.dart';
import 'link_requests_screen.dart';
import 'my_change_requests_screen.dart';
import 'new_family/distant_join_flows.dart';
import 'official_notices_screen.dart';
import 'person_detail_screen.dart';

/// The page of the household branch a notice is about, opened in that branch's
/// own family; null when the server named none. The page itself says so when the
/// branch may no longer be opened.
Future<WidgetBuilder?> branchNoticePage(
    GenealogyApiService api, Object? branch) async {
  if (branch is! Map) return null;
  final id = pushDeliveryIdOf(branch['id']), family = branch['familyId'];
  if (id == null) return null;
  final places = api.familyPlaces;
  if (family is String &&
      places.usesScope &&
      places.contains(family) &&
      places.chosenFamilyId != family) {
    await places.choose(family);
  }
  return (_) => BranchDetailScreen(api: api, branchId: id);
}

/// The page about joining through a shared ancestor: one request, all of them,
/// or the big family; in the named family when the server names one.
Future<WidgetBuilder> joinNoticePage(GenealogyApiService api,
    {Object? joinId, Object? familyId, bool group = false}) async {
  final family = familyId is String ? familyId : null;
  final places = api.familyPlaces;
  if (family != null &&
      places.usesScope &&
      places.contains(family) &&
      places.chosenFamilyId != family) {
    await places.choose(family);
  }
  // A notice can outlive the switch: then there is no such page to open.
  if (!(await api.capabilities()).familyCommonAncestor) {
    return (_) => FamilyGroupScreen(api: api);
  }
  final id = pushDeliveryIdOf(joinId);
  if (group) return (_) => BigFamilyScreen(api: api, familyId: family);
  if (id != null) {
    return (_) => JoinDetailScreen(api: api, joinId: id, familyId: family);
  }
  return (_) => JoinsScreen(api: api, familyId: family);
}

/// The page a tapped notification is about, or null for the inbox.
///
/// When [deliveryId] is available, ask the server for the exact target first
/// (within 3 seconds). If the server refuses (401/403/404) or reports `inbox`,
/// open the inbox rather than guessing. On timeout or network failure, fall
/// back to matching what this account has unread.
Future<WidgetBuilder?> pushDestination(
    GenealogyApiService api, PushKind kind, {String? deliveryId}) async {
  final generation = api.pushSessionGeneration;
  final account = api.chatAccountId;
  bool stillCurrent() =>
      api.authToken != null && api.pushSessionGeneration == generation;

  final validDeliveryId = pushDeliveryIdOf(deliveryId);
  if (validDeliveryId != null && api.authToken != null) {
    try {
      final target = await api
          .getNotificationDeliveryTarget(
            validDeliveryId,
            boundSessionGeneration: generation,
            boundAccountId: account,
          )
          .timeout(const Duration(seconds: 3));
      if (!stillCurrent()) return null;
      if (target != null) {
        final targetKind = target['kind'];
        final targetId = pushDeliveryIdOf(target['id']);
        if (targetKind == 'inbox') return null;
        if (targetKind == 'familyConnections') {
          return (_) => LinkRequestsScreen(api: api);
        }
        if (targetKind == 'familyJoin' ||
            targetKind == 'familyJoins' ||
            targetKind == 'familyGroup') {
          return await joinNoticePage(api,
              joinId: targetKind == 'familyJoin' ? target['id'] : null,
              familyId: target['familyId'],
              group: targetKind == 'familyGroup');
        }
        if (targetKind == 'secondYes') {
          return (_) => SecondYesFlowScreen(api: api);
        }
        if (targetKind == 'family') {
          final branch = await branchNoticePage(api, target['branch']);
          if (!stillCurrent()) return null;
          if (branch != null) return branch;
        }
        // "To review" and "Waiting for a place" are on My family.
        // For ended/chat/undone family-code notices the generic 'family' target
        // falls through below so the applicant lands on their own page.
        final specificCodeNotice = const {
          PushKind.familyCodeJoinEnded,
          PushKind.familyCodeJoinChat,
          PushKind.familyCodeJoinUndone,
        }.contains(kind);
        if ((targetKind == 'family' && !specificCodeNotice) ||
            targetKind == 'toReview' ||
            targetKind == 'waitingForPlace') {
          return (_) => FamilyGroupScreen(api: api);
        }
        if (targetKind == 'myRequests') {
          return (_) => MyChangeRequestsScreen(api: api);
        }
        if (targetKind == 'event' && targetId != null) {
          return (_) => CalendarEventDetailScreen(
              api: api,
              eventId: targetId,
              showPhotos: kind == PushKind.eventPhotos);
        }
        if (targetKind == 'post' && targetId != null) {
          final post = await loadCommunityPost(api, targetId);
          if (!stillCurrent()) return null;
          return (_) => CommunityCommentsScreen(api: api, post: post);
        }
        if (targetKind == 'remembrance' && targetId != null) {
          return (_) =>
              PersonDetailScreen(apiService: api, personId: targetId);
        }
        if (targetKind == 'chat' && targetId != null) {
          if (account == null) return null;
          final rows = await api.requestJson('/chat/conversations',
              boundAccountId: account);
          if (!stillCurrent()) return null;
          if (rows is List) {
            for (final row in rows.whereType<Map>()) {
              if (row['id'] == targetId && row['isParticipant'] == true) {
                return (_) => ChatConversationScreen(
                    api: api, conversation: row, userId: account);
              }
            }
          }
          return null;
        }
      }
    } on ApiRequestException catch (error) {
      if (error.statusCode == 401 ||
          error.statusCode == 403 ||
          error.statusCode == 404) {
        return null;
      }
      // Transient server failure: fall back to the unread guess below.
    } on StateError {
      return null;
    } catch (_) {
      // Timeout or network failure: fall back to the unread guess below.
    }
    if (!stillCurrent()) return null;
  }

  const eventActions = {
    PushKind.newEvent: ['CALENDAR_EVENT_CREATED'],
    PushKind.eventCancelled: ['CALENDAR_EVENT_CANCELLED'],
    PushKind.eventChanged: ['CALENDAR_EVENT_UPDATED'],
    PushKind.eventReply: ['CALENDAR_EVENT_RSVP_CHANGED'],
    PushKind.eventReminder: [
      'CALENDAR_EVENT_DAY_REMINDER',
      'CALENDAR_EVENT_REMINDER_DUE',
      'CALENDAR_EVENT_RSVP_REMINDER'
    ],
    PushKind.eventPhotos: ['CALENDAR_EVENT_PHOTOS_ADDED'],
  };
  try {
    switch (kind) {
      case PushKind.other:
      // Without the server's answer there is no knowing whose: the inbox.
      case PushKind.remembrance:
      case PushKind.postComment:
        return null;
      case PushKind.familyJoin:
        return await joinNoticePage(api);
      case PushKind.familyCodeJoin:
      case PushKind.familyCodeJoinApproved:
        familyCodeJoinStatusPulse.value++;
        return (_) => FamilyGroupScreen(api: api);
      case PushKind.familyCodeJoinEnded:
        familyCodeJoinStatusPulse.value++;
        final items = await loadMyFamilyCodeJoinRequests(api);
        if (!stillCurrent()) return null;
        final ended = items.where((r) => r.status.isEnded).firstOrNull;
        if (ended == null) return null;
        return (context) => HalfApprovedShell(
              api: api,
              initialRequest: ended,
              enablePolling: false,
              onApproved: () {
                familyCodeJoinStatusPulse.value++;
                Navigator.maybeOf(context)?.pop();
              },
              onEnded: (_) {
                familyCodeJoinStatusPulse.value++;
                Navigator.maybeOf(context)?.pop();
              },
              onSignOut: api.logout,
            );
      case PushKind.familyCodeJoinUndone:
        familyCodeJoinStatusPulse.value++;
        final items = await loadMyFamilyCodeJoinRequests(api);
        if (!stillCurrent()) return null;
        final waiting = items.where((r) => r.status.isWaiting).firstOrNull;
        if (waiting == null) return null;
        return (context) => HalfApprovedShell(
              api: api,
              initialRequest: waiting,
              onApproved: () {
                familyCodeJoinStatusPulse.value++;
                Navigator.maybeOf(context)?.pop();
              },
              onEnded: (_) {
                familyCodeJoinStatusPulse.value++;
                Navigator.maybeOf(context)?.pop();
              },
              onSignOut: api.logout,
            );
      case PushKind.familyCodeJoinChat:
        familyCodeJoinStatusPulse.value++;
        final items = await loadMyFamilyCodeJoinRequests(api);
        if (!stillCurrent()) return null;
        final waiting = items.where((r) => r.status.isWaiting).firstOrNull;
        if (waiting == null) {
          // No own waiting request: recipient is a reviewing admin.
          return (_) => FamilyGroupScreen(api: api);
        }
        try {
          final threads = await loadFamilyCodeJoinChats(api, waiting.id);
          if (!stillCurrent()) return null;
          if (threads.length == 1) {
            final single = threads.single;
            return (_) => FamilyCodeChatScreen(
                  api: api,
                  requestId: waiting.id,
                  isAdmin: false,
                  withUserId: single.otherUserId,
                );
          }
        } catch (_) {
          // Fall back calmly to the applicant's waiting shell.
        }
        return (context) => HalfApprovedShell(
              api: api,
              initialRequest: waiting,
              onApproved: () {
                familyCodeJoinStatusPulse.value++;
                Navigator.maybeOf(context)?.pop();
              },
              onEnded: (_) {
                familyCodeJoinStatusPulse.value++;
                Navigator.maybeOf(context)?.pop();
              },
              onSignOut: api.logout,
            );
      case PushKind.linkRequest:
        return (_) => LinkRequestsScreen(api: api);
      case PushKind.requestConfirmed:
        return (_) => MyChangeRequestsScreen(api: api);
      case PushKind.notice:
        return (_) => OfficialNoticesScreen(apiService: api);
      case PushKind.birthday:
        return (_) => FamilyEventsScreen(api: api, showBackButton: true);
      case PushKind.chat:
        if (account == null) return null;
        final rows = await api.requestJson('/chat/conversations',
            boundAccountId: account);
        if (!stillCurrent()) return null;
        final unread = [
          if (rows is List)
            for (final row in rows.whereType<Map>())
              if (row['unreadCount'] is int &&
                  (row['unreadCount'] as int) > 0 &&
                  row['isParticipant'] == true &&
                  row['id'] is String)
                row
        ];
        if (unread.length != 1) return (_) => ChatScreen(apiService: api);
        return (_) => ChatConversationScreen(
            api: api, conversation: unread.single, userId: account);
      case PushKind.newEvent:
      case PushKind.eventCancelled:
      case PushKind.eventChanged:
      case PushKind.eventReply:
      case PushKind.eventReminder:
      case PushKind.eventPhotos:
        final page =
            await api.requestJson('/notifications', boundAccountId: account);
        if (!stillCurrent()) return null;
        final ids = <String>{
          if (page is Map && page['items'] is List)
            for (final item in (page['items'] as List).whereType<Map>())
              if (item['readAt'] == null &&
                  eventActions[kind]!.contains(item['action']) &&
                  item['calendarEventId'] is String)
                item['calendarEventId'] as String
        };
        if (ids.length != 1) return null;
        return (_) => CalendarEventDetailScreen(
            api: api,
            eventId: ids.single,
            showPhotos: kind == PushKind.eventPhotos);
    }
  } catch (_) {
    // No signal, or refused: the inbox says so for itself.
    return null;
  }
}
