import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/launch_copy.dart';
import '../screens/chat_screen.dart';
import '../screens/person_detail_screen.dart';
import '../services/family_dates.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';
import 'look/arch_frame.dart';
import 'look/quiet_loading.dart';
import 'person_avatar.dart';

/// Who has had wishes from this phone, for the day itself only.
class SentWishes extends ChangeNotifier {
  SentWishes._(this._api) {
    _read();
  }

  static final _all = Expando<SentWishes>();
  static SentWishes of(GenealogyApiService api) =>
      _all[api] ??= SentWishes._(api);
  static const _key = 'birthday_wishes_sent_v1';

  final GenealogyApiService _api;
  Set<String> _sent = {};

  String _entry(FamilyDateItem item) =>
      '${item.nepalDateYmd}|${_api.chatAccountId}|${item.id}';

  bool has(FamilyDateItem item) => _sent.contains(_entry(item));

  Future<void> _read() async {
    try {
      final saved = await SharedPreferencesAsync().getStringList(_key);
      if (saved == null || saved.isEmpty) return;
      _sent = {..._sent, ...saved};
      notifyListeners();
    } catch (_) {
      // Without the note the button simply shows again.
    }
  }

  Future<void> add(FamilyDateItem item) async {
    // Older days are let go.
    _sent = {
      for (final entry in _sent)
        if (entry.startsWith(item.nepalDateYmd)) entry,
      _entry(item),
    };
    notifyListeners();
    try {
      await SharedPreferencesAsync().setStringList(_key, _sent.toList());
    } catch (_) {}
  }
}

/// What can be done about a birthday: send wishes on the day, afterwards a
/// quiet tick, and on any other day a look at the person.
class BirthdayAction extends StatelessWidget {
  const BirthdayAction(
      {super.key,
      required this.api,
      required this.item,
      required this.isCurrent,
      this.buttonKey,
      this.main = false,
      this.showPerson = true});

  final GenealogyApiService api;
  final FamilyDateItem item;
  final bool Function() isCurrent;
  final Key? buttonKey;

  /// The one red button of the page.
  final bool main;

  /// "See Hari" while it is not the day yet.
  final bool showPerson;

  @override
  Widget build(BuildContext context) {
    final sent = SentWishes.of(api);
    return ListenableBuilder(
      listenable: sent,
      builder: (context, _) {
        final copy = context.launchText;
        // Wishes are not offered to someone a message cannot reach.
        final today = item.daysAway <= 0 && item.canMessage;
        final done = today && sent.has(item);
        if (!today && !showPerson) return const SizedBox.shrink();
        final first = item.displayTitle(context).split(RegExp(r'\s+')).first;
        final label = Text(
            today
                ? copy(ne: 'शुभकामना दिनुहोस्', en: 'Send wishes')
                : copy(ne: '$firstलाई हेर्नुहोस्', en: 'See $first'),
            textAlign: TextAlign.center);
        void act() => today
            ? sendBirthdayWishes(
                context: context, api: api, item: item, isCurrent: isCurrent)
            : openBirthdayPerson(context, api, item);
        final still = MediaQuery.disableAnimationsOf(context);
        return AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 200),
          layoutBuilder: (current, previous) => Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [...previous, if (current != null) current]),
          child: done
              ? Semantics(
                  key: const ValueKey('wishes-sent'),
                  liveRegion: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AppIcon(AppGlyph.check,
                          size: 20, color: context.colors.accent),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(copy(ne: 'शुभकामना पठाइयो', en: 'Wishes sent'),
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(color: context.colors.accent)),
                      ),
                    ]),
                  ),
                )
              : main
                  ? FilledButton(key: buttonKey, onPressed: act, child: label)
                  : OutlinedButton(
                      key: buttonKey, onPressed: act, child: label),
        );
      },
    );
  }
}

Future<void> openBirthdayPerson(
        BuildContext context, GenealogyApiService api, FamilyDateItem item) =>
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) =>
                PersonDetailScreen(personId: item.id, apiService: api)));

/// The birthday person in the arch, three ready wishes and one Send.
Future<void> sendBirthdayWishes({
  required BuildContext context,
  required GenealogyApiService api,
  required FamilyDateItem item,
  required bool Function() isCurrent,
}) async {
  final own = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _WishesSheet(api: api, item: item, isCurrent: isCurrent),
  );
  if (own == null || !context.mounted || !isCurrent()) return;
  await openDirectChatWithPerson(
    context: context,
    api: api,
    personId: item.id,
    isCurrent: isCurrent,
    initialDraft: own,
  );
}

