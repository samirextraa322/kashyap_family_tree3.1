import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../screens/qr_show_screen.dart';
import '../screens/access_invite_screen.dart' show inviteShareChannel;
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/qr_join.dart';
import '../services/relative_invitations.dart';
import '../theme/app_theme.dart';
import 'app_dialog.dart';
import 'heritage.dart';
import 'look/app_icon.dart';

/// Writes and sends the invitation for one relative. True once a link was made.
Future<bool> showInviteRelative(
  BuildContext context, {
  required GenealogyApiService api,
  required String personId,
  required String name,
}) async {
  var made = false;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _InviteSheet(
        api: api, personId: personId, name: name, onMade: () => made = true),
  );
  return made;
}

class _InviteSheet extends StatefulWidget {
  const _InviteSheet(
      {required this.api,
      required this.personId,
      required this.name,
      required this.onMade});

  final GenealogyApiService api;
  final String personId, name;
  final VoidCallback onMade;

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  final _message = TextEditingController();
  late final int _session;
  bool _filled = false;
  bool _busy = false;
  String? _error;
  String? _done;

  /// Made on the first Share or Copy, so looking at the sheet makes nothing.
  String? _link;

  /// With QR codes on, the sheet first asks which way; without, it is the
  /// link alone, as before.
  bool _qr = false, _linkChosen = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _askQr();
  }

  Future<void> _askQr() async {
    try {
      final qr = await widget.api.qrJoinShowable();
      if (qr && _current) setState(() => _qr = true);
    } catch (_) {
      // The link still works.
    }
  }

  Future<void> _showQr() async {
    final joined = await Navigator.of(context, rootNavigator: true)
        .push<bool>(MaterialPageRoute<bool>(
            builder: (_) => QrShowScreen(
                api: widget.api,
                personId: widget.personId,
                name: widget.name)));
    if (joined == null || !_current) return;
    // Back from "Done" or "undo": the page behind reads the person again.
    widget.onMade();
    if (joined && mounted) Navigator.pop(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled) return;
    _filled = true;
    _message.text = context.launchText(
        ne: 'नमस्ते! हाम्रो परिवारको एपमा तपाईंलाई निम्तो छ। जोडिन यो लिङ्क खोल्नुहोस्।',
        en: 'Namaste! You are invited to our family app. Open this link to join.');
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  String _failure(Object error) {
    final copy = context.launchText;
    final name = widget.name;
    final code = error is ApiRequestException ? error.errorCode : null;
    return switch (code) {
      'RELATIVE_INVITE_ALREADY_JOINED' => copy(
          ne: '$name पहिल्यै जोडिइसक्नुभयो।', en: '$name has already joined.'),
      'QR_TRIAL' => trialWords(context),
      'RELATIVE_INVITE_LIMIT' => copy(
          ne: 'तपाईंका धेरै निम्ता खुला छन्। पहिले एउटा रद्द गर्नुहोस्।',
          en: 'You have too many open invitations. Cancel one first.'),
      'RELATIVE_INVITE_DAILY_LIMIT' => copy(
          ne: 'आज धेरै निम्ता पठाइसक्नुभयो। भोलि फेरि प्रयास गर्नुहोस्।',
          en: 'You have sent many invitations today. Try again tomorrow.'),
      'RELATIVE_INVITE_NOT_ALLOWED' || 'RELATIVE_INVITE_NOT_POSSIBLE' => copy(
          ne: 'यहाँबाट $nameलाई निम्तो दिन मिल्दैन। परिवारको व्यवस्थापकलाई भन्नुहोस्।',
          en: '$name cannot be invited from here. Ask your family admin.'),
      _ => failureStatus(error) == 429
          ? copy(
              ne: 'धेरै पटक प्रयास भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
              en: 'Too many tries. Wait a while and try again.')
          : copy(
              ne: 'निम्तो बनाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not make the invitation. Try again.'),
    };
  }

  /// The link is always the last line, whatever the member wrote.
  Future<void> _send({required bool share}) async {
    if (_busy || !_current) return;
    final copy = context.launchText;
    final chooser = copy(ne: 'निम्तो पठाउनुहोस्', en: 'Send invitation');
    final copied = copy(
        ne: 'कपी भयो। अब सन्देशमा टाँसेर पठाउनुहोस्।',
        en: 'Copied. Paste it in a message.');
    final notShared = copy(
        ne: 'पठाउने एप खोल्न सकिएन। कपी गरेर पठाउनुहोस्।',
        en: 'Could not open sharing. Use Copy instead.');
    setState(() {
      _busy = true;
      _error = null;
      _done = null;
    });
    try {
      if (_link == null) {
        _link = await widget.api.inviteRelative(widget.personId);
        widget.onMade();
      }
      if (!_current) return;
      final text = '${_message.text.trim()}\n$_link'.trim();
      if (share) {
        try {
          await inviteShareChannel.invokeMethod<Object?>(
              'shareText', {'text': text, 'chooserTitle': chooser});
        } catch (_) {
          if (_current) setState(() => _error = notShared);
        }
      } else {
        await Clipboard.setData(ClipboardData(text: text));
        if (_current) setState(() => _done = copied);
      }
    } catch (error) {
      if (mounted && _current) setState(() => _error = _failure(error));
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Widget _choice(
          {required String key,
          required AppGlyph glyph,
          required String title,
          String? badge,
          required String body,
          required VoidCallback onTap}) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
              color: context.colors.stone,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                  key: Key(key),
                  onTap: onTap,
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(children: [
                        AppIcon(glyph, size: 30, color: context.colors.accent),
                        const SizedBox(width: 14),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(title,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              if (badge != null)
                                Container(
                                    margin:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 2),
                                    decoration: BoxDecoration(
                                        color: context.colors.softPeach,
                                        borderRadius:
                                            BorderRadius.circular(999)),
                                    child: Text(badge,
                                        style: TextStyle(
                                            color: context.colors.accent,
                                            fontWeight: FontWeight.w600))),
                              Text(body,
                                  style:
                                      Theme.of(context).textTheme.bodyMedium),
                            ])),
                        const AppIcon(AppGlyph.next),
                      ])))));

  List<Widget> _ways(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final name = widget.name;
    return [
      Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: context.colors.stone,
              borderRadius: BorderRadius.circular(24)),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  HeritageAvatar(name: name, size: 56),
                  const SizedBox(width: 14),
                  Expanded(child: Text(name, style: theme.titleLarge)),
                ]),
                const SizedBox(height: 10),
                Text(
                    copy(
                        ne: '$name वृक्षमा आफ्नै ठाउँमा जोडिनुहुनेछ।',
                        en: '$name will join in their own place on the tree.'),
                    style: theme.bodyMedium),
              ])),
      const SizedBox(height: 16),
      Text(copy(ne: 'निम्तो दिने तरिका छान्नुहोस्', en: 'Choose how to invite'),
          style: theme.titleMedium),
      const SizedBox(height: 10),
      _choice(
          key: 'invite-qr',
          glyph: AppGlyph.qr,
          title: copy(ne: 'QR कोड देखाउनुहोस्', en: 'Show a QR code'),
          badge: copy(ne: 'सँगै बसेको बेला', en: 'Sitting together'),
          body: copy(
              ne: 'इमेल वा पासवर्ड चाहिँदैन। $nameले तपाईंको फोनको कोड स्क्यान गर्नुहुन्छ।',
              en: 'No email or password needed. $name scans your phone to join.'),
          onTap: _showQr),
      _choice(
          key: 'invite-link-only',
          glyph: AppGlyph.link,
          title: copy(ne: 'लिङ्क मात्र पठाउनुहोस्', en: 'Share a link only'),
          body: copy(
              ne: 'कुनै पनि च्याट एपमा पठाउनुहोस्। $nameले खोलेपछि तपाईंले पक्का गर्नुहुन्छ।',
              en: 'Send it in any chat app. You confirm after $name opens it.'),
          onTap: () => setState(() => _linkChosen = true)),
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const AppIcon(AppGlyph.shield, size: 20),
            const SizedBox(width: 10),
            Expanded(
                child: Text(
                    copy(
                        ne: 'QR कोड एक पटक, ५ मिनेटसम्म चल्छ। को जोडियो देखिन्छ र १० मिनेटसम्म हटाउन मिल्छ।',
                        en: 'A QR code works once, for 5 minutes. You will see who joined and can undo it for 10 minutes.'),
                    style: theme.bodyMedium)),
          ])),
      const SizedBox(height: 12),
      OutlinedButton(
          key: const Key('invite-later'),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => Navigator.pop(context),
          child: Text(copy(ne: 'पछि गर्छु', en: 'Maybe later'))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final name = widget.name;
    if (_qr && !_linkChosen && _current) {
      return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _ways(context))));
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(copy(ne: '$nameलाई निम्तो', en: 'Invite $name'),
                  style: theme.titleLarge),
              const SizedBox(height: 16),
              TextField(
                key: const Key('invite-message'),
                controller: _message,
                minLines: 3,
                maxLines: 8,
                maxLength: 600,
                buildCounter: (_,
                        {required currentLength,
                        required isFocused,
                        maxLength}) =>
                    null,
                decoration: InputDecoration(
                    labelText: copy(ne: 'सन्देश', en: 'Message'),
                    helperText: copy(
                        ne: 'लिङ्क अन्त्यमा आफैं थपिन्छ।',
                        en: 'The link is added at the end.'),
                    helperMaxLines: 3),
              ),
              if (_error != null || _done != null)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error ?? _done!,
                            style: _error == null
                                ? null
                                : TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)))),
              const SizedBox(height: 16),
              FilledButton.icon(
                  key: const Key('invite-share'),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy ? null : () => _send(share: true),
                  icon: const AppIcon(AppGlyph.share),
                  label: Text(copy(ne: 'पठाउनुहोस्', en: 'Share'))),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  key: const Key('invite-copy'),
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52)),
                  onPressed: _busy ? null : () => _send(share: false),
                  icon: const AppIcon(AppGlyph.copy),
                  label: Text(copy(ne: 'कपी गर्नुहोस्', en: 'Copy'))),
              const SizedBox(height: 14),
              Text(
                  copy(
                      ne: '$nameले लिङ्क खोलेपछि, उहाँ नै हो कि होइन भनेर हामी तपाईंलाई सोध्छौं।',
                      en: 'When $name opens the link, we ask you if it is really them.'),
                  style: theme.bodyMedium),
            ]),
      ),
    );
  }
}

