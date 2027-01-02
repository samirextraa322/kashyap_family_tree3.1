import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../services/home_preloader.dart';
import '../theme/app_theme.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

/// Keeps authenticator material in this route's memory only.
class AuthenticatorScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final Widget Function() child;
  final bool enrollmentRequested;
  final bool manageCredentials;
  const AuthenticatorScreen({super.key, required this.apiService, required this.child, this.enrollmentRequested = false, this.manageCredentials = false});
  @override
  State<AuthenticatorScreen> createState() => _AuthenticatorScreenState();
}

class _AuthenticatorScreenState extends State<AuthenticatorScreen> {
  final _code = TextEditingController();
  Map<String, dynamic>? _status;
  String? _secret;
  List<String>? _recoveryCodes;
  String? _errorKey;
  bool _busy = true;
  bool _recovery = false;
  bool _complete = false;
  bool _replacement = false;
  int _loadRequest = 0;
  @override
  void initState() { super.initState(); _open(); }

  /// An account that needed no extra check last time opens at once; the server
  /// is still asked, and refuses data itself if that has changed.
  Future<void> _open() async {
    if (!widget.manageCredentials && !widget.enrollmentRequested) {
      final saved = await widget.apiService.lastSeen.get('/auth/mfa/status');
      if (!mounted) { return; }
      if (saved != null && saved.value['required'] == false) {
        setState(() => _complete = true);
        try {
          final value = await HomePreloader.of(widget.apiService).mfaStatus();
          if (mounted && value is Map<String, dynamic> && value['required'] == true && value['verified'] != true) {
            await _load(refresh: true);
          }
        } catch (_) { /* Stays open on the saved answer. */ }
        return;
      }
    }
    if (mounted) { await _load(); }
  }
  @override
  void dispose() { _code.clear(); _code.dispose(); _secret = null; _recoveryCodes = null; super.dispose(); }

  Future<void> _load({bool refresh = false}) async {
    final request = ++_loadRequest;
    setState(() { _busy = true; _errorKey = null; _status = null; _complete = false; });
    try {
      final value = await HomePreloader.of(widget.apiService)
          .mfaStatus(refresh: refresh || request > 1);
      if (request != _loadRequest) { return; }
      if (value is! Map<String, dynamic> || value['required'] is! bool || value['verified'] is! bool || value['enrolled'] is! bool) {
        throw const FormatException('Invalid security status');
      }
      if (mounted) { setState(() { _status = value; if (value['verified'] == true) { _recovery = false; } _complete = (value['required'] == false || value['verified'] == true) &&
          !(value['eligible'] == true && (widget.manageCredentials || (widget.enrollmentRequested && value['enrolled'] == false))); }); }
    } catch (_) {
      if (mounted && request == _loadRequest) { setState(() => _errorKey = 'statusCheckFailed'); }
    } finally { if (mounted && request == _loadRequest) { setState(() => _busy = false); } }
  }

