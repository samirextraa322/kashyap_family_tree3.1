import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../localization/account_deletion_labels.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/quiet_loading.dart';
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
  bool _busy = false, _confirmed = false, _expired = false, _completed = false;
  bool get _current => mounted && !_expired && identical(widget.api, _api) &&
    _api.authToken != null && _api.pushSessionGeneration == _generation;
  @override
  void initState() {
    super.initState(); _api = widget.api; _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_changed);
    _loadHelpEmail();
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
    setState(() { _busy = true; _errorKey = null; });
    try {
      await _api.deleteOwnAccount(challengeId: _challenge!, otp: code);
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
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(labels['title']!),
      ),
      body: SingleChildScrollView(
        padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 12, 20, 32)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(labels['explanation']!, style: theme.textTheme.bodyLarge),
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
        if (_errorKey != null)
          Container(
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
          ),
        if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: BusyLine()),
        if (_completed) ...[
          Semantics(liveRegion: true, child: Text(labels['done']!, style: theme.textTheme.bodyLarge)),
          const SizedBox(height: 12),
          TextButton(onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst), child: Text(labels['return']!)),
        ] else if (_current) ...[
          ElevatedButton(key: const Key('deletion-request'), onPressed: _busy ? null : _request, child: Text(labels['request']!)),
          if (_challenge != null) ...[
            const SizedBox(height: 12),
            if (_confirmCode == null)
              TextField(key: const Key('deletion-code'), controller: _code, enabled: !_busy,
                keyboardType: TextInputType.number, obscureText: true, enableSuggestions: false, autocorrect: false,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                decoration: InputDecoration(labelText: labels['code']), onChanged: (_) => setState(() {}))
            else
              Text(context.launchText(
                  ne: 'तपाईंको खातामा इमेल छैन, त्यसैले कोड चाहिँदैन। हटाउने अनुरोधपछि यो खातामा फर्कन सकिँदैन। रद्द गर्न सक्ने हुन पहिले सेटिङमा इमेल जोड्नुहोस्।',
                  en: 'Your account has no email, so no code is needed. After asking you cannot get back into this account. To be able to cancel, add an email in Settings first.'),
                key: const Key('deletion-no-code'), style: theme.textTheme.bodyLarge),
            const SizedBox(height: 8),
            CheckboxListTile(key: const Key('deletion-confirm'), contentPadding: EdgeInsets.zero, value: _confirmed, title: Text(labels['confirm']!),
              onChanged: _busy ? null : (value) { if (_current && !_busy) setState(() => _confirmed = value == true); }),
            const SizedBox(height: 8),
            ElevatedButton(key: const Key('deletion-submit'), onPressed: _busy || !_confirmed || (_confirmCode == null && _code.text.length != 6) ? null : _delete,
              child: Text(labels['delete']!)),
          ],
        ],
        ]),
      ),
    );
  }
}
