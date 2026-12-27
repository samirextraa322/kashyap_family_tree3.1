import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/content_report_dialog.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';
import 'family_code_tree_view.dart';

/// Shared chat screen for Stage 1 requester <-> active family admin and
/// admin <-> Stage 1 requester. Supports send, block/unblock, and report.
class FamilyCodeChatScreen extends StatefulWidget {
  const FamilyCodeChatScreen({
    super.key,
    required this.api,
    required this.requestId,
    required this.isAdmin,
    this.withUserId,
    this.titleHint,
    this.initialDetail,
  });

  final GenealogyApiService api;
  final String requestId;
  final bool isAdmin;
  final String? withUserId;
  final String? titleHint;
  final FamilyCodeJoinChatDetail? initialDetail;

  @override
  State<FamilyCodeChatScreen> createState() => _FamilyCodeChatScreenState();
}

class _FamilyCodeChatScreenState extends State<FamilyCodeChatScreen> {
  final _draft = TextEditingController();
  late final int _session;
  FamilyCodeJoinChatDetail? _detail;
  bool _loading = true;
  bool _sending = false;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    if (widget.initialDetail != null) {
      _detail = widget.initialDetail;
      _loading = false;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = widget.isAdmin
          ? await loadAdminFamilyCodeJoinChat(widget.api, widget.requestId)
          : await loadFamilyCodeJoinChatDetail(
              widget.api,
              widget.requestId,
              withUserId: widget.withUserId,
            );
      if (!_current) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _loading = false;
        _error = familyCodeJoinErrorText(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    if (text.isEmpty || _sending || !_current) return;
    setState(() => _sending = true);
    try {
      final sent = widget.isAdmin
          ? await sendAdminFamilyCodeJoinChat(
              widget.api,
              widget.requestId,
              text: text,
            )
          : await sendFamilyCodeJoinChatMessage(
              widget.api,
              widget.requestId,
              text: text,
              withUserId: widget.withUserId ?? _detail?.otherUserId,
            );
      if (!_current || !mounted) return;
      _draft.clear();
      setState(() {
        _sending = false;
        final cur = _detail;
        if (cur != null) {
          _detail = FamilyCodeJoinChatDetail(
            conversationId: cur.conversationId,
            otherUserId: cur.otherUserId,
            otherNameNe: cur.otherNameNe,
            otherNameEn: cur.otherNameEn,
            blocked: cur.blocked,
            blockedByMe: cur.blockedByMe,
            canWrite: cur.canWrite,
            messages: [...cur.messages, sent],
          );
        }
      });
    } catch (error) {
      if (!_current || !mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  Future<void> _toggleBlock() async {
    final detail = _detail;
    if (detail == null || !_current) return;
    final nextBlock = !detail.blockedByMe;
    try {
      if (widget.isAdmin) {
        await blockAdminFamilyCodeJoinChat(
          widget.api,
          widget.requestId,
          block: nextBlock,
        );
      } else {
        await blockFamilyCodeJoinChat(
          widget.api,
          widget.requestId,
          block: nextBlock,
          withUserId: detail.otherUserId,
        );
      }
      if (!_current || !mounted) return;
      await _load();
    } catch (error) {
      if (!_current || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  Future<void> _reportMessage(FamilyCodeJoinChatMessage message) async {
    final reason = await askContentReportReason(
      context,
      titleNe: 'सन्देश रिपोर्ट गर्नुहोस्',
      titleEn: 'Report message',
      hintNe: 'व्यवस्थापकले यो सन्देश हेर्नुहुनेछ।',
      hintEn: 'An admin will review this message.',
    );
    if (reason == null || !_current || !mounted) return;
    try {
      if (widget.isAdmin) {
        await reportAdminFamilyCodeJoinMessage(
          widget.api,
          widget.requestId,
          message.id,
          reason: reason,
        );
      } else {
        await reportFamilyCodeJoinMessage(
          widget.api,
          widget.requestId,
          message.id,
          reason: reason,
          withUserId: _detail?.otherUserId,
        );
      }
      if (!_current || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.launchText(
              ne: 'रिपोर्ट पठाइयो। धन्यवाद।',
              en: 'Report sent. Thank you.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (!_current || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final detail = _detail;
    final title = detail?.otherName(nepali: nepali) ??
        widget.titleHint ??
        copy(ne: 'व्यवस्थापकसँग कुरा', en: 'Message admin');

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (detail != null)
            PopupMenuButton<String>(
              icon: const AppIcon(AppGlyph.more, size: 22),
              tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
              onSelected: (value) {
                if (value == 'block') _toggleBlock();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'block',
                  child: Text(
                    detail.blockedByMe
                        ? copy(ne: 'फेरि सन्देश खोल्नुहोस्', en: 'Unblock')
                        : copy(ne: 'रोक्नुहोस्', en: 'Block'),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: _loading
          ? const Padding(
              padding: EdgeInsets.all(20),
              child: FamilyLoadingBody(cardCount: 1, showRows: true),
            )
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: FamilyErrorCard(message: _error!, onRetry: _load),
                )
              : Column(
                  children: [
                    if (detail != null && detail.blocked)
                      Container(
                        width: double.infinity,
                        color: colors.marigoldSoft,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Text(
                          detail.blockedByMe
                              ? copy(
                                  ne: 'तपाईंले यो कुराकानी रोक्नुभएको छ।',
                                  en: 'You blocked this conversation.',
                                )
                              : copy(
                                  ne: 'यो कुराकानी अहिले बन्द छ।',
                                  en: 'This conversation is paused.',
                                ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.marigoldInk,
                          ),
                        ),
                      ),
                    Expanded(
                      child: (detail?.messages.isEmpty ?? true)
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  copy(
                                    ne: 'यहाँबाट सन्देश पठाउन सक्नुहुन्छ।',
                                    en: 'Send a short message to say hello or ask a question.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colors.muted,
                                  ),
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                              itemCount: detail!.messages.length,
                              itemBuilder: (context, index) {
                                final msg = detail.messages[index];
                                final align = msg.isMine
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft;
                                final bubbleColor = msg.isMine
                                    ? colors.softPeach
                                    : colors.stone;
                                final time = friendlyRelative(
                                  msg.createdAt,
                                  nepali: nepali,
                                );
                                return Align(
                                  alignment: align,
                                  child: GestureDetector(
                                    onLongPress: msg.isMine
                                        ? null
                                        : () => _reportMessage(msg),
                                    child: Container(
                                      constraints: BoxConstraints(
                                        maxWidth:
                                            MediaQuery.sizeOf(context).width *
                                                0.78,
                                      ),
                                      margin: const EdgeInsets.only(bottom: 10),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: bubbleColor,
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            msg.text,
                                            style: theme.textTheme.bodyMedium,
                                          ),
                                          if (time.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(
                                              time,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                fontSize: 13,
                                                color: colors.muted,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    if (detail != null && detail.canWrite && !detail.blocked)
                      SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const Key('fcjoin-chat-input'),
                                  controller: _draft,
                                  enabled: !_sending,
                                  minLines: 1,
                                  maxLines: 4,
                                  textInputAction: TextInputAction.send,
                                  onSubmitted: (_) => _send(),
                                  decoration: InputDecoration(
                                    hintText: copy(
                                      ne: 'सन्देश लेख्नुहोस्…',
                                      en: 'Write a message…',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filled(
                                key: const Key('fcjoin-chat-send'),
                                tooltip: copy(ne: 'पठाउनुहोस्', en: 'Send'),
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: _sending ? null : _send,
                                icon: const Icon(Icons.send_rounded, size: 20),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

/// Picker shown when a half-approved requester wants to write to a family admin.
Future<void> openAdminChatThreads(
  BuildContext context, {
  required GenealogyApiService api,
  required String requestId,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _AdminThreadsSheet(api: api, requestId: requestId),
  );
}

class _AdminThreadsSheet extends StatefulWidget {
  const _AdminThreadsSheet({
    required this.api,
    required this.requestId,
  });

  final GenealogyApiService api;
  final String requestId;

  @override
  State<_AdminThreadsSheet> createState() => _AdminThreadsSheetState();
}

class _AdminThreadsSheetState extends State<_AdminThreadsSheet> {
  List<FamilyCodeJoinChatThread> _threads = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final threads =
          await loadFamilyCodeJoinChats(widget.api, widget.requestId);
      if (!mounted) return;
      if (threads.length == 1) {
        final single = threads.single;
        final nav = Navigator.of(context);
        nav.pop();
        await nav.push(
          MaterialPageRoute<void>(
            builder: (_) => FamilyCodeChatScreen(
              api: widget.api,
              requestId: widget.requestId,
              isAdmin: false,
              withUserId: single.otherUserId,
              titleHint: single.displayName(nepali: context.usesNepali),
            ),
          ),
        );
        return;
      }
      setState(() {
        _threads = threads;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = familyCodeJoinErrorText(error, nepali: context.usesNepali);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    return Padding(
      padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 0, 20, 24)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            copy(ne: 'व्यवस्थापकलाई लेख्नुहोस्', en: 'Write to an admin'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (_loading)
            const FamilyLoadingBody(cardCount: 1)
          else if (_error != null)
            FamilyErrorCard(message: _error!, onRetry: _load)
          else if (_threads.isEmpty)
            Text(
              copy(
                ne: 'अहिले सन्देश पठाउन मिल्ने व्यवस्थापक भेटिएनन्।',
                en: 'No family admins are available right now.',
              ),
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else
            for (final thread in _threads)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SoftCard(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: FamilyCodeFaceCircle(
                      name: thread.displayName(nepali: nepali),
                      toneKey: thread.otherUserId,
                      size: 44,
                    ),
                    title: Text(thread.displayName(nepali: nepali)),
                    subtitle: thread.lastMessageText == null
                        ? null
                        : Text(
                            thread.lastMessageText!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onTap: () {
                      final nav = Navigator.of(context);
                      nav.pop();
                      nav.push(
                        MaterialPageRoute<void>(
                          builder: (_) => FamilyCodeChatScreen(
                            api: widget.api,
                            requestId: widget.requestId,
                            isAdmin: false,
                            withUserId: thread.otherUserId,
                            titleHint: thread.displayName(nepali: nepali),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
