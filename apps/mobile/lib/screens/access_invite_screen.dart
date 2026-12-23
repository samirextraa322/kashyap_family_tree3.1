import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/heritage.dart';

class _Invite {
  const _Invite(this.id, this.hint, this.status, this.expiresAt);

  factory _Invite.parse(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['destinationHint'] is! String ||
        raw['status'] is! String ||
        raw['expiresAt'] is! String) {
      throw const FormatException('Malformed invite');
    }
    return _Invite(raw['id'] as String, raw['destinationHint'] as String,
        raw['status'] as String, DateTime.parse(raw['expiresAt'] as String));
  }

  final String id;
  final String hint;
  final String status;
  final DateTime expiresAt;
}

/// Lets a linked member invite an email address to sign in. The server only
/// opens the door: it sends no email and adds nobody to the family tree.
class AccessInviteScreen extends StatefulWidget {
  const AccessInviteScreen({super.key, required this.api});
  final GenealogyApiService api;
  @override
  State<AccessInviteScreen> createState() => _AccessInviteScreenState();
}

class _AccessInviteScreenState extends State<AccessInviteScreen> {
  static final _emailFormat = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  final _email = TextEditingController();
  late final int _session;
  List<_Invite> _invites = [];
  String? _cursor;
  String? _error;
  String? _invitedHint;
  bool _busy = false;
  bool _loading = true;
  bool _listFailed = false;
  int _loadSerial = 0;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    _email.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      _email.clear();
      setState(() {
        _invites = [];
        _invitedHint = null;
        _error = null;
      });
    }
  }

  Future<void> _load({bool more = false}) async {
    final serial = ++_loadSerial;
    setState(() {
      _loading = true;
      _listFailed = false;
    });
    try {
      final cursor = more ? _cursor : null;
      final result = await widget.api.requestJson(
          '/auth/access-invites/mine?limit=20${cursor == null ? '' : '&cursor=${Uri.encodeQueryComponent(cursor)}'}');
      if (!_current || serial != _loadSerial) return;
      if (result is! Map || result['items'] is! List) {
        throw const FormatException('Malformed invite list');
      }
      final items = (result['items'] as List).map(_Invite.parse).toList();
      final next = result['nextCursor'];
      setState(() {
        _invites = more ? [..._invites, ...items] : items;
        _cursor = next is String ? next : null;
        _loading = false;
      });
    } catch (_) {
      if (_current && serial == _loadSerial) {
        setState(() {
          _loading = false;
          _listFailed = true;
        });
      }
    }
  }

  String _failure(Object error) {
    final status = error is ApiRequestException ? error.statusCode : null;
    final copy = context.launchText;
    return switch (status) {
      400 => copy(
          ne: 'इमेल ठेगाना मिलेन। जाँचेर फेरि प्रयास गर्नुहोस्।',
          en: 'Check the email address and try again.'),
      403 => copy(
          ne: 'यो खाताबाट निमन्त्रणा दिन मिल्दैन।',
          en: 'This account cannot send invites.'),
      409 => copy(
          ne: 'यो इमेललाई पहिल्यै निमन्त्रणा दिइएको छ।',
          en: 'This email already has an active invite.'),
      429 => copy(
          ne: 'अहिले धेरै निमन्त्रणा दिइसकियो। पछि फेरि प्रयास गर्नुहोस्।',
          en: 'You have reached the invite limit for now. Try again later.'),
      _ => copy(
          ne: 'अहिले काम पूरा भएन। केही समयपछि फेरि प्रयास गर्नुहोस्।',
          en: 'That did not go through. Wait a moment and try again.'),
    };
  }

  Future<void> _send() async {
    if (!_current || _busy) return;
    final email = _email.text.trim();
    if (!_emailFormat.hasMatch(email)) {
      setState(() => _error = context.launchText(
          ne: 'पूरा इमेल ठेगाना राख्नुहोस्।',
          en: 'Enter a complete email address.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _invitedHint = null;
    });
    try {
      final result = await widget.api.requestJson('/auth/access-invites',
          method: 'POST', data: {'channel': 'email', 'destination': email});
      if (!_current) return;
      final invite = _Invite.parse(result);
      _email.clear();
      setState(() => _invitedHint = invite.hint);
      _load();
    } catch (error) {
      if (_current) setState(() => _error = _failure(error));
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _copyMessage() async {
    final message = context.launchText(
        ne: 'तपाईंलाई हाम्रो परिवारको एपमा निमन्त्रणा छ। एप खोल्नुहोस् र मैले निमन्त्रणा दिएको इमेलबाट साइन इन गर्नुहोस्।',
        en: 'You are invited to our family app. Open the app and sign in with the email address I invited.');
    final done =
        context.launchText(ne: 'सन्देश कपी भयो', en: 'Message copied');
    final failed = context.launchText(
        ne: 'सन्देश कपी भएन', en: 'Could not copy the message');
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: message));
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  Future<void> _revoke(_Invite invite) async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
            copy(ne: 'निमन्त्रणा रद्द गर्ने?', en: 'Cancel this invite?')),
        content: Text(invite.hint),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it'))),
          FilledButton(
              key: const Key('access-invite-revoke-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel invite'))),
        ],
      ),
    );
    if (confirmed != true || !_current || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _invitedHint = null;
    });
    try {
      await widget.api.requestJson(
          '/auth/access-invites/${Uri.encodeComponent(invite.id)}/revoke',
          method: 'POST');
    } catch (error) {
      if (_current) setState(() => _error = _failure(error));
    } finally {
      if (_current) {
        setState(() => _busy = false);
        _load();
      }
    }
  }

  String _statusLabel(_Invite invite) {
    final copy = context.launchText;
    final d = invite.expiresAt.toLocal();
    final date = '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    return switch (invite.status) {
      'issued' => copy(
          ne: 'खुला · $date सम्म', en: 'Open · until $date'),
      'used' => copy(ne: 'प्रयोग भयो', en: 'Used'),
      'revoked' => copy(ne: 'रद्द गरियो', en: 'Cancelled'),
      'expired' => copy(ne: 'म्याद सकियो', en: 'Expired'),
      _ => copy(ne: 'स्थिति उपलब्ध छैन', en: 'Status unavailable'),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(
          body: Center(
              child: Text(context.launchText(
                  ne: 'सत्र बदलियो', en: 'Session changed'))));
    }
    final copy = context.launchText;
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(
                ne: 'परिवारको सदस्यलाई निम्तो', en: 'Invite family member'))),
        body: SafeArea(
            child: HeritagePaper(
                child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                    children: [
              Text(copy(
                  ne: 'निमन्त्रणाले साइन इन गर्न मात्र दिन्छ। यसले वंशवृक्षमा नाम थप्दैन।',
                  en: 'An invite only lets someone sign in. It does not add them to the family tree.')),
              const SizedBox(height: 16),
              TextField(
                  key: const Key('access-invite-email'),
                  controller: _email,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                      labelText:
                          copy(ne: 'उहाँको इमेल', en: 'Their email address'))),
              const SizedBox(height: 12),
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
                  key: const Key('access-invite-send'),
                  onPressed: _busy ? null : _send,
                  child: Text(_busy
                      ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                      : copy(ne: 'निमन्त्रणा दिनुहोस्', en: 'Invite'))),
              if (_invitedHint != null) ...[
                const SizedBox(height: 12),
                Semantics(
                    liveRegion: true,
                    child: Text(copy(
                        ne: '$_invitedHint अब साइन इन गर्न सक्नुहुन्छ। हामी इमेल पठाउँदैनौं, त्यसैले एप खोलेर यही इमेलबाट साइन इन गर्न आफैं भन्नुहोस्।',
                        en: '$_invitedHint can now sign in. We do not email them, so tell them to open the app and sign in with that email.'))),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                      key: const Key('access-invite-copy'),
                      onPressed: _copyMessage,
                      icon: const Icon(Icons.copy),
                      label: Text(
                          copy(ne: 'सन्देश कपी गर्नुहोस्', en: 'Copy message'))),
                ),
              ],
              const SizedBox(height: 12),
              HeritageHeading(copy(ne: 'मेरा निमन्त्रणाहरू', en: 'My invites')),
              for (final invite in _invites)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(invite.hint),
                  subtitle: Text(_statusLabel(invite)),
                  trailing: invite.status == 'issued'
                      ? TextButton(
                          key: Key('access-invite-revoke-${invite.id}'),
                          onPressed: _busy ? null : () => _revoke(invite),
                          child:
                              Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')))
                      : null,
                ),
              if (_loading)
                const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()))
              else if (_listFailed) ...[
                Text(copy(
                    ne: 'निमन्त्रणाहरू देखाउन सकिएन।',
                    en: 'Could not show your invites.')),
                TextButton(
                    key: const Key('access-invite-retry'),
                    onPressed: () => _load(),
                    child: Text(copy(ne: 'फेरि प्रयास', en: 'Try again'))),
              ] else if (_invites.isEmpty)
                Text(copy(
                    ne: 'अहिलेसम्म निमन्त्रणा दिनुभएको छैन।',
                    en: 'You have not invited anyone yet.'))
              else if (_cursor != null)
                TextButton(
                    onPressed: () => _load(more: true),
                    child: Text(copy(ne: 'अझै हेर्नुहोस्', en: 'Load more'))),
            ]))));
  }
}
