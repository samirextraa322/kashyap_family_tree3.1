import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/app_dialog.dart';
import '../../widgets/draft_keeper.dart';
import '../../services/friendly_error.dart';
import '../../localization/launch_copy.dart';
import '../../localization/member_name.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/content_report_dialog.dart';
import '../../widgets/person_avatar.dart';
import '../../widgets/look/app_icon.dart';
import '../blocked_people_screen.dart' show confirmBlockMember;
import '../comment_cases_screen.dart';
import 'community_format.dart';
import 'community_photo.dart' show communityUploadId;
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/pull_to_refresh.dart';

/// One post, as the server shows it to this person now.
Future<Map> loadCommunityPost(GenealogyApiService api, String postId) async =>
    await api.requestJson('/community/posts/${Uri.encodeComponent(postId)}',
        boundAccountId: api.chatAccountId) as Map;

/// Opens the post a notice is about.
Future<void> openCommunityPost(
    BuildContext context, GenealogyApiService api, String postId) async {
  final session = api.pushSessionGeneration;
  final post = await loadCommunityPost(api, postId);
  if (!context.mounted || api.pushSessionGeneration != session) return;
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => CommunityCommentsScreen(api: api, post: post),
    ),
  );
}

class CommunityCommentsScreen extends StatefulWidget {
  const CommunityCommentsScreen({
    super.key,
    required this.api,
    required this.post,
  });

  final GenealogyApiService api;
  final Map post;

  @override
  State<CommunityCommentsScreen> createState() =>
      _CommunityCommentsScreenState();
}

class _CommunityCommentsScreenState extends State<CommunityCommentsScreen> {
  final _text = TextEditingController();
  List<dynamic> _comments = [];
  String? _error;
  /// A comment that did not go is said beside the box it is typed in.
  String? _sendError;
  Map? _replyTo;
  String? _replyTargetId;
  String? _closedText;
  bool _commentsLoaded = false;
  bool _replyRejected = false;

  bool get _replyUnavailable =>
      _replyTargetId != null &&
      (_replyRejected ||
          !_commentsLoaded ||
          (_before == null && !_comments.any((c) => c['id'] == _replyTargetId)));
  String? _pendingCommentId;
  String? _pendingCommentFingerprint;
  String? _before;
  bool _loadedOlder = false;
  bool _loading = false;
  bool _busy = false;

  /// A comment being written is kept until it is sent or rubbed out.
  late final DraftKeeper _draft = DraftKeeper(
      widget.api,
      'comment:${widget.post['id']}',
      () => _text.text.trim().isEmpty ? null : {'content': _text.text, if (_replyTargetId != null) 'parentCommentId': _replyTargetId});

