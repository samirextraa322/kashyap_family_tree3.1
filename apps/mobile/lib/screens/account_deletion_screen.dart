import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../localization/account_deletion_labels.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/phone_guard.dart';
import '../services/qr_join.dart';
import '../theme/app_theme.dart';
import '../widgets/look/quiet_loading.dart';
import 'account_copy_screen.dart';
import '../widgets/look/look_parts.dart';

class AccountDeletionScreen extends StatefulWidget {
  final GenealogyApiService api;
  const AccountDeletionScreen({super.key, required this.api});
  @override
  State<AccountDeletionScreen> createState() => _AccountDeletionScreenState();
}

class _AccountDeletionScreenState extends State<AccountDeletionScreen> {
  final _code = TextEditingController();
  late final GenealogyApiService _api;
  late final int _generation;
  String? _challenge, _errorKey, _helpEmail;

  /// Sent back as it came for an account with nowhere to send a code to.
  String? _confirmCode;
  /// No email and no phone number: asking cannot sign this phone out for good.
  bool _staysIn = false;
  DateTime? _goes;
  bool _awaitingDeadline = false;
  bool _busy = false, _confirmed = false, _expired = false, _completed = false, _kept = false;
  bool get _current => mounted && !_expired && identical(widget.api, _api) &&
    _api.authToken != null && _api.pushSessionGeneration == _generation;
  @override
  void initState() {
    super.initState(); _api = widget.api; _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_changed);
    _loadHelpEmail();
    _loadOwn();
  }
  Future<void> _loadOwn() async {
    try {
      final own = await _api.qrOwnAccount();
      if (_current) setState(() { _staysIn = own.needsEmail; _goes = own.deletionAt; });
    } catch (_) {
      // The usual words stand.
    }
  }
  Future<void> _keep() async {
    if (!_current || _busy) return;
    setState(() { _busy = true; _errorKey = null; });
    try {
      await _api.keepAccount();
      if (_current) setState(() { _goes = null; _awaitingDeadline = false; _challenge = null; _confirmed = false; _kept = true; });
    } catch (_) { if (_current) setState(() => _errorKey = 'unconfirmed'); }
    finally { if (_current) setState(() => _busy = false); }
  }
  Future<void> _loadHelpEmail() async {
    try {
      final caps = await _api.capabilities();
      if (_current) setState(() => _helpEmail = caps.publicHelpEmail);
    } catch (_) {
      // Leave null: the screen says honestly that help email is not set up.
    }
  }
  void _changed() {
    if (!_current && mounted) {
      _code.clear();
      setState(() { _expired = true; _completed = false; _challenge = null;
        _confirmed = false; _busy = false; _errorKey = 'session'; });
    }
  }
  @override
  void didUpdateWidget(covariant AccountDeletionScreen oldWidget) { super.didUpdateWidget(oldWidget); _changed(); }
  @override
  void dispose() { _api.sessionChanges.removeListener(_changed); _code.dispose(); super.dispose(); }
  Future<void> _request() async {
    if (!_current || _busy) return;
    setState(() { _busy = true; _errorKey = null; _challenge = null; _confirmCode = null; _confirmed = false; _code.clear(); });
    try {
      final result = await _api.requestJson('/me/delete-challenge', method: 'POST', data: {});
      if (!_current) return;
      if (result is! Map || result['challengeId'] is! String || (result['challengeId'] as String).isEmpty ||
          result['expiresAt'] is! String || DateTime.tryParse(result['expiresAt'] as String) == null ||
          !DateTime.parse(result['expiresAt'] as String).isAfter(DateTime.now())) {
        throw const FormatException('Unconfirmed challenge');
      }
      setState(() {
        _challenge = result['challengeId'] as String;
        _confirmCode = result['confirmCode'] is String ? result['confirmCode'] as String : null;
      });
    } catch (_) { if (_current) setState(() => _errorKey = 'unconfirmed'); }
    finally { if (_current) setState(() => _busy = false); }
  }
  Future<void> _delete() async {
    final code = _confirmCode ?? _code.text;
    if (!_current || _busy || !_confirmed || _challenge == null || !RegExp(r'^\d{6}$').hasMatch(code)) return;
    if (_confirmCode != null && !await unlockPhone(context)) return;
    if (!_current || _busy || _challenge == null) return;
    setState(() { _busy = true; _errorKey = null; });
    try {
      if (!await _api.deleteOwnAccount(challengeId: _challenge!, otp: code)) {
        if (_current) {
          setState(() {
            _challenge = null;
            _confirmed = false;
            _kept = false;
            _awaitingDeadline = true;
          });
        }
        await _loadOwn();
        return;
      }
      if (!mounted || !identical(widget.api, _api) || _api.authToken != null ||
          _api.pushSessionGeneration != _generation + 1) { return; }
      _code.clear();
      setState(() { _completed = true; _challenge = null; _confirmed = false; _errorKey = null; });
    } catch (_) { if (_current) setState(() => _errorKey = 'unconfirmed'); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final labels = accountDeletionLabels(nepali: context.usesNepali);
    final theme = Theme.of(context);
    final helpEmail = _helpEmail;
    Widget infoSection(String heading, String body) => Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.colors.stone,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(heading, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(body, style: theme.textTheme.bodyMedium),
            ],
          ),
        );
    Widget errorBox() => Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                labels[_errorKey]!,
                style: theme.textTheme.bodyMedium?.copyWith(color: context.colors.accent),
              ),
            ),
          );
    return Scaffold(
      appBar: AppBar(
        title: Text(labels['title']!),
      ),
      body: SingleChildScrollView(
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 12, 20, 32)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Already asked: the way to keep the account comes first and alone.
        if (_goes == null && !_awaitingDeadline) ...[
        Text(_staysIn ? context.launchText(
            ne: 'तपाईंको खाता ३० दिन पर्खन्छ, त्यसपछि हट्छ। यो खातामा इमेल नभएकाले यो फोन त्यतिन्जेल साइन इन नै रहन्छ, र यहीँबाट मन बदल्न सकिन्छ। अरू कसैले तपाईंको फोनबाट यसो नगरोस् भनेर परिवारलाई पनि खबर जान्छ।',
            en: 'Your account waits 30 days and is then deleted. It has no email, so this phone stays signed in until then, and you can change your mind here. Your family is told too, so that nobody else can do this with your phone.')
          : labels['explanation']!, style: theme.textTheme.bodyLarge),
        const SizedBox(height: 16),
        infoSection(labels['deletedHeading']!, labels['deletedBody']!),
        const SizedBox(height: 12),
        infoSection(labels['keptHeading']!, labels['keptBody']!),
        const SizedBox(height: 12),
        infoSection(
          labels['helpHeading']!,
          helpEmail == null
              ? labels['helpMissing']!
              : '${labels['helpPrefix']!} $helpEmail',
        ),
        const SizedBox(height: 20),
        ],
        // A failed deletion is said by the delete button, far below.
        if (_errorKey != null && (_challenge == null || _goes != null || _awaitingDeadline)) errorBox(),
        if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: BusyLine()),
        if (_completed) ...[
          Semantics(liveRegion: true, child: Text(labels['done']!, style: theme.textTheme.bodyLarge)),
          const SizedBox(height: 12),
          TextButton(onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst), child: Text(labels['return']!)),
        ] else if (_current && (_goes != null || _awaitingDeadline)) ...[
          Semantics(liveRegion: true, child: Text(_goes == null ? context.launchText(ne: 'खाता हटाउन अनुरोध भयो। मिति उपलब्ध छैन। यहीँबाट खाता राख्न सकिन्छ।', en: 'Deletion requested. Date unavailable. You can keep your account here.') : context.launchText(
              ne: 'खाता ${accountDeadline(_goes!, nepali: true)} मा हट्छ। त्यसअघि यहीँबाट राख्न सकिन्छ।',
              en: 'Your account will be deleted on ${accountDeadline(_goes!, nepali: false)}. Until then you can keep it here.'),
            key: const Key('deletion-waiting'), style: theme.textTheme.bodyLarge)),
          const SizedBox(height: 12),
          ElevatedButton(key: const Key('deletion-keep'), onPressed: _busy ? null : _keep,
            child: Text(context.launchText(ne: 'मेरो खाता राख्नुहोस्', en: 'Keep my account'))),
        ] else if (_current) ...[
          if (_kept) ...[
            Semantics(liveRegion: true, child: Text(context.launchText(ne: 'तपाईंको खाता रहन्छ।', en: 'Your account stays.'), style: theme.textTheme.bodyLarge)),
            const SizedBox(height: 12),
          ],
          ElevatedButton(key: const Key('deletion-request'), onPressed: _busy ? null : _request, child: Text(_staysIn ? context.launchText(ne: 'अघि बढ्नुहोस्', en: 'Go on') : labels['request']!)),
          if (_challenge != null) ...[
            const SizedBox(height: 12),
            if (_confirmCode == null)
              TextField(key: const Key('deletion-code'), controller: _code, enabled: !_busy,
                keyboardType: TextInputType.number, obscureText: true, enableSuggestions: false, autocorrect: false,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                decoration: InputDecoration(labelText: labels['code']), onChanged: (_) => setState(() {}))
            else
              Text(context.launchText(
                  ne: 'तपाईंको खातामा इमेल छैन, त्यसैले कोड चाहिँदैन। बरु फोनको आफ्नै लक खोल्नुपर्छ।',
                  en: 'Your account has no email, so no code is needed. You unlock with your phone’s own lock instead.'),
                key: const Key('deletion-no-code'), style: theme.textTheme.bodyLarge),
            const SizedBox(height: 8),
            CheckboxListTile(key: const Key('deletion-confirm'), contentPadding: EdgeInsets.zero, value: _confirmed, title: Text(labels['confirm']!),
              onChanged: _busy ? null : (value) { if (_current && !_busy) setState(() => _confirmed = value == true); }),
            const SizedBox(height: 8),
            if (_errorKey != null) errorBox(),
            ElevatedButton(key: const Key('deletion-submit'), onPressed: _busy || !_confirmed || (_confirmCode == null && _code.text.length != 6) ? null : _delete,
              child: Text(labels['delete']!)),
          ],
        ],
        if (_current) TextButton(
          key: const Key('deletion-copy-first'),
          onPressed: _busy ? null : () => Navigator.push<void>(context,
            MaterialPageRoute<void>(builder: (_) => AccountCopyScreen(api: _api))),
          child: Text(context.launchText(ne: 'पहिले एउटा प्रति राख्नुहोस्', en: 'Keep a copy first')),
        ),
        ]),
      ),
    );
  }
}
