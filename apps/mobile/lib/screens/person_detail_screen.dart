import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../models/person.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import 'read_only_tree_screen.dart';
import 'member_disputes_screen.dart';

class PersonDetailScreen extends StatefulWidget {
  final String personId;
  final GenealogyApiService apiService;

  const PersonDetailScreen(
      {super.key, required this.personId, required this.apiService});

  @override
  State<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends State<PersonDetailScreen> {
  PersonDetail? _person;
  late final GenealogyApiService _api;
  late final int _generation;
  bool _expired = false;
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
        _errorKey = 'sessionChanged';
      });
    }
  }

  bool _isLoading = true;
  String? _errorKey;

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
      if (!_current) {
        return;
      }
      setState(() {
        _person = data;
        _isLoading = false;
      });
    } catch (_) {
      if (!_current) {
        return;
      }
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

  @override
  Widget build(BuildContext context) {
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: Text(copy(ne: 'विवरण लोड हुँदैछ...', en: 'Loading details...'))),
        body: const Center(
            child: CircularProgressIndicator(color: AppTheme.saffron)),
      );
    }

    if (_errorKey != null || _person == null) {
      final errorMessage = _errorKey == 'sessionChanged'
          ? copy(ne: 'सत्र बदलियो; विवरण फेरि खोल्नुहोस्।', en: 'Session changed; reopen Person details.')
          : _errorKey == 'unavailable'
              ? copy(ne: 'विवरण उपलब्ध छैन।', en: 'Person details unavailable.')
              : copy(ne: 'विवरण फेला परेन', en: 'Details not found');
      return Scaffold(
        appBar: AppBar(title: Text(copy(ne: 'त्रुटि', en: 'Error'))),
        body: Center(child: Text(errorMessage)),
      );
    }

    final p = _person!;
    final displayName = usesNepali
        ? p.primaryNameNepali
        : (p.primaryNameEnglish?.isNotEmpty == true ? p.primaryNameEnglish! : p.primaryNameNepali);
    final secondaryName = usesNepali ? p.primaryNameEnglish : p.primaryNameNepali;

    return Scaffold(
      appBar: AppBar(
        title: Text(displayName,
            style: const TextStyle(fontWeight: FontWeight.bold)),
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
                            builder: (_) => MemberDisputesScreen(
                                api: _api, personId: p.id)));
                  }
                }),
          IconButton(
            icon: const Icon(Icons.account_tree),
            tooltip: copy(ne: 'रुख हेर्नुहोस्', en: 'View tree'),
            onPressed: () {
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
            },
          )
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Profile Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                        child: Column(children: [
                      HeritageAvatar(
                          name: displayName,
                          size: 96,
                          deceased: p.livingStatus == LivingStatus.deceased),
                      const SizedBox(height: 16),
                      Text(displayName,
                          textAlign: TextAlign.center,
                          style: AppTheme.editorial.copyWith(fontSize: 28)),
                      if (secondaryName?.isNotEmpty == true && secondaryName != displayName)
                        Text(secondaryName!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: AppTheme.textMuted)),
                      const SizedBox(height: 8),
                      Chip(
                          label: Text(p.livingStatus == LivingStatus.living
                              ? copy(ne: 'जीवित', en: 'Living')
                              : copy(ne: 'स्मृतिमा', en: 'In loving memory'))),
                    ])),
                    const Divider(height: 24),
                    _infoRow(copy(ne: 'शाखा', en: 'Branch'), p.branchName ?? '—'),
                    _infoRow(copy(ne: 'पुस्ता', en: 'Generation'),
                        p.generation != null ? 'G${p.generation}' : copy(ne: 'अज्ञात', en: 'Unknown')),
                    _infoRow(
                        copy(ne: 'जन्म मिति / वर्ष', en: 'Birth date / year'),
                        _formatPersonDate(
                          context,
                          dateBs: p.birthDateBs,
                          yearBs: p.birthYearBs,
                          bsOnly: p.birthDateBsOnly,
                          label: p.birthDateLabel,
                        )),
                    if (p.livingStatus == LivingStatus.deceased)
                      _infoRow(
                          copy(ne: 'स्वर्गारोहण मिति / वर्ष', en: 'Death date / year'),
                          _formatPersonDate(
                            context,
                            dateBs: p.deathDateBs,
                            yearBs: p.deathYearBs,
                            bsOnly: p.deathDateBsOnly,
                            label: p.deathDateLabel,
                          )),
                    _infoRow(copy(ne: 'जन्मस्थान', en: 'Birth Place'), p.birthPlace ?? '—'),
                    _infoRow(copy(ne: 'मूलघर', en: 'Mool Ghar'), p.moolGhar ?? '—'),
                    _infoRow(copy(ne: 'गोत्र', en: 'Gotra'), p.gotra ?? '—'),
                    if (p.currentAddress != null &&
                        p.currentAddress!.isNotEmpty)
                      _infoRow(copy(ne: 'हालको ठेगाना', en: 'Current address'), p.currentAddress!),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Parents Section
            Text(copy(ne: 'अभिभावकहरू', en: 'Parents'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (p.parents.isEmpty)
              Text(copy(ne: 'कुनै अभिभावक जोडिएको छैन', en: 'No parents linked'),
                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 12))
            else
              ...p.parents.map((parent) => Card(
                    child: ListTile(
                      title: Text(
                          parent.fullNameNepali.isNotEmpty
                              ? parent.fullNameNepali
                              : copy(ne: 'अज्ञात अभिभावक', en: 'Unknown parent'),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(parent.gender == Gender.male
                          ? copy(ne: 'पिता', en: 'Father')
                          : copy(ne: 'आमा', en: 'Mother')),
                      trailing: const Icon(Icons.chevron_right, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PersonDetailScreen(
                                personId: parent.targetPersonId,
                                apiService: widget.apiService),
                          ),
                        );
                      },
                    ),
                  )),
            const SizedBox(height: 16),

            // Spouses Section
            Text(copy(ne: 'दम्पती', en: 'Spouses'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (p.spouses.isEmpty)
              Text(copy(ne: 'कुनै दम्पती जोडिएको छैन', en: 'No spouses linked'),
                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 12))
            else
              ...p.spouses.map((spouse) => Card(
                    child: ListTile(
                      title: Text(
                          spouse.fullNameNepali.isNotEmpty
                              ? spouse.fullNameNepali
                              : copy(ne: 'अज्ञात दम्पती', en: 'Unknown spouse'),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(spouse.marriageDateBs != null
                          ? '${copy(ne: 'विवाह', en: 'Married')}: ${spouse.marriageDateBs}'
                          : copy(ne: 'दम्पती', en: 'Spouse')),
                      trailing: const Icon(Icons.chevron_right, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PersonDetailScreen(
                                personId: spouse.targetPersonId,
                                apiService: widget.apiService),
                          ),
                        );
                      },
                    ),
                  )),
            const SizedBox(height: 16),

            // Children Section
            Text('${copy(ne: 'सन्तानहरू', en: 'Children')} (${p.children.length})',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (p.children.isEmpty)
              Text(copy(ne: 'कुनै सन्तान जोडिएको छैन', en: 'No children linked'),
                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 12))
            else
              ...p.children.map((child) => Card(
                    child: ListTile(
                      title: Text(
                          child.fullNameNepali.isNotEmpty
                              ? child.fullNameNepali
                              : copy(ne: 'अज्ञात सन्तान', en: 'Unknown child'),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(child.gender == Gender.male
                          ? copy(ne: 'छोरा', en: 'Son')
                          : copy(ne: 'छोरी', en: 'Daughter')),
                      trailing: const Icon(Icons.chevron_right, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PersonDetailScreen(
                                personId: child.targetPersonId,
                                apiService: widget.apiService),
                          ),
                        );
                      },
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  String _formatPersonDate(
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
      if (dateBs != null && dateBs.isNotEmpty) {
        return copy(ne: '$dateBs वि.सं. (वि.सं. मात्र)', en: '$dateBs BS (BS only)');
      }
      if (yearBs != null) {
        return copy(ne: '$yearBs वि.सं. (वि.सं. मात्र)', en: '$yearBs BS (BS only)');
      }
      return '—';
    }
    if (dateBs != null && dateBs.isNotEmpty) return dateBs;
    if (yearBs != null) return copy(ne: '$yearBs वि.सं.', en: '$yearBs BS');
    return '—';
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 13))),
          const SizedBox(width: 12),
          Expanded(child: Text(value, textAlign: TextAlign.end,
              style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AppTheme.textDark))),
        ],
      ),
    );
  }
}
