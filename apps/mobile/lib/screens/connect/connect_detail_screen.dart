import 'dart:async';

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_connections.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../new_family/family_page_parts.dart';
import '../person_detail_screen.dart';
import 'connect_ask_screen.dart';
import 'connect_shared.dart';

/// One page per family connection, handling every server state and action:
/// WAITING_ANSWER, WAITING_CONFIRMATION, WAITING_PERIOD, OBJECTED, OPEN,
/// EXPIRED, DECLINED, WITHDRAWN, UNDONE.
class ConnectDetailScreen extends StatefulWidget {
  const ConnectDetailScreen({
    super.key,
    required this.api,
    required this.initial,
    this.activeFamily,
  });

  final GenealogyApiService api;
  final FamilyConnection initial;
  final Family? activeFamily;

  @override
  State<ConnectDetailScreen> createState() => _ConnectDetailScreenState();
}

class _ConnectDetailScreenState extends State<ConnectDetailScreen>
    with WidgetsBindingObserver {
  late final int _session;
  FamilyConnection? _connection;
  bool _busy = false;
  bool _dialogOpen = false;
  int _generation = 0;
  String? _error;
  final _errorCard = GlobalKey();
  Future<FamilyConnection> Function()? _lastAction;
  bool _lostAnswer = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _connection = widget.initial;
    widget.api.sessionChanges.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current) unawaited(_reloadQuietly(checkRoute: false));
    });
  }

  @override
  void didUpdateWidget(covariant ConnectDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initial.connectionId != widget.initial.connectionId) {
      _generation++;
      _connection = widget.initial;
      _error = null;
      _lostAnswer = false;
      _lastAction = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current) unawaited(_reloadQuietly(checkRoute: false));
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reloadQuietly());
    }
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() => _connection = null);
    }
  }

  Future<void> _reloadQuietly({bool checkRoute = true}) async {
    if (!_current || _busy || _dialogOpen || _lostAnswer) return;
    if (checkRoute && ModalRoute.of(context)?.isCurrent == false) return;
    final target = _connection;
    if (target == null) return;
    final targetId = target.connectionId;
    final gen = ++_generation;
    try {
      final list = await loadFamilyConnections(widget.api);
      if (!mounted ||
          !_current ||
          gen != _generation ||
          _busy ||
          _dialogOpen ||
          _lostAnswer) {
        return;
      }
      if (checkRoute && ModalRoute.of(context)?.isCurrent == false) return;
      final match =
          list.where((c) => c.connectionId == targetId).firstOrNull;
      if (match != null) {
        setState(() => _connection = match);
      }
    } catch (_) {
      // A quiet reload never wipes the page or clears error/retry state.
    }
  }

  Future<bool> _confirmDialog({
    required String title,
    required String body,
    required String yesLabel,
  }) async {
    _dialogOpen = true;
    try {
      return await showConnectConfirmDialog(
        context,
        title: title,
        body: body,
        yesLabel: yesLabel,
      );
    } finally {
      _dialogOpen = false;
    }
  }

  Future<void> _run(Future<FamilyConnection> Function() action) async {
    if (!_current || _busy) return;
    _generation++;
    _lastAction = action;
    setState(() {
      _busy = true;
      _error = null;
      _lostAnswer = false;
    });
    try {
      final updated = await action();
      if (!_current) return;
      setState(() => _connection = updated);
    } catch (error) {
      if (!_current) return;
      if (isConnectionProblem(error)) {
        setState(() {
          _lostAnswer = true;
          _error = context.launchText(
            ne: 'जवाफ आएन। त्यही काम फेरि प्रयास गर्नुहोस्।',
            en: 'No answer came. Try the same step again.',
          );
        });
      } else {
        setState(() {
          _error = familyConnectionError(error, nepali: context.usesNepali);
        });
      }
      // The error card is under the buttons, which may fill the screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final card = _errorCard.currentContext;
        if (mounted && card != null) {
          Scrollable.ensureVisible(card,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        }
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _confirmWhoAnswered(bool same) async {
    final c = _connection;
    if (c == null) return;
    await _run(() => confirmFamilyConnection(widget.api, c.connectionId, same: same));
  }

  Future<void> _object() async {
    final c = _connection;
    if (c == null || _busy || _lostAnswer || !_current) return;
    final copy = context.launchText;
    final sure = await _confirmDialog(
      title: copy(
        ne: 'यो सम्बन्धमा आपत्ति जनाउने?',
        en: 'Object to this connection?',
      ),
      body: copy(
        ne: 'आपत्ति फिर्ता नलिँदासम्म यो सम्बन्ध खुल्ने छैन।',
        en: 'This stops the connection from opening until the objection is taken back.',
      ),
      yesLabel: copy(ne: 'आपत्ति जनाउनुहोस्', en: 'Object'),
    );
    if (!sure || !_current) return;
    await _run(() => objectFamilyConnection(widget.api, c.connectionId));
  }

  Future<void> _withdrawObjection() async {
    final c = _connection;
    if (c == null || _busy || _lostAnswer || !_current) return;
    await _run(() => withdrawObjectionFamilyConnection(widget.api, c.connectionId));
  }

  Future<void> _approveEarly() async {
    final c = _connection;
    if (c == null || _busy || _lostAnswer || !_current) return;
    final copy = context.launchText;
    final sure = await _confirmDialog(
      title: copy(
        ne: '७ दिन नकुरी छिट्टै खोल्ने?',
        en: 'Open early before 7 days?',
      ),
      body: copy(
        ne: 'दुवै परिवारका व्यवस्थापकले सहमति दिएमा यो सम्बन्ध तुरुन्तै खुल्नेछ। जीवनसाथी, आमाबुबा र १८+ दाजुभाइ/दिदीबहिनी देखिन सक्छन्।',
        en: 'If an admin on both sides agrees, the connection opens right away. The spouse, parents, and 18+ brothers or sisters may become visible.',
      ),
      yesLabel: copy(
        ne: 'छिट्टै खोल्न सहमति दिनुहोस्',
        en: 'Approve early',
      ),
    );
    if (!sure || !_current) return;
    await _run(() => approveFamilyConnection(widget.api, c.connectionId));
  }

  Future<void> _makeNewCode() async {
    if (_busy || _lostAnswer || !_current) return;
    final copy = context.launchText;
    final sure = await _confirmDialog(
      title: copy(
        ne: 'नयाँ कोड बनाउने?',
        en: 'Make a new code?',
      ),
      body: copy(
        ne: 'नयाँ कोड बनाउनुभएमा पुरानो कोड चल्न छाड्नेछ।',
        en: 'If you make a new code, the old code will stop working.',
      ),
      yesLabel: copy(
        ne: 'नयाँ कोड बनाउनुहोस्',
        en: 'Make a new code',
      ),
    );
    if (!sure || !_current) return;
    _askAgain();
  }

  Future<void> _undo() async {
    final c = _connection;
    if (c == null || _busy || _lostAnswer || !_current) return;
    final copy = context.launchText;
    final isOpen = c.state == FamilyConnectionState.open;
    final sure = await _confirmDialog(
      title: !isOpen
          ? copy(ne: 'अनुरोध रद्द गर्ने?', en: 'Cancel this request?')
          : copy(ne: 'परिवारको सम्बन्ध हटाउने?', en: 'Disconnect these families?'),
      body: !isOpen
          ? copy(
              ne: 'अहिलेसम्म केही देखिएको छैन। दुवै परिवार पहिलेजस्तै रहनेछन्।',
              en: 'Nothing has been seen yet. Both families stay as they are.',
            )
          : copy(
              ne: 'दुवै पक्षले तुरुन्तै एकअर्कालाई देख्न छाड्नेछन्। दुवै परिवार पहिलेजस्तै रहनेछन्।',
              en: 'Both sides will stop seeing each other at once. Both families stay as they are.',
            ),
      yesLabel: !isOpen
          ? copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel request')
          : copy(ne: 'सम्बन्ध हटाउनुहोस्', en: 'Disconnect'),
    );
    if (!sure || !_current) return;
    await _run(() => undoFamilyConnection(widget.api, c.connectionId));
  }

  void _askAgain() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => ConnectAskScreen(
          api: widget.api,
          activeFamily: widget.activeFamily,
        ),
      ),
    );
  }

  void _openPerson(ConnectedPerson person) {
    if (!_current) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PersonDetailScreen(
          personId: person.personId,
          apiService: widget.api,
          viewerPersonId: widget.activeFamily?.personId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final c = _connection;
    if (!_current || c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Text(
            copy(ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.'),
          ),
        ),
      );
    }
    final colors = context.colors;
    final theme = Theme.of(context);
    final title = connectTitle(context, c);
    final coupleLine = connectCoupleLine(context, c);
    final ended = c.state == FamilyConnectionState.expired ||
        c.state == FamilyConnectionState.declined ||
        c.state == FamilyConnectionState.withdrawn ||
        c.state == FamilyConnectionState.undone;

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          key: const Key('connect-detail-refresh'),
          onRefresh: _reloadQuietly,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: pageInsets(
              context,
              const EdgeInsets.fromLTRB(20, 8, 20, 24),
            ),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectPageTopBar(
                title: copy(ne: 'परिवार जोड्ने विवरण', en: 'Family connection'),
                onBack: () => Navigator.pop(context, true),
                backKey: const Key('connect-detail-back'),
              ),
              const SizedBox(height: 18),
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      HeritageAvatar(name: title, size: 56),
                      const SizedBox(height: 10),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge,
                      ),
                      if (coupleLine != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          coupleLine,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 10),
                      SoftPill(
                        connectStateBadge(context, c),
                        background: c.state == FamilyConnectionState.open
                            ? colors.green.withValues(alpha: 0.14)
                            : c.state == FamilyConnectionState.objected
                                ? colors.softPeach
                                : colors.field,
                        foreground: c.state == FamilyConnectionState.open
                            ? colors.green
                            : c.state == FamilyConnectionState.objected
                                ? colors.accent
                                : colors.text,
                      ),
                      if (c.state != FamilyConnectionState.waitingPeriod &&
                          c.state != FamilyConnectionState.objected &&
                          c.state != FamilyConnectionState.open &&
                          c.state !=
                              FamilyConnectionState.waitingConfirmation) ...[
                        const SizedBox(height: 8),
                        Text(
                          connectStateSentence(context, c),
                          key: const Key('connect-detail-sentence'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ..._buildStateBody(context, c),
              if (_error != null) ...[
                const SizedBox(height: 16),
                KeyedSubtree(key: _errorCard, child: FamilyErrorCard(
                  key: const Key('connect-detail-error'),
                  message: _error!,
                  busy: _busy,
                  retryKey: _lostAnswer && _lastAction != null
                      ? const Key('connect-detail-retry')
                      : null,
                  onRetry: _lostAnswer && _lastAction != null
                      ? () => _run(_lastAction!)
                      : null,
                )),
              ],
              if (ended) ...[
                const SizedBox(height: 20),
                FamilyPrimaryButton(
                  buttonKey: const Key('connect-ask-again'),
                  label: copy(ne: 'फेरि अनुरोध गर्नुहोस्', en: 'Ask again'),
                  onPressed: _busy ? null : _askAgain,
                ),
              ],
              if (c.canUndo) ...[
                const SizedBox(height: 20),
                FamilyTertiaryButton(
                  buttonKey: const Key('connect-undo'),
                  foreground: colors.accent,
                  label: c.state == FamilyConnectionState.open
                      ? copy(
                          ne: 'परिवारको सम्बन्ध हटाउनुहोस्',
                          en: 'Disconnect families',
                        )
                      : copy(ne: 'अनुरोध रद्द गर्नुहोस्', en: 'Cancel request'),
                  onPressed: (_busy || _lostAnswer) ? null : _undo,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    );
  }

  List<Widget> _buildStateBody(BuildContext context, FamilyConnection c) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    switch (c.state) {
      case FamilyConnectionState.waitingAnswer:
        final asked = connectDateText(context, c.askedAt);
        final expires = connectDateText(context, c.expiresAt);
        return [
          FamilyInfoNote(
            glyph: AppGlyph.lock,
            text: copy(
              ne: 'सुरक्षाका लागि कोड फेरि देखाइँदैन। कोड हरायो भने नयाँ कोड बनाउनुहोस् वा अनुरोध रद्द गर्नुहोस्।',
              en: 'For safety, the code is not shown again. If it was lost, make a new code or cancel this request.',
            ),
          ),
          if (asked != null) ...[
            const SizedBox(height: 8),
            FamilyInfoNote(
              key: const Key('connect-asked-at'),
              glyph: AppGlyph.event,
              text: copy(
                ne: 'अनुरोध पठाएको मिति: $asked',
                en: 'Sent on $asked',
              ),
            ),
          ],
          if (expires != null) ...[
            const SizedBox(height: 8),
            FamilyInfoNote(
              glyph: AppGlyph.clock,
              text: copy(
                ne: 'अन्तिम मिति: $expires',
                en: 'Expires on $expires',
              ),
            ),
          ],
          const SizedBox(height: 18),
          FamilySecondaryButton(
            buttonKey: const Key('connect-make-new-code'),
            label: copy(ne: 'नयाँ कोड बनाउनुहोस्', en: 'Make a new code'),
            onPressed: (_busy || _lostAnswer) ? null : _makeNewCode,
          ),
        ];
      case FamilyConnectionState.waitingConfirmation:
        if (!c.canConfirm) {
          return [
            SoftCard(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  connectStateSentence(context, c),
                  key: const Key('connect-waiting-confirm-note'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ),
          ];
        }
        final says = c.otherSideSays;
        final saidPerson = says?.personName(nepali);
        final saidFamily = says?.familyName(nepali);
        final answered = connectDateText(context, c.answeredAt);
        final confirmBy = connectDateText(context, c.expiresAt);
        return [
          SoftCard(
            key: const Key('connect-confirm-card'),
            margin: EdgeInsets.zero,
            color: colors.softPeach,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      copy(
                        ne: 'के उहाँ तपाईंको जीवनसाथी हुनुहुन्छ?',
                        en: 'Is this your spouse?',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (saidPerson != null)
                    Text(
                      saidPerson,
                      key: const Key('connect-other-says-person'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (saidFamily != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      saidFamily,
                      key: const Key('connect-other-says-family'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ],
                  if (saidPerson == null && saidFamily == null)
                    Text(
                      copy(
                        ne: 'नाम दिइएको छैन।',
                        en: 'No name was given.',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                  if (answered != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      copy(
                        ne: 'जवाफ आएको: $answered',
                        en: 'Answered on $answered',
                      ),
                      key: const Key('connect-answered-at'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (confirmBy != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      copy(
                        ne: 'पक्का गर्ने अन्तिम मिति: $confirmBy',
                        en: 'Confirm by $confirmBy',
                      ),
                      key: const Key('connect-confirm-by'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    copy(
                      ne: 'यो अर्को पक्षले लेखेको कुरा हो। पक्का नभए पहिले फोन गरेर सोध्नुहोस्।',
                      en: 'This is what the other side wrote. If you are not sure, call them first.',
                    ),
                    key: const Key('connect-other-says-warning'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          ConnectEqualButtons(
            firstKey: const Key('connect-confirm-yes'),
            firstLabel: copy(ne: 'हो, उहाँ नै हुनुहुन्छ', en: 'Yes, that is them'),
            onFirst: (_busy || _lostAnswer)
                ? null
                : () => _confirmWhoAnswered(true),
            secondKey: const Key('connect-confirm-no'),
            secondLabel: copy(ne: 'होइन', en: 'No'),
            onSecond: (_busy || _lostAnswer)
                ? null
                : () => _confirmWhoAnswered(false),
          ),
        ];
      case FamilyConnectionState.waitingPeriod:
        final opensDate = connectDateText(context, c.opensAt);
        return [
          SoftCard(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (opensDate != null)
                    Text(
                      copy(ne: '$opensDate मा खुल्छ', en: 'Opens on $opensDate'),
                      key: const Key('connect-opens-on'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                  const SizedBox(height: 8),
                  Text(
                    copy(
                      ne: 'यो मितिपछि आफैँ खुल्छ।',
                      en: 'It opens by itself after this date.',
                    ),
                    key: const Key('connect-auto-open-note'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    copy(
                      ne: 'त्यतिन्जेलसम्म कुनै पनि परिवारका व्यवस्थापकले आपत्ति जनाउन सक्नुहुन्छ।',
                      en: 'An admin of either family can object until then.',
                    ),
                    key: const Key('connect-object-note'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                  if (c.approvedByMySide) ...[
                    const SizedBox(height: 10),
                    Text(
                      copy(
                        ne: 'तपाईंको परिवारले छिट्टै खोल्न सहमति दियो।',
                        en: 'Your family approved opening early.',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (c.approvedByOtherSide) ...[
                    const SizedBox(height: 6),
                    Text(
                      copy(
                        ne: 'अर्को परिवारले छिट्टै खोल्न सहमति दियो।',
                        en: 'The other family approved opening early.',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          const ConnectScopeCard(),
          if (c.canApprove) ...[
            const SizedBox(height: 14),
            FamilySecondaryButton(
              buttonKey: const Key('connect-approve'),
              label: copy(
                ne: 'छिट्टै खोल्न सहमति दिनुहोस्',
                en: 'Approve early',
              ),
              onPressed: (_busy || _lostAnswer) ? null : _approveEarly,
            ),
          ],
          if (c.canObject) ...[
            const SizedBox(height: 10),
            FamilySecondaryButton(
              buttonKey: const Key('connect-object'),
              foreground: colors.accent,
              label: copy(ne: 'आपत्ति जनाउनुहोस्', en: 'Object'),
              onPressed: (_busy || _lostAnswer) ? null : _object,
            ),
          ],
        ];
      case FamilyConnectionState.objected:
        return [
          SoftCard(
            margin: EdgeInsets.zero,
            color: colors.softPeach,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                connectStateSentence(context, c),
                key: const Key('connect-objected-who'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ),
          if (c.canWithdrawObjection) ...[
            const SizedBox(height: 14),
            FamilyPrimaryButton(
              buttonKey: const Key('connect-withdraw-objection'),
              label: copy(
                ne: 'आपत्ति फिर्ता लिनुहोस्',
                en: 'Withdraw objection',
              ),
              onPressed: (_busy || _lostAnswer) ? null : _withdrawObjection,
            ),
          ],
          if (c.canObject) ...[
            const SizedBox(height: 10),
            FamilySecondaryButton(
              buttonKey: const Key('connect-object'),
              foreground: colors.accent,
              label: copy(ne: 'आपत्ति जनाउनुहोस्', en: 'Object'),
              onPressed: (_busy || _lostAnswer) ? null : _object,
            ),
          ],
        ];
      case FamilyConnectionState.open:
        return [
          Text(
            copy(
              ne: 'देखिन मिल्ने व्यक्तिहरू',
              en: 'People visible through this connection',
            ),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          if (c.people.isEmpty)
            SoftCard(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  copy(
                    ne: 'अहिले यहाँ देखाउने कोही छैन।',
                    en: 'No people are shown here right now.',
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
            )
          else
            for (final person in c.people)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SoftCard(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: Key('connect-person-${person.personId}'),
                    onTap: () => _openPerson(person),
                    leading: HeritageAvatar(
                      name: person.name(nepali),
                      size: 44,
                    ),
                    title: Text(
                      person.name(nepali),
                      style: theme.textTheme.titleMedium,
                    ),
                    subtitle: Text(
                      connectRelationLabel(context, person.relation),
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: AppIcon(
                      AppGlyph.next,
                      size: 18,
                      color: colors.muted,
                    ),
                  ),
                ),
              ),
          SizedBox(height: c.people.isEmpty ? 14 : 6),
          FamilyInfoNote(
            key: const Key('connect-open-hidden-note'),
            text: copy(
              ne: 'कोही नदेखिनुभएको हो? १८ वर्षभन्दा कम उमेरका वा गोप्य राखिएका व्यक्ति देखिँदैनन्। जन्म वर्ष नलेखिएका दाजुभाइ वा दिदीबहिनी पनि नदेखिन सक्नुहुन्छ।',
              en: 'Someone missing? Anyone under 18 or kept private stays hidden. So may a brother or sister whose birth year is not recorded.',
            ),
          ),
        ];
      case FamilyConnectionState.expired:
      case FamilyConnectionState.declined:
      case FamilyConnectionState.withdrawn:
      case FamilyConnectionState.undone:
      case FamilyConnectionState.unknown:
        return const [];
    }
  }
}
