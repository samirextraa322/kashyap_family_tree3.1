import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import 'blocked_people_screen.dart' show confirmBlockMember;
import 'community/community_comments_screen.dart';
import 'community/community_editors.dart';
import 'community/community_format.dart';
import 'community/community_photo.dart';
import 'community/community_post_card.dart';
import 'social_membership.dart';
import '../widgets/pull_to_refresh.dart';

class CommunityScreen extends StatefulWidget {
  const CommunityScreen({
    super.key,
    required this.apiService,
    this.reelsOnly = false,
    this.onFindFamily,
    this.onSignIn,
    this.messagesAction,
    this.draft,
  });

  final GenealogyApiService apiService;
  final bool reelsOnly;
  final VoidCallback? onFindFamily;
  final VoidCallback? onSignIn;
  final Widget? messagesAction;

  /// A post written on another page, sent as soon as this one opens.
  final Map<String, dynamic>? draft;

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  List<dynamic> _posts = [];
  bool _reels = false;
  bool _reelsEnabled = false;
  bool _loading = true;
  bool _busy = false;
  bool _queue = false;
  String? _error;
  String? _noticeKey;
  bool _canCompose = false;
  bool _canModerate = false;
  SocialAccess _access = SocialAccess.checking;
  int _loadRevision = 0;
  late final int _session;
  final List<_Outgoing> _outgoing = [];
  final Map<String, Uint8List> _photoCache = {};