  Future<void> _restore() async {
    final kept = await _draft.read();
    if (!mounted || !_draft.family.isCurrent || kept == null || _text.text.isNotEmpty || _replyTargetId != null || _replyTo != null) return;
    setState(() {
      _text.text = '${kept['content'] ?? ''}';
      _replyTargetId = kept['parentCommentId'] as String?;
      _replyRejected = false;
      if (_replyTargetId != null) {
        _replyTo = _comments.whereType<Map>().where((c) => c['id'] == _replyTargetId).firstOrNull;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _restore();
    _text.addListener(_draft.changed);
    _load();
  }

  @override
  void dispose() {
    _closedText = _text.text;
    _draft.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load({bool older = false}) async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final page = await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/comments/browse${older ? '?before=${Uri.encodeComponent(_before!)}' : ''}',
      ) as Map;
      if (mounted) {
        setState(() {
          final items = page['items'] as List;
          _comments = older
              ? [
                  ..._comments,
                  ...items.where(
                    (c) => !_comments.any((old) => old['id'] == c['id']),
                  ),
                ]
              : items;
          _commentsLoaded = true;
          _before = page['nextBefore'] as String?;
          if (_replyTargetId != null) {
            final found = _comments.whereType<Map>().where((c) => c['id'] == _replyTargetId).firstOrNull;
            if (found != null) {
              _replyTo = found;
              _replyRejected = false;
            } else if (_before == null) {
              _replyTo = null;
            }
          }
          _loadedOlder = older ? true : false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e, nepali: context.usesNepali);
          _comments = [];
          _before = null;
          _loadedOlder = false;
          _replyTo = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _send() => _draft.family.run(_sendInFamily);

  Future<void> _sendInFamily() async {
    HapticFeedback.lightImpact();
    final content = _text.text.trim();
    if (content.isEmpty || _busy || _replyUnavailable) return;
    final sentText = _text.text;
    final draftStore = _draft.family.unsentWords;
    final parentId = _replyTargetId;
    final fingerprint = '$parentId|$content';
    if (_pendingCommentFingerprint != fingerprint) {
      _pendingCommentFingerprint = fingerprint;
      _pendingCommentId = communityUploadId();
    }
    setState(() {
      _busy = true;
      _sendError = null;
    });
    try {
      await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/comments',
        method: 'POST',
        data: {
          'content': content,
          'clientCommentId': _pendingCommentId,
          if (parentId != null) 'parentCommentId': parentId,
        },
      );
      // Sent, even if the page has been left meanwhile.
      if (!_draft.family.available) return;
      final current = mounted ? _text.text : (_closedText ?? sentText);
      final remaining = current.startsWith(sentText)
          ? current.substring(sentText.length) : current;
      _draft.cancel();
      Map<String, dynamic>? fallback;
      if (mounted) {
        _pendingCommentId = null;
        _pendingCommentFingerprint = null;
        setState(() {
          if (_replyTargetId == parentId) {
            _replyTo = null;
            _replyTargetId = null;
            _replyRejected = false;
          }
        });
        _text.value = TextEditingValue(text: remaining,
            selection: TextSelection.collapsed(offset: remaining.length));
        if (remaining.trim().isNotEmpty) {
          fallback = {'content': remaining, if (_replyTargetId != null) 'parentCommentId': _replyTargetId};
        }
      }
      unawaited(draftStore
          .removeSent('comment:${widget.post['id']}',
              sentText: sentText,
              replyKey: 'parentCommentId',
              sentReplyId: parentId,
              fallbackWhenAbsent: fallback)
          .then<void>((_) {}, onError: (Object _) {}));
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (mounted) {
        final replyRefused = parentId != null &&
            e is ApiRequestException &&
            e.statusCode == 400 &&
            e.message.contains('Reply must belong to this post');
        setState(() {
          if (replyRefused && _replyTargetId == parentId) {
            _replyRejected = true;
            _replyTo = null;
          } else {
            _sendError = friendlyError(e, nepali: context.usesNepali);
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _report(Map comment) async {
    final result = await askReport(
      context,
      titleNe: 'यो टिप्पणी रिपोर्ट गर्ने?',
      titleEn: 'Report this comment?',
    );
    if (!mounted || result == null) return;
    final submittedMsg = context.launchText(
      ne: 'धन्यवाद। व्यवस्थापकले यो टिप्पणी हेर्नुहुनेछ।',
      en: 'Thank you. An admin will look at this comment.',
    );
    setState(() => _busy = true);
    try {
      await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/comments/${comment['id']}/flag',
        method: 'POST',
        data: {'category': result.category, 'reason': result.reason},
      );
      if (mounted) {
        setState(() => _error = null);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(submittedMsg)));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _remove(Map comment) async {
    final own = comment['authorUserId'] is String &&
        comment['authorUserId'] == widget.api.chatAccountId;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _RemoveCommentDialog(own: own),
    );
    if (!mounted || reason == null) return;
    setState(() => _busy = true);
    try {
      await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/comments/${comment['id']}',
        method: 'DELETE',
        data: {'reason': reason},
      );
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'टिप्पणी', en: 'Comments')),
        actions: [
          if (widget.post['canViewReports'] == true)
            IconButton(
              tooltip: copy(
                ne: 'टिप्पणीका उजुरी',
                en: 'Comment report cases',
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => CommentCasesScreen(
                    api: widget.api,
                    postId: widget.post['id'] as String,
                  ),
                ),
              ),
              icon: const AppIcon(AppGlyph.requests),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const BusyLine(),
          Expanded(
            child: PullToRefresh(
              onRefresh: () => _load(),
              showSemanticsAction: false,
              label: copy(
                ne: 'टिप्पणी फेरि लोड गर्नुहोस्',
                en: 'Refresh comments',
              ),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                children: [
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: context.colors.softPeach,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _error!,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: context.colors.accent),
                          ),
                          TextButton(
                            key: const ValueKey('refresh-comments'),
                            style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: _busy || _loading ? null : () => _load(),
                            child: Text(copy(
                              ne: 'टिप्पणी फेरि लोड गर्नुहोस्',
                              en: 'Refresh comments',
                            )),
                          ),
                        ],
                      ),
                    ),
                  _postAbove(context),
                  if (_comments.isEmpty && !_loading && _error == null)
                    HeritageEmpty(
                      message: copy(
                        ne: 'अहिलेसम्म टिप्पणी छैन। पहिलो टिप्पणी लेख्नुहोस्।',
                        en: 'No comments yet. Write the first one.',
                      ),
                    ),
                  for (final comment in _comments)
                    _buildCommentRow(context, comment as Map),
                  if (_before != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(style: context.redWords, 
                        onPressed:
                            _busy || _loading ? null : () => _load(older: true),
                        child: Text(
                          copy(ne: 'पुराना टिप्पणी', en: 'Older comments'),
                        ),
                      ),
                    ),
                  if (_loadedOlder)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(style: context.redWords, 
                        onPressed: _busy || _loading ? null : () => _load(),
                        child: Text(
                          copy(ne: 'नयाँ टिप्पणी', en: 'Latest comments'),
                        ),
                      ),
                    ),
                  if (_error == null)
                    Align(
                      alignment: Alignment.center,
                      child: TextButton(
                        key: const ValueKey('refresh-comments'),
                        style: TextButton.styleFrom(
                          foregroundColor: context.colors.muted,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _busy || _loading ? null : () => _load(),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const AppIcon(AppGlyph.refresh, size: 18),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                copy(
                                  ne: 'टिप्पणी फेरि लोड गर्नुहोस्',
                                  en: 'Refresh comments',
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: context.colors.background,
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_replyTargetId != null && _replyUnavailable)
                      Wrap(children: [
                        Text(copy(ne: 'जवाफ दिन खोजेको टिप्पणी उपलब्ध छैन।', en: 'The comment you were replying to is unavailable.')),
                        TextButton(style: context.redWords, onPressed: _busy ? null : () {
                          setState(() { _replyTargetId = null; _replyTo = null; _replyRejected = false; });
                          _draft.changed();
                        }, child: Text(copy(ne: 'नयाँ टिप्पणी बनाउनुहोस्', en: 'Make this a new comment'))),
                      ]),
                    if (_replyTo != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${copy(ne: 'जवाफ दिइँदै', en: 'Replying to')}: ${_replyTo!['content']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            TextButton(
                              onPressed: _busy || _loading
                                  ? null
                                  : () { setState(() { _replyTo = null; _replyTargetId = null; _replyRejected = false; }); _draft.changed(); },
                              child: Text(
                                copy(ne: 'जवाफ रद्द', en: 'Cancel reply'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_sendError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _sendError!,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: context.colors.accent),
                          ),
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _text,
                            maxLength: 2000,
                            minLines: 1,
                            maxLines: 4,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              counterText: '',
                              hintText: copy(
                                ne: 'टिप्पणी लेख्नुहोस्',
                                en: 'Write a comment',
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 13,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: copy(ne: 'पठाउनुहोस्', en: 'Send comment'),
                          onPressed:
                              _busy || _loading || _text.text.trim().isEmpty
                                  ? null
                                  : _replyUnavailable ? null : _send,
                          style: IconButton.styleFrom(
                            backgroundColor: AppTheme.sindoor,
                            disabledBackgroundColor: context.colors.field,
                            foregroundColor: Colors.white,
                            disabledForegroundColor: context.colors.muted,
                            minimumSize: const Size(50, 50),
                          ),
                          icon: const AppIcon(AppGlyph.send, size: 22),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// What the comments are about.
  Widget _postAbove(BuildContext context) {
    final nepali = context.usesNepali;
    final text = Theme.of(context).textTheme;
    final name = communityAuthorName(
        memberName(widget.post, 'authorName', nepali: nepali),
        nepali: nepali);
    final time =
        communityRelativeTime(widget.post['createdAt'], nepali: nepali);
    final content = widget.post['content']?.toString().trim() ?? '';
    return SoftCard(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              MemberAvatar(
                  api: widget.api,
                  photo: widget.post['authorPhoto'],
                  name: name,
                  size: 40,
                  decorative: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: text.titleMedium),
                    if (time.isNotEmpty)
                      Text(time,
                          style: text.bodySmall
                              ?.copyWith(color: context.colors.muted)),
                  ],
                ),
              ),
            ]),
            if (communityShowsTitle(widget.post)) ...[
              const SizedBox(height: 8),
              Text(widget.post['title'].toString(), style: text.titleMedium),
            ],
            if (content.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(content, style: text.bodyLarge),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _blockCommentAuthor(Map comment) async {
    final authorUserId = comment['authorUserId'];
    if (authorUserId is! String || authorUserId.isEmpty) return;
    final name = memberName(comment, 'authorName', nepali: context.usesNepali);
    if (!await confirmBlockMember(context, name: name) || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.requestJson(
        '/chat/blocks',
        method: 'POST',
        data: {'userId': authorUserId},
        boundAccountId: widget.api.chatAccountId,
      );
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildCommentRow(BuildContext context, Map comment) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final authorDisplay = communityAuthorName(
      memberName(comment, 'authorName', nepali: usesNepali),
      nepali: usesNepali,
    );
    final authorTime = communityAuthorAndTime(
      authorName: memberName(comment, 'authorName', nepali: usesNepali),
      createdAt: comment['createdAt'],
      nepali: usesNepali,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MemberAvatar(
            api: widget.api,
            photo: comment['authorPhoto'],
            name: authorDisplay,
            size: 36,
            decorative: true,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  authorTime,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.colors.muted,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 3),
                Text(
                  comment['content']?.toString() ?? '',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (comment['parentCommentId'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${copy(ne: 'जवाफ', en: 'Reply to')}: ${comment['parentContent'] ?? copy(ne: 'मूल टिप्पणी उपलब्ध छैन', en: 'Parent comment unavailable')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: context.colors.muted,
                        alignment: AlignmentDirectional.centerStart,
                        padding: const EdgeInsets.only(right: 8),
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy || _loading
                          ? null
                          : () { setState(() { _replyTo = comment; _replyTargetId = comment['id'] as String?; _replyRejected = false; }); _draft.changed(); },
                      child: Text(copy(ne: 'जवाफ', en: 'Reply')),
                    ),
                    if (comment['authorUserId'] == null ||
                        comment['authorUserId'] != widget.api.chatAccountId)
                      IconButton(
                        tooltip: copy(
                          ne: 'टिप्पणी रिपोर्ट',
                          en: 'Report comment',
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed:
                            _busy || _loading ? null : () => _report(comment),
                        icon: AppIcon(
                          AppGlyph.flag,
                          size: 20,
                          color: context.colors.muted,
                        ),
                      ),
                    if (comment['authorUserId'] is String &&
                        (comment['authorUserId'] as String).isNotEmpty &&
                        comment['authorUserId'] != widget.api.chatAccountId)
                      PopupMenuButton<String>(
                        key: ValueKey('comment-menu-${comment['id']}'),
                        enabled: !(_busy || _loading),
                        tooltip: copy(ne: 'थप विकल्प', en: 'More options'),
                        icon: const AppIcon(AppGlyph.more, size: 20),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onSelected: (value) {
                          if (value == 'block') _blockCommentAuthor(comment);
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'block',
                            child: Text(copy(ne: 'रोक्नुहोस्', en: 'Block')),
                          ),
                        ],
                      ),
                    if (comment['canRemove'] == true)
                      IconButton(
                        tooltip: copy(
                          ne: 'टिप्पणी हटाउनुहोस्',
                          en: 'Remove comment',
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed:
                            _busy || _loading ? null : () => _remove(comment),
                        icon: AppIcon(
                          AppGlyph.bin,
                          size: 20,
                          color: context.colors.muted,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Nobody explains why they take back their own words. Someone who removes
/// another person's comment does, for the record.
class _RemoveCommentDialog extends StatefulWidget {
  const _RemoveCommentDialog({required this.own});

  final bool own;

  @override
  State<_RemoveCommentDialog> createState() => _RemoveCommentDialogState();
}

class _RemoveCommentDialogState extends State<_RemoveCommentDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final words = _reason.text.trim();
    final short = !widget.own && words.length < minReasonLetters;
    return AppDialog(
      scrollable: true,
      title: Text(copy(ne: 'यो टिप्पणी हटाउने?', en: 'Remove this comment?')),
      content: widget.own
          ? null
          : TextField(
              controller: _reason,
              maxLength: 1000,
              minLines: 1,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: copy(ne: 'किन हटाउने?', en: 'Why remove it?'),
                helperText: short ? reasonTooShort(context) : null,
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(copy(ne: 'रद्द', en: 'Cancel')),
        ),
        FilledButton(
          key: const Key('comment-remove-confirm'),
          onPressed: short
              ? null
              : () => Navigator.pop(
                  context, widget.own ? 'Removed by its writer' : words),
          child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
        ),
      ],
    );
  }
}
