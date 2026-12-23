import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import 'access_invite_screen.dart';
import 'chat_screen.dart';
import 'kinship_path_sheet.dart';
import 'link_requests_screen.dart';
import 'member_disputes_screen.dart';
import 'read_only_tree_screen.dart';

class PersonDetailScreen extends StatefulWidget {
  final String personId;
  final GenealogyApiService apiService;
  final String? viewerPersonId;

  const PersonDetailScreen({
    super.key,
    required this.personId,
    required this.apiService,
    this.viewerPersonId,
  });

  @override
  State<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends State<PersonDetailScreen> {
  PersonDetail? _person;
  late final GenealogyApiService _api;
  late final int _generation;
  bool _expired = false;
  bool _isLoading = true;
  bool _messaging = false;
  String? _errorKey;

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.apiService, _api) &&
      _api.pushSessionGeneration == _generation;

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _expired = true;
        _person = null;
        _isLoading = false;
        _messaging = false;
        _errorKey = 'sessionChanged';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _api = widget.apiService;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    _fetchDetail();
  }

  Future<void> _fetchDetail() async {
    try {
      final data = await _api.getPerson(widget.personId);
      if (!_current) return;
      setState(() {
        _person = data;
        _isLoading = false;
      });
    } catch (_) {
      if (!_current) return;
      setState(() {
        _errorKey = 'unavailable';
        _isLoading = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant PersonDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.apiService, widget.apiService) ||
        oldWidget.personId != widget.personId) {
      _expired = true;
      _sessionChanged();
    }
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    super.dispose();
  }

  bool _isSelf(PersonDetail p) {
    final accountId = _api.chatAccountId;
    if (accountId != null &&
        p.claimedByUserId != null &&
        p.claimedByUserId == accountId) {
      return true;
    }
    if (widget.viewerPersonId != null && widget.viewerPersonId == p.id) {
      return true;
    }
    return false;
  }

  void _openTree(PersonDetail p) {
    if (!_current) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReadOnlyTreeScreen(
          rootPersonId: p.id,
          apiService: widget.apiService,
        ),
      ),
    );
  }

  void _openInvite() {
    if (!_current) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AccessInviteScreen(api: _api),
      ),
    );
  }

  Future<void> _openMessage(PersonDetail p) async {
    if (!_current || _messaging) return;
    setState(() => _messaging = true);
    try {
      final created = await _api.requestJson(
        '/chat/conversations',
        method: 'POST',
        data: {'type': 'DIRECT', 'personId': p.id},
        boundAccountId: _api.chatAccountId,
      );
      if (!_current) return;
      if (created is! Map) {
        throw const FormatException('Malformed conversation');
      }
      final profile = await _api.getMyProfile();
      if (!_current) return;
      final user = profile['user'];
      final userId = profile['id'] ??
          profile['userId'] ??
          (user is Map ? user['id'] : null);
      if (userId is! String || userId.isEmpty) {
        throw const FormatException('Missing account ID');
      }
      final conversation = Map<String, dynamic>.from(created);
      if (conversation['isParticipant'] != true &&
          conversation['id'] is String) {
        await _api.requestJson(
          '/chat/conversations/${conversation['id']}/join',
          method: 'POST',
          boundAccountId: _api.chatAccountId,
        );
        if (!_current) return;
      }
      if (!mounted || !_current) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ChatConversationScreen(
            api: _api,
            conversation: {...conversation, 'isParticipant': true},
            userId: userId,
          ),
        ),
      );
    } catch (_) {
      if (!mounted || !_current) return;
      await _showCannotMessageDialog();
    } finally {
      if (_current) {
        setState(() => _messaging = false);
      }
    }
  }

  Future<void> _showCannotMessageDialog() async {
    final copy = context.launchText;
    final invite = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          copy(ne: 'सन्देश पठाउन मिल्दैन', en: 'Cannot message yet'),
        ),
        content: Text(
          copy(
            ne: 'यी व्यक्तिलाई अहिले सन्देश पठाउन मिल्दैन। उहाँलाई एपमा सामेल हुन निम्तो दिन सक्नुहुन्छ।',
            en: 'This person cannot be messaged yet. You can invite them to join.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(copy(ne: 'बन्द गर्नुहोस्', en: 'Close')),
          ),
          FilledButton(
            key: const Key('cannot-message-invite'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              copy(ne: 'सामेल हुन निम्तो दिनुहोस्', en: 'Invite to join'),
            ),
          ),
        ],
      ),
    );
    if (invite == true && mounted && _current) {
      _openInvite();
    }
  }

  void _openRelationshipPath(PersonDetail p, String displayName) {
    if (!_current) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => KinshipPathSheet(
        api: _api,
        targetPersonId: p.id,
        targetDisplayName: displayName,
        onOpenFamilyConnections: () {
          Navigator.pop(sheetContext);
          if (_current) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => LinkRequestsScreen(api: _api),
              ),
            );
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            copy(ne: 'विवरण लोड हुँदैछ...', en: 'Loading details...'),
          ),
        ),
        body: const Center(
          child: CircularProgressIndicator(color: AppTheme.saffron),
        ),
      );
    }

    if (_errorKey != null || _person == null) {
      final errorMessage = _errorKey == 'sessionChanged'
          ? copy(
              ne: 'सत्र बदलियो; विवरण फेरि खोल्नुहोस्।',
              en: 'Session changed; reopen Person details.',
            )
          : _errorKey == 'unavailable'
              ? copy(
                  ne: 'विवरण उपलब्ध छैन।',
                  en: 'Person details unavailable.',
                )
              : copy(ne: 'विवरण फेला परेन', en: 'Details not found');
      return Scaffold(
        appBar: AppBar(title: Text(copy(ne: 'त्रुटि', en: 'Error'))),
        body: Center(child: Text(errorMessage)),
      );
    }

    final p = _person!;
    final displayName = p.displayName(usesNepali);
    final secondaryName = p.secondaryName(usesNepali);
    final isSelf = _isSelf(p);
    final isDeceased = p.livingStatus == LivingStatus.deceased;
    final signedIn = _api.authToken != null;

    final birthDateText = _formatPersonDate(
      context,
      dateBs: p.birthDateBs,
      yearBs: p.birthYearBs,
      bsOnly: p.birthDateBsOnly,
      label: p.birthDateLabel,
    );
    final deathDateText = isDeceased
        ? _formatPersonDate(
            context,
            dateBs: p.deathDateBs,
            yearBs: p.deathYearBs,
            bsOnly: p.deathDateBsOnly,
            label: p.deathDateLabel,
          )
        : null;

    final infoRows = <Widget>[
      if (_hasText(p.branchName))
        _infoRow(copy(ne: 'शाखा', en: 'Branch'), p.branchName!.trim()),
      if (p.generation != null)
        _infoRow(
          copy(ne: 'पुस्ता', en: 'Generation'),
          copy(
            ne: 'पुस्ता ${context.bsNumber(p.generation!)}',
            en: 'Generation ${p.generation}',
          ),
        ),
      if (birthDateText != null)
        _infoRow(
          copy(ne: 'जन्म मिति / वर्ष', en: 'Birth date / year'),
          birthDateText,
        ),
      if (deathDateText != null)
        _infoRow(
          copy(ne: 'स्वर्गारोहण मिति / वर्ष', en: 'Death date / year'),
          deathDateText,
        ),
      if (_hasText(p.birthPlace))
        _infoRow(copy(ne: 'जन्मस्थान', en: 'Birth Place'), p.birthPlace!.trim()),
      if (_hasText(p.moolGhar))
        _infoRow(copy(ne: 'मूलघर', en: 'Mool Ghar'), p.moolGhar!.trim()),
      if (_hasText(p.gotra))
        _infoRow(copy(ne: 'गोत्र', en: 'Gotra'), p.gotra!.trim()),
      if (_hasText(p.currentAddress))
        _infoRow(
          copy(ne: 'हालको ठेगाना', en: 'Current address'),
          p.currentAddress!.trim(),
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          displayName,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          if (p.isClaimed && widget.apiService.authToken != null)
            IconButton(
              icon: const Icon(Icons.flag_outlined),
              tooltip: copy(ne: 'दाबी विवाद', en: 'Dispute claim'),
              onPressed: () {
                if (_current) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          MemberDisputesScreen(api: _api, personId: p.id),
                    ),
                  );
                }
              },
            ),
          IconButton(
            icon: const Icon(Icons.account_tree),
            tooltip: copy(ne: 'रुख हेर्नुहोस्', en: 'View tree'),
            onPressed: () => _openTree(p),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Column(
                        children: [
                          HeritageAvatar(
                            name: displayName,
                            size: 96,
                            deceased: isDeceased,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            displayName,
                            textAlign: TextAlign.center,
                            style: AppTheme.editorial.copyWith(fontSize: 28),
                          ),
                          if (secondaryName != null)
                            Text(
                              secondaryName,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppTheme.textMuted),
                            ),
                          const SizedBox(height: 8),
                          Chip(
                            label: Text(
                              isDeceased
                                  ? copy(
                                      ne: 'स्मृतिमा',
                                      en: 'In loving memory',
                                    )
                                  : copy(ne: 'जीवित', en: 'Living'),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (!isSelf && !isDeceased && signedIn)
                                FilledButton.icon(
                                  key: const Key('person-action-message'),
                                  onPressed:
                                      _messaging ? null : () => _openMessage(p),
                                  icon: const Icon(Icons.chat_bubble_outline),
                                  label: Text(
                                    copy(ne: 'सन्देश', en: 'Message'),
                                  ),
                                ),
                              if (!isSelf && signedIn)
                                OutlinedButton.icon(
                                  key: const Key('person-action-relationship'),
                                  onPressed: () =>
                                      _openRelationshipPath(p, displayName),
                                  icon: const Icon(Icons.route_outlined),
                                  label: Text(
                                    copy(
                                      ne: 'हाम्रो नाता के हो?',
                                      en: 'How are we related?',
                                    ),
                                  ),
                                ),
                              OutlinedButton.icon(
                                key: const Key('person-action-tree'),
                                onPressed: () => _openTree(p),
                                icon: const Icon(Icons.account_tree_outlined),
                                label: Text(
                                  copy(
                                    ne: 'वंशवृक्ष हेर्नुहोस्',
                                    en: 'View tree',
                                  ),
                                ),
                              ),
                              if (!isSelf &&
                                  !isDeceased &&
                                  !p.isClaimed &&
                                  signedIn)
                                OutlinedButton.icon(
                                  key: const Key('person-action-invite'),
                                  onPressed: _openInvite,
                                  icon: const Icon(
                                    Icons.person_add_alt_outlined,
                                  ),
                                  label: Text(
                                    copy(
                                      ne: 'सामेल हुन निम्तो दिनुहोस्',
                                      en: 'Invite to join',
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (infoRows.isNotEmpty) ...[
                      const Divider(height: 24),
                      ...infoRows,
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Parents Section
            Text(
              copy(ne: 'अभिभावकहरू', en: 'Parents'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (p.parents.isEmpty)
              Text(
                copy(
                  ne: 'कुनै अभिभावक जोडिएको छैन',
                  en: 'No parents linked',
                ),
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
              )
            else
              ...p.parents.map(
                (parent) => Card(
                  child: ListTile(
                    title: Text(
                      parent.person?.displayName(usesNepali).isNotEmpty == true
                          ? parent.person!.displayName(usesNepali)
                          : copy(ne: 'अज्ञात अभिभावक', en: 'Unknown parent'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      parent.gender == Gender.male
                          ? copy(ne: 'पिता', en: 'Father')
                          : copy(ne: 'आमा', en: 'Mother'),
                    ),
                    trailing: const Icon(Icons.chevron_right, size: 16),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PersonDetailScreen(
                            personId: parent.targetPersonId,
                            apiService: widget.apiService,
                            viewerPersonId: widget.viewerPersonId,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 16),

            // Spouses Section
            Text(
              copy(ne: 'दम्पती', en: 'Spouses'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (p.spouses.isEmpty)
              Text(
                copy(ne: 'कुनै दम्पती जोडिएको छैन', en: 'No spouses linked'),
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
              )
            else
              ...p.spouses.map(
                (spouse) => Card(
                  child: ListTile(
                    title: Text(
                      spouse.person?.displayName(usesNepali).isNotEmpty == true
                          ? spouse.person!.displayName(usesNepali)
                          : copy(ne: 'अज्ञात दम्पती', en: 'Unknown spouse'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      spouse.marriageDateBs != null
                          ? '${copy(ne: 'विवाह', en: 'Married')}: ${spouse.marriageDateBs}'
                          : copy(ne: 'दम्पती', en: 'Spouse'),
                    ),
                    trailing: const Icon(Icons.chevron_right, size: 16),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PersonDetailScreen(
                            personId: spouse.targetPersonId,
                            apiService: widget.apiService,
                            viewerPersonId: widget.viewerPersonId,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 16),

            // Children Section
            Text(
              '${copy(ne: 'सन्तानहरू', en: 'Children')} (${p.children.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (p.children.isEmpty)
              Text(
                copy(ne: 'कुनै सन्तान जोडिएको छैन', en: 'No children linked'),
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
              )
            else
              ...p.children.map(
                (child) => Card(
                  child: ListTile(
                    title: Text(
                      child.person?.displayName(usesNepali).isNotEmpty == true
                          ? child.person!.displayName(usesNepali)
                          : copy(ne: 'अज्ञात सन्तान', en: 'Unknown child'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      child.gender == Gender.male
                          ? copy(ne: 'छोरा', en: 'Son')
                          : copy(ne: 'छोरी', en: 'Daughter'),
                    ),
                    trailing: const Icon(Icons.chevron_right, size: 16),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PersonDetailScreen(
                            personId: child.targetPersonId,
                            apiService: widget.apiService,
                            viewerPersonId: widget.viewerPersonId,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  bool _hasText(String? value) => value != null && value.trim().isNotEmpty;

  String? _formatPersonDate(
    BuildContext context, {
    required String? dateBs,
    required int? yearBs,
    required bool bsOnly,
    required String? label,
  }) {
    final copy = context.launchText;
    if (bsOnly) {
      final trimmed = label?.trim();
      if (trimmed != null && trimmed.isNotEmpty) return trimmed;
      if (dateBs != null && dateBs.trim().isNotEmpty) {
        return copy(
          ne: '${dateBs.trim()} वि.सं. (वि.सं. मात्र)',
          en: '${dateBs.trim()} BS (BS only)',
        );
      }
      if (yearBs != null) {
        return copy(
          ne: '$yearBs वि.सं. (वि.सं. मात्र)',
          en: '$yearBs BS (BS only)',
        );
      }
      return null;
    }
    if (dateBs != null && dateBs.trim().isNotEmpty) return dateBs.trim();
    if (yearBs != null) return copy(ne: '$yearBs वि.सं.', en: '$yearBs BS');
    return null;
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: AppTheme.textDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