  Future<void> _submit({String? requestedOperation}) async {
    final owner = widget.apiService.chatAccountId;
    setState(() { _busy = true; _errorKey = null; });
    try {
      final enrolling = _status?['enrolled'] == false;
      final operation = requestedOperation ?? (_replacement && _secret != null ? 'replace/confirm' : enrolling ? (_secret == null ? 'enroll' : 'confirm') : (_recovery ? 'recover' : 'verify'));
      final value = await widget.apiService.requestJson('/auth/mfa/$operation', method: 'POST',
        data: operation == 'enroll' ? {} : {'code': _code.text.trim()});
      if (!mounted || owner != widget.apiService.chatAccountId) { return; }
      if (operation == 'enroll' || operation == 'replace/start') {
        if (value is! Map || value['secret'] is! String) { throw const FormatException('Invalid setup response'); }
        _code.clear();
        setState(() { _secret = value['secret'] as String; _replacement = operation == 'replace/start'; });
      } else if (operation == 'confirm' || operation == 'replace/confirm' || operation == 'recovery-codes/renew') {
        if (value is! Map || value['recoveryCodes'] is! List) { throw const FormatException('Invalid recovery response'); }
        final codes = List<String>.from(value['recoveryCodes'] as List);
        _code.clear();
        setState(() { _secret = null; _replacement = false; _recoveryCodes = codes; });
      } else {
        _code.clear();
        await _load();
      }
    } catch (_) {
      if (mounted) { setState(() => _errorKey = 'verificationFailed'); }
    } finally { if (mounted) { setState(() => _busy = false); } }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    // Opened from settings by an account that has no authenticator and cannot
    // set one up: say so plainly instead of offering a code box.
    if (widget.manageCredentials && _status?['enrolled'] == false && _status?['eligible'] != true) {
      return Scaffold(
        appBar: AppBar(title: Text(copy(ne: 'थप सुरक्षा जाँच', en: 'Extra sign-in check'))),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          Text(copy(ne: 'तपाईंको खातामा अतिरिक्त सुरक्षा बन्द छ।', en: 'Extra security is off for your account.')),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.maybePop(context), child: Text(copy(ne: 'फर्कनुहोस्', en: 'Go back'))),
        ]),
      );
    }
    if (_complete) { return widget.child(); }
    // The first check runs at every sign-in; most people never need the rest.
    if (_status == null && _busy && !widget.manageCredentials) {
      return StartPage(onRetry: () => _load());
    }
    final setup = _status?['enrolled'] == false;
    final management = widget.manageCredentials && _status?['verified'] == true && _status?['enrolled'] == true && _secret == null;
    final valid = RegExp(_recovery ? r'^[a-f0-9]{32}$' : r'^\d{6}$').hasMatch(_code.text.trim());
    final errorMessage = _errorKey == 'statusCheckFailed'
        ? copy(ne: 'सुरक्षा स्थिति जाँच गर्न सकिएन। कृपया पुनः प्रयास गर्नुहोस्।', en: 'Security status could not be checked. Please retry.')
        : _errorKey == 'verificationFailed'
            ? copy(ne: 'प्रमाणीकरण असफल भयो। कोड जाँच्नुहोस् वा पछि प्रयास गर्नुहोस्।', en: 'Verification failed. Check the code or retry later.')
            : null;
    return Scaffold(
      appBar: AppBar(title: Text(copy(ne: 'थप सुरक्षा जाँच', en: 'Extra sign-in check')), actions: [
        IconButton(tooltip: copy(ne: 'साइन आउट', en: 'Sign out'), onPressed: _busy ? null : () async {
          try { await widget.apiService.logout(); } catch (_) { /* Local session is cleared by the service. */ }
        }, icon: const AppIcon(AppGlyph.signOut)),
      ]),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (_busy) const BusyLine(),
        if (errorMessage != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: context.colors.softPeach,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              errorMessage,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: context.colors.accent),
            ),
          ),
        if (_status == null) ElevatedButton(onPressed: _busy ? null : () => _load(), child: Text(copy(ne: 'सुरक्षा जाँच पुनः प्रयास गर्नुहोस्', en: 'Retry security check'))),
        if (_recoveryCodes != null) ...[
          Text(copy(ne: 'यी रिकभरी कोडहरू सुरक्षित स्थानमा अफलाइन राख्नुहोस्। प्रत्येक कोड फोन साइन इनपछि एकपटक काम गर्छ। सबै प्रमाण हराएमा फोन साइन इन मात्रले पहुँच फिर्ता हुँदैन।', en: 'Save these recovery codes offline in a safe place. Each works once after phone sign-in. If all credentials are lost, phone sign-in alone cannot restore access.')),
          ..._recoveryCodes!.map((code) => Text(code)),
          ElevatedButton(onPressed: () { setState(() { _recoveryCodes = null; }); _load(); }, child: Text(copy(ne: 'मैले कोड सुरक्षित राखें — जारी राख्नुहोस्', en: 'I saved the codes — continue'))),
        ] else if (management) ...[
          Text(copy(ne: 'कोड बनाउने एपको सेटिङ', en: 'Manage authenticator')),
          Text(copy(ne: 'अहिले कोड बनाउने एपबाट नयाँ कोड लेख्नुहोस्। नयाँ रिकभरी कोड लिएमा वा कोड बनाउने एप बदलेमा पुराना रिकभरी कोड चल्दैनन्। अरू फोन र यन्त्रबाट पनि साइन आउट हुन्छ।', en: 'Enter a fresh code from your current authenticator. Renewing codes or replacing the authenticator invalidates old recovery codes and signs out other sessions.')),
          TextField(controller: _code, autocorrect: false, enableSuggestions: false, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: copy(ne: 'हालको प्रमाणीकरणकर्ता कोड', en: 'Current authenticator code')), onChanged: (_) => setState(() {})),
          ElevatedButton(onPressed: _busy || !valid ? null : () => _submit(requestedOperation: 'recovery-codes/renew'), child: Text(copy(ne: 'रिकभरी कोड नवीकरण गर्नुहोस्', en: 'Renew recovery codes'))),
          ElevatedButton(onPressed: _busy || !valid ? null : () => _submit(requestedOperation: 'replace/start'), child: Text(copy(ne: 'प्रमाणीकरणकर्ता बदल्नुहोस्', en: 'Replace authenticator'))),
        ] else if (_status != null) ...[
          if (setup && _secret == null) Text(copy(ne: 'तपाईंको खातामा अतिरिक्त सुरक्षा बन्द छ।', en: 'Extra security is off for your account.')),
          Text(setup ? copy(ne: 'वंशज एपका लागि समय-आधारित प्रमाणीकरणकर्ता सेटअप गर्नुहोस्।', en: 'Set up a time-based authenticator for Bansaj.') : copy(ne: 'जारी राख्न आफ्नो प्रमाणीकरणकर्ता कोड प्रविष्ट गर्नुहोस्।', en: 'Enter your authenticator code to continue.')),
          if (_secret != null) ...[
            Text(copy(ne: 'यो कुञ्जी कोड बनाउने एपमा लेख्नुहोस्। यो काम १० मिनेटभित्र पूरा गर्नुहोस्।', en: 'Enter this setup key in your authenticator. Setup expires after 10 minutes.')),
            Text(_secret!),
            TextButton(style: context.redWords, onPressed: _busy ? null : () {
              _code.clear();
              setState(() => _secret = null);
              if (_replacement) { _replacement = false; _load(); } else { _submit(); }
            }, child: Text(copy(ne: 'म्याद सकिएको सेटअप फेरि सुरु गर्नुहोस्', en: 'Restart expired setup'))),
          ],
          if (!setup || _secret != null) TextField(controller: _code, autocorrect: false, enableSuggestions: false,
            keyboardType: _recovery ? TextInputType.text : TextInputType.number,
            decoration: InputDecoration(labelText: _recovery ? copy(ne: 'रिकभरी कोड', en: 'Recovery code') : copy(ne: '६ अङ्कको प्रमाणीकरणकर्ता कोड', en: '6-digit authenticator code')),
            onChanged: (_) => setState(() {})),
          if (!setup && _secret == null) TextButton(style: context.redWords, onPressed: _busy ? null : () { _code.clear(); setState(() => _recovery = !_recovery); },
            child: Text(_recovery ? copy(ne: 'प्रमाणीकरणकर्ता प्रयोग गर्नुहोस्', en: 'Use authenticator') : copy(ne: 'रिकभरी कोड प्रयोग गर्नुहोस्', en: 'Use recovery code'))),
          ElevatedButton(onPressed: _busy || ((!setup || _secret != null) && !valid) ? null : _submit,
            child: Text(setup && _secret == null ? copy(ne: 'प्रमाणीकरणकर्ता सेटअप गर्नुहोस्', en: 'Set up authenticator') : copy(ne: 'प्रमाणीकरण गर्नुहोस्', en: 'Verify'))),
        ],
      ]),
    );
  }
}