/// On the page of a relative who has not joined: invite, or how the
/// invitation stands. [otherwise] shows when the member may not invite them.
class InviteRelativeBox extends StatefulWidget {
  const InviteRelativeBox(
      {super.key,
      required this.api,
      required this.personId,
      required this.name,
      required this.otherwise});

  final GenealogyApiService api;
  final String personId, name;
  final Widget otherwise;

  @override
  State<InviteRelativeBox> createState() => _InviteRelativeBoxState();
}

class _InviteRelativeBoxState extends State<InviteRelativeBox> {
  late final int _session;
  RelativeInvitations? _all;
  bool _busy = false;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _load();
  }

  Future<void> _load() async {
    RelativeInvitations all;
    try {
      all = await widget.api.relativeInvitations();
    } catch (_) {
      all = _all ?? RelativeInvitations.none;
    }
    if (_current) setState(() => _all = all);
  }

  Future<void> _invite() async {
    final made = await showInviteRelative(context,
        api: widget.api, personId: widget.personId, name: widget.name);
    if (made && _current) await _load();
  }

  Future<void> _cancel(String id) async {
    final copy = context.launchText;
    final sure = await showDialog<bool>(
        context: context,
        builder: (dialog) => AppDialog(
                scrollable: true,
                title: Text(copy(ne: 'निम्तो रद्द गर्ने?', en: 'Cancel the invitation?')),
                content: Text(copy(
                    ne: 'पठाएको लिङ्क चल्न छाड्छ।',
                    en: 'The link you sent will stop working.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(copy(ne: 'पछाडि', en: 'Back'))),
                  FilledButton(
                      key: const Key('invite-cancel-yes'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel invitation'))),
                ]));
    if (sure != true || !_current) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.cancelRelativeInvitation(id);
    } catch (_) {
      if (_current) {
        setState(() => _error = copy(
            ne: 'रद्द गर्न सकिएन। फेरि प्रयास गर्नुहोस्।',
            en: 'Could not cancel. Try again.'));
      }
    }
    if (_current) setState(() => _busy = false);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    if (all == null) return const SizedBox.shrink();
    final relative = all.of(widget.personId);
    if (relative == null) return widget.otherwise;
    final copy = context.launchText;
    final name = widget.name;
    final id = relative.invitationId;
    if (id == null) {
      return FilledButton.icon(
          key: const Key('person-invite-app'),
          onPressed: _invite,
          icon: const AppIcon(AppGlyph.addPerson),
          label: Text(
              copy(ne: '$nameलाई एपमा बोलाउनुहोस्', en: 'Invite $name to the app')));
    }
    final when = friendlyRelative(relative.invitedAt?.toIso8601String(),
        nepali: context.usesNepali);
    final reply =
        all.replies.where((reply) => reply.id == id).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (reply != null) ...[
        JoinReplyCard(api: widget.api, reply: reply, onAnswered: _load),
        const SizedBox(height: 8),
      ],
      Container(
        key: const Key('person-invited'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        decoration: BoxDecoration(
            color: context.colors.stone,
            borderRadius: BorderRadius.circular(20)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(copy(ne: 'निम्तो पठाइयो: $when', en: 'Invited $when'),
              style: Theme.of(context).textTheme.titleMedium),
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Wrap(spacing: 8, children: [
            TextButton(style: context.redWords, 
                key: const Key('invite-again'),
                onPressed: _busy ? null : _invite,
                child: Text(copy(ne: 'फेरि पठाउनुहोस्', en: 'Send again'))),
            TextButton(
                key: const Key('invite-cancel'),
                onPressed: _busy ? null : () => _cancel(id),
                child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
          ]),
        ]),
      ),
    ]);
  }
}

