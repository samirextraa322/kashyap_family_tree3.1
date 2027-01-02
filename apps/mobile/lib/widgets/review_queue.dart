import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/distant_join.dart';
import '../services/family_code_join.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/open_reports.dart';
import '../services/review_queue.dart';
import '../screens/comment_cases_screen.dart';
import '../screens/community/community_editors.dart';
import '../screens/family_code_join/admin_join_review_screen.dart';
import '../screens/new_family/distant_join_flows.dart';
import '../theme/app_theme.dart';
import 'look/look_parts.dart';
import 'look/quiet_loading.dart';
import 'person_avatar.dart';

/// "To review" on My family: what waits for this owner or admin. Nothing shows
/// while nothing waits.
class ReviewSection extends StatefulWidget {
  const ReviewSection({super.key, required this.api, required this.familyId});

  final GenealogyApiService api;
  final String familyId;

  @override
  State<ReviewSection> createState() => _ReviewSectionState();
}

class _ReviewSectionState extends State<ReviewSection>
    with AutomaticKeepAliveClientMixin {
  late final int _session;
  List<ReviewItem> _items = const [];
  List<DistantJoinRequestItem> _secondYes = const [];
  List<FamilyCodeJoinRequest> _codeJoins = const [];
  List<FamilyCodeJoinRequest> _refused = const [];
  List<AloneDecision> _decided = const [];

  /// The one card being answered; nothing else can be pressed meanwhile.
  String? _busy;
  ReviewAnswer? _sending;

  /// Answers whose outcome could not be read back yet.
  final Map<String, ReviewAnswer> _unsure = {};
  OpenReports _reports = const OpenReports();
  String? _said, _loadProblem;

  /// The card [_said] is about, while that card is still there.
  String? _saidFor;
  final _saidPlace = GlobalKey();

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  // Scrolling away must not forget what was just said or is still being sent.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _reports = const OpenReports();
        _items = const [];
        _secondYes = const [];
        _codeJoins = const [];
        _refused = const [];
        _decided = const [];
        _unsure.clear();
        _said = _loadProblem = _busy = null;
      });
    }
  }

  Future<void> _load() async {
    if (!_current) return;
    try {
      // All at once: one after the other left the page without its cards for
      // several seconds.
      // Only the queue itself can fail; the optional lists answer with nothing.
      final joins = loadWaitingCodeJoins(widget.api, widget.familyId);
      final asked = (
        loadReviewSecondYes(widget.api, widget.familyId),
        loadOpenReports(widget.api),
        joins,
        loadAloneDecisions(widget.api, widget.familyId),
        loadRefusedCodeJoins(widget.api, widget.familyId),
      ).wait;
      // People waiting to join are drawn as soon as they are known.
      unawaited(joins.then((found) {
        if (_current && found.isNotEmpty) setState(() => _codeJoins = found);
      }));
      final items = await loadReviewQueue(widget.api, widget.familyId);
      final (secondYes, reports, codeJoins, decided, refused) = await asked;
      if (!_current) return;
      setState(() {
        _decided = decided;
        _items = items;
        _secondYes = secondYes;
        _reports = reports;
        _codeJoins = codeJoins;
        _refused = refused;
        _loadProblem = null;
        _unsure.removeWhere((key, _) => !items.any((i) => i.key == key));
      });
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() =>
          _loadProblem = friendlyError(error, nepali: context.usesNepali));
    }
  }

  Future<void> _answer(ReviewItem item, ReviewAnswer answer) async {
    if (!_current || _busy != null) return;
    setState(() {
      _busy = item.key;
      _said = _saidFor = null;
    });
    try {
      final note = answer == ReviewAnswer.yes
          ? (await _confirm(item) ? '' : null)
          : await showDialog<String>(
              context: context,
              builder: (_) => _Reason(item: item, answer: answer));
      if (note == null || !_current) return;
      setState(() => _sending = answer);
      await _send(item, answer, note);
    } finally {
      if (_current) {
        setState(() {
          _busy = null;
          _sending = null;
        });
      }
    }
  }

  Future<void> _send(ReviewItem item, ReviewAnswer answer, String note) async {
    final (path, data) = item.request(answer, note);
    try {
      await widget.api.requestJson(path,
          method: 'POST', data: data, boundAccountId: widget.api.chatAccountId);
    } catch (error) {
      if (!_current) return;
      final status =
          error is ApiRequestException ? error.statusCode : failureStatus(error);
      final code = error is ApiRequestException ? error.errorCode : null;
      // "Already decided" may be this very answer, arrived but not heard of.
      final decided = const {
        'INVALID_CLAIM_STATE',
        'CANNOT_MODIFY_PROCESSED_REQUEST'
      }.contains(code);
      if (!decided &&
          status != null &&
          status >= 400 &&
          status < 500 &&
          status != 404 &&
          status != 408) {
        if (!mounted) return;
        setState(() {
          _said = reviewRefusal(error, nepali: context.usesNepali);
          _saidFor = item.key;
        });
        await _load();
        _showSaid();
        return;
      }
      await _check(item, answer, error);
      return;
    }
    if (!mounted || !_current) return;
    setState(() => _said = _done(item, answer));
    await _load();
    _showSaid();
  }

  /// What just happened is said at the top of the list, which may be far above
  /// the button pressed. The next one to answer is right under it.
  void _showSaid() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final place = _saidPlace.currentContext;
      if (_current && place != null) Scrollable.ensureVisible(place);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// The answer may or may not have arrived: the server is asked before
  /// anything is said.
  Future<void> _check(ReviewItem item, ReviewAnswer answer,
      [Object? failure]) async {
    ReviewOutcome outcome;
    Map? answered;
    try {
      final now = await widget.api.requestJson(item.detailPath,
          boundAccountId: widget.api.chatAccountId);
      outcome = item.outcome(now as Map, answer, widget.api.chatAccountId);
      if (now['alreadyAnswered'] is Map) answered = now['alreadyAnswered'] as Map;
    } on ApiRequestException catch (error) {
      if (!mounted || !_current) return;
      if (error.statusCode == 404 || error.statusCode == 403) {
        outcome = ReviewOutcome.quicker;
      } else {
        setState(() => _unsure[item.key] = answer);
        return;
      }
    } catch (_) {
      if (!_current) return;
      setState(() => _unsure[item.key] = answer);
      return;
    }
    if (!mounted || !_current) return;
    final copy = context.launchText;
    setState(() {
      _unsure.remove(item.key);
      _saidFor = item.key;
      _said = switch (outcome) {
        ReviewOutcome.done => _done(item, answer),
        ReviewOutcome.quicker => alreadyAnsweredText(answered, nepali: context.usesNepali) ?? copy(
            ne: 'यसमा अघि नै निर्णय भइसक्यो वा फिर्ता लिइयो। तपाईंले केही गर्नु पर्दैन।',
            en: 'This has already been decided or taken back. You do not need to do anything.'),
        ReviewOutcome.notSent => [
            if (failure != null && isConnectionProblem(failure))
              friendlyError(failure, nepali: context.usesNepali),
            copy(
                ne: 'तपाईंको जवाफ अझै पुगेको देखिएन। फेरि थिच्न सक्नुहुन्छ।',
                en: 'Your answer has not arrived. You can press again.'),
          ].join(' '),
      };
    });
    await _load();
    _showSaid();
  }

  Future<void> _checkAgain(ReviewItem item) async {
    final answer = _unsure[item.key];
    if (answer == null || _busy != null || !_current) return;
    setState(() {
      _busy = item.key;
      _said = _saidFor = null;
    });
    try {
      await _check(item, answer);
    } finally {
      if (_current) setState(() => _busy = null);
    }
  }

  String _done(ReviewItem item, ReviewAnswer answer) {
    final copy = context.launchText;
    return switch (answer) {
      ReviewAnswer.no =>
        copy(ne: 'तपाईंको ‘होइन’ राखियो।', en: 'Your no is saved.'),
      ReviewAnswer.ask =>
        copy(ne: 'तपाईंको प्रश्न पठाइयो।', en: 'Your question was sent.'),
      ReviewAnswer.yes
          when item.isClaim && item.status != 'PENDING_TIER2' && !item.alone =>
        copy(
            ne: 'तपाईंको ‘हो’ राखियो। अब अर्को व्यवस्थापकको ‘हो’ चाहिन्छ।',
            en: 'Your yes is saved. Now another admin has to say yes.'),
      ReviewAnswer.yes when item.isClaim =>
        copy(ne: 'उहाँ परिवारमा जोडिनुभयो।', en: 'They have joined the family.'),
      ReviewAnswer.yes =>
        copy(ne: 'वंशवृक्षमा मिलाइयो।', en: 'The tree is updated.'),
    };
  }

  Future<void> _openReport(OpenReport report) async {
    if (!_current || !report.onPhone || _busy != null) return;
    setState(() => _said = _saidFor = null);
    final decided = await Navigator.push<Object?>(
        context,
        MaterialPageRoute<Object?>(
            builder: (_) => report.kind == 'COMMENT'
                ? CommentCasesScreen(api: widget.api, postId: report.postId!)
                : CommunityReportEvidenceScreen(
                    api: widget.api,
                    post: {'id': report.postId!},
                    decide: true)));
    if (!mounted || !_current) return;
    final copy = context.launchText;
    final said = switch (decided) {
      'PUBLISHED' => copy(
          ne: 'पोस्ट राखियो। रिपोर्ट बन्द भयो।',
          en: 'The post stays. The reports are closed.'),
      'REJECTED' => copy(
          ne: 'पोस्ट लुकाइयो। रिपोर्ट बन्द भयो।',
          en: 'The post is hidden. The reports are closed.'),
      _ => null,
    };
    if (said != null) setState(() => _said = said);
    await _load();
    if (said != null) _showSaid();
  }

  /// One row for a comment or a post, one card together for what is decided on
  /// the website, and a line for what the server did not list yet.
  List<Widget> _reported(BuildContext context) {
    if (_reports.total == 0) return const [];
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context).textTheme;
    String number(int n) => localDigits('$n', nepali: nepali);
    final website = [
      for (final report in _reports.items)
        if (!report.onPhone) report
    ];
    final unlisted = _reports.total - _reports.items.length;
    String named(String kind, int n) {
      final (one, many, ne) = switch (kind) {
        'EVENT' => ('an event', 'events', 'कार्यक्रम'),
        'EVENT_PHOTO' => (
            'a photo of an event',
            'photos of events',
            'कार्यक्रमको फोटो'
          ),
        'CHAT_MESSAGE' => ('a chat message', 'chat messages', 'च्याटको सन्देश'),
        _ => ('another item', 'other items', 'अन्य कुरा'),
      };
      return copy(
          ne: n == 1 ? ne : '${number(n)} $ne',
          en: n == 1 ? one : '$n $many');
    }

    final kinds = <String, int>{};
    for (final report in website) {
      kinds[report.kind] = (kinds[report.kind] ?? 0) + 1;
    }
    final names = [
      for (final entry in kinds.entries) named(entry.key, entry.value)
    ].join(', ');
    // "More" only where something else in this list is not on the website.
    final more = _reports.total +
            _items.length +
            _codeJoins.length +
            _secondYes.length >
        website.length;
    final n = website.length;
    return [
      const SizedBox(height: 12),
      Text(copy(ne: 'रिपोर्ट गरिएका', en: 'Reported'),
          style: theme.titleMedium),
      for (final report in _reports.items)
        if (report.onPhone) ...[
          const SizedBox(height: 10),
          SoftCard(
            key: Key('review-report-${report.kind}-${report.id}'),
            margin: EdgeInsets.zero,
            color: context.colors.softPeach,
            child: ListTile(
              minTileHeight: 64,
              title: Text(
                  report.kind == 'COMMENT'
                      ? copy(
                          ne: 'पोस्टमा गरिएको टिप्पणी',
                          en: 'A comment on a post')
                      : copy(ne: 'समुदायको पोस्ट', en: 'A community post'),
                  style: theme.titleMedium),
              subtitle: Text(
                  [
                    if (report.reportedAt != null)
                      friendlyRelative(report.reportedAt, nepali: nepali),
                    if (report.reportCount > 1)
                      copy(
                          ne: '${number(report.reportCount)} रिपोर्ट',
                          en: '${report.reportCount} reports'),
                  ].join(' · '),
                  style: theme.bodySmall),
              trailing: const RowArrow(),
              onTap: () => _openReport(report),
            ),
          ),
        ],
      if (n > 0) ...[
        const SizedBox(height: 10),
        SoftCard(
          key: const Key('review-report-website'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
                copy(
                    ne: '${more ? 'अरू ' : ''}${number(n)} वटाको निर्णय एडमिन वेबसाइटमा हुन्छ: $names।',
                    en: '$n ${more ? 'more' : n == 1 ? 'reported thing' : 'reported things'} ${n == 1 ? 'is' : 'are'} decided on the admin website: $names.'),
                style: theme.bodyLarge),
          ),
        ),
      ],
      if (unlisted > 0) ...[
        const SizedBox(height: 10),
        Text(
            copy(
                ne: 'अरू ${number(unlisted)} वटा रिपोर्ट, पुरानाको निर्णय भएपछि यहाँ देखिन्छन्।',
                en: '$unlisted more reported ${unlisted == 1 ? 'one appears' : 'ones appear'} here as older ones are decided.'),
            key: const Key('review-report-unlisted'),
            style: theme.bodyLarge),
      ],
    ];
  }

  Future<void> _openJoin(FamilyCodeJoinRequest join) async {
    // What was said about an earlier answer is not about this one.
    setState(() => _said = _saidFor = null);
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => AdminJoinReviewScreen(
          api: widget.api,
          requestId: join.id,
          initialRequest: join,
          askedBefore: _askedBefore(join),
        ),
      ),
    );
    // Asked again however the page was left: an answer may have been given.
    if (_current) _load();
  }

  Future<void> _undo(AloneDecision decided) async {
    if (_busy != null || !_current) return;
    final nepali = context.usesNepali;
    final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              scrollable: true,
              content: Text(dialog.launchText(
                  ne: '${decided.name(nepali)} परिवारबाट अलग हुनुहुन्छ र फेरि प्रतीक्षामा पर्नुहुन्छ। फिर्ता लिने?',
                  en: '${decided.name(nepali)} is taken out of the family again and waits as before. Undo?')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(dialog.launchText(
                        ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
                FilledButton(
                    key: const Key('review-confirm-undo'),
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(dialog.launchText(
                        ne: 'फिर्ता लिनुहोस्', en: 'Undo'))),
              ],
            ));
    if (yes != true || !_current) return;
    setState(() {
      _busy = decided.id;
      _said = _saidFor = null;
    });
    String? said;
    try {
      await undoAloneDecision(widget.api, decided.id);
      if (!mounted) return;
      said = context.launchText(ne: 'फिर्ता लिइयो।', en: 'Undone.');
    } catch (error) {
      if (!mounted) return;
      said = friendlyError(error, nepali: context.usesNepali);
    }
    if (!_current) return;
    setState(() {
      _busy = null;
      _said = said;
    });
    await _load();
    _showSaid();
  }

  Future<bool> _confirm(ReviewItem item) async {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final asker = item.asker(nepali) ?? item.email ?? _someone(context);
    final person = item.personName(nepali) ?? _someone(context);
    final added =
        item.addedName(nepali) ?? item.relativeName(nepali) ?? _someone(context);
    final body = const {'ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'}
            .contains(item.type) && !item.isClaim
        ? copy(
            ne: 'स्वीकृत गर्नेबित्तिकै $added वंशवृक्षमा थपिनुहुन्छ।',
            en: '$added is added to the family tree as soon as you approve.')
        : item.type == 'RECORD_DEATH' && !item.isClaim
        ? copy(
            ne: 'स्वीकृत गर्नेबित्तिकै वंशवृक्षमा $person दिवंगत लेखिनुहुन्छ।',
            en: '$person is marked as passed away in the family tree as soon as you approve.')
        : !item.isClaim
        ? copy(
            ne: '$personको यो बदलाव स्वीकृत गर्नेबित्तिकै वंशवृक्षमा हुन्छ।',
            en: 'This change to $person is made in the family tree as soon as you approve it.')
        : item.status == 'PENDING_TIER2' || item.alone
            ? copy(
                ne: '$askerको खाता वंशवृक्षको $personसँग जोडिन्छ, र उहाँले परिवारका कुरा देख्नुहुन्छ। चिन्नुहुन्छ भने मात्र ‘हो’ भन्नुहोस्।',
                en: '$asker’s account becomes $person in the tree and sees what the family shares. Say yes only if you know them.')
            : copy(
                ne: '$asker नै $person हुनुहुन्छ भन्ने तपाईंलाई थाहा छ भने मात्र ‘हो’ भन्नुहोस्। त्यसपछि अर्को व्यवस्थापकको ‘हो’ पनि चाहिन्छ।',
                en: 'Say yes only if you know that $asker is $person. Another admin then has to say yes too.');
    final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              scrollable: true,
              title: Text(item.isClaim
                  ? dialog.launchText(ne: '‘हो’ भन्ने?', en: 'Say yes?')
                  : dialog.launchText(ne: 'बदलाव स्वीकृत गर्ने?', en: 'Approve change?'),
                  textScaler: MediaQuery.textScalerOf(dialog).clamp(maxScaleFactor: 1.3)),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(body),
                  if (!item.isClaim) ...[
                    const SizedBox(height: 12),
                    Text(dialog.launchText(
                        ne: 'यसलाई फिर्ता लिने बटन छैन।',
                        en: 'There is no undo button for this.')),
                  ],
                  if (item.isClaim && item.alone) ...[
                    const SizedBox(height: 12),
                    Text(dialog.launchText(
                        ne: aloneNoticeNe, en: aloneNoticeEn)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                      key: const Key('review-confirm-yes'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(
                          item.isClaim
                              ? dialog.launchText(ne: 'हो', en: 'Yes')
                              : dialog.launchText(ne: 'बदलाव स्वीकृत गर्नुहोस्', en: 'Approve change'),
                          textAlign: TextAlign.center)),
                  const SizedBox(height: 4),
                  TextButton(
                      style:
                          TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(dialog.launchText(
                          ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
                ],
              ),
            ));
    return yes == true && _current;
  }

  /// The person's name in the tree, else the account's, else a neutral word.
  String _joinedName(AloneDecision decided, {required bool nepali}) {
    final name = decided.name(nepali);
    if (name.isNotEmpty) return name;
    final account = decided.json['accountName'];
    if (account is String && account.isNotEmpty) return account;
    return nepali ? 'नयाँ सदस्य' : 'New member';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!_current ||
        (_items.isEmpty &&
            _reports.total == 0 &&
            _secondYes.isEmpty &&
            _codeJoins.isEmpty &&
            _refused.isEmpty &&
            _decided.isEmpty &&
            _said == null &&
            _loadProblem == null)) {
      return const SizedBox.shrink();
    }
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    // The same people the card on Home counts.
    final waiting = reviewWaitingCount(_items.length, _codeJoins.length,
        _secondYes.length, _reports.total);
    final count = localDigits('$waiting', nepali: context.usesNepali);
    // One card for each person, their latest refusal. While they are asking
    // again it cannot be undone, so the new request says it instead.
    final seen = {for (final join in _codeJoins) join.accountId};
    final refused = [
      for (final join in _refused)
        if (join.accountId.isEmpty || seen.add(join.accountId)) join
    ];
    return Padding(
      key: const Key('review-section'),
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
              header: true,
              child: Text(
                  '${copy(ne: 'हेर्न बाँकी', en: 'To review')}'
                  '${waiting == 0 ? '' : ' ($count)'}',
                  key: const Key('review-title'),
                  style: theme.titleMedium)),
          if (_said != null && !_items.any((i) => i.key == _saidFor)) ...[
            const SizedBox(height: 8),
            KeyedSubtree(key: _saidPlace, child: _saidLine(theme)),
          ],
          ..._reported(context),
          if (_loadProblem != null) ...[
            const SizedBox(height: 8),
            Text(_loadProblem!, style: theme.bodyLarge),
            TextButton(
                key: const Key('review-retry'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _load,
                child: Text(copy(
                    ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
          ],
          for (final item in _items) ...[
            const SizedBox(height: 10),
            _card(context, item),
          ],
          for (final join in _codeJoins) ...[
            const SizedBox(height: 10),
            SoftCard(
              key: Key('review-fcjoin-${join.id}'),
              margin: EdgeInsets.zero,
              color: context.colors.softPeach,
              child: ListTile(
                minTileHeight: 64,
                title: Text(
                  copy(
                    ne: '${join.requesterFirstName(nepali: true)} जोडिन चाहनुहुन्छ',
                    en: '${join.requesterFirstName(nepali: false)} wants to join',
                  ),
                  style: theme.titleMedium,
                ),
                subtitle: Text(
                  [
                    if (join.needsOneMoreAdmin)
                      copy(
                        ne: 'उहाँ १८ वर्षमुनिको भएकाले अर्को एक जना व्यवस्थापकले पनि ‘हो’ भन्नुपर्छ।',
                        en: 'One more admin must also say yes, because this person is under 18.',
                      )
                    else
                      copy(
                        ne: 'पारिवारिक कोडबाट',
                        en: 'With the family code',
                      ),
                    if (_askedBefore(join))
                      copy(ne: askedBeforeNe, en: askedBeforeEn),
                  ].join('\n'),
                  style: theme.bodySmall,
                ),
                onTap: () => _openJoin(join),
              ),
            ),
          ],
          for (final join in refused) ...[
            const SizedBox(height: 10),
            SoftCard(
              key: Key('review-fcjoin-refused-${join.id}'),
              margin: EdgeInsets.zero,
              child: ListTile(
                minTileHeight: 64,
                title: Text(
                  copy(
                    ne: '${join.requesterFirstName(nepali: true)}को अनुरोध अस्वीकार गरियो',
                    en: '${join.requesterFirstName(nepali: false)}’s request was declined',
                  ),
                  style: theme.bodyLarge,
                ),
                subtitle: Text(
                  copy(
                    ne: 'गल्तीले हो भने फिर्ता लिन सकिन्छ',
                    en: 'Can be undone if it was a mistake',
                  ),
                  style: theme.bodySmall,
                ),
                onTap: () => _openJoin(join),
              ),
            ),
          ],
          for (final decided in _decided) ...[
            const SizedBox(height: 10),
            SoftCard(
              key: Key('review-decided-${decided.id}'),
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                        copy(
                            ne: 'तपाईंको परिवारमा एक जना व्यवस्थापकको स्वीकृतिले जोडियो: ${_joinedName(decided, nepali: true)}',
                            en: 'Joined on one admin’s yes: ${_joinedName(decided, nepali: false)}'),
                        style: theme.bodyLarge),
                    if (decided.json['undoUntil'] is String)
                      if (DateTime.tryParse(decided.json['undoUntil'] as String)
                          case final until?) ...[
                        const SizedBox(height: 4),
                        Text(
                          copy(
                            ne: '${reviewDay(until.toLocal(), nepali: true)} सम्म फिर्ता लिन सकिन्छ।',
                            en: 'Can be undone until ${reviewDay(until.toLocal(), nepali: false)}.',
                          ),
                          style: theme.bodySmall,
                        ),
                      ],
                    const SizedBox(height: 8),
                    OutlinedButton(
                        key: Key('review-undo-${decided.id}'),
                        onPressed: _busy != null ? null : () => _undo(decided),
                        child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Undo'),
                            textAlign: TextAlign.center)),
                  ],
                ),
              ),
            ),
          ],
          for (final pending in _secondYes) ...[
            const SizedBox(height: 10),
            SoftCard(
              key: Key('review-second-yes-${pending.id}'),
              margin: EdgeInsets.zero,
              color: context.colors.softPeach,
              child: ListTile(
                minTileHeight: 64,
                title: Text(
                  copy(
                    ne: 'टाढाको आफन्त पुष्टि गर्नुहोस्: ${pending.toSecondYesInfo(nepali: context.usesNepali).personName}',
                    en: 'Confirm distant relative: ${pending.toSecondYesInfo(nepali: context.usesNepali).personName}',
                  ),
                ),
                subtitle: Text(
                  copy(
                    ne: 'पुष्टि गर्न थिच्नुहोस्',
                    en: 'Tap to confirm',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push<bool>(
                    context,
                    MaterialPageRoute<bool>(
                      builder: (_) => SecondYesFlowScreen(
                        api: widget.api,
                        initialItem: pending,
                      ),
                    ),
                  );
                  if (_current) await _load();
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  bool _askedBefore(FamilyCodeJoinRequest join) =>
      join.accountId.isNotEmpty &&
      _refused.any((old) => old.accountId == join.accountId);

  Widget _saidLine(TextTheme theme) => Semantics(
      liveRegion: true,
      child: Text(_said!,
          key: const Key('review-said'), style: theme.bodyLarge));

  String _someone(BuildContext context) =>
      context.launchText(ne: 'परिवारका एक जना', en: 'somebody in the family');

  String _sentence(BuildContext context, ReviewItem item) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final who = item.asker(nepali) ??
        item.email ??
        copy(ne: 'परिवारका एक सदस्य', en: 'A family member');
    final person = item.personName(nepali) ?? _someone(context);
    if (item.isClaim) {
      return copy(
          ne: '$who भन्नुहुन्छ: “वंशवृक्षको $person म नै हुँ।”',
          en: '$who says: “I am $person in the tree.”');
    }
    final added = item.addedName(nepali) ?? _someone(context);
    final other = item.relativeName(nepali) ?? added;
    String linked(String ne, String en) => copy(
        ne: '$who $otherलाई $personको $neका रूपमा जोड्न चाहनुहुन्छ।',
        en: '$who asks to connect $other as $en of $person.');
    String add(String ne, String en) => copy(
        ne: '$who $addedलाई $personको $neका रूपमा थप्न चाहनुहुन्छ।',
        en: '$who asks to add $added as $en of $person.');
    return switch (item.type) {
      'EDIT_PERSON' => copy(
          ne: '$who $personको विवरण सच्याउन चाहनुहुन्छ।',
          en: '$who asks to correct the details of $person.'),
      'RECORD_DEATH' => copy(
          ne: '$who $person दिवंगत हुनुभएको लेख्न चाहनुहुन्छ।',
          en: '$who asks to record that $person has passed away.'),
      'ADD_CHILD' when item.json['secondParentName'] is Map => () {
          // A name this admin may not see is left out by the server.
          final names = item.json['secondParentName'] as Map;
          final second = (nepali ? names['ne'] ?? names['en'] : names['en'] ?? names['ne']) ??
              copy(ne: 'तपाईंले हेर्न नमिल्ने अर्का अभिभावक', en: 'another parent you cannot see');
          return copy(
              ne: '$who $otherलाई $person र $secondको सन्तानका रूपमा थप्न चाहनुहुन्छ।',
              en: '$who asks to add $other as a child of $person and $second.');
        }(),
      'ADD_CHILD' => add('सन्तान', 'a child'),
      'ADD_PARENT' => add('आमा वा बुबा', 'a parent'),
      'ADD_SPOUSE' => add('जीवनसाथी', 'the spouse'),
      'ADD_PARENT_LINK' when item.isChildLink => linked('सन्तान', 'a child'),
      'ADD_PARENT_LINK' => linked('आमा वा बुबा', 'a parent'),
      'ADD_SPOUSE_LINK' => linked('जीवनसाथी', 'the spouse'),
      'REMOVE_PARENT_LINK' => copy(
          ne: '$who $person र $otherबीचको आमाबुबा र सन्तानको नाता हटाउन चाहनुहुन्छ।',
          en: '$who asks to remove the parent and child link between $person and $other.'),
      'REMOVE_SPOUSE_LINK' => copy(
          ne: '$who $person र $otherबीचको जीवनसाथीको नाता हटाउन चाहनुहुन्छ।',
          en: '$who asks to remove the spouse link between $person and $other.'),
      _ => copy(
          ne: '$who ${item.personName(nepali) ?? added}बारे अनुरोध पठाउनुभएको छ।',
          en: '$who sent a request about ${item.personName(nepali) ?? added}.'),
    };
  }

  String _warning(BuildContext context, String code) {
    final copy = context.launchText;
    return switch (code) {
      'DISPUTED' => copy(ne: 'यसमा विवाद छ।', en: 'This is disputed.'),
      'RELATIVE_OBJECTED' => copy(
          ne: 'एक आफन्तले यो मिलेन भन्नुभएको छ।',
          en: 'A relative said this is not right.'),
      'POSSIBLE_DUPLICATE' => copy(
          ne: 'यस्तै व्यक्ति वंशवृक्षमा पहिले नै हुन सक्नुहुन्छ।',
          en: 'This person may already be in the tree.'),
      'PROTECTED_CHILD' => copy(
          ne: 'यो सुरक्षित विवरण हो: बालबालिकाको, वा जन्म मिति नभएको।',
          en: 'This is a protected record: of a child, or with no birth date.'),
      'ESCALATED' => copy(
          ne: 'यो मुख्य एडमिनकहाँ पठाइएको छ।',
          en: 'This was passed to the main admin.'),
      _ => copy(
          ne: 'यसमा अलि बढी जाँच्नुपर्ने कुरा छ।',
          en: 'This needs a closer look.'),
    };
  }

  Widget _card(BuildContext context, ReviewItem item) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final muted = theme.bodyMedium?.copyWith(color: colors.muted);
    final busy = _busy == item.key;
    final unsure = _unsure.containsKey(item.key);
    final sent = reviewSentOn(item, nepali: nepali);
    final name = item.personName(nepali) ?? item.addedName(nepali) ?? '';
    Widget line(String text, {TextStyle? style, double top = 8}) => Padding(
        padding: EdgeInsets.only(top: top), child: Text(text, style: style));

    Widget label(ReviewAnswer answer, String words) => busy && _sending == answer
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8),
            Flexible(
                child: Text(copy(ne: 'पठाउँदै…', en: 'Sending…'),
                    textAlign: TextAlign.center)),
          ])
        : Text(words, textAlign: TextAlign.center);

    VoidCallback? press(ReviewAnswer answer) =>
        _busy != null ? null : () => _answer(item, answer);

    return SoftCard(
      key: Key('review-${item.key}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              // No record yet: initials only, and nothing is asked for.
              child: PersonAvatar(
                  api: widget.api,
                  personId: item.personId ?? item.id,
                  name: name,
                  photoVersion:
                      item.personId == null ? null : item.photoVersion),
            ),
            line(_sentence(context, item), style: theme.titleMedium, top: 10),
            if (item.isClaim && item.email != null)
              line(item.email!, style: muted, top: 4),
            if (item.isClaim && (item.said?.trim().isNotEmpty ?? false))
              line(copy(
                  ne: 'उहाँले लेख्नुभएको: ${item.said!.trim()}',
                  en: 'They wrote: ${item.said!.trim()}')),
            for (final change in item.changes)
              if (change['field'] != 'isChild')
                _change(context, item, change),
            if (sent != null)
              line(copy(ne: 'पठाएको: $sent', en: 'Sent: $sent'), style: muted),
            if (item.hasFirstYes)
              line(
                  item.firstYesIsMine
                      ? copy(
                          ne: 'तपाईंले ‘हो’ भन्नुभएको छ। अर्को व्यवस्थापकको ‘हो’ बाँकी छ।',
                          en: 'You said yes. Another admin’s yes is still needed.')
                      : copy(
                          ne: '${item.firstYesName ?? 'एक व्यवस्थापक'}ले ‘हो’ भन्नुभएको छ।',
                          en: '${item.firstYesName ?? 'An admin'} has said yes.'),
                  style: theme.bodyLarge)
            else if (item.isClaim && item.mayAnswer && !item.alone)
              line(
                  copy(
                      ne: 'दुई जना व्यवस्थापकले ‘हो’ भनेपछि मात्र उहाँ जोडिनुहुन्छ।',
                      en: 'They join only after two admins say yes.'),
                  style: muted),
            if (item.isClaim && item.alone && item.mayAnswer)
              line(copy(ne: aloneNoticeNe, en: aloneNoticeEn),
                  style: theme.bodyLarge),
            if (item.forTheWebsite)
              Container(
                key: Key('review-warning-${item.key}'),
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: colors.marigoldSoft,
                    borderRadius: BorderRadius.circular(12)),
                child: Text(
                    [
                      for (final code in item.warnings) _warning(context, code),
                      if (item.tooMuchForTheApp)
                        copy(
                            ne: 'यसमा एपले देखाउन सक्नेभन्दा बढी कुरा छ।',
                            en: 'There is more here than the app can show.'),
                      copy(
                          ne: 'यसको निर्णय एडमिन वेबसाइटमा हुन्छ।',
                          en: 'This is decided on the admin website.'),
                    ].join(' '),
                    style: theme.bodyLarge
                        ?.copyWith(color: colors.marigoldInk)),
              )
            else if (item.block == 'CLOSE_FAMILY')
              line(
                  copy(
                      ne: 'यो तपाईंको नजिकको परिवारको कुरा हो, त्यसैले अर्को व्यवस्थापकले निर्णय गर्नुपर्छ।',
                      en: 'This is about your close family, so another admin has to decide.'),
                  style: theme.bodyLarge),
            // A yes that no second person could ever follow is worth saying now.
            if (!item.otherReviewer &&
                !item.alone &&
                !item.forTheWebsite &&
                (item.isClaim || item.block != null))
              line(
                  copy(
                      ne: 'अहिले यो हेर्न सक्ने अर्को व्यवस्थापक हुनुहुन्न। परिवार प्रमुखले “व्यवस्थापक थप्नुहोस्” बाट एक जना थप्न सक्नुहुन्छ।',
                      en: 'There is no other admin who can look at this now. The family owner can add one with “Add an admin”.'),
                  style: theme.bodyLarge),
            if (_said != null && _saidFor == item.key) ...[
              const SizedBox(height: 12),
              _saidLine(theme),
            ],
            if (unsure) ...[
              line(
                  copy(
                      ne: 'जवाफ पुग्यो कि पुगेन, थाहा भएन। इन्टरनेट जाँचेर “फेरि हेर्नुहोस्” थिच्नुहोस्।',
                      en: 'We could not tell whether your answer arrived. Check your internet, then press “Check again”.'),
                  style: theme.bodyLarge,
                  top: 12),
              const SizedBox(height: 8),
              if (busy) const BusyLine(),
              FilledButton(
                  key: Key('review-check-${item.key}'),
                  onPressed: _busy != null ? null : () => _checkAgain(item),
                  child: Text(copy(ne: 'फेरि हेर्नुहोस्', en: 'Check again'),
                      textAlign: TextAlign.center)),
            ] else if (item.mayAnswer) ...[
              const SizedBox(height: 14),
              FilledButton(
                  key: Key('review-yes-${item.key}'),
                  onPressed: press(ReviewAnswer.yes),
                  child: label(
                      ReviewAnswer.yes, copy(ne: 'हो', en: 'Yes'))),
              const SizedBox(height: 8),
              OutlinedButton(
                  key: Key('review-no-${item.key}'),
                  onPressed: press(ReviewAnswer.no),
                  child:
                      label(ReviewAnswer.no, copy(ne: 'होइन', en: 'No'))),
              if (item.mayAsk) ...[
                const SizedBox(height: 4),
                TextButton(
                    key: Key('review-ask-${item.key}'),
                    style:
                        TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: press(ReviewAnswer.ask),
                    child: label(ReviewAnswer.ask,
                        copy(ne: 'थप सोध्नुहोस्', en: 'Ask for more'))),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _change(BuildContext context, ReviewItem item, Map change) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context).textTheme;
    final field = '${change['field']}';
    String value(Object? v) => reviewValue(field, v, nepali: nepali);
    // A new person has nothing old to compare with.
    final isNew = const {'ADD_PARENT', 'ADD_CHILD', 'ADD_SPOUSE'}
        .contains(item.type);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(reviewFieldLabel(field, nepali: nepali),
            style:
                theme.bodyMedium?.copyWith(color: context.colors.muted)),
        if (!isNew)
          Text(copy(
              ne: 'पहिले: ${value(change['old'])}',
              en: 'Before: ${value(change['old'])}')),
        Text(
            isNew
                ? value(change['new'])
                : copy(
                    ne: 'नयाँ: ${value(change['new'])}',
                    en: 'New: ${value(change['new'])}'),
            style: theme.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

/// Why not, or what to ask: a few plain sentences, or own words.
class _Reason extends StatefulWidget {
  const _Reason({required this.item, required this.answer});

  final ReviewItem item;
  final ReviewAnswer answer;

  @override
  State<_Reason> createState() => _ReasonState();
}

class _ReasonState extends State<_Reason> {
  final _own = TextEditingController();
  String? _chosen;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  List<String> _sentences(BuildContext context) {
    final copy = context.launchText;
    final claim = widget.item.isClaim;
    if (widget.answer == ReviewAnswer.no) {
      return claim
          ? [
              copy(
                  ne: 'म उहाँलाई चिन्दिनँ।', en: 'I do not know this person.'),
              copy(
                  ne: 'उहाँ अर्कै व्यक्ति हुनुहुन्छ।',
                  en: 'This is somebody else.'),
            ]
          : [
              copy(ne: 'यो विवरण मिलेन।', en: 'This detail is not right.'),
              copy(ne: 'यो पहिले नै छ।', en: 'This is already there.'),
            ];
    }
    return claim
        ? [
            copy(
                ne: 'कृपया आफ्नो बारेमा अलि बढी लेख्नुहोस्।',
                en: 'Please write a little more about yourself.'),
            copy(
                ne: 'कृपया घरका एक-दुई जनाको नाम लेख्नुहोस्।',
                en: 'Please write the names of one or two people at home.'),
          ]
        : [
            copy(
                ne: 'कृपया एक पटक फेरि हेरेर पठाउनुहोस्।',
                en: 'Please check it once more and send it again.'),
            copy(
                ne: 'कृपया यो कसरी थाहा भयो, लेख्नुहोस्।',
                en: 'Please write how you know this.'),
          ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final ask = widget.answer == ReviewAnswer.ask;
    final own = _own.text.trim();
    final note = own.isNotEmpty ? own : _chosen;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(ask
          ? copy(ne: 'के सोध्ने?', en: 'What do you want to ask?')
          : copy(ne: 'किन होइन?', en: 'Why not?')),
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Both kinds of note are shown to the sender: say so first.
            Text(copy(
                ne: 'पठाउने व्यक्तिले यो पढ्नुहुनेछ।',
                en: 'The person who sent it will read this.')),
            const SizedBox(height: 12),
            for (final (i, sentence) in _sentences(context).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ChoiceChip(
                  key: Key('review-sentence-$i'),
                  label: SizedBox(
                      width: double.infinity,
                      child: Text(sentence, softWrap: true, maxLines: 6)),
                  selected: own.isEmpty && _chosen == sentence,
                  onSelected: (_) => setState(() {
                    _chosen = sentence;
                    _own.clear();
                  }),
                ),
              ),
            TextField(
              key: const Key('review-own-words'),
              controller: _own,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  labelText:
                      copy(ne: 'वा आफ्नै शब्दमा', en: 'Or in your own words')),
            ),
            const SizedBox(height: 12),
            FilledButton(
                key: const Key('review-send'),
                onPressed: note == null
                    ? null
                    : () => Navigator.pop(context, note),
                child: Text(copy(ne: 'पठाउनुहोस्', en: 'Send'),
                    textAlign: TextAlign.center)),
            const SizedBox(height: 4),
            TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.pop(context),
                child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
          ],
        ),
      ),
    );
  }
}
