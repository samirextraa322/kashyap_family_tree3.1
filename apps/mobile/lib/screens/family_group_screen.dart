import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/families.dart';
import '../services/family_connections.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/review_queue.dart';
import 'branches/branches_list_screen.dart';
import 'connect/connect_answer_screen.dart';
import 'connect/connect_ask_screen.dart';
import 'connect/connect_detail_screen.dart';
import 'connect/connect_shared.dart';
import 'joins/big_family_screen.dart';
import 'joins/join_parts.dart' show mayJoinFamilies;
import 'joins/joins_screen.dart';
import 'my_family_screen.dart';
import 'new_family/family_page_parts.dart';
import 'new_family/distant_join_flows.dart';

const _buttonSize = Size.fromHeight(52);

/// The member's family as a group: its name and place, how many are in it, and
/// who looks after it. What may be changed is what the server says.
class FamilyGroupScreen extends StatefulWidget {
  const FamilyGroupScreen({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<FamilyGroupScreen> createState() => _FamilyGroupScreenState();
}

class _FamilyGroupScreenState extends State<FamilyGroupScreen>
    with WidgetsBindingObserver {
  late final int _session;
  Family? _family;
  bool _loading = true, _busy = false;
  bool _dialogOpen = false;
  int _familyGen = 0;
  int _connectionsGen = 0;
  String? _problem;
  final _scroll = ScrollController();
  bool _connectOn = false;
  bool _branchesOn = false;
  bool _distantOn = false;
  bool _ancestorOn = false;
  bool _earlierOpen = false;
  List<FamilyConnection> _connections = const [];
  String? _connectionsProblem;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshQuietly());
    }
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _family = null;
        _connectOn = false;
        _branchesOn = false;
        _distantOn = false;
        _ancestorOn = false;
        _earlierOpen = false;
        _connections = const [];
      });
    }
  }

  /// Never throws: a failure is handed back, to be shown only if it matters.
  Future<(List<FamilyConnection>, Object?)> _askConnections() async {
    try {
      final caps = await widget.api.capabilities();
      if (!caps.familiesConnect) return (const <FamilyConnection>[], null);
      return (await loadFamilyConnections(widget.api), null);
    } catch (error) {
      return (const <FamilyConnection>[], error);
    }
  }

  Future<void> _loadConnections() async {
    if (!_current || !_connectOn) return;
    final gen = ++_connectionsGen;
    try {
      final list = await loadFamilyConnections(widget.api);
      if (!_current || gen != _connectionsGen) return;
      setState(() {
        _connections = list;
        _connectionsProblem = null;
      });
    } catch (error) {
      if (!mounted || !_current || gen != _connectionsGen) return;
      setState(() {
        _connectionsProblem =
            familyConnectionError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _refreshQuietly() async {
    if (!_current || _busy || _loading || _dialogOpen) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final familyGen = ++_familyGen;
    final connGen = ++_connectionsGen;
    try {
      final active = (await loadMyFamilies(widget.api)).active;
      if (!mounted ||
          !_current ||
          _busy ||
          _loading ||
          _dialogOpen ||
          familyGen != _familyGen ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final family =
          active == null ? null : await familyRequest(widget.api, active.id);
      if (!mounted ||
          !_current ||
          _busy ||
          _loading ||
          _dialogOpen ||
          familyGen != _familyGen ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      var connectOn = _connectOn;
      var branchesOn = _branchesOn;
      var distantOn = _distantOn;
      var ancestorOn = _ancestorOn;
      try {
        final caps = await widget.api.capabilities();
        connectOn = caps.familiesConnect;
        branchesOn = caps.familyBranches;
        distantOn = caps.familyDistantJoin;
        ancestorOn = caps.familyCommonAncestor;
      } catch (_) {
        // Keep previously known capabilities on a transient error.
      }
      if (!mounted ||
          !_current ||
          _busy ||
          _loading ||
          _dialogOpen ||
          familyGen != _familyGen ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      List<FamilyConnection>? connections;
      if (family != null && connectOn && connGen == _connectionsGen) {
        try {
          connections = await loadFamilyConnections(widget.api);
        } catch (_) {
          // Keep previously shown connections on a quiet-reload failure.
        }
      }
      if (!mounted ||
          !_current ||
          _busy ||
          _loading ||
          _dialogOpen ||
          familyGen != _familyGen ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      setState(() {
        _family = family;
        _connectOn = connectOn;
        _branchesOn = branchesOn;
        _distantOn = distantOn;
        _ancestorOn = ancestorOn;
        _problem = null;
        if (connections != null && connGen == _connectionsGen) {
          _connections = connections;
          _connectionsProblem = null;
        }
      });
    } catch (_) {
      // Quiet reload never wipes the page or clears an error state.
    }
  }

  Future<void> _openConnectAsk() async {
    if (!_current) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => ConnectAskScreen(
          api: widget.api,
          activeFamily: _family,
        ),
      ),
    );
    if (_current && _connectOn) await _loadConnections();
  }

  Future<void> _openConnectAnswer() async {
    if (!_current) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => ConnectAnswerFlowScreen(
          api: widget.api,
          activeFamily: _family,
        ),
      ),
    );
    if (_current && _connectOn) await _loadConnections();
  }

  Future<void> _openConnectionDetail(FamilyConnection c) async {
    if (!_current) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => ConnectDetailScreen(
          api: widget.api,
          initial: c,
          activeFamily: _family,
        ),
      ),
    );
    if (_current && _connectOn) await _loadConnections();
  }

  Future<void> _load() async {
    if (!_current) return;
    final familyGen = ++_familyGen;
    final connGen = ++_connectionsGen;
    setState(() {
      _loading = true;
      _problem = null;
    });
    // Asked while the family itself is on its way; neither needs the other.
    final connectionsAsked = _askConnections();
    try {
      final active = (await loadMyFamilies(widget.api)).active;
      if (!_current || familyGen != _familyGen) return;
      final family =
          active == null ? null : await familyRequest(widget.api, active.id);
      if (!_current || familyGen != _familyGen) return;
      var connectOn = false;
      var branchesOn = false;
      var distantOn = false;
      var ancestorOn = false;
      List<FamilyConnection> connections = const [];
      String? connectionsProblem;
      try {
        final caps = await widget.api.capabilities();
        connectOn = caps.familiesConnect;
        branchesOn = caps.familyBranches;
        distantOn = caps.familyDistantJoin;
        ancestorOn = caps.familyCommonAncestor;
      } catch (_) {
        connectOn = false;
        branchesOn = false;
      }
      if (!_current || familyGen != _familyGen) return;
      if (family != null && connectOn) {
        try {
          final (found, failure) = await connectionsAsked;
          if (failure != null) throw failure;
          connections = found;
        } catch (error) {
          if (!mounted || !_current || familyGen != _familyGen) return;
          connectionsProblem =
              familyConnectionError(error, nepali: context.usesNepali);
        }
      }
      if (!_current || familyGen != _familyGen) return;
      setState(() {
        _family = family;
        _connectOn = connectOn;
        _branchesOn = branchesOn;
        _distantOn = distantOn;
        _ancestorOn = ancestorOn;
        if (connGen == _connectionsGen) {
          _connections = connections;
          _connectionsProblem = connectionsProblem;
        }
        _loading = false;
      });
    } catch (error) {
      if (!_current || familyGen != _familyGen) return;
      setState(() {
        _problem = familyError(error, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _change(String path,
      {required String method, Map<String, dynamic>? data}) async {
    final family = _family;
    if (family == null || _busy || !_current) return;
    final gen = ++_familyGen;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final after = await familyRequest(widget.api, family.id,
          path: path, method: method, data: data);
      if (_current && gen == _familyGen) setState(() => _family = after);
    } catch (error) {
      if (!mounted || !_current) return;
      final said = familyError(error, nepali: context.usesNepali);
      // It may have changed elsewhere meanwhile.
      await _load();
      if (mounted && _current) {
        setState(() => _problem = said);
        // It is said at the top; the button pressed may be far below.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
        });
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<bool> _ask(String title, String body, String yes) async {
    _dialogOpen = true;
    final bool? said;
    try {
      said = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
              scrollable: true,
              title: Text(title),
              contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(body),
                  const SizedBox(height: 20),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: 8,
                    overflowSpacing: 8,
                    children: [
                      TextButton(
                          style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48)),
                          onPressed: () => Navigator.pop(dialog, false),
                          child: Text(dialog.launchText(
                              ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
                      FilledButton(
                          key: const Key('family-group-yes'),
                          style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48)),
                          onPressed: () => Navigator.pop(dialog, true),
                          child: Text(yes, textAlign: TextAlign.center)),
                    ],
                  ),
                ],
              ),
            ));
    } finally {
      _dialogOpen = false;
    }
    return said == true && _current;
  }

  Future<FamilyMember?> _pick(String title, bool Function(String) offered) =>
      Navigator.push<FamilyMember>(
          context,
          MaterialPageRoute<FamilyMember>(
              builder: (_) => _MemberPicker(
                  api: widget.api, title: title, offered: offered)));

  Future<void> _addAdmin() async {
    final family = _family!;
    final copy = context.launchText;
    final member = await _pick(
        copy(ne: 'कसलाई व्यवस्थापक बनाउने?', en: 'Who should be an admin?'),
        (id) => !family.admins.any((a) => a.personId == id));
    if (member == null || !mounted || !_current) return;
    final name = member.name;
    if (await _ask(
        context.launchText(
            ne: 'व्यवस्थापक बनाउने?', en: 'Make them an admin?'),
        context.launchText(
            ne: '$nameले परिवारको नाम बदल्न, कार्यक्रम र पोस्ट हेरचाह गर्न सक्नुहुनेछ।',
            en: '$name will be able to change the family’s name and look after its events and posts.'),
        context.launchText(ne: 'बनाउनुहोस्', en: 'Make admin'))) {
      await _change('/admins', method: 'POST', data: {'personId': member.id});
    }
  }

  Future<void> _remove(FamilyAdmin admin) async {
    final name = admin.name(context.usesNepali);
    if (await _ask(
        context.launchText(
            ne: 'व्यवस्थापकबाट हटाउने?', en: 'Remove as admin?'),
        context.launchText(
            ne: '$name परिवारमै रहनुहुन्छ, तर व्यवस्थापक रहनुहुने छैन।',
            en: '$name stays in the family, but is no longer an admin.'),
        context.launchText(ne: 'हटाउनुहोस्', en: 'Remove'))) {
      await _change('/admins/${admin.personId}', method: 'DELETE');
    }
  }

  Future<void> _stepDown(String personId) async {
    if (await _ask(
        context.launchText(
            ne: 'व्यवस्थापक पद छोड्ने?', en: 'Stop being an admin?'),
        context.launchText(
            ne: 'तपाईं परिवारमै रहनुहुन्छ। फेरि व्यवस्थापक बन्न परिवार प्रमुखले थप्नुपर्छ।',
            en: 'You stay in the family. Only the owner can make you an admin again.'),
        context.launchText(ne: 'छोड्नुहोस्', en: 'Step down'))) {
      await _change('/admins/$personId', method: 'DELETE');
    }
  }

  Future<void> _handOver() async {
    final family = _family!;
    final member = await _pick(
        context.launchText(
            ne: 'नयाँ परिवार प्रमुख को?', en: 'Who is the new owner?'),
        (id) => id != family.personId);
    if (member == null || !mounted || !_current) return;
    final name = member.name;
    if (await _ask(
        context.launchText(
            ne: '$nameलाई प्रमुख बनाउने?',
            en: 'Make $name the owner?'),
        context.launchText(
            ne: 'उहाँले व्यवस्थापक छान्नुहुन्छ। तपाईं व्यवस्थापक रहनुहुन्छ। यो आफैँ फिर्ता हुँदैन।',
            en: 'They choose the admins. You stay an admin. Only they can give ownership back.'),
        context.launchText(ne: 'प्रमुख बनाउनुहोस्', en: 'Make owner'))) {
      await _change('/owner', method: 'POST', data: {'personId': member.id});
    }
  }

  Future<void> _edit() async {
    final changed = await Navigator.push<Family>(
        context,
        MaterialPageRoute<Family>(
            builder: (_) =>
                _EditFamily(api: widget.api, family: _family!)));
    if (changed != null && _current) setState(() => _family = changed);
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final family = _family;
    return Scaffold(
      appBar: AppBar(title: Text(copy(ne: 'मेरो परिवार', en: 'My family'))),
      body: !_current
          ? Center(
              child: Text(copy(
                  ne: 'तपाईंको साइन इन बदलियो।',
                  en: 'Your sign-in changed.')))
          : _loading && family == null
              ? const Padding(
                  padding: EdgeInsets.all(20), child: LoadingFaces())
              : RefreshIndicator(
                  key: const Key('family-group-refresh'),
                  onRefresh: _refreshQuietly,
                  child: ListView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: pageInsets(
                        context, const EdgeInsets.fromLTRB(20, 12, 20, 24)),
                    children: [
                    if (_busy || _loading) const BusyLine(),
                    if (_problem != null) ...[
                      Semantics(
                          liveRegion: true,
                          child: Text(_problem!,
                              key: const Key('family-group-problem'),
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyLarge
                                  ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error))),
                      const SizedBox(height: 12),
                    ],
                    if (family != null)
                      ..._page(context, family)
                    else if (_problem != null)
                      TextButton(style: context.redWords, 
                          key: const Key('family-group-retry'),
                          onPressed: _load,
                          child: Text(copy(
                              ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')))
                    else ...[
                      Text(
                        copy(
                          ne: 'तपाईं अहिले कुनै परिवारमा हुनुहुन्न।',
                          en: 'You are not in a family yet.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                      if (_connectOn) ...[
                        const SizedBox(height: 16),
                        ConnectNoFamilyCard(
                          onGoStart: () async {
                            await openStartFromConnect(
                              context,
                              api: widget.api,
                            );
                            if (_current) await _load();
                          },
                        ),
                        const SizedBox(height: 10),
                        _connectActionTile(
                          context,
                          tileKey: const Key('family-connect-have-code'),
                          glyph: AppGlyph.qr,
                          label: copy(
                            ne: 'मसँग जीवनसाथीको कोड छ',
                            en: 'I have a code from my spouse',
                          ),
                          onTap: _busy ? null : _openConnectAnswer,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
    );
  }

  List<Widget> _page(BuildContext context, Family family) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    String count(int n) => localDigits('$n', nepali: nepali);
    final name = family.name(nepali);
    final selfAdmin = family.canEdit &&
        family.role == 'ADMIN' &&
        family.personId != null;
    final needsAnswer = _connectOn
        ? _connections.where(connectionNeedsAction).toList()
        : const <FamilyConnection>[];
    final otherConnections = _connectOn
        ? _connections.where((c) => !connectionNeedsAction(c)).toList()
        : const <FamilyConnection>[];
    return [
      SoftCard(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            HeritageAvatar(name: name, size: 72),
            const SizedBox(height: 12),
            Semantics(
                header: true,
                child: Text(name,
                    textAlign: TextAlign.center, style: theme.headlineSmall)),
            if (family.originPlace case final place?) ...[
              const SizedBox(height: 4),
              Text.rich(
                  TextSpan(children: [
                    WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: AppIcon(AppGlyph.pin,
                                size: 18, color: colors.muted))),
                    TextSpan(text: place),
                  ]),
                  textAlign: TextAlign.center,
                  style: theme.bodyLarge),
            ],
            const SizedBox(height: 8),
            Builder(builder: (context) {
              final sep = MediaQuery.textScalerOf(context).scale(16) > 21
                  ? '\n'
                  : ' · ';
              return Text(
                  copy(
                      ne: 'वंशवृक्षमा ${count(family.people)} जना$sepएपमा जोडिएका ${count(family.members)} जना',
                      en: '${count(family.people)} ${family.people == 1 ? 'person' : 'people'} in the tree$sep${count(family.members)} on the app'),
                  key: const Key('family-group-counts'),
                  textAlign: TextAlign.center,
                  style: theme.bodyMedium?.copyWith(color: colors.muted));
            }),
          ]),
        ),
      ),
      if (_branchesOn) ...[
        const SizedBox(height: 12),
        SoftCard(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: LinkRow(
            key: const Key('family-branches-row'),
            glyph: AppGlyph.tree,
            title: copy(ne: 'परिवारका शाखाहरू', en: 'Family branches'),
            subtitle: copy(
              ne: 'पुर्खाबाट बनेका शाखा हेर्नुहोस्',
              en: 'View branches made from ancestors',
            ),
            onTap: _busy
                ? null
                : () => Navigator.push<void>(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => FamilyBranchesListScreen(
                          api: widget.api,
                          family: family,
                        ),
                      ),
                    ),
          ),
        ),
      ],
      if (_ancestorOn) ...[
        const SizedBox(height: 12),
        SoftCard(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: LinkRow(
            key: const Key('family-ancestor-row'),
            glyph: AppGlyph.family,
            title: mayJoinFamilies(family)
                ? copy(ne: joinTitleNe, en: joinTitleEn)
                : copy(ne: 'ठूलो परिवार', en: 'Big family'),
            onTap: _busy
                ? null
                : () => Navigator.push<void>(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => mayJoinFamilies(family)
                            ? JoinsScreen(api: widget.api, familyId: family.id)
                            : BigFamilyScreen(api: widget.api, familyId: family.id),
                      ),
                    ),
          ),
        ),
      ],
      if (family.role == 'OWNER' ||
          family.role == 'ADMIN' ||
          family.reviewsRequests)
        ReviewSection(
            key: ValueKey('review-${family.id}'),
            api: widget.api,
            familyId: family.id),
      if (_distantOn && (family.role == 'OWNER' || family.role == 'ADMIN')) ...[
        const SizedBox(height: 12),
        SoftCard(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: LinkRow(
            key: const Key('family-waiting-place-row'),
            glyph: AppGlyph.addPerson,
            title: copy(
              ne: 'स्थान खोज्न बाँकी',
              en: 'Waiting for a place',
            ),
            subtitle: copy(
              ne: 'वृक्षमा स्थान नराखिएका सदस्यहरू हेर्नुहोस्',
              en: 'View members who joined without a tree place',
            ),
            onTap: _busy
                ? null
                : () => Navigator.push<void>(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => FindTheirPlaceFlowScreen(
                          api: widget.api,
                          familyId: family.id,
                          familyName: family.name(nepali),
                        ),
                      ),
                    ),
          ),
        ),
      ],
      if (needsAnswer.isNotEmpty) ...[
        const SizedBox(height: 16),
        SoftCard(
          key: const Key('family-connect-needs-answer'),
          margin: EdgeInsets.zero,
          color: colors.softPeach,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    copy(
                      ne: 'तपाईंको जवाफ चाहिएको',
                      en: 'Needs your answer',
                    ),
                    style: theme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < needsAnswer.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _connectionRow(context, needsAnswer[i]),
                ],
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      if (family.canEditCodeSharing) ...[
        Text(
            copy(
                ne: 'पारिवारिक कोड कसले बाँड्न सक्नुहुन्छ',
                en: 'Who can share the family code'),
            style: theme.titleMedium),
        RadioGroup<String>(
          groupValue: family.codeSharing,
          onChanged: (value) {
            if (!_busy) {
              _change('', method: 'PATCH', data: {'codeSharing': value});
            }
          },
          child: Column(children: [
            for (final option in ['EVERYBODY', 'ADMINS'])
              RadioListTile<String>(
                key: Key('family-code-sharing-$option'),
                contentPadding: EdgeInsets.zero,
                value: option,
                enabled: !_busy,
                title: Text(option == 'EVERYBODY'
                    ? copy(ne: 'सबै जना', en: 'Everybody')
                    : copy(ne: 'व्यवस्थापक मात्र', en: 'Only admins')),
                subtitle: Text(option == 'EVERYBODY'
                    ? copy(
                        ne: 'परिवारका सदस्यले अरूलाई कोड दिन सक्नुहुन्छ।',
                        en: 'Family members can give the code to others.')
                    : copy(
                        ne: 'परिवारका व्यवस्थापकले मात्र कोड दिन सक्नुहुन्छ।',
                        en: 'Only family admins can give the code to others.')),
              ),
          ]),
        ),
      ],
      if (family.canEdit)
        OutlinedButton(
            key: const Key('family-group-edit'),
            style: OutlinedButton.styleFrom(minimumSize: _buttonSize),
            onPressed: _busy ? null : _edit,
            child: Text(
                copy(ne: 'नाम वा ठाउँ बदल्नुहोस्', en: 'Change name or place'),
                textAlign: TextAlign.center)),
      const SizedBox(height: 20),
      Text(copy(ne: 'व्यवस्थापक', en: 'Admins'), style: theme.titleMedium),
      const SizedBox(height: 8),
      for (final admin in family.admins)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SoftCard(
            key: Key('family-admin-${admin.personId}'),
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Person(
                      name: admin.name(nepali),
                      line: [
                        admin.isOwner
                            ? copy(ne: 'परिवार प्रमुख', en: 'Owner')
                            : copy(ne: 'व्यवस्थापक', en: 'Admin'),
                        if (admin.personId == family.personId)
                          copy(ne: 'तपाईं', en: 'You'),
                      ].join(' · ')),
                  if (family.canManageAdmins && !admin.isOwner)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                          key: Key('family-remove-${admin.personId}'),
                          // Taking away looks plain; the page keeps red for
                          // its one main button. It still asks first.
                          style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48)),
                          onPressed: _busy ? null : () => _remove(admin),
                          child: Text(copy(
                              ne: 'व्यवस्थापकबाट हटाउनुहोस्',
                              en: 'Remove as admin'))),
                    ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      if (family.canManageAdmins) ...[
        FilledButton(
            key: const Key('family-add-admin'),
            style: FilledButton.styleFrom(minimumSize: _buttonSize),
            onPressed: _busy ? null : _addAdmin,
            child: Text(
                copy(ne: 'व्यवस्थापक थप्नुहोस्', en: 'Add an admin'),
                textAlign: TextAlign.center)),
        const SizedBox(height: 24),
        TextButton(
            key: const Key('family-hand-over'),
            style: TextButton.styleFrom( minimumSize: _buttonSize),
            onPressed: _busy ? null : _handOver,
            child: Text(
                copy(
                    ne: 'अरूलाई परिवार प्रमुख बनाउनुहोस्',
                    en: 'Give ownership to someone else'),
                textAlign: TextAlign.center)),
      ],
      if (selfAdmin)
        TextButton(
            key: const Key('family-step-down'),
            style: TextButton.styleFrom( minimumSize: _buttonSize),
            onPressed: _busy ? null : () => _stepDown(family.personId!),
            child: Text(
                copy(ne: 'व्यवस्थापक पद छोड्नुहोस्', en: 'Stop being an admin'),
                textAlign: TextAlign.center)),
      if (!family.canEdit)
        Text(
            copy(
                ne: 'परिवारको हेरचाह गर्नेले मात्र यहाँ केही बदल्न सक्नुहुन्छ।',
                en: 'Only the people who look after the family can change this.'),
            key: const Key('family-group-read-only'),
            textAlign: TextAlign.center,
            style: theme.bodyMedium?.copyWith(color: colors.muted)),
      if (_connectOn) ..._connectSection(context, otherConnections),
    ];
  }

  Widget _connectActionTile(
    BuildContext context, {
    required Key tileKey,
    required AppGlyph glyph,
    required String label,
    required VoidCallback? onTap,
  }) {
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final large = usesLargeFamilyText(context);
    return SoftCard(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: tileKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: large
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: AppIcon(glyph, color: colors.text, size: 24),
                    ),
                    const SizedBox(height: 8),
                    Text(label, style: theme.titleMedium),
                  ],
                )
              : Row(
                  children: [
                    AppIcon(glyph, color: colors.text),
                    const SizedBox(width: 14),
                    Expanded(child: Text(label, style: theme.titleMedium)),
                    AppIcon(AppGlyph.next, size: 18, color: colors.muted),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _connectionRow(BuildContext context, FamilyConnection c) {
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final large = usesLargeFamilyText(context);
    final title = connectTitle(context, c);
    final needsAction = connectionNeedsAction(c);
    final badge = SoftPill(
      connectStateBadge(context, c),
      background: needsAction
          ? colors.softPeach
          : c.state == FamilyConnectionState.open
              ? colors.green.withValues(alpha: 0.14)
              : colors.field,
      foreground: needsAction
          ? colors.accent
          : c.state == FamilyConnectionState.open
              ? colors.green
              : colors.text,
    );
    final subtitle = connectRowSubtitle(context, c);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.titleMedium),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(subtitle, style: theme.bodySmall),
        ],
        const SizedBox(height: 6),
        badge,
      ],
    );
    return SoftCard(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('family-connection-${c.connectionId}'),
        onTap: () => _openConnectionDetail(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: large
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: HeritageAvatar(name: title, size: 40),
                    ),
                    const SizedBox(height: 8),
                    details,
                  ],
                )
              : Row(
                  children: [
                    HeritageAvatar(name: title, size: 40),
                    const SizedBox(width: 12),
                    Expanded(child: details),
                    const SizedBox(width: 8),
                    AppIcon(AppGlyph.next, size: 18, color: colors.muted),
                  ],
                ),
        ),
      ),
    );
  }

  List<Widget> _connectSection(
    BuildContext context,
    List<FamilyConnection> connections,
  ) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context).textTheme;
    final colors = context.colors;
    final live = connections.where((c) => !connectionEnded(c)).toList();
    final ended = connections.where(connectionEnded).toList();
    final earlierCount = localDigits('${ended.length}', nepali: nepali);
    final earlierLabel = copy(
      ne: 'पुराना अनुरोध ($earlierCount)',
      en: 'Earlier requests ($earlierCount)',
    );
    return [
      const SizedBox(height: 24),
      Semantics(
        header: true,
        child: Text(
          copy(ne: 'जोडिएका परिवार', en: 'Connected families'),
          style: theme.titleMedium,
        ),
      ),
      if (_connectionsProblem != null) ...[
        const SizedBox(height: 10),
        Text(
          _connectionsProblem!,
          key: const Key('family-connect-problem'),
          style: theme.bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.error),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(style: context.redWords, 
            key: const Key('family-connect-retry'),
            onPressed: _loadConnections,
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
          ),
        ),
      ],
      if (live.isNotEmpty) ...[
        const SizedBox(height: 8),
        for (final c in live)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _connectionRow(context, c),
          ),
      ],
      if (ended.isNotEmpty) ...[
        SizedBox(height: live.isNotEmpty ? 4 : 8),
        Semantics(
          button: true,
          expanded: _earlierOpen,
          child: SoftCard(
            margin: EdgeInsets.zero,
            color: colors.field,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('family-connect-earlier-toggle'),
              onTap: () => setState(() => _earlierOpen = !_earlierOpen),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          earlierLabel,
                          style: theme.bodyMedium?.copyWith(
                            color: colors.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppIcon(
                        _earlierOpen ? AppGlyph.collapse : AppGlyph.expand,
                        color: colors.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_earlierOpen) ...[
          const SizedBox(height: 8),
          for (final c in ended)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _connectionRow(context, c),
            ),
        ],
      ],
      SizedBox(
        height: ended.isNotEmpty
            ? (_earlierOpen ? 4 : 12)
            : (live.isNotEmpty ? 4 : 8),
      ),
      _connectActionTile(
        context,
        tileKey: const Key('family-connect-ask'),
        glyph: AppGlyph.link,
        label: copy(
          ne: 'जीवनसाथीको परिवारसँग जोड्नुहोस्',
          en: "Connect with my spouse's family",
        ),
        onTap: _busy ? null : _openConnectAsk,
      ),
      const SizedBox(height: 8),
      _connectActionTile(
        context,
        tileKey: const Key('family-connect-have-code'),
        glyph: AppGlyph.qr,
        label: copy(
          ne: 'मसँग जीवनसाथीको कोड छ',
          en: 'I have a code from my spouse',
        ),
        onTap: _busy ? null : _openConnectAnswer,
      ),
    ];
  }
}

