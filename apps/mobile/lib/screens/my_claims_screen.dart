import 'package:flutter/material.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/pull_to_refresh.dart';
import '../localization/my_claim_labels.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import 'claim_status_screen.dart';
import 'member_disputes_screen.dart';
import '../widgets/look/quiet_loading.dart';

class MyClaimsScreen extends StatefulWidget {
  final GenealogyApiService api;
  const MyClaimsScreen({super.key, required this.api});

  @override
  State<MyClaimsScreen> createState() => _MyClaimsScreenState();
}

class _ClaimSummary {
  final String id, status;
  final String? createdAt;
  final String? targetPersonNameNepali;
  final String? targetPersonNameEnglish;
  const _ClaimSummary(
    this.id,
    this.status, {
    this.createdAt,
    this.targetPersonNameNepali,
    this.targetPersonNameEnglish,
  });

  String? displayName({required bool nepali}) {
    final preferred =
        (nepali ? targetPersonNameNepali : targetPersonNameEnglish)?.trim();
    if (preferred != null && preferred.isNotEmpty) return preferred;
    final fallback =
        (nepali ? targetPersonNameEnglish : targetPersonNameNepali)?.trim();
    if (fallback != null && fallback.isNotEmpty) return fallback;
    return null;
  }
}

class _MyClaimsScreenState extends State<MyClaimsScreen> {
  late final GenealogyApiService _api;
  late final int _generation;
  bool _expired = false,
      _loading = false,
      _opening = false,
      _recovering = false;
  String? _errorKey, _nextCursor, _noticeKey;
  bool _olderPage = false, _confirming = false;
  List<_ClaimSummary> _claims = [];

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.api, _api) &&
      _api.authToken != null &&
      _api.pushSessionGeneration == _generation;

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    _reload();
  }

  void _sessionChanged() {
    if (!_current && mounted) {
      setState(() {
        _expired = true;
        _claims = [];
        _nextCursor = null;
        _errorKey = _noticeKey = null;
        _loading = _confirming = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant MyClaimsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api)) {
      _expired = true;
      _sessionChanged();
    }
  }

  Future<void> _reload() => _loadPage();

  Future<void> _loadOlder() async {
    if (!_current || _nextCursor == null) return;
    await _loadPage(_nextCursor);
  }

  Future<void> _loadPage([String? cursor]) async {
    if (!_current || _loading || _opening || _recovering) return;
    setState(() {
      _loading = true;
      _claims = [];
      _nextCursor = null;
      _olderPage = false;
      _errorKey = _noticeKey = null;
    });
    try {
      // Ownership is enforced by this dedicated endpoint, including for accounts
      // with reviewer roles. Never use the reviewer collection as "my claims".
      final path = Uri(path: '/claims/mine', queryParameters: {
        'paged': 'true',
        if (cursor != null) 'cursor': cursor
      }).toString();
      final result = await _api.requestJson(path);
      if (!_current) return;
      if (result is! Map ||
          result['items'] is! List ||
          (result['items'] as List).length > 100) {
        throw const FormatException('Unavailable claim collection');
      }
      final items = result['items'] as List;
      final next = result['nextCursor'];
      if (!result.containsKey('nextCursor') ||
          (next != null &&
              (next is! String ||
                  next.isEmpty ||
                  next.length > 1024 ||
                  !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(next) ||
                  next == cursor ||
                  items.length != 100))) {
        throw const FormatException('Unavailable claim continuation');
      }
      final ids = <String>{};
      final summaries = <_ClaimSummary>[];
      for (final claim in items) {
        if (claim is! Map ||
            claim['id'] is! String ||
            (claim['id'] as String).isEmpty ||
            !ids.add(claim['id'] as String) ||
            claim['status'] is! String ||
            !claimStatusLabels().containsKey(claim['status'])) {
          throw const FormatException('Unavailable claim');
        }
        final rawCreatedAt = claim['createdAt'];
        final createdAt = rawCreatedAt is String &&
                DateTime.tryParse(rawCreatedAt) != null
            ? rawCreatedAt
            : null;
        final rawNameNe = claim['targetPersonNameNepali'];
        final targetPersonNameNepali =
            rawNameNe is String && rawNameNe.trim().isNotEmpty
                ? rawNameNe.trim()
                : null;
        final rawNameEn = claim['targetPersonNameEnglish'];
        final targetPersonNameEnglish =
            rawNameEn is String && rawNameEn.trim().isNotEmpty
                ? rawNameEn.trim()
                : null;
        summaries.add(_ClaimSummary(
          claim['id'] as String,
          claim['status'] as String,
          createdAt: createdAt,
          targetPersonNameNepali: targetPersonNameNepali,
          targetPersonNameEnglish: targetPersonNameEnglish,
        ));
      }
      // Retain only the fields needed for discovery, never evidence or phones.
      setState(() {
        _claims = summaries;
        _nextCursor = next as String?;
        _olderPage = cursor != null;
      });
    } catch (_) {
      if (_current) setState(() => _errorKey = 'unavailable');
    } finally {
      if (_current) setState(() => _loading = false);
    }
  }

  Future<void> _open(_ClaimSummary claim) async {
    if (!_current ||
        _opening ||
        _loading ||
        _recovering ||
        !_claims.contains(claim)) {
      return;
    }
    setState(() => _opening = true);
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ClaimStatusScreen(claimId: claim.id, api: _api)));
    } finally {
      if (_current) {
        setState(() => _opening = false);
        await _reload();
      }
    }
  }

  Future<void> _recover() async {
    if (!_current ||
        _loading ||
        _opening ||
        _recovering ||
        !_api.hasPendingProfileClaim) {
      return;
    }
    setState(() {
      _recovering = true;
      _errorKey = null;
    });
    var confirmed = false;
    try {
      // Only this explicit action retries the original durable identity/body.
      final result = await _api.retryPendingProfileClaim();
      if (!mounted || !_current) return;
      final id = result['id'];
      if (id is! String || id.isEmpty) {
        throw const FormatException('Unavailable claim confirmation');
      }
      confirmed = true;
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ClaimStatusScreen(claimId: id, api: _api)));
    } catch (_) {
      if (_current) {
        setState(() => _errorKey = 'recoveryUnconfirmed');
      }
    } finally {
      if (_current) {
        setState(() => _recovering = false);
        if (confirmed) await _reload();
      }
    }
  }

  Future<void> _resolve() async {
    if (!_current ||
        _loading ||
        _opening ||
        _recovering ||
        !_api.hasPendingProfileClaim) {
      return;
    }
    setState(() {
      _recovering = _confirming = true;
      _errorKey = _noticeKey = null;
    });
    var confirmed = false, abandoned = false, answered = false;
    void answer(BuildContext dialogContext, bool value) {
      if (answered ||
          !dialogContext.mounted ||
          ModalRoute.of(dialogContext)?.isCurrent != true) {
        return;
      }
      answered = true;
      Navigator.pop(dialogContext, value);
    }

    try {
      final dialogLabels = myClaimLabels(nepali: context.usesNepali);
      final accepted = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
                title: Text(dialogLabels['resolve']!),
                content: Text(dialogLabels['resolveExplanation']!),
                actions: [
                  TextButton(
                      onPressed: () => answer(dialogContext, false),
                      child: Text(dialogLabels['resolveCancel']!)),
                  TextButton(
                      key: const ValueKey('confirm-claim-resolution'),
                      onPressed: () => answer(dialogContext, true),
                      child: Text(dialogLabels['resolveConfirm']!)),
                ],
              ));
      if (!_current || accepted != true) return;
      setState(() => _confirming = false);
      final result = await _api.resolvePendingProfileClaim();
      if (!mounted || !_current) return;
      abandoned = result['outcome'] == 'ABANDONED';
      if (!abandoned) {
        final id = result['claimId'];
        if (result['outcome'] != 'CREATED' || id is! String || id.isEmpty) {
          throw const FormatException('Unavailable resolution');
        }
        confirmed = true;
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ClaimStatusScreen(claimId: id, api: _api)));
      } else {
        confirmed = true;
      }
    } catch (_) {
      if (_current) {
        setState(() => _errorKey = 'resolveUnconfirmed');
      }
    } finally {
      if (_current) {
        setState(() {
          _recovering = _confirming = false;
        });
        if (confirmed) {
          await _reload();
          if (_current && abandoned) {
            setState(() => _noticeKey = 'closed');
          }
        }
      }
    }
  }

  Widget _claimRow(
    BuildContext context,
    _ClaimSummary claim, {
    required bool usesNepali,
    required Map<String, String> labels,
    required Map<String, String> statuses,
  }) {
    final name = claim.displayName(nepali: usesNepali);
    final meta = claim.createdAt != null
        ? friendlyDateTime(claim.createdAt, nepali: usesNepali)
        : '${labels['reference']} ${claim.id.split('-').first}';
    return SoftCard(
      child: ListTile(
        key: ValueKey('my-claim-${claim.id}'),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: MediaQuery.textScalerOf(context).scale(16) > 21
            ? null
            : Icon(claimStatusIcon(claim.status),
                color: context.colors.accent),
        title: name != null
            ? Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              )
            : Align(
                alignment: AlignmentDirectional.centerStart,
                child: SoftPill(statuses[claim.status]!,
                    background: context.colors.raised)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: name != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SoftPill(statuses[claim.status]!,
                        background: context.colors.raised),
                    const SizedBox(height: 6),
                    Text(meta),
                  ],
                )
              : Text(meta),
        ),
        trailing: MediaQuery.textScalerOf(context).scale(16) > 21
            ? null
            : const AppIcon(AppGlyph.next),
        onTap: _opening || _recovering ? null : () => _open(claim),
      ),
    );
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    _claims = [];
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final labels = myClaimLabels(nepali: usesNepali);
    final statuses = claimStatusLabels(nepali: usesNepali);
    return Scaffold(
        appBar: AppBar(
          leading: Navigator.maybeOf(context)?.canPop() == true
              ? IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => Navigator.maybeOf(context)?.pop(),
                  icon: const AppIcon(AppGlyph.back, size: 24),
                )
              : null,
          title: Text(labels['title']!),
          actions: [
            IconButton(
                tooltip: labels['reload'],
                icon: const Icon(Icons.refresh),
                onPressed: _current && !_loading && !_opening && !_recovering
                    ? _reload
                    : null),
            IconButton(
                tooltip: copy(
                    ne: 'गलत व्यक्ति जोडिएको', en: 'Wrong person linked'),
                icon: const Icon(Icons.flag_outlined),
                onPressed: _current
                    ? () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => MemberDisputesScreen(api: _api)))
                    : null)
          ],
        ),
        body: !_current
            ? Center(child: Text(labels['session']!))
            : PullToRefresh(
                onRefresh: () async {
                  if (_current && !_loading && !_opening && !_recovering) {
                    await _reload();
                  }
                },
                label: labels['reload']!,
                child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: pageInsets(context, const EdgeInsets.all(20)),
                    children: [
                if (_loading || (_recovering && !_confirming))
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: LoadingRows(count: 2),
                  ),
                if (_errorKey != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: context.colors.softPeach,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        labels[_errorKey]!,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: context.colors.accent),
                      ),
                    ),
                  ),
                if (_noticeKey != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: context.colors.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        labels[_noticeKey]!,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: context.colors.green),
                      ),
                    ),
                  ),
                if (_api.hasPendingProfileClaim) ...[
                  HeritageHeading(
                    copy(
                        ne: 'पेश भएको पुष्टि बाँकी',
                        en: 'We could not check if it was sent'),
                    icon: Icons.sync_problem,
                    subtitle: copy(
                        ne: 'पहिलेको अनुरोध दर्ता भयो कि जाँच्नुहोस्। अर्को अनुरोध पठाउन हतार नगर्नुहोस्।',
                        en: 'Check whether your earlier request was received before sending another.'),
                  ),
                  FilledButton(
                      key: const ValueKey('recover-pending-claim'),
                      onPressed:
                          _loading || _opening || _recovering ? null : _recover,
                      child: Text(labels['recover']!)),
                  const SizedBox(height: 10),
                  Text(labels['resolveExplanation']!,
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 10),
                  OutlinedButton(
                      key: const ValueKey('resolve-pending-claim'),
                      onPressed:
                          _loading || _opening || _recovering ? null : _resolve,
                      child: Text(labels['resolve']!)),
                  const SizedBox(height: 16),
                ],
                if (!_loading &&
                    !_recovering &&
                    _errorKey == null &&
                    _claims.isEmpty &&
                    !_api.hasPendingProfileClaim)
                  HeritageEmpty(
                    icon: Icons.fact_check_outlined,
                    message: labels['empty']!,
                    action: Text(
                      copy(
                          ne: 'आफ्नो नाम खोज्न परिवार खोजीमा जानुहोस्।',
                          en: 'Open the family tree to look for your name.'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                if (_claims.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          labels[_olderPage ? 'olderPage' : 'limit']!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (_nextCursor != null)
                          OutlinedButton(
                              key: const ValueKey('older-claims'),
                              onPressed: _loading || _opening || _recovering
                                  ? null
                                  : _loadOlder,
                              child: Text(labels['older']!)),
                      ],
                    ),
                  ),
                for (final claim in _claims)
                  _claimRow(
                    context,
                    claim,
                    usesNepali: usesNepali,
                    labels: labels,
                    statuses: statuses,
                  ),
              ]),
            ),
      );
  }
}