/// Close living relatives who have not joined, each to be invited by name. The
/// server decides who is listed; draws nothing when nobody is.
class InviteList extends StatefulWidget {
  const InviteList({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<InviteList> createState() => _InviteListState();
}

class _InviteListState extends State<InviteList> {
  late final int _session;
  List<InvitableRelative> _relatives = const [];
  bool _loading = true, _failed = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final all = await widget.api.relativeInvitations();
      if (_current) {
        setState(() {
          _relatives = all.relatives;
          _loading = false;
        });
      }
    } catch (_) {
      if (_current) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    if (_loading) {
      return Semantics(
          label: context.launchText(ne: 'लोड हुँदैछ…', en: 'Loading…'),
          child: Container(
              key: const Key('invite-relatives-loading'),
              height: 100,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                  color: context.colors.stone,
                  borderRadius: BorderRadius.circular(20))));
    }
    if (_failed) {
      return TextButton(style: context.redWords, 
          key: const Key('invite-relatives-retry'),
          onPressed: _load,
          child: Text(context.launchText(
              ne: 'आफन्त देखाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
              en: 'Could not show relatives. Try again.')));
    }
    if (_relatives.isEmpty) return const SizedBox.shrink();
    final copy = context.launchText;
    return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              copy(
                  ne: 'अझै नजोडिएका नजिकका आफन्त',
                  en: 'Close family not joined yet'),
              style: Theme.of(context).textTheme.titleLarge),
          for (final relative in _relatives)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                // Side by side; the button moves below when words are large.
                child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(relative.name(context.usesNepali),
                          style: Theme.of(context).textTheme.titleMedium),
                      OutlinedButton(
                          key: Key('invite-list-${relative.personId}'),
                          onPressed: () async {
                            final made = await showInviteRelative(context,
                                api: widget.api,
                                personId: relative.personId,
                                name: relative.name(context.usesNepali));
                            if (made && _current) await _load();
                          },
                          child: Text(relative.invitationId == null
                              ? copy(ne: 'बोलाउनुहोस्', en: 'Invite')
                              : copy(ne: 'फेरि पठाउनुहोस्', en: 'Send again'))),
                    ])),
        ]));
  }
}

