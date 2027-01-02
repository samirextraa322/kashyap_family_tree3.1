import 'dart:async';

import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_joins.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../connect/connect_shared.dart' show connectDateText;
import '../new_family/family_page_parts.dart';

/// The family a join page acts for: the named one, else the one now open.
Future<Family> joinFamily(GenealogyApiService api, String? familyId) async {
  final mine = await loadMyFamilies(api);
  final found = familyId == null
      ? mine.active
      : mine.families.where((f) => f.id == familyId).firstOrNull;
  if (found == null) {
    throw const ApiRequestException(404, 'No family',
        errorCode: 'FAMILY_NOT_FOUND');
  }
  return found;
}

/// Requests made for the family [id] named on a page, whichever family is open.
/// Null where the account has no family places to choose between.
FamilyOperation? joinScope(GenealogyApiService api, String id) =>
    api.familyPlaces.contains(id) && !api.familyPlaces.ended(id)
        ? api.captureFamilyFor(id)
        : null;

bool mayJoinFamilies(Family family) =>
    family.role == 'OWNER' || family.role == 'ADMIN';

/// A gold hairline, as between the parts of a page.
class GoldLine extends StatelessWidget {
  const GoldLine({super.key});

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Divider(
          height: 1, thickness: 1, color: AppTheme.gold.withValues(alpha: .45)));
}

/// A plain page that reads itself from the server and again after each step.
/// Nothing is shown as done until the server's own answer says so.
class JoinPage<T> extends StatefulWidget {
  const JoinPage(
      {super.key,
      required this.api,
      required this.title,
      required this.load,
      required this.builder});

  final GenealogyApiService api;
  final String title;
  final Future<T> Function() load;
  final List<Widget> Function(BuildContext context, T data, JoinPageState<T> page) builder;

  @override
  State<JoinPage<T>> createState() => JoinPageState<T>();
}

class JoinPageState<T> extends State<JoinPage<T>> with WidgetsBindingObserver {
  late final int _session;
  final _scroll = ScrollController();
  T? _data;
  bool _loaded = false;
  bool busy = false;
  String? _problem;
  int _serial = 0;

  /// The last read did not get through: what is shown may have changed since.
  bool _stale = false;
  bool _reading = false;

