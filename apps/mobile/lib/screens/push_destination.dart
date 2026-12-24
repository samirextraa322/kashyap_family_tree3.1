import 'package:flutter/material.dart';

import '../services/genealogy_api_service.dart';
import '../services/native_push_inbox_router.dart';
import 'calendar_event_detail_screen.dart';
import 'chat_screen.dart';
import 'family_events_screen.dart';
import 'link_requests_screen.dart';
import 'official_notices_screen.dart';

/// The page a tapped notification is about, or null for the inbox.
///
/// A push carries no subject, only its kind. The subject is taken from what
/// this account has unread, and only when exactly one thing fits; otherwise the
/// list is shown rather than a guess.
Future<WidgetBuilder?> pushDestination(
    GenealogyApiService api, PushKind kind) async {
  const eventActions = {
    PushKind.newEvent: ['CALENDAR_EVENT_CREATED'],
    PushKind.eventCancelled: ['CALENDAR_EVENT_CANCELLED'],
    PushKind.eventChanged: ['CALENDAR_EVENT_UPDATED'],
    PushKind.eventReply: ['CALENDAR_EVENT_RSVP_CHANGED'],
    PushKind.eventReminder: [
      'CALENDAR_EVENT_DAY_REMINDER',
      'CALENDAR_EVENT_REMINDER_DUE'
    ],
  };
  try {
    switch (kind) {
      case PushKind.other:
        return null;
      case PushKind.linkRequest:
        return (_) => LinkRequestsScreen(api: api);
      case PushKind.notice:
        return (_) => OfficialNoticesScreen(apiService: api);
      case PushKind.birthday:
        return (_) => FamilyEventsScreen(api: api, showBackButton: true);
      case PushKind.chat:
        final account = api.chatAccountId;
        if (account == null) return null;
        final rows = await api.requestJson('/chat/conversations',
            boundAccountId: account);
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
        final page = await api.requestJson('/notifications');
        final ids = <String>{
          if (page is Map && page['items'] is List)
            for (final item in (page['items'] as List).whereType<Map>())
              if (item['readAt'] == null &&
                  eventActions[kind]!.contains(item['action']) &&
                  item['calendarEventId'] is String)
                item['calendarEventId'] as String
        };
        if (ids.length != 1) return null;
        return (_) =>
            CalendarEventDetailScreen(api: api, eventId: ids.single);
    }
  } catch (_) {
    // No signal, or refused: the inbox says so for itself.
    return null;
  }
}