class _WishesSheet extends StatefulWidget {
  const _WishesSheet(
      {required this.api, required this.item, required this.isCurrent});

  final GenealogyApiService api;
  final FamilyDateItem item;
  final bool Function() isCurrent;

  @override
  State<_WishesSheet> createState() => _WishesSheetState();
}

class _WishesSheetState extends State<_WishesSheet> {
  int _chosen = 0;
  bool _busy = false, _failed = false;

  /// The same wish keeps its number, so trying again never sends it twice.
  final _messageIds = <int, String>{};

  static String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final h = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }

  Future<void> _send(String wish) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final api = widget.api;
    bool current() => mounted && widget.isCurrent();
    try {
      final id = await directConversationId(
          api: api, personId: widget.item.id, isCurrent: current);
      if (id == null || !current()) return;
      await api.requestJson(
        '/chat/conversations/$id/messages',
        method: 'POST',
        data: {
          'content': wish,
          'clientMessageId': _messageIds[_chosen] ??= _newId(),
        },
        boundAccountId: api.chatAccountId,
      );
      if (!mounted || !current()) return;
      HapticFeedback.lightImpact();
      SentWishes.of(api).add(widget.item);
      Navigator.pop(context);
    } catch (error) {
      if (!mounted || !current()) return;
      if (isMessageRefusal(error)) {
        setState(() => _busy = false);
        await showCannotMessageDialog(
            context: context,
            api: api,
            personId: widget.item.id,
            isCurrent: current);
      } else {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final item = widget.item;
    final name = item.displayTitle(context);
    final wishes = [
      copy(ne: 'जन्मदिनको धेरै धेरै शुभकामना!', en: 'Happy birthday!'),
      copy(
          ne: 'जन्मदिनको शुभकामना! सधैँ स्वस्थ र खुसी रहनुहोस्।',
          en: 'Happy birthday! Wishing you good health and joy.'),
      copy(
          ne: 'जन्मदिनको शुभकामना! चाँडै भेटौँ है।',
          en: 'Happy birthday! Hope to see you soon.'),
    ];
    return SingleChildScrollView(
      key: const Key('wishes-sheet'),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: ArchFrame(
              width: 112,
              height: 140,
              child: PersonAvatar(
                  api: widget.api,
                  personId: item.id,
                  photoVersion: item.photoVersion,
                  name: name,
                  size: 112,
                  arch: true),
            ),
          ),
          const SizedBox(height: 16),
          Text(name,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium),
          Text(copy(ne: 'आज जन्मदिन', en: 'Birthday today'),
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          const SizedBox(height: 24),
          for (final (index, wish) in wishes.indexed) ...[
            _wish(context, index, wish),
            const SizedBox(height: 8),
          ],
          if (_failed)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                    copy(
                        ne: 'शुभकामना गएन। फेरि प्रयास गर्नुहोस्।',
                        en: 'Your wishes were not sent. Please try again.'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: context.colors.accent)),
              ),
            ),
          if (_busy) const BusyLine(),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('wishes-send'),
              onPressed: _busy ? null : () => _send(wishes[_chosen]),
              child: Text(copy(ne: 'पठाउनुहोस्', en: 'Send'))),
          TextButton(
              key: const Key('wishes-own'),
              onPressed:
                  _busy ? null : () => Navigator.pop(context, wishes[_chosen]),
              child: Text(copy(
                  ne: 'आफ्नै शब्दमा लेख्नुहोस्', en: 'Write my own words'))),
        ],
      ),
    );
  }

  Widget _wish(BuildContext context, int index, String wish) {
    final chosen = index == _chosen;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: chosen,
      child: Material(
        color: chosen ? context.colors.softPeach : context.colors.field,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('wish-$index'),
          onTap: _busy ? null : () => setState(() => _chosen = index),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(
                  child: Text(wish,
                      style: Theme.of(context).textTheme.bodyLarge)),
              const SizedBox(width: 8),
              SizedBox(
                  width: 20,
                  child: chosen
                      ? AppIcon(AppGlyph.check,
                          size: 20, color: context.colors.accent)
                      : null),
            ]),
          ),
        ),
      ),
    );
  }
}