  bool get current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    reload();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted && !current) setState(() => _data = null);
  }

  /// Back in front: the page on top reads itself once more.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || busy || _reading) return;
    if (ModalRoute.of(context)?.isCurrent ?? true) reload();
  }

  /// Only a lost connection keeps what was read before. A refusal takes the
  /// other family and its buttons off the page; [forget] after a refused step
  /// does so whatever stops the next read.
  Future<void> reload({bool keepProblem = false, bool forget = false}) async {
    if (!current) return;
    final serial = ++_serial;
    _reading = true;
    if (!keepProblem) setState(() => _problem = null);
    try {
      final data = await widget.load();
      if (!current || serial != _serial) return;
      setState(() {
        _data = data;
        _loaded = true;
        _stale = false;
      });
    } catch (error) {
      if (!mounted || !current || serial != _serial) return;
      setState(() {
        if (forget || !isConnectionProblem(error)) _data = null;
        _stale = _data != null;
        _problem ??= joinError(error, nepali: context.usesNepali);
        _loaded = true;
      });
    } finally {
      if (serial == _serial) _reading = false;
    }
  }

  /// One step. A refusal is said at the top and the page is read again.
  Future<bool> run(Future<void> Function() work) async {
    if (busy || !current) return false;
    setState(() {
      busy = true;
      _problem = null;
    });
    var done = false, refused = false;
    try {
      await work();
      done = true;
    } catch (error) {
      if (!mounted || !current) return false;
      refused = const {401, 403, 404, 409}.contains(failureStatus(error));
      setState(() => _problem = joinError(error, nepali: context.usesNepali));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    await reload(keepProblem: !done, forget: refused);
    if (mounted) setState(() => busy = false);
    return done;
  }

  Future<void> open(Widget screen) async {
    await Navigator.push<void>(
        context, MaterialPageRoute<void>(builder: (_) => screen));
    await reload();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final data = _data;
    return Scaffold(
      appBar: AppBar(title: BarTitle(widget.title)),
      body: !current
          ? Center(
              child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                  copy(ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.'),
                  textAlign: TextAlign.center),
            ))
          : !_loaded
              ? const Padding(padding: EdgeInsets.all(20), child: LoadingFaces())
              : RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: balancedPageInsets(
                        context, const EdgeInsets.fromLTRB(20, 12, 20, 32)),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (busy) const BusyLine(),
                                if (_problem != null) ...[
                                  FamilyErrorCard(
                                    key: const Key('join-problem'),
                                    message: _problem!,
                                    busy: busy,
                                    retryKey: const Key('join-retry'),
                                    onRetry: reload,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                if (_stale && data != null) ...[
                                  JoinNote(
                                      copy(
                                          ne: 'यो पहिले पढिएको हो। अहिले नयाँ नहुन सक्छ।',
                                          en: 'This was read earlier. It may not be up to date.'),
                                      key: const Key('join-stale')),
                                  const SizedBox(height: 16),
                                ],
                                if (data != null)
                                  ...widget.builder(context, data, this),
                              ]),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

/// Words in the page's ordinary size.
class JoinText extends StatelessWidget {
  const JoinText(this.text, {super.key, this.muted = false, this.center = false});
  final String text;
  final bool muted, center;

  @override
  Widget build(BuildContext context) => Text(text,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: Theme.of(context)
          .textTheme
          .bodyLarge
          ?.copyWith(color: muted ? context.colors.muted : null));
}

class JoinHeading extends StatelessWidget {
  const JoinHeading(this.text, {super.key, this.center = false});
  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) => Semantics(
      header: true,
      child: Text(text,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: Theme.of(context).textTheme.titleLarge));
}

/// A soft card of words with a small own icon; no edge around it.
class JoinNote extends StatelessWidget {
  const JoinNote(this.text, {super.key, this.glyph = AppGlyph.info, this.warm = false});
  final String text;
  final AppGlyph glyph;
  final bool warm;

  @override
  Widget build(BuildContext context) {
    final large = usesLargeFamilyText(context);
    return SoftCard(
      margin: EdgeInsets.zero,
      color: warm ? context.colors.softPeach : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!large) ...[
            Padding(
                padding: const EdgeInsets.only(top: 3),
                child: AppIcon(glyph, size: 20, color: context.colors.muted)),
            const SizedBox(width: 12),
          ],
          Expanded(
              child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      ),
    );
  }
}

/// A person or family in a circle with the name under it.
class JoinFace extends StatelessWidget {
  const JoinFace(this.name, {super.key, this.line, this.size = 72, this.photo});
  final String name;
  final String? line;
  final double size;
  final Widget? photo;

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        photo ?? HeritageAvatar(name: name, size: size, decorative: true),
        const SizedBox(height: 8),
        Text(name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium),
        if (line != null)
          Text(line!,
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: context.colors.muted)),
      ]);
}

/// For a family the server has not named yet: a drawing, not made-up initials.
class UnnamedFamily extends StatelessWidget {
  const UnnamedFamily({super.key, this.size = 72});
  final double size;

  @override
  Widget build(BuildContext context) => CircleAvatar(
      radius: size / 2,
      backgroundColor: context.colors.stone,
      child: AppIcon(AppGlyph.family, size: size / 2, color: context.colors.text));
}

/// The date of an instant the server sent, in the reader's calendar.
String joinDate(BuildContext context, String? iso) =>
    connectDateText(context, iso) ??
    context.launchText(ne: 'मिति थाहा भएन', en: 'date not known');

/// A question before a step that cannot simply be taken back.
Future<bool> askJoin(BuildContext context,
    {required String title, required String body, required String yes}) async {
  final said = await showDialog<bool>(
    context: context,
    builder: (dialog) => AppDialog(
      scrollable: true,
      title: Text(title),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(body),
            const SizedBox(height: 20),
            FilledButton(
                key: const Key('join-ask-yes'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(yes, textAlign: TextAlign.center)),
            const SizedBox(height: 8),
            TextButton(
                key: const Key('join-ask-no'),
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(
                    dialog.launchText(ne: 'अहिले होइन', en: 'Not now'),
                    textAlign: TextAlign.center)),
          ]),
    ),
  );
  return said == true;
}
