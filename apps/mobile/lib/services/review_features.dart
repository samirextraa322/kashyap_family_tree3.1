import 'package:flutter/foundation.dart';

const offlineReview = kDebugMode && bool.fromEnvironment('ENABLE_DEV_PREVIEW');

/// Build permits (ADR-0010). They default on, and a store build can force a
/// feature off. A permit never enables a feature; the server capability does.
const communityReelsPermitted =
    bool.fromEnvironment('ENABLE_COMMUNITY_REELS', defaultValue: true);
const chatCallsPermitted =
    bool.fromEnvironment('ENABLE_CHAT_CALL_SIGNALING', defaultValue: true);

/// Features the server has enabled for this member, already narrowed by the
/// build permits. Anything unknown or unreadable is treated as off.
class Capabilities {
  final bool communityReels, chatCalls, chatVoiceMessages, bsConversionApproved;

  /// Family codes can be made and used.
  final bool familyCodes;

  /// A member can send a close relative a link to join.
  final bool relativeInvites;

  /// A relative can show a QR code that lets the person beside them in.
  final bool qrJoin;

  /// Anybody not yet in a family can start one, and a family has its page.
  final bool familiesStart;

  /// Two families can be connected through a marriage.
  final bool familiesConnect;

  /// Family branches from an ancestor (list, create, privacy, history, rescue).
  final bool familyBranches;

  /// PLACE-46: distant relatives (second yes, step-by-step path) and "place not known yet".
  final bool familyDistantJoin;

  /// CODE-50: join with a family code + half-approved stage (decisions 23 & 24).
  final bool familyCodeJoin;

  /// Several families joined through a shared ancestor.
  final bool familyCommonAncestor;

  /// Signing in needs an invite, so a member can allow a relative by email.
  /// A server that does not say so has open sign-in.
  final bool accessInvitesEnforced;

  /// Optional public help email configured on the server; null while not set up.
  final String? publicHelpEmail;
  /// The yearly remembrance day. While off the app shows none of it.
  final bool shraddhaReminders;

  /// DAYS-116: events with a list of days or programs.
  final bool eventDays;
  const Capabilities({
    this.communityReels = false,
    this.chatCalls = false,
    this.chatVoiceMessages = false,
    this.bsConversionApproved = false,
    this.familyCodes = false,
    this.relativeInvites = false,
    this.qrJoin = false,
    this.familiesStart = false,
    this.familiesConnect = false,
    this.familyBranches = false,
    this.familyDistantJoin = false,
    this.familyCodeJoin = false,
    this.familyCommonAncestor = false,
    this.accessInvitesEnforced = false,
    this.publicHelpEmail,
    this.shraddhaReminders = false,
    this.eventDays = false,
  });
  static const none = Capabilities();

  factory Capabilities.fromServer(Object? body) {
    if (body is! Map) return none;
    final rawHelp = body['publicHelpEmail'];
    final help = rawHelp is String && rawHelp.trim().isNotEmpty ? rawHelp.trim() : null;
    return Capabilities(
      communityReels: communityReelsPermitted && body['communityReels'] == true,
      chatCalls: chatCallsPermitted && body['chatCalls'] == true,
      chatVoiceMessages: body['chatVoiceMessages'] == true,
      bsConversionApproved: body['bsConversionApproved'] == true,
      familyCodes: body['familyCodes'] == true,
      relativeInvites: body['relativeInvites'] == true,
      qrJoin: body['qrJoin'] == true,
      familiesStart: body['familiesStart'] == true,
      familiesConnect: body['familiesConnect'] == true,
      familyBranches: body['familyBranches'] == true,
      familyDistantJoin: body['familyDistantJoin'] == true,
      familyCodeJoin: body['familyCodeJoin'] == true,
      familyCommonAncestor: body['familyCommonAncestor'] == true,
      accessInvitesEnforced: body['accessInvitesEnforced'] == true,
      publicHelpEmail: help,
      shraddhaReminders: body['shraddhaReminders'] == true,
      eventDays: body['eventDays'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Capabilities &&
          communityReels == other.communityReels &&
          chatCalls == other.chatCalls &&
          chatVoiceMessages == other.chatVoiceMessages &&
          bsConversionApproved == other.bsConversionApproved &&
          familyCodes == other.familyCodes &&
          relativeInvites == other.relativeInvites &&
          qrJoin == other.qrJoin &&
          familiesStart == other.familiesStart &&
          familiesConnect == other.familiesConnect &&
          familyBranches == other.familyBranches &&
          familyDistantJoin == other.familyDistantJoin &&
          familyCodeJoin == other.familyCodeJoin &&
          familyCommonAncestor == other.familyCommonAncestor &&
          accessInvitesEnforced == other.accessInvitesEnforced &&
          publicHelpEmail == other.publicHelpEmail &&
          shraddhaReminders == other.shraddhaReminders &&
          eventDays == other.eventDays;

  @override
  int get hashCode => Object.hashAll([
        communityReels,
        chatCalls,
        chatVoiceMessages,
        bsConversionApproved,
        familyCodes,
        relativeInvites,
        qrJoin,
        familiesStart,
        familiesConnect,
        familyBranches,
        familyDistantJoin,
        familyCodeJoin,
        familyCommonAncestor,
        accessInvitesEnforced,
        publicHelpEmail,
        shraddhaReminders,
        eventDays,
      ]);
}