/// A round face, the name and one line under it.
class _Person extends StatelessWidget {
  const _Person({required this.name, this.line});
  final String name;
  final String? line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    // Large words need the whole width.
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final words = Column(
        crossAxisAlignment:
            large ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(name,
              textAlign: large ? TextAlign.center : null,
              style: theme.titleMedium),
          if (line != null) Text(line!, style: theme.bodySmall),
        ]);
    final face = HeritageAvatar(name: name, size: 44);
    return large
        ? Column(children: [face, const SizedBox(height: 6), words])
        : Row(children: [
            face,
            const SizedBox(width: 12),
            Expanded(child: words),
          ]);
  }
}

class FamilyMember {
  const FamilyMember(this.id, this.name);
  final String id, name;
}

/// The people of the tree who have joined with their own account.
class _MemberPicker extends StatefulWidget {
  const _MemberPicker(
      {required this.api, required this.title, required this.offered});
  final GenealogyApiService api;
  final String title;
  final bool Function(String personId) offered;

  @override
  State<_MemberPicker> createState() => _MemberPickerState();
}

class _MemberPickerState extends State<_MemberPicker> {
  late final int _session = widget.api.pushSessionGeneration;
  List<FamilyMember>? _members;
  bool _failed = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session;
    _load();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() => _failed = false);
    try {
      final found = <Map<dynamic, dynamic>>[];
      // The server gives the family a page at a time.
      for (var page = 1; page <= 20; page++) {
        final answer = await widget.api.requestJson(
            '/genealogy/search?page=$page&limit=50',
            boundAccountId: widget.api.chatAccountId);
        if (!_current) return;
        found.addAll((answer['items'] as List).whereType<Map>());
        if (answer['hasMore'] != true) break;
      }
      if (!mounted) return;
      final usesNepali = context.usesNepali;
      setState(() => _members = [
            for (final row in found)
              if (row['isClaimed'] == true &&
                  row['livingStatus'] != 'DECEASED' &&
                  widget.offered('${row['id']}'))
                FamilyMember(
                    '${row['id']}',
                    '${(usesNepali ? row['primaryNameNepali'] : row['primaryNameEnglish']) ?? row['primaryNameEnglish'] ?? row['primaryNameNepali'] ?? ''}'),
          ]);
    } catch (_) {
      if (_current) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final members = _members;
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding:
            pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 24)),
        children: [
          Semantics(
              header: true,
              child: Text(widget.title, style: theme.titleLarge)),
          const SizedBox(height: 16),
          if (_failed) ...[
            Text(copy(
                ne: 'परिवारका सदस्य देखाउन सकिएन।',
                en: 'Could not show the family’s members.')),
            TextButton(style: context.redWords, 
                onPressed: _load,
                child: Text(copy(
                    ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'))),
          ] else if (members == null)
            const LoadingFaces()
          else if (members.isEmpty) ...[
            Text(
                copy(
                    ne: 'अहिले छान्न मिल्ने अरू कोही एपमा जोडिनुभएको छैन। पहिले आफन्तलाई बोलाउनुहोस्।',
                    en: 'Nobody else to choose has joined the app yet. Invite a relative first.'),
                key: const Key('family-members-none'),
                style: theme.bodyLarge),
            const SizedBox(height: 16),
            FilledButton(
                style: FilledButton.styleFrom(minimumSize: _buttonSize),
                onPressed: () => Navigator.pushReplacement(
                    context,
                    MaterialPageRoute<void>(
                        builder: (_) =>
                            MyFamilyScreen(api: widget.api, canInvite: true))),
                child: Text(copy(ne: 'आफन्त बोलाउनुहोस्', en: 'Invite family'),
                    textAlign: TextAlign.center)),
          ] else
            for (final member in members)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SoftCard(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('family-member-${member.id}'),
                    onTap: () => Navigator.pop(context, member),
                    child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: _Person(name: member.name)),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _EditFamily extends StatefulWidget {
  const _EditFamily({required this.api, required this.family});
  final GenealogyApiService api;
  final Family family;

  @override
  State<_EditFamily> createState() => _EditFamilyState();
}

class _EditFamilyState extends State<_EditFamily> {
  late final int _session = widget.api.pushSessionGeneration;
  final _nameNe = TextEditingController(),
      _nameEn = TextEditingController(),
      _place = TextEditingController();
  String _neBefore = '', _enBefore = '', _placeBefore = '';
  String? _problem;
  bool _saving = false, _filled = false;

  @override
  void initState() {
    super.initState();
    _session; // Read now, before anything can change it.
  }

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled) return;
    _filled = true;
    _neBefore = (widget.family.nameNepali ?? '').trim();
    _enBefore = (widget.family.nameEnglish ?? '').trim();
    _placeBefore = (widget.family.originPlace ?? '').trim();
    _nameNe.text = widget.family.nameNepali ?? '';
    _nameEn.text = widget.family.nameEnglish ?? '';
    _place.text = widget.family.originPlace ?? '';
  }

  @override
  void dispose() {
    _nameNe.dispose();
    _nameEn.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_current || _saving) return;
    final ne = _nameNe.text.trim(),
        en = _nameEn.text.trim(),
        place = _place.text.trim();
    final wrong = ne.isEmpty && en.isEmpty
        ? context.launchText(
            ne: 'कम्तीमा एउटा परिवारको नाम लेख्नुहोस्।',
            en: 'Write at least one family name.')
        : ne.runes.length > familyNameLimit ||
                en.runes.length > familyNameLimit ||
                place.runes.length > familyPlaceLimit
            ? context.launchText(
                ne: 'धेरै लामो भयो। अलि छोटो लेख्नुहोस्।',
                en: 'That is too long. Write it shorter.')
            : null;
    if (wrong != null) {
      setState(() => _problem = wrong);
      return;
    }
    final changes = <String, dynamic>{
      if (ne != _neBefore) 'nameNepali': ne,
      if (en != _enBefore) 'nameEnglish': en,
      if (place != _placeBefore) 'originPlace': place,
    };
    if (changes.isEmpty) {
      if (mounted && _current) Navigator.pop(context, widget.family);
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final after = await familyRequest(widget.api, widget.family.id,
          method: 'PATCH', data: changes);
      if (mounted && _current) Navigator.pop(context, after);
    } catch (error) {
      if (!mounted || !_current) return;
      setState(() {
        _saving = false;
        _problem = familyError(error, nepali: context.usesNepali);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    Widget field(String key, String label, TextEditingController controller) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: theme.titleMedium),
                const SizedBox(height: 6),
                TextField(
                    key: Key(key),
                    controller: controller,
                    textCapitalization: TextCapitalization.words),
              ]),
        );
    return Scaffold(
      appBar: AppBar(
          title: Text(
              copy(ne: 'नाम वा ठाउँ बदल्नुहोस्', en: 'Change name or place'))),
      body: ListView(
        padding:
            pageInsets(context, const EdgeInsets.fromLTRB(20, 8, 20, 24)),
        children: [
          field(
              'family-edit-name-ne',
              copy(
                  ne: 'परिवारको नाम (नेपालीमा)',
                  en: 'Family name in Nepali'),
              _nameNe),
          field(
              'family-edit-name-en',
              copy(
                  ne: 'परिवारको नाम (अंग्रेजीमा)',
                  en: 'Family name in English'),
              _nameEn),
          field('family-edit-place',
              copy(ne: 'घरगाउँ (ऐच्छिक)', en: 'Home place (optional)'), _place),
          if (_problem != null) ...[
            Semantics(
                liveRegion: true,
                child: Text(_problem!,
                    key: const Key('family-edit-problem'),
                    style: theme.bodyLarge?.copyWith(
                        color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 12),
          ],
          if (_saving) const BusyLine(),
          FilledButton(
              key: const Key('family-edit-save'),
              style: FilledButton.styleFrom(minimumSize: _buttonSize),
              onPressed: _saving || !_current ? null : _save,
              child: Text(copy(ne: 'राख्नुहोस्', en: 'Save'))),
        ],
      ),
    );
  }
}
