export 'family_code_picture.dart' show FamilyCodePictureButton, FamilyCodePictureCard;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../screens/family_code_join/enter_family_code_screen.dart';
import '../services/family_code_join.dart';
import '../services/genealogy_api_service.dart';
import '../services/join_invitation.dart';
import '../theme/app_theme.dart';
import 'notification_invite.dart';
import 'look/app_icon.dart';

/// The code inside [text], so that pasting a relative's whole message works.
String? familyCodeIn(String text) {
  final found = RegExp(
    r'(?<![A-Za-z0-9])[2-9A-HJ-NP-Za-hj-np-z]{4}-[2-9A-HJ-NP-Za-hj-np-z]{4}(?![A-Za-z0-9])',
  ).firstMatch(text);
  return found?.group(0)?.toUpperCase();
}

/// A place for the family code a relative sent. Draws nothing until the server says it takes family codes.
class FamilyCodeBox extends StatefulWidget {
  const FamilyCodeBox(
      {super.key,
      required this.api,
      required this.onRedeemed,
      this.onLink,
      this.title,
      this.familyCodes,
      this.relativeInvites});

  /// Its own heading, given whether a link may be pasted too.
  final String Function(bool links)? title;

  /// Optional pre-loaded server flags so callers make one capabilities call.
  final bool? familyCodes;
  final bool? relativeInvites;

  final GenealogyApiService api;

  /// Called when an invitation link was pasted, just before it opens.
  final VoidCallback? onLink;
  final VoidCallback onRedeemed;

  @override
  State<FamilyCodeBox> createState() => _FamilyCodeBoxState();
}

class _FamilyCodeBoxState extends State<FamilyCodeBox> {
  final _code = TextEditingController();
  late final int _session;
  bool _available = false;
  bool _familyCodeJoin = false;

