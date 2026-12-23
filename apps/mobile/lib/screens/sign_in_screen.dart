import 'dart:async';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/genealogy_api_service.dart';
import '../localization/account_deletion_labels.dart';
import '../localization/launch_copy.dart';
import '../widgets/language_menu.dart';

class SignInScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final VoidCallback onSignedIn;
  final VoidCallback onBrowsePublic;
  final bool accountDeletionConfirmed;
  final bool linkEmail;
  final VoidCallback? onDevelopmentPreview;
  final ValueChanged<Locale>? onLanguageSelected;

  const SignInScreen(
      {super.key,
      required this.apiService,
      required this.onSignedIn,
      required this.onBrowsePublic,
      this.accountDeletionConfirmed = false,
      this.linkEmail = false,
      this.onDevelopmentPreview,
      this.onLanguageSelected});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _destination = TextEditingController();
  final _code = TextEditingController();
  String? _otpSessionId;
  String? _error;
  bool _busy = false;
  static const _emailPilot = bool.fromEnvironment('ENABLE_EMAIL_PILOT');
  bool _email = false;
  int _cooldown = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _email = widget.linkEmail || _emailPilot;
  }

  void _startCooldown() {
    _timer?.cancel();
    _cooldown = 60;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _cooldown--;
      });
      if (_cooldown <= 0) {
        timer.cancel();
      }
    });
  }

  void _changeDestination() {
    _timer?.cancel();
    setState(() {
      _otpSessionId = null;
      _code.clear();
      _error = null;
      _cooldown = 0;
    });
  }

  Future<void> _submit({bool resend = false}) async {
    if (_busy || (!resend && !_form.currentState!.validate())) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_otpSessionId == null || resend) {
        final result = _email
            ? await widget.apiService.requestEmailOtp(_destination.text.trim(),
                link: widget.linkEmail)
            : await widget.apiService.requestOtp(_destination.text.trim());
        final sessionId = result['otpSessionId'];
        if (sessionId is! String || sessionId.isEmpty) {
          throw const FormatException('OTP session was not returned');
        }
        if (mounted) {
          setState(() {
            _otpSessionId = sessionId;
            _code.clear();
            _startCooldown();
          });
        }
      } else {
        if (widget.linkEmail) {
          await widget.apiService
              .verifyEmailLink(_otpSessionId!, _code.text.trim());
        } else {
          await widget.apiService.verifyOtp(_otpSessionId!, _code.text.trim(),
              email: _email,
              platform: defaultTargetPlatform == TargetPlatform.iOS
                  ? 'ios'
                  : 'android');
        }
        if (mounted) {
          widget.onSignedIn();
        }
      }
    } catch (error) {
      if (mounted) {
        final status = error is ApiRequestException ? error.statusCode : null;
        setState(() {
          final copy = context.launchText;
          _error = switch (status) {
            429 => copy(
                ne: 'फेरि प्रयास गर्न केही समय पर्खनुहोस्।',
                en: 'Wait a moment before trying again.'),
            _ when resend => copy(
                ne: 'नयाँ कोड पठाउन सकिएन। केही समयपछि फेरि प्रयास गर्नुहोस्।',
                en: 'Couldn’t send a new code. Wait a moment and try again.'),
            _ when _otpSessionId != null => copy(
                ne: 'कोड पुष्टि भएन। कोड जाँच्नुहोस् वा नयाँ कोड अनुरोध गर्नुहोस्।',
                en: 'Couldn’t verify that code. Check the code or request a new one.'),
            _ when _email && _emailPilot && !widget.linkEmail => copy(
                ne: 'कोड अनुरोध गर्न सकिएन। निमन्त्रणा पाएको इमेल जाँच्नुहोस् वा केही समयपछि फेरि प्रयास गर्नुहोस्।',
                en: 'Couldn’t request a code. Check the email on your pilot invitation or try again shortly.'),
            _ => copy(
                ne: 'अहिले कोड पठाउन सकिएन। विवरण जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'Couldn’t send a code. Check your details and try again.'),
          };
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _destination.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
          title: widget.linkEmail
              ? Text(copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'))
              : null,
          actions: [
            if (widget.onLanguageSelected != null)
              LanguageMenu(onSelected: widget.onLanguageSelected!)
          ]),
      body: HeritagePaper(
          child: LayoutBuilder(
        builder: (context, constraints) => Center(
            child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Form(
                key: _form,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.accountDeletionConfirmed)
                        Semantics(
                            liveRegion: true,
                            child: Text(
                                accountDeletionLabels(
                                    nepali: context.usesNepali)['done']!,
                                key: const Key('account-deletion-confirmed'))),
                      if (_otpSessionId == null) ...[
                        Center(
                            child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.asset('assets/heritage/tree.png',
                                    height:
                                        constraints.maxHeight > 650 ? 135 : 70,
                                    width:
                                        constraints.maxHeight > 650 ? 135 : 70,
                                    fit: BoxFit.cover))),
                        const SizedBox(height: 12),
                        Text(copy(ne: 'नेपाली वंशावली', en: 'Nepali Bansawali'),
                            textAlign: TextAlign.center,
                            style: AppTheme.editorial.copyWith(
                                color: AppTheme.saffron, fontSize: 27)),
                        const SizedBox(height: 6),
                        Text(
                            copy(
                                ne: 'वंशावली र समुदाय',
                                en: 'Lineage & Community'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: AppTheme.textMuted, fontSize: 12)),
                        SizedBox(height: constraints.maxHeight > 650 ? 32 : 20),
                        Text(
                            widget.linkEmail
                                ? copy(
                                    ne: 'इमेल पुष्टि गर्नुहोस्',
                                    en: 'Verify your email')
                                : _email
                                    ? copy(
                                        ne: 'आफ्नो इमेल लेख्नुहोस्',
                                        en: 'Enter your email')
                                    : copy(
                                        ne: 'मोबाइल नम्बर लेख्नुहोस्',
                                        en: 'Enter your mobile number'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 8),
                        Text(
                            _emailPilot && !widget.linkEmail
                                ? copy(
                                    ne:
                                        'परीक्षणमा सहभागी हुन निमन्त्रणा पाएको इमेल प्रयोग गर्नुहोस्। पुष्टि कोड इमेलमा आउँछ।',
                                    en:
                                        'Use the email address on your pilot invitation. We’ll send a sign-in code to that inbox.')
                                : _email
                                    ? copy(
                                        ne:
                                            'तपाईंको इमेलमा पुष्टि कोड पठाउँछौँ।',
                                        en:
                                            'We’ll email you a verification code.')
                                    : copy(
                                        ne: 'तपाईंको मोबाइलमा पुष्टि कोड पठाउँछौँ।',
                                        en: 'We’ll text you a verification code.'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 20),
                        if (kDebugMode &&
                            const bool.fromEnvironment('ENABLE_DEV_PREVIEW') &&
                            widget.onDevelopmentPreview != null)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: FilledButton.icon(
                                key: const Key('enter-development-preview'),
                                onPressed: widget.onDevelopmentPreview,
                                icon: const Icon(Icons.science_outlined),
                                label: const Text('Enter Development Preview'),
                              )),
                        if (!widget.linkEmail && !_emailPilot)
                          Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                    label:
                                        Text(copy(ne: 'मोबाइल', en: 'Mobile')),
                                    selected: !_email,
                                    onSelected: _busy
                                        ? null
                                        : (_) => setState(() {
                                              _email = false;
                                              _destination.clear();
                                              _error = null;
                                            })),
                                ChoiceChip(
                                    key: const Key('sign-in-email-method'),
                                    label: Text(copy(ne: 'इमेल', en: 'Email')),
                                    selected: _email,
                                    onSelected: _busy
                                        ? null
                                        : (_) => setState(() {
                                              _email = true;
                                              _destination.clear();
                                              _error = null;
                                            })),
                              ]),
                        if (widget.linkEmail)
                          Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(copy(
                                  ne: 'साइन इन गरेको पाँच मिनेटभित्र इमेल जोड्नुहोस्।',
                                  en: 'Link your email within five minutes of signing in.'))),
                        const SizedBox(height: 12),
                        TextFormField(
                            key:
                                Key(_email ? 'sign-in-email' : 'sign-in-phone'),
                            controller: _destination,
                            enabled: !_busy,
                            keyboardType: _email
                                ? TextInputType.emailAddress
                                : TextInputType.phone,
                            textInputAction: TextInputAction.go,
                            onFieldSubmitted: (_) => _submit(),
                            autocorrect: false,
                            enableSuggestions: false,
                            autofillHints: [
                              _email
                                  ? AutofillHints.email
                                  : AutofillHints.telephoneNumber
                            ],
                            decoration: InputDecoration(
                                labelText: _email
                                    ? copy(
                                        ne: 'इमेल ठेगाना', en: 'Email address')
                                    : copy(ne: 'फोन नम्बर', en: 'Phone number'),
                                hintText: _email
                                    ? 'name@example.com'
                                    : '+97798XXXXXXXX',
                                prefixIcon: Icon(_email
                                    ? Icons.mail_outline
                                    : Icons.phone_outlined)),
                            validator: (value) => (_email
                                        ? RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                                        : RegExp(r'^\+?[0-9]{10,15}$'))
                                    .hasMatch(value?.trim() ?? '')
                                ? null
                                : _email
                                    ? copy(
                                        ne: 'मान्य इमेल ठेगाना लेख्नुहोस्।',
                                        en: 'Enter a valid email address.')
                                    : copy(
                                        ne: 'मान्य मोबाइल नम्बर लेख्नुहोस्।',
                                        en: 'Enter a valid mobile number.')),
                      ] else ...[
                        const SizedBox(height: 28),
                        Center(
                            child: Container(
                                width: 90,
                                height: 90,
                                decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: .8),
                                    borderRadius: BorderRadius.circular(16),
                                    border:
                                        Border.all(color: AppTheme.outline)),
                                child: const Icon(Icons.lock_outline_rounded,
                                    size: 42, color: AppTheme.saffron))),
                        const SizedBox(height: 28),
                        Text(
                            _email
                                ? copy(
                                    ne: 'इमेल पुष्टि गर्नुहोस्',
                                    en: 'Verify your email')
                                : copy(
                                    ne: 'नम्बर पुष्टि गर्नुहोस्',
                                    en: 'Verify your number'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 12),
                        Text(
                            '${copy(ne: 'छ अङ्कको कोड लेख्नुहोस्।', en: 'Enter the six-digit code.')}\n${_destination.text.trim()}',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 36),
                        TextFormField(
                            key: const Key('sign-in-code'),
                            controller: _code,
                            enabled: !_busy,
                            keyboardType: TextInputType.number,
                            autofillHints: const [AutofillHints.oneTimeCode],
                            textAlign: TextAlign.center,
                            maxLength: 6,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => _submit(),
                            style: const TextStyle(
                                fontSize: 24,
                                letterSpacing: 12,
                                color: AppTheme.heritageBrown),
                            decoration: InputDecoration(
                                labelText: copy(
                                    ne: 'पुष्टि कोड', en: 'Verification code'),
                                counterText: '',
                                hintText: '······'),
                            validator: (value) => RegExp(r'^[0-9]{6}$')
                                    .hasMatch(value?.trim() ?? '')
                                ? null
                                : copy(
                                    ne: 'छ अङ्कको कोड लेख्नुहोस्।',
                                    en: 'Enter the six-digit code.')),
                        const SizedBox(height: 12),
                        if (_email)
                          Text(
                              copy(
                                  ne: 'कोड भेटिएन भने स्प्याम फोल्डर पनि हेर्नुहोस्।',
                                  en: 'If the code hasn’t arrived, check your spam folder.'),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall),
                      ],
                      if (_error != null)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Semantics(
                                liveRegion: true,
                                child: Text(_error!,
                                    key: const Key('sign-in-error'),
                                    style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error)))),
                      const SizedBox(height: 20),
                      FilledButton(
                          key: const Key('sign-in-submit'),
                          onPressed: _busy ? null : () => _submit(),
                          child: Text(_busy
                              ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                              : _otpSessionId == null
                                  ? copy(ne: 'कोड पठाउनुहोस्', en: 'Send code')
                                  : copy(
                                      ne: 'पुष्टि गर्नुहोस्',
                                      en: widget.linkEmail
                                          ? 'Verify email'
                                          : 'Verify and sign in'))),
                      const SizedBox(height: 12),
                      if (_otpSessionId != null)
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            TextButton(
                              key: const Key('sign-in-resend'),
                              onPressed: _busy || _cooldown > 0
                                  ? null
                                  : () => _submit(resend: true),
                              child: Text(_cooldown > 0
                                  ? copy(
                                      ne: 'फेरि पठाउन $_cooldown सेकेन्ड',
                                      en: 'Resend in $_cooldown s')
                                  : copy(
                                      ne: 'कोड फेरि पठाउनुहोस्',
                                      en: 'Resend code')),
                            ),
                            TextButton(
                              key: const Key('sign-in-change-destination'),
                              onPressed: _busy ? null : _changeDestination,
                              child: Text(_email
                                  ? copy(
                                      ne: 'इमेल बदल्नुहोस्', en: 'Change email')
                                  : copy(
                                      ne: 'नम्बर बदल्नुहोस्',
                                      en: 'Change number')),
                            ),
                          ],
                        ),
                      if (!widget.linkEmail && _otpSessionId == null)
                        TextButton(
                            onPressed: _busy ? null : widget.onBrowsePublic,
                            child: Text(copy(
                                ne: 'सार्वजनिक वंशवृक्ष हेर्नुहोस्',
                                en: 'Browse public tree'))),
                    ])),
          ),
        )),
      )),
    );
  }
}
