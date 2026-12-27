import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../widgets/notification_invite.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/relative_invitations.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';

class PersonInvitationScreen extends StatefulWidget {
  const PersonInvitationScreen({super.key, required this.api, this.onLinked});
  final GenealogyApiService api;
  final VoidCallback? onLinked;
  @override
  State<PersonInvitationScreen> createState() => _PersonInvitationScreenState();
}

class _PersonInvitationScreenState extends State<PersonInvitationScreen> {
  final _token = TextEditingController();
  late final int _session;
  bool _busy = false;
  bool _linked = false;
  String? _error;
  static final _format = RegExp(r'^[A-Za-z0-9_-]{43}$');
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  bool _none = false;
  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    widget.api.adminCodeWaiting().then((waiting) {
      if (_current && !waiting) setState(() => _none = true);
    });
  }

  void _changed() {
    if (mounted && !_current) {
      _token.clear();
      setState(() {
        _linked = false;
        _error = null;
      });
    }
  }

  String _completeCodeMessage() => context.launchText(
      ne: 'व्यवस्थापकले पठाएको पूरा कोड राख्नुहोस्।',
      en: 'Enter the complete code from your family admin.');

  Future<void> _paste() async {
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      if (!_current || _busy) return;
      final code = clipboard?.text?.trim() ?? '';
      if (!_format.hasMatch(code)) {
        setState(() => _error = _completeCodeMessage());
        return;
      }
      _token.text = code;
      setState(() => _error = null);
    } catch (_) {
      if (_current) {
        setState(() => _error = context.launchText(
            ne: 'कोड टाँस्न सकिएन। कोड लेख्नुहोस् वा फेरि प्रयास गर्नुहोस्।',
            en: 'Could not paste the code. Enter it manually or try again.'));
      }
    }
  }

  Future<void> _redeem() async {
    if (!_current || _busy) {
      return;
    }
    if (!_format.hasMatch(_token.text.trim())) {
      setState(() => _error = _completeCodeMessage());
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.requestJson('/person-invitations/redeem',
          method: 'POST', data: {'token': _token.text.trim()});
      if (!_current) {
        return;
      }
      if (result is! Map ||
          result['status'] != 'LINKED' ||
          result['personId'] is! String ||
          (result['personId'] as String).isEmpty) {
        throw const FormatException('Family link was not confirmed');
      }
      _token.clear();
      markNotificationWorthyAct(widget.api);
      setState(() => _linked = true);
      widget.onLinked?.call();
    } catch (error) {
      if (_current) {
        final status = error is ApiRequestException ? error.statusCode : null;
        setState(() => _error = status != null &&
                status >= 400 &&
                status < 500 &&
                status != 429
            ? context.launchText(
                ne:
                    'यो कोड स्वीकार भएन। निमन्त्रणा पाएको खाताबाट साइन इन गर्नुहोस् वा व्यवस्थापकसँग नयाँ कोड माग्नुहोस्।',
                en:
                    'This code could not be accepted. Check the invited account or ask your family admin for a new code.')
            : context.launchText(
                ne: 'अहिले निमन्त्रणा पुष्टि गर्न सकिएन। केही समयपछि फेरि प्रयास गर्नुहोस्।',
                en: 'We couldn’t confirm the invitation. Wait a moment and try again.'));
      }
    } finally {
      if (_current) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    _token.clear();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(
          body: Center(
              child: Text(context.launchText(
                  ne: 'तपाईंको साइन इन बदलियो', en: 'Your sign-in changed'))));
    }
    final copy = context.launchText;
    return Scaffold(
        appBar: AppBar(
            leading: Navigator.maybeOf(context)?.canPop() == true
                ? IconButton(
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    onPressed: () => Navigator.maybeOf(context)?.pop(),
                    icon: const AppIcon(AppGlyph.back, size: 24),
                  )
                : null,
            title:
                Text(copy(ne: 'परिवारको निमन्त्रणा', en: 'Family invitation'))),
        body: SafeArea(
            child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                    children: [
              if (_linked) ...[
                Semantics(
                    liveRegion: true,
                    child: HeritageHeading(
                      copy(
                          ne: 'परिवारसँग जोडिनुभयो',
                          en: 'Connected to the family tree'),
                      icon: Icons.verified_outlined,
                      subtitle: copy(
                          ne: 'तपाईंको खाता वंशवृक्षमा रहेको तपाईंको नामसँग जोडिएको छ।',
                          en: 'Your account is connected to your name in the family tree.'),
                    )),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(copy(
                        ne: 'मेरो प्रोफाइल हेर्नुहोस्',
                        en: 'View my profile'))),
              ] else if (_none) ...[
                Text(
                    copy(
                        ne: 'तपाईंका लागि अहिले व्यवस्थापकको कुनै कोड पर्खाइमा छैन।',
                        en: 'No admin’s code is waiting for you.'),
                    key: const Key('person-invitation-none'),
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(copy(
                    ne: 'आफन्तले पठाएको लिङ्क वा पारिवारिक कोड यहाँ चल्दैन। लिङ्क सिधै थिच्नुहोस्, पारिवारिक कोड “तपाईंको परिवार” मा लेख्नुहोस्।',
                    en: 'A relative’s link or family code does not go here. Tap the link itself; type a family code on “Your family”.')),
              ] else ...[
                HeritageHeading(
                  copy(
                      ne: 'आफ्नो वंशवृक्षसँग जोडिनुहोस्',
                      en: 'Connect to your family tree'),
                  icon: Icons.link,
                  subtitle: copy(
                      ne: 'परिवारका व्यवस्थापकले यही खाताका लागि दिएको कोड राख्नुहोस्।',
                      en: 'Use the code the family admin sent you for this account.'),
                ),
                Text(copy(
                    ne: 'यो कोडले तपाईंको खाता वंशवृक्षमा पहिल्यै रहेको नामसँग जोड्छ।',
                    en: 'This code connects your account to your name in the family tree.')),
                const SizedBox(height: 16),
                TextField(
                    key: const Key('person-invitation-token'),
                    controller: _token,
                    enabled: !_busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _redeem(),
                    maxLength: 43,
                    maxLengthEnforcement: MaxLengthEnforcement.none,
                    buildCounter: (_,
                            {required currentLength,
                            required isFocused,
                            maxLength}) =>
                        null,
                    decoration: InputDecoration(
                        labelText:
                            copy(ne: 'व्यवस्थापकको कोड', en: 'Admin’s code'))),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                      onPressed: _busy ? null : _paste,
                      icon: const Icon(Icons.content_paste),
                      label:
                          Text(copy(ne: 'कोड टाँस्नुहोस्', en: 'Paste code'))),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error))),
                  ),
                FilledButton(
                    key: const Key('person-invitation-redeem'),
                    onPressed: _busy ? null : _redeem,
                    child: Text(_busy
                        ? copy(ne: 'जाँच हुँदैछ…', en: 'Checking…')
                        : copy(
                            ne: 'निमन्त्रणा स्वीकार गर्नुहोस्',
                            en: 'Accept invitation'))),
                TextButton(
                  onPressed: _busy ? null : () => Navigator.maybePop(context),
                  child: Text(copy(ne: 'पछि गर्ने', en: 'Do this later')),
                ),
              ]
            ])));
  }
}