  /// An invitation link may be pasted too.
  bool _links = false;
  bool _busy = false;
  bool _done = false;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    if (widget.familyCodes != null || widget.relativeInvites != null) {
      final codes = widget.familyCodes ?? false;
      final links = widget.relativeInvites ?? false;
      _available = codes || links;
      _links = links;
      return;
    }
    widget.api.capabilities().then((capabilities) {
      if (!_current) return;
      setState(() {
        _available = capabilities.familyCodes ||
            capabilities.relativeInvites ||
            capabilities.familyCodeJoin;
        _links = capabilities.relativeInvites;
        _familyCodeJoin = capabilities.familyCodeJoin;
      });
    });
  }

  @override
  void didUpdateWidget(covariant FamilyCodeBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.familyCodes != oldWidget.familyCodes ||
        widget.relativeInvites != oldWidget.relativeInvites) {
      if (widget.familyCodes != null || widget.relativeInvites != null) {
        final codes = widget.familyCodes ?? false;
        final links = widget.relativeInvites ?? false;
        _available = codes || links;
        _links = links;
      }
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    String text = '';
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (_) {
      // Typing the code still works.
    }
    if (!_current || text.trim().isEmpty) return;
    setState(() {
      _code.text = _links && joinTokenIn(text) != null
          ? text.trim()
          : familyCodeIn(text) ?? text.trim();
      _error = null;
    });
  }

  Future<void> _redeem() async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    if (_links && joinTokenIn(_code.text) != null) {
      final link = _code.text;
      _code.clear();
      FocusScope.of(context).unfocus();
      widget.onLink?.call();
      widget.api.joinInvitation.accept(link);
      return;
    }
    final code = familyCodeIn(_code.text) ?? _code.text.trim();
    if (code.replaceAll(RegExp(r'[\s\-–—]'), '').length != 8) {
      setState(() => _error = _links
          ? copy(
              ne: 'पूरा लिङ्क टाँस्नुहोस्, वा ८ अक्षरको पारिवारिक कोड लेख्नुहोस्।',
              en: 'Paste the whole link, or type the family code of 8 letters and numbers.')
          : copy(
              ne: 'पारिवारिक कोडमा ८ वटा अक्षर र अङ्क हुन्छन्।',
              en: 'A family code has 8 letters and numbers.'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.requestJson('/genealogy/family-codes/redeem',
          method: 'POST', data: {'code': code});
      if (!_current) return;
      markNotificationWorthyAct(widget.api);
      setState(() {
        _busy = false;
        _done = true;
      });
      widget.onRedeemed();
    } catch (error) {
      if (!_current) return;
      final errorCode =
          error is ApiRequestException ? error.errorCode : null;
      final status = error is ApiRequestException ? error.statusCode : null;
      setState(() {
        _busy = false;
        _error = switch (errorCode) {
          'FAMILY_CODE_INVALID' => copy(
              ne: 'यो पारिवारिक कोड चलेन। अक्षर जाँच्नुहोस्, वा आफन्तसँग नयाँ कोड माग्नुहोस्।',
              en: 'This family code did not work. Check it, or ask your relative for a new one.'),
          'FAMILY_CODE_ALREADY_LINKED' => copy(
              ne: 'तपाईं पहिल्यै वंशावलीमा हुनुहुन्छ। तपाईंलाई पारिवारिक कोड चाहिँदैन।',
              en: 'You are already in the family tree, so you do not need a family code.'),
          _ => status == 429
              ? copy(
                  ne: 'धेरै पटक प्रयास भयो। एक घण्टापछि फेरि प्रयास गर्नुहोस्।',
                  en: 'Too many tries. Try again in an hour.')
              : copy(
                  ne: 'पारिवारिक कोड जाँच्न सकिएन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Could not check the family code. Try again.'),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return const SizedBox.shrink();
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return Container(
      key: const Key('family-code-box'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: _done
          ? Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppIcon(AppGlyph.done, color: context.colors.green),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      copy(
                        ne: 'पारिवारिक कोड मिल्यो। अब तपाईं कोड पठाउने आफन्तको परिवार खोज्न सक्नुहुन्छ।',
                        en: 'Family code accepted. You can now find the family of the relative who sent it.',
                      ),
                    ),
                  ),
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.title?.call(_links) ??
                      copy(
                          ne: _links
                              ? 'आफन्तले तपाईंलाई लिङ्क वा पारिवारिक कोड पठाउनुभएको छ?'
                              : 'आफन्तले तपाईंलाई पारिवारिक कोड पठाउनुभएको छ?',
                          en: _links
                              ? 'Did a relative send you a link or a family code?'
                              : 'Did a relative send you a family code?'),
                  style: theme.titleMedium,
                ),
                const SizedBox(height: 12),
                if (_familyCodeJoin) ...[
                  FilledButton.icon(
                    key: const Key('family-code-open-join'),
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48)),
                    onPressed: _busy
                        ? null
                        : () async {
                            final submitted =
                                await Navigator.push<FamilyCodeJoinRequest>(
                              context,
                              MaterialPageRoute<FamilyCodeJoinRequest>(
                                builder: (_) =>
                                    EnterFamilyCodeScreen(api: widget.api),
                              ),
                            );
                            if (submitted != null && _current) {
                              familyCodeJoinStatusPulse.value++;
                              widget.onRedeemed();
                            }
                          },
                    icon: const AppIcon(AppGlyph.key),
                    label: Text(copy(
                        ne: 'मसँग पारिवारिक कोड छ',
                        en: 'I have a family code')),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const Key('family-code-input'),
                  controller: _code,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _redeem(),
                  decoration: InputDecoration(
                    // The heading says a link goes here too; a longer label
                    // would be cut on a narrow phone.
                    labelText: copy(ne: 'पारिवारिक कोड', en: 'Family code'),
                    suffixIcon: IconButton(
                      key: const Key('family-code-paste'),
                      tooltip: copy(ne: 'टाँस्नुहोस्', en: 'Paste'),
                      onPressed: _busy ? null : _paste,
                      icon: const AppIcon(AppGlyph.paste),
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('family-code-use'),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : _redeem,
                  child: Text(_busy
                      ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                      : _links
                          ? copy(ne: 'खोल्नुहोस्', en: 'Open')
                          : copy(
                              ne: 'पारिवारिक कोड प्रयोग गर्नुहोस्',
                              en: 'Use family code')),
                ),
              ],
            ),
    );
  }
}

/// "Connect with a family code": asks for the code on a sheet of its own. Draws
/// nothing until the server says it takes family codes.
class FamilyCodeButton extends StatefulWidget {
  const FamilyCodeButton(
      {super.key, required this.api, required this.onRedeemed, this.label});

  final GenealogyApiService api;
  final String? label;

  /// Called after the sheet has closed.
  final VoidCallback onRedeemed;

  @override
  State<FamilyCodeButton> createState() => _FamilyCodeButtonState();
}

class _FamilyCodeButtonState extends State<FamilyCodeButton> {
  late final int _session;
  bool _available = false;
  bool _familyCodeJoin = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.capabilities().then((capabilities) {
      if (_current && (capabilities.familyCodes || capabilities.familyCodeJoin)) {
        setState(() {
          _available = true;
          _familyCodeJoin = capabilities.familyCodeJoin;
        });
      }
    });
  }

  Future<void> _ask() async {
    if (_familyCodeJoin) {
      final submitted = await Navigator.push<FamilyCodeJoinRequest>(
        context,
        MaterialPageRoute<FamilyCodeJoinRequest>(
          builder: (_) => EnterFamilyCodeScreen(api: widget.api),
        ),
      );
      if (submitted != null && _current) {
        familyCodeJoinStatusPulse.value++;
        widget.onRedeemed();
      }
      return;
    }
    final accepted = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheet) => Padding(
            padding: EdgeInsets.fromLTRB(
                16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: SingleChildScrollView(
                child: FamilyCodeBox(
                    api: widget.api,
                    onLink: () => Navigator.pop(sheet),
                    onRedeemed: () => Navigator.pop(sheet, true)))));
    if (accepted == true && _current) widget.onRedeemed();
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: OutlinedButton.icon(
          key: const Key('link-enter-code'),
          style:
              OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: _ask,
          icon: const AppIcon(AppGlyph.key),
          label: Text(
              widget.label ??
                  context.launchText(
                      ne: 'पारिवारिक कोडले जोड्नुहोस्',
                      en: 'Connect with a family code'),
              textAlign: TextAlign.center)),
    );
  }
}
