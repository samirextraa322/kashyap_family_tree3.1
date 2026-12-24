import 'package:flutter/material.dart';
import '../localization/claim_labels.dart';
import '../localization/launch_copy.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/look_parts.dart';
import '../localization/my_claim_labels.dart';
import '../services/genealogy_api_service.dart';
import 'claim_status_screen.dart';
import 'member_disputes_screen.dart';

class MyClaimsScreen extends StatefulWidget {
  final GenealogyApiService api;
  const MyClaimsScreen({super.key, required this.api});

  @override
  State<MyClaimsScreen> createState() => _MyClaimsScreenState();
}

class _ClaimSummary {
  final String id, status;
  const _ClaimSummary(this.id, this.status);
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
        summaries.add(
            _ClaimSummary(claim['id'] as String, claim['status'] as String));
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
        appBar: AppBar(title: Text(labels['title']!), actions: [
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
        ]),
        body: !_current
            ? Center(child: Text(labels['session']!))
            : ListView(padding: const EdgeInsets.all(16), children: [
                if (_loading || (_recovering && !_confirming))
                  const Center(child: CircularProgressIndicator()),
                if (_errorKey != null)
                  Semantics(liveRegion: true, child: Text(labels[_errorKey]!)),
                if (_noticeKey != null)
                  Semantics(liveRegion: true, child: Text(labels[_noticeKey]!)),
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
                  ElevatedButton(
                      key: const ValueKey('recover-pending-claim'),
                      onPressed:
                          _loading || _opening || _recovering ? null : _recover,
                      child: Text(labels['recover']!)),
                  Text(labels['resolveExplanation']!),
                  OutlinedButton(
                      key: const ValueKey('resolve-pending-claim'),
                      onPressed:
                          _loading || _opening || _recovering ? null : _resolve,
                      child: Text(labels['resolve']!)),
                ],
                if (!_loading &&
                    !_recovering &&
                    _errorKey == null &&
                    _claims.isEmpty &&
                    !_api.hasPendingProfileClaim)
                  HeritageEmpty(
                    icon: Icons.fact_check_outlined,
                    message: labels['empty']!,
                    action: Text(copy(
                        ne: 'सम्भावित अभिलेख खोज्न परिवार खोजीमा फर्कनुहोस्।',
                        en: 'Return to Find my family to look for a matching record.')),
                  ),
                if (_claims.isNotEmpty)
                  Text(labels[_olderPage ? 'olderPage' : 'limit']!),
                if (_nextCursor != null)
                  OutlinedButton(
                      key: const ValueKey('older-claims'),
                      onPressed: _loading || _opening || _recovering
                          ? null
                          : _loadOlder,
                      child: Text(labels['older']!)),
                OutlinedButton(
                    onPressed:
                        _loading || _opening || _recovering ? null : _reload,
                    child: Text(labels['reload']!)),
                for (final claim in _claims)
                  ListTile(
                      key: ValueKey('my-claim-${claim.id}'),
                      leading: Icon(claimStatusIcon(claim.status),
                          color: context.colors.accent),
                      title: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SoftPill(statuses[claim.status]!,
                              background: context.colors.stone)),
                      subtitle:
                          Text(
                          '${labels['reference']} ${claim.id.split('-').first}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap:
                          _opening || _recovering ? null : () => _open(claim)),
              ]),
      );
  }
}
