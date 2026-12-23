import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../localization/member_name.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../comment_cases_screen.dart';
import 'community_format.dart';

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
                  ...items.where((c) => !_comments.any((old) => old['id'] == c['id'])),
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
          _error = e.toString();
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
    setState(() => _busy = true);
    try {
      await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/comments',
        method: 'POST',
        data: {
          'content': _text.text.trim(),
          if (_replyTo != null) 'parentCommentId': _replyTo!['id'],
        },
      );
      if (!mounted) return;
      _text.clear();
      setState(() => _replyTo = null);
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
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
        setState(() => _error = e.toString());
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
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final loadedCount = communityNumber(_comments.length, nepali: usesNepali);
    return Scaffold(
      appBar: AppBar(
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
          if (_loading) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                ..._comments.map((c) {
                  final comment = c as Map;
                  final authorTime = communityAuthorAndTime(
                    authorName: memberName(comment, 'authorName',
                        nepali: context.usesNepali),
                    createdAt: comment['createdAt'],
                    nepali: usesNepali,
                  );
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  authorTime,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: AppTheme.textMuted,
                                        fontWeight: FontWeight.w500,
                                      ),
                                ),
                                const SizedBox(height: 4),
                                Text(comment['content']?.toString() ?? ''),
                                if (comment['parentCommentId'] != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      '${copy(ne: 'जवाफ', en: 'Reply to')}: ${comment['parentContent'] ?? copy(ne: 'मूल टिप्पणी उपलब्ध छैन', en: 'Parent comment unavailable')}',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: _busy || _loading
                                    ? null
                                    : () => setState(() => _replyTo = comment),
                                child: Text(copy(ne: 'जवाफ', en: 'Reply')),
                              ),
                              IconButton(
                                tooltip: copy(
                                  ne: 'टिप्पणी रिपोर्ट',
                                  en: 'Report comment',
                                ),
                                onPressed: _busy || _loading
                                    ? null
                                    : () => _report(comment),
                                icon: const Icon(Icons.flag_outlined),
                              ),
                              if (comment['canRemove'] == true)
                                IconButton(
                                  tooltip: copy(
                                    ne: 'टिप्पणी हटाउनुहोस्',
                                    en: 'Remove comment',
                                  ),
                                  onPressed: _busy || _loading
                                      ? null
                                      : () => _remove(comment),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    copy(
                      ne: 'नयाँ टिप्पणी पहिले · $loadedCount लोड भयो',
                      en: 'Newest comments first · $loadedCount loaded',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (_before != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: _busy || _loading
                          ? null
                          : () => _load(older: true),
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
            decoration: const BoxDecoration(
              color: AppTheme.cardBg,
              border: Border(top: BorderSide(color: AppTheme.outline)),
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
                              labelText: copy(
                                ne: 'तपाईंको टिप्पणी',
                                en: 'Your comment',
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _busy ||
                                  _loading ||
                                  _text.text.trim().isEmpty
                              ? null
                              : _send,
                          child: Text(
                            copy(ne: 'पठाउनुहोस्', en: 'Send comment'),
                          ),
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
        padding: const EdgeInsets.all(16),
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
              labelText: copy(
                ne: 'हटाउने कारण',
                en: 'Comment removal reason',
              ),
            ),
          ),
          FilledButton(
            onPressed: _reason.text.trim().length < 5
                ? null
                : () => Navigator.pop(context, _reason.text.trim()),
            child: Text(
              copy(
                ne: 'टिप्पणी हटाउने पुष्टि',
                en: 'Confirm comment removal',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