/// "Someone opened the invitation for Sita." Only a yes lets them in.
class JoinReplyCard extends StatefulWidget {
  const JoinReplyCard(
      {super.key,
      required this.api,
      required this.reply,
      required this.onAnswered});

  final GenealogyApiService api;
  final JoinReply reply;
  final VoidCallback onAnswered;

  @override
  State<JoinReplyCard> createState() => _JoinReplyCardState();
}

class _JoinReplyCardState extends State<JoinReplyCard> {
  bool _busy = false;
  String? _error;

  Future<void> _answer(bool isThem) async {
    if (_busy) return;
    final copy = context.launchText;
    final session = widget.api.pushSessionGeneration;
    bool current() => mounted && widget.api.pushSessionGeneration == session;
    final name = widget.reply.name(context.usesNepali);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.answerJoinReply(widget.reply.id, isThem: isThem);
      if (!mounted || !current()) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(isThem
              ? copy(
                  ne: '$name परिवारमा जोडिनुभयो।',
                  en: '$name joined the family.')
              : copy(
                  ne: 'ठीक छ, कोही जोडिएन। यो लिङ्क अब चल्दैन।',
                  en: 'OK, nobody joined. That link no longer works.'))));
      widget.onAnswered();
    } catch (error) {
      if (!current()) return;
      final gone = const {404, 409}.contains(failureStatus(error));
      setState(() => _error = gone
          ? copy(
              ne: 'यो निम्तो सकिसकेको छ। कोही जोडिएन।',
              en: 'This invitation is finished. Nobody joined with it.')
          : copy(
              ne: 'तपाईंको जवाफ पुगेन। फेरि प्रयास गर्नुहोस्।',
              en: 'Your answer did not go through. Try again.'));
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final reply = widget.reply;
    final name = reply.name(context.usesNepali);
    // The masked address keeps a line of its own, so it is never cut in two.
    final who =
        [reply.accountName, reply.contact].whereType<String>().join('\n');
    return Card(
      key: ValueKey('join-reply-${reply.id}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              copy(
                  ne: 'कसैले $nameको निम्तो खोलेको छ',
                  en: 'Someone opened the invitation for $name'),
              style: theme.titleMedium),
          if (who.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(copy(ne: 'साइन इन गर्ने: $who', en: 'Signed in as $who'),
                style: theme.bodyMedium),
          ],
          const SizedBox(height: 10),
          Text(copy(ne: 'के उहाँ $name नै हुनुहुन्छ?', en: 'Is this $name?'),
              style: theme.titleMedium),
          Text(
              copy(
                  ne: 'पक्का छैन भने पहिले फोन गरेर सोध्नुहोस्।',
                  en: 'If you are not sure, call and ask first.'),
              style: theme.bodySmall),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                    liveRegion: true,
                    child: Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: FilledButton(
                    key: Key('join-reply-yes-${reply.id}'),
                    onPressed: _busy ? null : () => _answer(true),
                    child: Text(copy(ne: 'हो', en: 'Yes')))),
            const SizedBox(width: 12),
            Expanded(
                child: OutlinedButton(
                    key: Key('join-reply-no-${reply.id}'),
                    style: context.refusal,
                    onPressed: _busy ? null : () => _answer(false),
                    child: Text(copy(ne: 'होइन', en: 'No')))),
          ]),
        ]),
      ),
    );
  }
}

/// The answers waiting for this member, wherever a notice leads. Draws nothing
/// when there are none.
class JoinReplies extends StatefulWidget {
  const JoinReplies({super.key, required this.api});
  final GenealogyApiService api;

  @override
  State<JoinReplies> createState() => _JoinRepliesState();
}

class _JoinRepliesState extends State<JoinReplies> {
  late final int _session;
  List<JoinReply> _replies = const [];

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await widget.api.relativeInvitations();
      if (_current) setState(() => _replies = all.replies);
    } catch (_) {
      // The rest of the page still works.
    }
  }

  @override
  Widget build(BuildContext context) => !_current
      ? const SizedBox.shrink()
      : Column(children: [
          for (final reply in _replies)
            Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: JoinReplyCard(
                    api: widget.api, reply: reply, onAnswered: _load)),
        ]);
}
