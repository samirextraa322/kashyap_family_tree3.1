import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/friendly_error.dart';
import '../../localization/launch_copy.dart';
import '../../localization/member_name.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/person_avatar.dart';
import '../../widgets/look/app_icon.dart';
import '../blocked_people_screen.dart' show confirmBlockMember;
import '../comment_cases_screen.dart';
import 'community_format.dart';
import 'community_photo.dart' show communityUploadId;
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';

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
  Map? _replyTo;
  String? _pendingCommentId;
  String? _pendingCommentFingerprint;
  String? _before;
  bool _loadedOlder = false;
  bool _loading = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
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
          _before = page['nextBefore'] as String?;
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

  Future<void> _send() async {
    HapticFeedback.lightImpact();
    final content = _text.text.trim();
    if (content.isEmpty) return;
    final parentId = _replyTo?['id'];
    final fingerprint = '$parentId|$content';
    if (_pendingCommentFingerprint != fingerprint) {
      _pendingCommentFingerprint = fingerprint;
      _pendingCommentId = communityUploadId();
    }
    setState(() => _busy = true);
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
      if (!mounted) return;
      _text.clear();
      _pendingCommentId = null;
      _pendingCommentFingerprint = null;
      setState(() => _replyTo = null);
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

  Future<void> _report(Map comment) async {
    final result = await Navigator.push<Map>(
      context,
      MaterialPageRoute(builder: (_) => const CommentReportEditor()),
    );
    if (!mounted || result == null) return;
    final submittedMsg = context.launchText(
      ne: 'टिप्पणी रिपोर्ट स्वतन्त्र समीक्षाका लागि पठाइयो।',
      en: 'Comment report submitted for independent review.',
    );
    setState(() => _busy = true);
    try {
      await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/comments/${comment['id']}/flag',
        method: 'POST',
        data: Map<String, dynamic>.from(result),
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
    final reason = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const _CommentRemovalReasonScreen()),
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
      setState(() => _replyTo = null);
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
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'टिप्पणी', en: 'Comments')),
        actions: [
          if (widget.post['canViewReports'] == true)
            IconButton(
              tooltip: copy(
                ne: 'टिप्पणी रिपोर्ट प्रकरणहरू',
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
              icon: const Icon(Icons.fact_check_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const BusyLine(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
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
                    child: Text(
                      _error!,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: context.colors.accent),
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
                    child: TextButton(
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
                    child: TextButton(
                      onPressed: _busy || _loading ? null : () => _load(),
                      child: Text(
                        copy(ne: 'नयाँ टिप्पणी', en: 'Latest comments'),
                      ),
                    ),
                  ),
              ],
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
                                  : () => setState(() => _replyTo = null),
                              child: Text(
                                copy(ne: 'जवाफ रद्द', en: 'Cancel reply'),
                              ),
                            ),
                          ],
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
                                  : _send,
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
                  size: 40),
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
    if (!await confirmBlockMember(context) || !mounted) return;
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
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy || _loading
                          ? null
                          : () => setState(() => _replyTo = comment),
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
                        icon: Icon(
                          Icons.flag_outlined,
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
                        icon: Icon(
                          Icons.delete_outline,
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

class _CommentRemovalReasonScreen extends StatefulWidget {
  const _CommentRemovalReasonScreen();

  @override
  State<_CommentRemovalReasonScreen> createState() =>
      _CommentRemovalReasonScreenState();
}

class _CommentRemovalReasonScreenState
    extends State<_CommentRemovalReasonScreen> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'टिप्पणी हटाउनुहोस्', en: 'Remove comment')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        children: [
          Text(
            copy(
              ne: 'यो टिप्पणी कुराकानीबाट हटाउनुहोस्। जवाफहरू रहन्छन् र मूल विवरण अभिलेखका लागि सुरक्षित रहन्छ।',
              en: 'Remove this comment from the conversation. Replies remain; the original is retained for governed records.',
            ),
          ),
          TextField(
            controller: _reason,
            maxLength: 1000,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: copy(ne: 'हटाउने कारण', en: 'Comment removal reason'),
            ),
          ),
          FilledButton(
            onPressed: _reason.text.trim().length < 5
                ? null
                : () => Navigator.pop(context, _reason.text.trim()),
            child: Text(
              copy(ne: 'टिप्पणी हटाउने पुष्टि', en: 'Confirm comment removal'),
            ),
          ),
        ],
      ),
    );
  }
}