  bool get _current =>
      mounted && widget.apiService.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.apiService.pushSessionGeneration;
    widget.apiService.sessionChanges.addListener(_sessionChanged);
    _reels = widget.reelsOnly;
    unawaited(_loadCapabilities());
    if (!widget.reelsOnly) unawaited(_loadRoles());
    _load();
    final draft = widget.draft;
    if (draft != null) unawaited(_send(draft));
  }

  Future<void> _loadCapabilities() async {
    final caps = await widget.apiService.capabilities();
    if (_current && caps.communityReels != _reelsEnabled) {
      setState(() => _reelsEnabled = caps.communityReels);
    }
  }

  /// The moderation filter is only for moderators; the server decides again.
  Future<void> _loadRoles() async {
    if (widget.apiService.authToken == null) return;
    try {
      final roles = (await widget.apiService.getMyProfile())['roles'];
      final allowed = roles is List &&
          roles.any(
            const {
              'SUPER_ADMIN',
              'CENTRAL_ADMIN',
              'COMMUNITY_MODERATOR',
              'BRANCH_ADMIN',
            }.contains,
          );
      if (_current && allowed) setState(() => _canModerate = true);
    } catch (_) {
      // Without the roles the everyday feed still works.
    }
  }

  void _sessionChanged() {
    setState(() {
      _posts = [];
      _outgoing.clear();
      _photoCache.clear();
      _access = SocialAccess.signedOut;
      _canCompose = false;
      _loading = false;
      _error = null;
      _noticeKey = null;
    });
  }

  @override
  void dispose() {
    widget.apiService.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    final api = widget.apiService;
    final revision = ++_loadRevision;
    if (api.authToken == null) {
      _sessionChanged();
      return;
    }
    final reels = _reels;
    final queue = _queue;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await widget.apiService.requestJson(
        reels ? '/community/reels' : '/community/posts?queue=$queue',
        boundAccountId: api.chatAccountId,
      ) as List;
      if (!_current || revision != _loadRevision) return;
      setState(() {
        _posts = rows;
        _access = SocialAccess.admitted;
        _canCompose = !queue;
        _loading = false;
      });
    } catch (error) {
      if (!_current || revision != _loadRevision) return;
      final failure = error is ApiRequestException ? error : null;
      if (queue && failure?.statusCode == 403) {
        setState(() {
          _canModerate = false;
          _queue = false;
        });
        await _load();
        return;
      }
      var access = socialAccessFailure(error);
      if (access == SocialAccess.unknown) {
        access = await readSocialMembership(api);
      }
      if (!_current || revision != _loadRevision) return;
      final reelsDisabled = reels &&
          failure?.statusCode == 404 &&
          failure?.message == 'Reels unavailable';
      setState(() {
        _posts = [];
        _canCompose = false;
        _loading = false;
        _access = access;
        if (access != SocialAccess.failed) {
          _error = null;
        } else if (reelsDisabled) {
          _error = context.launchText(
            ne: 'रिल्स अहिले बन्द छन्। पछि फेरि हेर्नुहोस्।',
            en: 'Reels are currently turned off. Check back later.',
          );
        } else {
          _error = reels
              ? context.launchText(
                  ne: 'रिल्स लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Family reels could not load. Check your connection and retry.',
                )
              : context.launchText(
                  ne: 'पोस्ट लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Community posts could not load. Check your connection and retry.',
                );
        }
      });
    }
  }

  Future<void> _action(Future<void> Function() work) async {
    if (!_current || _busy || _access != SocialAccess.admitted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
      await _load();
    } catch (error) {
      if (!mounted || !_current) return;
      final access = socialAccessFailure(error);
      if (access == SocialAccess.signedOut || access == SocialAccess.unknown) {
        await _load();
      } else {
        setState(
          () => _error = friendlyError(error, nepali: context.usesNepali),
        );
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _compose() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => const CommunityPostEditor()),
    );
    if (result == null || !_current) return;
    await _send(result);
  }

  Future<void> _send(Map<String, dynamic> result) async {
    final photo = result.remove('photo') as CommunityPickedPhoto?;
    final outgoing = _Outgoing(result, photo);
    setState(() {
      _noticeKey = null;
      _outgoing.insert(0, outgoing);
    });
    await _deliver(outgoing);
  }

  Future<void> _leaveUnsent() async {
    final copy = context.launchText;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
            copy(ne: 'पोस्ट अझै पठाइएको छैन', en: 'Your post is not sent yet')),
        content: Text(copy(
            ne: 'अहिले फर्केमा यो हराउन सक्छ।',
            en: 'It may be lost if you go back now.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'फर्कनुहोस्', en: 'Go back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'यहीँ बस्नुहोस्', en: 'Stay')),
          ),
        ],
      ),
    );
    if (leave != true || !_current) return;
    setState(_outgoing.clear);
    // The route learns that it may close on the next frame.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  /// The post already on the server after a send whose answer never arrived.
  Future<Map?> _findSent(_Outgoing outgoing) async {
    final rows = await widget.apiService.requestJson(
      '/community/posts?queue=false',
      boundAccountId: widget.apiService.chatAccountId,
    ) as List;
    for (final row in rows.whereType<Map>()) {
      if (outgoing.postId != null) {
        if (row['id'] == outgoing.postId) return row;
        continue;
      }
      final at = DateTime.tryParse('${row['createdAt']}');
      if (row['canEdit'] == true &&
          row['title'] == outgoing.data['title'] &&
          row['content'] == outgoing.data['content'] &&
          (at == null ||
              DateTime.now().difference(at) < const Duration(minutes: 15))) {
        return row;
      }
    }
    return null;
  }

  /// Sends the words, then the photo. A failure keeps both on screen, so the
  /// person can try again without writing or choosing anything twice.
  Future<void> _deliver(_Outgoing outgoing) async {
    final api = widget.apiService;
    final owner = api.chatAccountId;
    setState(() => outgoing.error = null);
    try {
      if (outgoing.tried) {
        final sent = await _findSent(outgoing);
        if (!_current) return;
        if (sent != null) {
          outgoing.postId = '${sent['id']}';
          if (sent['media'] != null) outgoing.photo = null;
          // The server refuses one upload id with two versions.
          if (outgoing.upload != null &&
              outgoing.upload!['version'] != sent['version']) {
            outgoing.upload = null;
          }
          outgoing.version = sent['version'] as int?;
          outgoing.noticeKey = communitySubmitNoticeKey(sent);
        }
      }
      if (outgoing.postId == null) {
        outgoing.tried = true;
        final response = await api.requestJson(
          '/community/posts',
          method: 'POST',
          data: outgoing.data,
        );
        if (!_current) return;
        outgoing.noticeKey = communitySubmitNoticeKey(response);
        if (response is Map) {
          if (response['id'] != null) outgoing.postId = '${response['id']}';
          outgoing.version = response['version'] as int?;
        }
      }
      outgoing.tried = true;
      final photo = outgoing.photo;
      if (photo != null &&
          owner != null &&
          outgoing.postId != null &&
          outgoing.version != null) {
        setState(() {});
        await _load();
        outgoing.upload ??= {
          'mimeType': photo.mimeType,
          'dataBase64': photo.dataBase64,
          'version': outgoing.version,
          'reason': 'Photo added with the new post',
          'clientUploadId': communityUploadId(),
        };
        final uploaded = await api.communityMedia(
          '/posts/${outgoing.postId}/media',
          owner,
          method: 'POST',
          data: outgoing.upload,
        );
        if (!_current) return;
        if (uploaded is Map && uploaded['assetId'] is String) {
          _photoCache[uploaded['assetId'] as String] = photo.bytes;
        }
      }
      if (!_current) return;
      setState(() {
        _outgoing.remove(outgoing);
        _noticeKey = outgoing.noticeKey;
      });
      await _load();
    } catch (error) {
      if (!_current) return;
      final access = socialAccessFailure(error);
      if (access == SocialAccess.signedOut) {
        await _load();
        return;
      }
      setState(
        () => outgoing.error = friendlyError(error, nepali: context.usesNepali),
      );
    }
  }

  Widget _buildOutgoing(BuildContext context, _Outgoing outgoing) {
    final copy = context.launchText;
    final failed = outgoing.error != null;
    final wordsSent = outgoing.postId != null;
    final photo = outgoing.photo;
    final status = !failed
        ? (wordsSent && photo != null
            ? copy(ne: 'तस्बिर पठाउँदै…', en: 'Sending photo…')
            : copy(ne: 'पठाउँदै…', en: 'Sending…'))
        : (wordsSent
            ? copy(
                ne: 'पोस्ट भयो, तर तस्बिर गएन।',
                en: 'Your words are posted, but the photo was not sent.',
              )
            : copy(ne: 'पोस्ट पठाउन सकिएन।', en: 'Your post was not sent.'));
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      decoration: BoxDecoration(
        color: failed ? context.colors.softPeach : context.colors.stone,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (photo != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    photo.bytes,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 56,
                      height: 56,
                      child: Icon(Icons.image_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  '${outgoing.data['content']}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              failed ? '$status ${outgoing.error}' : status,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: failed ? context.colors.accent : null,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          if (failed)
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(() => _outgoing.remove(outgoing)),
                  child: Text(
                    wordsSent
                        ? copy(ne: 'तस्बिर छोड्नुहोस्', en: 'Leave out photo')
                        : copy(ne: 'हटाउनुहोस्', en: 'Discard'),
                  ),
                ),
                TextButton(
                  onPressed: () => _deliver(outgoing),
                  child: Text(
                    copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                  ),
                ),
              ],
            )
          else
            const Padding(
              padding: EdgeInsets.only(top: 8, bottom: 6),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Future<void> _edit(Map post) async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => CommunityPostEditor(post: post)),
    );
    if (result == null || !mounted) return;
    await _action(() async {
      final response = await widget.apiService.requestJson(
        '/community/posts/${post['id']}',
        method: 'PUT',
        data: result,
      );
      if (mounted) {
        setState(() => _noticeKey = communitySubmitNoticeKey(response));
      }
    });
  }

  Future<void> _image(
    Map post, {
    bool remove = false,
    bool retry = false,
    bool original = false,
  }) async {
    final owner = widget.apiService.chatAccountId;
    if (owner == null) return;
    try {
      if (remove) {
        final result = await Navigator.push<Map<String, dynamic>>(
          context,
          MaterialPageRoute(
            builder: (_) => CommunityReviewEditor(
              title: post['title'] as String,
              review: false,
              mediaChange: true,
            ),
          ),
        );
        if (result == null || !_current) return;
        await widget.apiService.communityMedia(
          '/posts/${post['id']}/media',
          owner,
          method: 'DELETE',
          data: {'version': post['version'], 'reason': result['reason']},
        );
        await _load();
      } else if (retry) {
        await widget.apiService.communityMedia(
          '/posts/${post['id']}/media/${post['media']['assetId']}/retry',
          owner,
          method: 'POST',
        );
      } else {
        final response = await widget.apiService.communityMedia(
          '/posts/${post['id']}/media/${post['media']['assetId']}?variant=${original ? 'original' : 'display'}',
          owner,
        );
        if (!mounted || widget.apiService.chatAccountId != owner) return;
        await communityReelChannel.invokeMethod('save', {
          'dataBase64': base64Encode(response.bodyBytes),
          'mimeType': original ? post['media']['mimeType'] : 'image/webp',
          'fileName':
              original ? post['media']['fileName'] : 'community-display.webp',
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    }
  }

  Future<void> _uploadImage(Map post) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            CommunityImageEditor(api: widget.apiService, post: post),
      ),
    );
    if (mounted) {
      await _load();
    }
  }

  Future<void> _sharing(Map post) async {
    final owner = widget.apiService.chatAccountId;
    if (owner == null) return;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => CommunitySharingEditor(post: post)),
    );
    if (result == null || !_current) return;
    await _action(() async {
      final response = await widget.apiService.communityMedia(
        '/posts/${post['id']}/sharing',
        owner,
        method: 'PUT',
        data: result,
      );
      if (mounted) {
        setState(() => _noticeKey = communitySubmitNoticeKey(response));
      }
    });
  }

  Future<void> _reason(
    Map post, {
    bool review = false,
    bool appeal = false,
    bool escalate = false,
  }) async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => CommunityReviewEditor(
          title: post['title'] as String,
          review: review,
          appeal: appeal,
          escalate: escalate,
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _action(() async {
      await widget.apiService.requestJson(
        '/community/posts/${post['id']}/${review ? 'moderate' : escalate ? 'escalate' : appeal ? 'appeal' : 'flag'}',
        method: 'POST',
        data: review || appeal || escalate
            ? {...result, 'version': post['version']}
            : result,
      );
    });
  }

  Future<void> _confirmRemove(Map post) async {
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(copy(ne: 'पोस्ट हटाउने?', en: 'Remove post?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(copy(ne: 'रद्द', en: 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _action(() async {
        await widget.apiService.requestJson(
          '/community/posts/${post['id']}',
          method: 'DELETE',
        );
      });
    }
  }

  Future<void> _handleMenuAction(
    Map post,
    CommunityPostMenuAction action,
  ) async {
    switch (action) {
      case CommunityPostMenuAction.appeal:
        await _reason(post, appeal: true);
      case CommunityPostMenuAction.report:
        await _reason(post);
      case CommunityPostMenuAction.review:
        await _reason(post, review: true);
      case CommunityPostMenuAction.reportEvidence:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CommunityReportEvidenceScreen(
              api: widget.apiService,
              post: post,
            ),
          ),
        );
      case CommunityPostMenuAction.escalate:
        await _reason(post, escalate: true);
      case CommunityPostMenuAction.edit:
        await _edit(post);
      case CommunityPostMenuAction.revisions:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                CommunityRevisionScreen(api: widget.apiService, post: post),
          ),
        );
      case CommunityPostMenuAction.moderationHistory:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CommunityModerationHistoryScreen(
              api: widget.apiService,
              post: post,
            ),
          ),
        );
      case CommunityPostMenuAction.downloadImage:
        await _image(post);
      case CommunityPostMenuAction.originalImage:
        await _image(post, original: true);
      case CommunityPostMenuAction.removeImage:
        await _image(post, remove: true);
      case CommunityPostMenuAction.retryImage:
        await _image(post, retry: true);
      case CommunityPostMenuAction.addImage:
        await _uploadImage(post);
      case CommunityPostMenuAction.sharing:
        await _sharing(post);
      case CommunityPostMenuAction.block:
        await _confirmBlock(post);
      case CommunityPostMenuAction.remove:
        await _confirmRemove(post);
    }
  }

  Future<void> _confirmBlock(Map post) async {
    final authorUserId = post['authorUserId'];
    if (authorUserId is! String || authorUserId.isEmpty) return;
    if (!await confirmBlockMember(context) || !mounted) return;
    await _action(() async {
      await widget.apiService.requestJson(
        '/chat/blocks',
        method: 'POST',
        data: {'userId': authorUserId},
        boundAccountId: widget.apiService.chatAccountId,
      );
    });
  }

  void _selectFeed({bool reels = false, bool queue = false}) {
    setState(() {
      _reels = reels;
      _queue = queue;
      _loading = true;
      _posts = [];
    });
    _load();
  }

  Future<void> _playReel(String id) async {
    final api = widget.apiService;
    final owner = api.chatAccountId;
    final session = api.pushSessionGeneration;
    if (owner == null) return;
    await _action(() async {
      final bytes = await api.downloadCommunityReel(id, owner);
      if (mounted &&
          api.chatAccountId == owner &&
          api.pushSessionGeneration == session) {
        await communityReelChannel.invokeMethod<void>('playReel', bytes);
      }
    });
  }

  Future<void> _composeReel() async {
    final uploaded = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CommunityReelEditor(api: widget.apiService),
      ),
    );
    if (_current && uploaded == true) {
      setState(() => _noticeKey = 'reelProcessing');
      await _load();
    }
  }

  Widget _buildHeader(BuildContext context) {
    final copy = context.launchText;
    final canPop = Navigator.maybeOf(context)?.canPop() == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
      child: Row(
        children: [
          if (canPop)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => Navigator.maybeOf(context)?.maybePop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              ),
            ),
          Expanded(
            child: Text(
              widget.reelsOnly
                  ? copy(ne: 'रिल्स', en: 'Reels')
                  : copy(ne: 'समुदाय', en: 'Community'),
              style: Theme.of(context).textTheme.headlineSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.messagesAction != null) ...[
            const SizedBox(width: 6),
            widget.messagesAction!,
          ],
        ],
      ),
    );
  }

  Widget _buildComposerPrompt(BuildContext context, String compose) {
    final copy = context.launchText;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: compose,
              child: Material(
                color: context.colors.stone,
                borderRadius: BorderRadius.circular(24),
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: _busy ? null : (_reels ? _composeReel : _compose),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _reels
                              ? copy(
                                  ne: 'परिवारसँग भिडियो साझा गर्नुहोस्',
                                  en: 'Share a video with family',
                                )
                              : copy(
                                  ne: 'परिवारसँग केही साझा गर्नुहोस्',
                                  en: 'Share something with family',
                                ),
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(color: context.colors.muted),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final noticeText = communityNoticeText(_noticeKey, nepali: usesNepali);
    final admitted = _access == SocialAccess.admitted;
    final showMembership = !admitted && _error == null;
    final compose = _reels
        ? copy(ne: 'रिल अपलोड गर्नुहोस्', en: 'Upload reel')
        : copy(ne: 'पोस्ट लेख्नुहोस्', en: 'Create post');
    final purpose = _reels
        ? copy(
            ne: 'परिवारका छोटा भिडियो र सम्झनाहरू हेर्नुहोस्।',
            en: 'Watch and share short videos from family members.',
          )
        : copy(
            ne: 'पारिवारिक सूचना, समाचार र सम्झनाहरू हेर्नुहोस्।',
            en: 'See announcements, updates, and memories shared by family members.',
          );
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return PopScope(
        // As a tab the page is kept; as a page of its own it would be lost.
        canPop: widget.draft == null || _outgoing.isEmpty,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leaveUnsent();
        },
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (!widget.reelsOnly) const SizedBox(height: 4),
                _buildHeader(context),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : PullToRefresh(
                          onRefresh: _busy ? () async {} : _load,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.only(bottom: 120 + bottomInset),
                            children: [
                              if (showMembership)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 12),
                                  child: SocialMembershipCard(
                                    api: widget.apiService,
                                    access: _access,
                                    purpose: purpose,
                                    onRefresh: _load,
                                    onFindFamily: widget.onFindFamily,
                                    onSignIn: widget.onSignIn,
                                  ),
                                ),
                              if (_error != null)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 4, 20, 12),
                                  child: HeritageEmpty(
                                    icon: Icons.info_outline,
                                    message: _error!,
                                    action: TextButton(
                                      onPressed: _busy ? null : _load,
                                      child: Text(
                                        _reels
                                            ? copy(
                                                ne: 'रिल्स फेरि लोड गर्नुहोस्',
                                                en: 'Retry reels',
                                              )
                                            : copy(
                                                ne: 'समुदाय फेरि लोड गर्नुहोस्',
                                                en: 'Retry community',
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (admitted && _canCompose)
                                _buildComposerPrompt(context, compose),
                              if (admitted && noticeText != null)
                                Semantics(
                                  liveRegion: true,
                                  child: Container(
                                    margin: const EdgeInsets.fromLTRB(
                                      20,
                                      0,
                                      20,
                                      12,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: context.colors.green.withValues(
                                        alpha: 0.1,
                                      ),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Text(
                                      noticeText,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: context.colors.green,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ),
                              // Kept on screen even when the page cannot load.
                              if (!_queue && !_reels)
                                for (final outgoing in _outgoing)
                                  _buildOutgoing(context, outgoing),
                              if (!widget.reelsOnly &&
                                  // One choice alone is no choice.
                                  (_reelsEnabled || _canModerate) &&
                                  (admitted || (_reels && !showMembership)))
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 0, 20, 8),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      ChoiceChip(
                                        label: Text(
                                            copy(ne: 'समाचार', en: 'Feed')),
                                        selected: !_queue && !_reels,
                                        onSelected:
                                            _busy ? null : (_) => _selectFeed(),
                                      ),
                                      if (_reelsEnabled)
                                        ChoiceChip(
                                          label: Text(
                                            copy(ne: 'भिडियो', en: 'Reels'),
                                          ),
                                          selected: _reels,
                                          onSelected: _busy
                                              ? null
                                              : (_) => _selectFeed(reels: true),
                                        ),
                                      if (_canModerate && _error == null)
                                        ChoiceChip(
                                          label: Text(
                                            copy(
                                                ne: 'समीक्षा',
                                                en: 'Moderation'),
                                          ),
                                          selected: _queue,
                                          onSelected: _busy
                                              ? null
                                              : (_) => _selectFeed(queue: true),
                                        ),
                                    ],
                                  ),
                                ),
                              if (admitted && !_queue && _posts.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                  ),
                                  child: HeritageHeading(
                                    _reels
                                        ? copy(
                                            ne: 'पारिवारिक भिडियो',
                                            en: 'Family reels',
                                          )
                                        : copy(
                                            ne: 'हाम्रो समुदाय',
                                            en: 'Our community',
                                          ),
                                    subtitle: purpose,
                                    icon: _reels
                                        ? Icons.video_library_outlined
                                        : Icons.groups_outlined,
                                  ),
                                ),
                              if (admitted && _posts.isEmpty && _error == null)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                  ),
                                  child: HeritageEmpty(
                                    icon: _reels
                                        ? Icons.video_library_outlined
                                        : Icons.forum_outlined,
                                    message: _reels
                                        ? copy(
                                            ne: 'अहिले कुनै पारिवारिक रिल छैन। भिडियो पठाएपछि समीक्षकले हेर्नुहुनेछ।',
                                            en: 'No family reels to show yet. New videos go through moderation.',
                                          )
                                        : _queue
                                            ? copy(
                                                ne: 'समीक्षा गर्न बाँकी पोस्ट छैन।',
                                                en: 'No posts awaiting review',
                                              )
                                            : copy(
                                                ne: 'अहिलेसम्म कुनै पोस्ट छैन। पारिवारिक समाचार लेखेर सुरु गर्नुहोस्।',
                                                en: 'No posts yet. Share a family update to get started.',
                                              ),
                                  ),
                                ),
                              for (var i = 0; i < _posts.length; i++) ...[
                                if (i > 0)
                                  ColoredBox(
                                    color: context.colors.stone,
                                    child: const SizedBox(
                                      height: 8,
                                      width: double.infinity,
                                    ),
                                  ),
                                CommunityPostCard(
                                  api: widget.apiService,
                                  photoCache: _photoCache,
                                  post: _posts[i] as Map,
                                  busy: _busy,
                                  showReels: _reelsEnabled || widget.reelsOnly,
                                  onLike: () => _action(() async {
                                    final post = _posts[i] as Map;
                                    await widget.apiService.requestJson(
                                      '/community/posts/${post['id']}/like',
                                      method: 'PUT',
                                      data: {'liked': post['isLiked'] != true},
                                    );
                                  }),
                                  onComments: () async {
                                    final post = _posts[i] as Map;
                                    await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => CommunityCommentsScreen(
                                          api: widget.apiService,
                                          post: post,
                                        ),
                                      ),
                                    );
                                    if (mounted) {
                                      await _load();
                                    }
                                  },
                                  onMenuSelected: (action) => _handleMenuAction(
                                      _posts[i] as Map, action),
                                  onPlayReel: () => _playReel(
                                      (_posts[i] as Map)['id'] as String),
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ));
  }
}

/// A post on its way to the server.
class _Outgoing {
  _Outgoing(this.data, this.photo);

  final Map<String, dynamic> data;
  CommunityPickedPhoto? photo;
  String? postId;
  int? version;
  Map<String, dynamic>? upload;
  String? noticeKey;
  String? error;
  bool tried = false;
}
