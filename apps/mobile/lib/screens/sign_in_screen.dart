import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import '../services/family_code_join.dart' show extractFamilyCode;
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/join_invitation.dart';
import '../services/sign_in_draft.dart';
import '../localization/account_deletion_labels.dart';
import '../localization/launch_copy.dart';
import '../widgets/app_dialog.dart';
import '../widgets/language_menu.dart';
import '../widgets/look/page_header.dart' show pageBars;
import 'help_screen.dart';
import 'start/qr_scan_screen.dart';
import '../widgets/look/app_icon.dart';

/// Remembered on this phone once somebody has signed in.
const signedInBeforeKey = 'has_signed_in_before';

Future<bool> _defaultHasSignedInBefore() async {
  try {
    return await SharedPreferencesAsync().getBool(signedInBeforeKey) ?? false;
  } catch (_) {
    return false;
  }
}

enum _SignInStep { password, codeRequest, codeVerify, choosePassword }

class SignInScreen extends StatefulWidget {
  final GenealogyApiService apiService;
  final VoidCallback onSignedIn;
  final bool accountDeletionConfirmed;
  final bool linkEmail;
  final bool passwordSignIn;
  final VoidCallback? onDevelopmentPreview;
  final ValueChanged<Locale>? onLanguageSelected;
  final Future<bool> Function()? hasSignedInBefore;

  const SignInScreen(
      {super.key,
      required this.apiService,
      required this.onSignedIn,
      this.accountDeletionConfirmed = false,
      this.linkEmail = false,
      this.passwordSignIn = const bool.fromEnvironment('ENABLE_EMAIL_PILOT'),
      this.onDevelopmentPreview,
      this.onLanguageSelected,
      this.hasSignedInBefore});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _destination = TextEditingController();
  final _password = TextEditingController();
  final _newPassword = TextEditingController();
  final _code = TextEditingController();
  final _inviteLink = TextEditingController();
  bool _linkOpen = false;
  String? _linkError;
  bool _choseStep = false;
  String? _otpSessionId;
  String? _error;
  bool _busy = false;

  bool _obscurePassword = true;
  bool _obscureNewPassword = true;
  bool _forgotFlow = false;
  static const _emailPilot = bool.fromEnvironment('ENABLE_EMAIL_PILOT');
  bool _email = false;
  late _SignInStep _step;
  int _cooldown = 0;
  Timer? _timer;

  /// When the code now being asked for was sent, and wrong codes typed since.
  DateTime? _sentAt;
  int _wrongCodes = 0;

  String _whyEnded(String reason) {
    final copy = context.launchText;
    return switch (reason) {
      'ADMIN_LIMIT' => copy(
          ne: 'तपाईं व्यवस्थापक हुनुहुन्छ, त्यसैले हरेक घण्टा फेरि साइन इन गर्नुपर्छ।',
          en: 'You help run this app, so you sign in again every hour.'),
      'OWNER' => copy(
          ne: 'यो फोन तपाईंको खाताबाट हटाइयो वा पासवर्ड फेरियो। फेरि साइन इन गर्नुहोस्।',
          en: 'This phone was removed from your account, or the password was changed. Please sign in again.'),
      'SECURITY' => copy(
          ne: 'तपाईंको खाता सुरक्षित राख्न साइन आउट गरियो। फेरि साइन इन गर्नुहोस्।',
          en: 'You were signed out to keep your account safe. Please sign in again.'),
      'CLOSED' => copy(
          ne: 'यो खाता अहिले चलाउन मिल्दैन। परिवारको व्यवस्थापकलाई सोध्नुहोस्।',
          en: 'This account cannot be used now. Ask your family admin.'),
      'OLD' => copy(
          ne: 'धेरै दिनदेखि एप नखोलिएकाले साइन आउट भयो। फेरि साइन इन गर्नुहोस्।',
          en: 'You were signed out because the app was not opened for a long time. Please sign in again.'),
      _ => copy(
          ne: 'तपाईंको साइन इन सकियो। फेरि साइन इन गर्नुहोस्।',
          en: 'Your sign-in has ended. Please sign in again.'),
    };
  }

  bool get _usePasswordMode => widget.passwordSignIn && !widget.linkEmail;

  @override
  void initState() {
    super.initState();
    _email = widget.linkEmail || _emailPilot || widget.passwordSignIn;
    _step = _usePasswordMode ? _SignInStep.password : _SignInStep.codeRequest;
    WidgetsBinding.instance.addObserver(this);
    if (!widget.linkEmail) {
      widget.apiService.joinInvitation.addListener(_onInvitationChanged);
    }
    _restore();
    _askQr();
    _askLinks();
    _checkFirstTimeInvite();
  }

  void _onInvitationChanged() {
    if (!mounted || widget.linkEmail) return;
    _checkFirstTimeInvite();
  }

  Future<void> _checkFirstTimeInvite() async {
    if (!_usePasswordMode ||
        widget.linkEmail ||
        widget.apiService.joinInvitation.token == null ||
        widget.apiService.sessionEndReason != null ||
        widget.accountDeletionConfirmed ||
        _choseStep) {
      return;
    }
    final check = widget.hasSignedInBefore ?? _defaultHasSignedInBefore;
    final seen = await check();
    if (!mounted ||
        seen ||
        _choseStep ||
        _busy ||
        widget.apiService.joinInvitation.token == null ||
        _step != _SignInStep.password ||
        _destination.text.isNotEmpty ||
        _password.text.isNotEmpty) {
      return;
    }
    setState(() => _step = _SignInStep.codeRequest);
  }

  Future<void> _pasteInviteLink() async {
    String text = '';
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (_) {
      // Typing or pasting directly into the field still works.
    }
    if (!mounted || text.trim().isEmpty) return;
    setState(() {
      _inviteLink.text = text.trim();
      _linkError = null;
    });
  }

  void _submitInviteLink() {
    final text = _inviteLink.text;
    if (joinTokenIn(text) == null) {
      // Relatives send family codes too, and this box cannot take one.
      final code = extractFamilyCode(text);
      final isCode = code != null &&
          (text.trim().length <= 9 || RegExp(r'[2-9]').hasMatch(code));
      setState(() {
        _linkError = isCode
            ? context.launchText(
                ne: 'यो लिङ्क होइन, पारिवारिक कोड हो। सम्हालेर राख्नुहोस्। साइन इन गरेपछि यो कोड हाल्न सकिन्छ।',
                en: 'This is a family code, not a link. Keep it: you can put it in after you sign in.',
              )
            : context.launchText(
          ne: 'यो निम्तो लिङ्क जस्तो देखिएन। आफन्तले पठाएको पूरा लिङ्क वा सन्देश यहाँ राख्नुहोस्।',
          en: 'This does not look like an invitation link. Put in the whole link or message your relative sent.',
        );
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _inviteLink.clear();
      _linkError = null;
      _linkOpen = false;
    });
    widget.apiService.joinInvitation.accept(text);
  }

  /// Whether the server lets a phone join by a relative's code.
  bool _qrOffered = false;

  /// Whether the server takes relative invitations, for the pasted link.
  bool _linkOffered = false;

  Future<void> _askLinks() async {
    if (widget.linkEmail) return;
    final on = await widget.apiService.relativeInvitesOffered();
    if (on && mounted) setState(() => _linkOffered = true);
  }

  Future<void> _askQr() async {
    if (widget.linkEmail) return;
    final on = await widget.apiService.qrSignInOffered();
    if (on && mounted) setState(() => _qrOffered = true);
  }

  void _openQrScan() {
    final signedIn = widget.onSignedIn;
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => QrScanScreen(
                api: widget.apiService, onJoined: () => signedIn())));
  }

  /// Closing the app to read the email comes back to the same step.
  Future<void> _restore() async {
    if (widget.linkEmail) return;
    String? text;
    try {
      text = await widget.apiService.signInDraft.read();
    } catch (_) {
      return;
    }
    final draft = SignInDraft.parse(text);
    if (!mounted || draft == null || _destination.text.isNotEmpty || _busy) {
      return;
    }
    final age = draft.sentAt == null
        ? null
        : DateTime.now().difference(draft.sentAt!);
    setState(() {
      _destination.text = draft.destination;
      _email = draft.email;
      if (draft.sessionId == null || age == null || age >= SignInDraft.codeLife) {
        return;
      }
      _forgotFlow = draft.forgot;
      _otpSessionId = draft.sessionId;
      _sentAt = draft.sentAt;
      _step = _SignInStep.codeVerify;
      if (age.inSeconds < 60) _startCooldown(60 - age.inSeconds);
    });
  }

  void _remember() {
    if (widget.linkEmail) return;
    final destination = _destination.text.trim();
    final store = widget.apiService.signInDraft;
    unawaited((destination.isEmpty
            ? store.clear()
            : store.write(SignInDraft(
                    destination: destination,
                    email: _email,
                    forgot: _forgotFlow,
                    sessionId: _otpSessionId,
                    sentAt: _sentAt)
                .encode()))
        .catchError((Object _) {}));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_qrOffered) _askQr();
      if (!_linkOffered) _askLinks();
    }
    if (state == AppLifecycleState.inactive &&
        _step != _SignInStep.choosePassword) {
      _remember();
    }
  }

  void _startCooldown([int seconds = 60]) {
    _timer?.cancel();
    _cooldown = seconds;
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
      _step = _SignInStep.codeRequest;
    });
    _remember();
  }

  void _openCodeFlow({required bool forgot}) {
    _timer?.cancel();
    _password.clear();
    _choseStep = true;
    setState(() {
      _forgotFlow = forgot;
      _otpSessionId = null;
      _code.clear();
      _error = null;
      _cooldown = 0;
      _step = _SignInStep.codeRequest;
    });
  }

  void _backToPassword() {
    _timer?.cancel();
    _code.clear();
    _password.clear();
    _choseStep = true;
    setState(() {
      _forgotFlow = false;
      _otpSessionId = null;
      _error = null;
      _cooldown = 0;
      _obscurePassword = true;
      _step = _SignInStep.password;
    });
    _remember();
  }

  /// The first email of somebody who joined by a code waits two days.
  Future<void> _tellEmailWaits(DateTime ready) {
    final copy = context.launchText;
    final day = friendlyDateTime(ready.toIso8601String(), nepali: context.usesNepali);
    return showDialog<void>(
        context: context,
        builder: (dialog) => AppDialog(
                scrollable: true,
                title: Text(copy(
                    ne: 'इमेल दुई दिनपछि जोडिन्छ',
                    en: 'Your email will be added in two days')),
                content: Text(copy(
                    ne: '$day देखि यो इमेलबाट साइन इन गर्न सकिन्छ। अरू कसैले तपाईंको फोनबाट यसो नगरोस् भनेर परिवारलाई पनि खबर गरिएको छ। त्यतिन्जेल यो फोनमा साइन आउट नगर्नुहोस्।',
                    en: 'You can sign in with it from $day. Your family has been told too, so that nobody else can do this with your phone. Until then, do not log out on this phone.')),
                actions: [
                  FilledButton(
                      key: const Key('email-waits-ok'),
                      onPressed: () => Navigator.pop(dialog),
                      child: Text(copy(ne: 'ठीक छ', en: 'OK'))),
                ]));
  }

  void _finishSignIn() {
    if (_email && !widget.linkEmail) {
      unawaited(widget.apiService
          .rememberSignInEmail(_destination.text.trim())
          .catchError((Object _) {}));
    }
    _password.clear();
    _newPassword.clear();
    _code.clear();
    unawaited(widget.apiService.signInDraft.clear().catchError((Object _) {}));
    if (mounted) {
      widget.onSignedIn();
    }
  }

  Future<void> _submit({bool resend = false}) => widget.apiService
      .whileRequestActive(() => mounted, () => _submitInPage(resend: resend));

  Future<void> _submitInPage({bool resend = false}) async {
    if (_busy || (!resend && !_form.currentState!.validate())) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_step == _SignInStep.password && !resend) {
        await widget.apiService.signInWithPassword(
          _destination.text.trim(),
          _password.text,
          platform: defaultTargetPlatform == TargetPlatform.iOS
              ? 'ios'
              : 'android',
        );
        if (!mounted) return;
        _finishSignIn();
        return;
      }

      if (_step == _SignInStep.choosePassword && !resend) {
        await widget.apiService.setEmailPassword(_newPassword.text);
        if (!mounted) return;
        _finishSignIn();
        return;
      }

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
            _step = _SignInStep.codeVerify;
            _sentAt = DateTime.now();
            _wrongCodes = 0;
            _startCooldown();
          });
          _remember();
        }
      } else {
        if (widget.linkEmail) {
          final ready = await widget.apiService
              .verifyEmailLink(_otpSessionId!, _code.text.trim());
          if (!mounted) return;
          if (ready != null) await _tellEmailWaits(ready);
          if (!mounted) return;
          _finishSignIn();
          return;
        }
        await widget.apiService.verifyOtp(_otpSessionId!, _code.text.trim(),
            email: _email,
            platform: defaultTargetPlatform == TargetPlatform.iOS
                ? 'ios'
                : 'android');
        if (!mounted) return;
        if (_usePasswordMode) {
          if (_forgotFlow) {
            _password.clear();
            _newPassword.clear();
            setState(() {
              _error = null;
              _step = _SignInStep.choosePassword;
            });
            return;
          }
          try {
            final status = await widget.apiService.emailPasswordStatus();
            if (!mounted) return;
            if (status.available && !status.set) {
              _password.clear();
              _newPassword.clear();
              setState(() {
                _error = null;
                _step = _SignInStep.choosePassword;
              });
              return;
            }
          } catch (_) {
            // Older server without the password route: proceed silently.
            if (!mounted) return;
          }
        }
        _finishSignIn();
      }
    } catch (error) {
      if (mounted) {
        final status = failureStatus(error);
        final code =
            error is ApiRequestException ? error.errorCode : null;
        final verifying = !resend &&
            _step == _SignInStep.codeVerify &&
            _otpSessionId != null;
        if (verifying && code != 'EMAIL_STILL_WAITING' && (status == 400 || status == 401)) _wrongCodes++;
        setState(() {
          final copy = context.launchText;
          _error = switch (status) {
            // Never blame the code or the address for a lost connection.
            _
                when isConnectionProblem(error) ||
                    (!resend && (status ?? 0) >= 500) =>
              friendlyError(error, nepali: context.usesNepali),
            _ when code == 'EMAIL_STILL_WAITING' => copy(
                ne: 'यो इमेल अझै तयार छैन। जोडेको दुई दिनपछि यसबाट साइन इन गर्न सकिन्छ।',
                en: 'This email is not ready yet. You can sign in with it two days after it was added.'),
            401 when _step == _SignInStep.password => copy(
                ne: 'इमेल वा पासवर्ड मिलेन। पहिलो पटक हो वा पासवर्ड छैन? "पासवर्ड बिर्सनुभयो?" थिच्नुहोस्।',
                en: 'Email or password is not right. First time here, or no password yet? Tap "Forgot password?"'),
            429 when _step == _SignInStep.password ||
                    _step == _SignInStep.choosePassword =>
              copy(
                ne: 'धेरै पटक प्रयास भयो। १५ मिनेट पर्खनुहोस् वा कोडबाट साइन इन गर्नुहोस्।',
                en: 'Too many tries. Wait 15 minutes or sign in with a code.'),
            400 when _step == _SignInStep.choosePassword => copy(
                ne: 'कम्तीमा ८ अक्षरको अरू पासवर्ड छान्नुहोस्।',
                en: 'Choose a different password with at least 8 characters.'),
            _ when status == 429 || code == 'OTP_RESEND_COOLDOWN' => copy(
                ne: 'फेरि प्रयास गर्न केही समय पर्खनुहोस्।',
                en: 'Wait a moment before trying again.'),
            _ when code == 'RATE_LIMIT_EXCEEDED' => copy(
                ne: 'धेरै पटक प्रयास भयो। एक घण्टा पर्खेर फेरि प्रयास गर्नुहोस्।',
                en: 'Too many tries. Wait an hour, then try again.'),
            _ when verifying &&
                    (code == 'OTP_MAX_ATTEMPTS_EXCEEDED' || _wrongCodes >= 5) =>
              copy(
                ne: 'पाँच पटक गलत कोड परेकाले यो कोड बन्द भयो। "कोड फेरि पठाउनुहोस्" थिच्नुहोस्।',
                en: 'Five wrong tries, so this code is closed. Press “Resend code” for a new one.'),
            _ when verifying &&
                    (code == 'OTP_EXPIRED' ||
                        (_sentAt != null &&
                            DateTime.now().difference(_sentAt!) >=
                                SignInDraft.codeLife)) =>
              copy(
                ne: 'यो कोड पुरानो भयो। "कोड फेरि पठाउनुहोस्" थिचेर नयाँ कोड लिनुहोस्।',
                en: 'This code is too old. Press “Resend code” for a new one.'),
            _ when verifying => copy(
                ne: 'कोड मिलेन। सबैभन्दा नयाँ इमेल हेरेर छ अङ्क फेरि लेख्नुहोस्।',
                en: 'That code is not right. Open the newest email and type the six numbers again.'),
            _ when resend => copy(
                ne: 'नयाँ कोड पठाउन सकिएन। केही समयपछि फेरि प्रयास गर्नुहोस्।',
                en: 'Couldn’t send a new code. Wait a moment and try again.'),
            _ when _step == _SignInStep.password => copy(
                ne: 'इमेल वा पासवर्ड मिलेन। पहिलो पटक हो वा पासवर्ड छैन? "पासवर्ड बिर्सनुभयो?" थिच्नुहोस्।',
                en: 'Email or password is not right. First time here, or no password yet? Tap "Forgot password?"'),
            _ when _email && _emailPilot && !widget.linkEmail => copy(
                ne: 'कोड पठाउन सकिएन। इमेल ठेगाना जाँच्नुहोस् वा केही समयपछि फेरि प्रयास गर्नुहोस्।',
                en: 'Couldn’t send a code. Check the email address or try again shortly.'),
            _ => copy(
                ne: 'अहिले कोड पठाउन सकिएन। विवरण जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'Couldn’t send a code. Check your details and try again.'),
          };
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!widget.linkEmail) {
      widget.apiService.joinInvitation.removeListener(_onInvitationChanged);
    }
    _timer?.cancel();
    _destination.dispose();
    _password.dispose();
    _newPassword.dispose();
    _code.dispose();
    _inviteLink.dispose();
    super.dispose();
  }

  /// Large letters on a short phone: only what is needed stays.
  static bool _largeShort(MediaQueryData media) =>
      media.textScaler.scale(10) >= 15 && media.size.height < 700;

  /// The same while typing, when the keyboard takes half of that.
  static bool _typingTight(MediaQueryData media) =>
      _largeShort(media) && media.viewInsets.bottom > 0;

  Widget _buildHeroPhoto(
    BuildContext context, {
    required double height,
    required bool reduceMotion,
  }) {
    final hasLanguage = widget.onLanguageSelected != null;
    final showPhoto = height > 0;
    final topPad = MediaQuery.paddingOf(context).top;
    return AnimatedContainer(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      // While typing with large letters the globe gives its room to the
      // buttons; the language row at the foot of the page stays.
      height: showPhoto
          ? height
          : (hasLanguage && !_typingTight(MediaQuery.of(context))
              ? topPad + 64
              : 0),
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: context.colors.background),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showPhoto)
            Image.asset(
              'assets/heritage/family.jpg',
              fit: BoxFit.cover,
              alignment: const Alignment(0, 0.35),
              excludeFromSemantics: true,
            ),
          // The photo melts into the page instead of ending in a hard edge.
          if (showPhoto)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    context.colors.background.withValues(alpha: 0),
                    context.colors.background.withValues(alpha: 0.7),
                    context.colors.background,
                  ],
                  stops: const [0.8, 0.94, 1],
                ),
              ),
            ),
          // On most phones the languages are in view by name further down. On a
          // small phone or with large text they are not, so the button stays.
          if (hasLanguage &&
              (!showPhoto ||
                  MediaQuery.sizeOf(context).height < 700 ||
                  MediaQuery.textScalerOf(context).scale(10) > 13))
            Positioned(
              top: topPad + 8,
              right: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: context.colors.background.withValues(alpha: 0.92),
                  shape: BoxShape.circle,
                ),
                child: LanguageMenu(onSelected: widget.onLanguageSelected!),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInlineLanguageRow(BuildContext context) {
    final onSelected = widget.onLanguageSelected;
    if (onSelected == null) {
      return const SizedBox.shrink();
    }
    final nepali = context.usesNepali;
    Widget item(String code, String label, bool selected) => Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: _busy ? null : () => onSelected(Locale(code)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color:
                              selected ? context.colors.text : context.colors.muted,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                        ),
                  ),
                ),
              ),
            ),
          ),
        );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        item('ne', 'नेपाली', nepali),
        Text(
          '·',
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: context.colors.muted),
        ),
        item('en', 'English', !nepali),
      ],
    );
  }

  Widget _buildEmailField(BuildContext context, {required bool isPasswordStep}) {
    final copy = context.launchText;
    return Semantics(
      label: _email
          ? copy(ne: 'इमेल ठेगाना', en: 'Email address')
          : copy(ne: 'फोन नम्बर', en: 'Phone number'),
      child: TextFormField(
        key: Key(_email ? 'sign-in-email' : 'sign-in-phone'),
      controller: _destination,
      enabled: !_busy,
      // Alone on its page: the keyboard opens by itself.
      autofocus: _usePasswordMode && !isPasswordStep && _destination.text.isEmpty,
      keyboardType: _email ? TextInputType.emailAddress : TextInputType.phone,
      textInputAction:
          isPasswordStep ? TextInputAction.next : TextInputAction.go,
      onFieldSubmitted: isPasswordStep ? null : (_) => _submit(),
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: [
        _email ? AutofillHints.email : AutofillHints.telephoneNumber,
      ],
      decoration: InputDecoration(
        contentPadding: _typingTight(MediaQuery.of(context))
            ? _tightFieldPadding
            : null,
        hintText: _email ? 'a@mail.com' : '+97798…',
        prefixIcon: AppIcon(
          _email ? AppGlyph.mail : AppGlyph.phone,
          color: context.colors.muted,
        ),
      ),
      validator: (value) => (_email
                  ? RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                  : RegExp(r'^\+?[0-9]{10,15}$'))
              .hasMatch(value?.trim() ?? '')
          ? null
          : _email
              ? copy(
                  ne: 'मान्य इमेल ठेगाना लेख्नुहोस्।',
                  en: 'Enter a valid email address.',
                )
              : copy(
                  ne: 'मान्य मोबाइल नम्बर लेख्नुहोस्।',
                  en: 'Enter a valid mobile number.',
                ),
      ),
    );
  }

  Widget _inviteLinkRow(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
                            const SizedBox(height: 4),
                            TextButton.icon(
                              key: const Key('sign-in-have-link'),
                              style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                                  minimumSize: const Size.fromHeight(48)),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                        _linkOpen = !_linkOpen;
                                        _linkError = null;
                                      }),
                              icon: const AppIcon(AppGlyph.link),
                              label: Text(
                                copy(
                                  ne: 'मसँग निम्तो लिङ्क छ',
                                  en: 'I have an invitation link',
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            if (_linkOpen)
                              Container(
                                key: const Key('sign-in-link-box'),
                                margin: const EdgeInsets.only(top: 4),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: context.colors.stone,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    TextField(
                                      key: const Key('sign-in-link-input'),
                                      controller: _inviteLink,
                                      enabled: !_busy,
                                      autocorrect: false,
                                      enableSuggestions: false,
                                      minLines: 1,
                                      maxLines: 3,
                                      onChanged: (_) {
                                        if (_linkError != null) {
                                          setState(() => _linkError = null);
                                        }
                                      },
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: (_) => _submitInviteLink(),
                                      decoration: InputDecoration(
                                        labelText: copy(
                                          ne: 'निम्तो लिङ्क वा सन्देश',
                                          en: 'Invitation link or message',
                                        ),
                                        suffixIcon: IconButton(
                                          key: const Key('sign-in-link-paste'),
                                          tooltip: copy(
                                            ne: 'टाँस्नुहोस्',
                                            en: 'Paste',
                                          ),
                                          onPressed:
                                              _busy ? null : _pasteInviteLink,
                                          icon:
                                              const AppIcon(AppGlyph.paste),
                                        ),
                                      ),
                                    ),
                                    if (_linkError != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Semantics(
                                          liveRegion: true,
                                          child: Text(
                                            _linkError!,
                                            key:
                                                const Key('sign-in-link-error'),
                                            style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error,
                                            ),
                                          ),
                                        ),
                                      ),
                                    const SizedBox(height: 10),
                                    FilledButton(
                                      key: const Key('sign-in-link-open'),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size.fromHeight(48),
                                      ),
                                      onPressed:
                                          _busy ? null : _submitInviteLink,
                                      child: Text(
                                        copy(ne: 'खोल्नुहोस्', en: 'Open'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
      ],
    );
  }

  Widget _buildDestinationFields(BuildContext context) {
    final copy = context.launchText;
    final isPasswordStep = _step == _SignInStep.password;
    final fieldLabelStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: context.colors.text,
          fontWeight: FontWeight.w600,
        );
    final emailField = _buildEmailField(context, isPasswordStep: isPasswordStep);

    final media = MediaQuery.of(context);
    final largeShort = _largeShort(media);
    final tight = _typingTight(media);
    // The family code can wait until after the button that sends the code.
    final codeLater = _usePasswordMode &&
        !isPasswordStep &&
        !_forgotFlow &&
        !widget.linkEmail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Places are kept, so that the box being typed in is never rebuilt.
        if (!widget.linkEmail && !tight)
          _appName(context)
        else
          const SizedBox.shrink(),
        // The slogan says nothing about what to do; large letters need its
        // room for both ways in.
        if (largeShort && isPasswordStep && !widget.linkEmail)
          const SizedBox.shrink()
        else
          Text(
          widget.linkEmail
              ? copy(ne: 'इमेल पुष्टि गर्नुहोस्', en: 'Verify your email')
              : _usePasswordMode && _step == _SignInStep.codeRequest
                  ? (_forgotFlow
                      ? copy(
                          ne: 'पासवर्ड रिसेट गर्नुहोस्',
                          en: 'Reset your password',
                        )
                      : copy(
                          ne: 'नयाँ खाता बनाउनुहोस्',
                          en: 'Create an account',
                        ))
                  : copy(
                      ne: 'परिवारको कुनै दिन नछुटाउनुहोस्',
                      en: 'Never miss a family day',
                    ),
          style: largeShort
              ? Theme.of(context).textTheme.headlineSmall
              : Theme.of(context).textTheme.headlineLarge,
        ),
        if (!largeShort) ...[
          const SizedBox(height: 6),
          Text(
            widget.linkEmail
                ? copy(
                    ne: 'यो इमेलमा पुष्टि कोड पठाउँछौँ।',
                    en: 'We’ll send a code to this email.',
                  )
                : _usePasswordMode && _step == _SignInStep.codeRequest
                    ? copy(
                        ne: 'हामी यो इमेलमा छ अङ्कको पुष्टि कोड पठाउँछौँ।',
                        en: 'We’ll send a six-digit code to this email.',
                      )
                    : copy(
                        ne: 'तपाईंको परिवारको वृक्ष, जन्मदिन र कार्यक्रम एउटै निजी ठाउँमा।',
                        en: 'Your family tree, birthdays and events in one private place.',
                      ),
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: context.colors.muted,
                ),
          ),
        ],
        if (kDebugMode &&
            const bool.fromEnvironment('ENABLE_DEV_PREVIEW') &&
            widget.onDevelopmentPreview != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: OutlinedButton.icon(
              key: const Key('enter-development-preview'),
              onPressed: widget.onDevelopmentPreview,
              icon: const AppIcon(AppGlyph.flask),
              label: const Text('Enter Development Preview'),
            ),
          ),
        if (!widget.linkEmail && !_emailPilot && !widget.passwordSignIn)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(copy(ne: 'मोबाइल', en: 'Mobile')),
                  selected: !_email,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() {
                            _email = false;
                            _destination.clear();
                            _error = null;
                          }),
                ),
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
                          }),
                ),
              ],
            ),
          ),
        if (widget.linkEmail)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              copy(
                ne: 'साइन इन गरेको पाँच मिनेटभित्र इमेल जोड्नुहोस्।',
                en: 'Link your email within five minutes of signing in.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        // A code from a relative has no box here; say when it is asked for.
        if (codeLater && !largeShort)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _codeLaterWords(context),
          )
        else
          const SizedBox.shrink(),
        SizedBox(height: tight ? 4 : 18),
        if (isPasswordStep)
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  copy(ne: 'इमेल ठेगाना', en: 'Email address'),
                  style: fieldLabelStyle,
                ),
                SizedBox(height: tight ? 2 : 6),
                emailField,
                SizedBox(height: tight ? 4 : 14),
                Text(
                  copy(ne: 'पासवर्ड', en: 'Password'),
                  style: fieldLabelStyle,
                ),
                SizedBox(height: tight ? 2 : 6),
                Semantics(
                  label: copy(ne: 'पासवर्ड', en: 'Password'),
                  child: TextFormField(
                  key: const Key('sign-in-password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: _obscurePassword,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: const [AutofillHints.password],
                  textInputAction: TextInputAction.go,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    contentPadding: tight ? _tightFieldPadding : null,
                    prefixIcon: AppIcon(
                      AppGlyph.lock,
                      color: context.colors.muted,
                    ),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword
                          ? copy(ne: 'पासवर्ड देखाउनुहोस्', en: 'Show password')
                          : copy(ne: 'पासवर्ड लुकाउनुहोस्', en: 'Hide password'),
                      onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword),
                      icon: AppIcon(
                        _obscurePassword
                            ? AppGlyph.eye
                            : AppGlyph.eyeOff,
                        color: context.colors.muted,
                      ),
                    ),
                  ),
                  validator: (value) =>
                      (value == null || value.isEmpty || value.length > 128)
                          ? copy(
                              ne: 'आफ्नो पासवर्ड लेख्नुहोस्।',
                              en: 'Enter your password.',
                            )
                          : null,
                ),
                ),
              ],
            ),
          )
        else ...[
          Text(
            _email
                ? copy(ne: 'इमेल ठेगाना', en: 'Email address')
                : copy(ne: 'फोन नम्बर', en: 'Phone number'),
            style: fieldLabelStyle,
          ),
          const SizedBox(height: 6),
          emailField,
        ],
      ],
    );
  }

  static const _tightFieldPadding =
      EdgeInsets.symmetric(horizontal: 16, vertical: 6);

  Widget _codeLaterWords(BuildContext context) => Text(
        context.launchText(
          ne: 'आफन्तले पारिवारिक कोड पठाउनुभएको छ? सम्हालेर राख्नुहोस्। खाता बनेपछि त्यो कोड हाल्न सकिन्छ।',
          en: 'Did a relative send you a family code? Keep it. You can put it in once your account is made.',
        ),
        key: const Key('sign-in-code-later'),
        style: Theme.of(context).textTheme.bodySmall,
      );

  Widget _appName(BuildContext context) => Text(
        context.launchText(ne: 'वंशज', en: 'Bansaj'),
        style: Theme.of(context)
            .textTheme
            .titleMedium
            ?.copyWith(color: context.colors.accent),
      );

  Widget _buildChoosePasswordFields(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The same opening as the other sign-in pages: name, heading, one line.
        if (!widget.linkEmail) _appName(context),
        Text(
          copy(ne: 'पासवर्ड छान्नुहोस्', en: 'Choose a password'),
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        const SizedBox(height: 24),
        Text(copy(ne: 'नयाँ पासवर्ड', en: 'New password')),
        const SizedBox(height: 6),
        Semantics(
          label: copy(ne: 'नयाँ पासवर्ड', en: 'New password'),
          child: TextFormField(
          key: const Key('new-password'),
          controller: _newPassword,
          enabled: !_busy,
          autofocus: true,
          obscureText: _obscureNewPassword,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            helperText: copy(ne: 'कम्तीमा ८ अक्षर', en: 'At least 8 characters'),
            prefixIcon: AppIcon(
              AppGlyph.lock,
              color: context.colors.muted,
            ),
            suffixIcon: IconButton(
              tooltip: _obscureNewPassword
                  ? copy(ne: 'पासवर्ड देखाउनुहोस्', en: 'Show password')
                  : copy(ne: 'पासवर्ड लुकाउनुहोस्', en: 'Hide password'),
              onPressed: () =>
                  setState(() => _obscureNewPassword = !_obscureNewPassword),
              icon: AppIcon(
                _obscureNewPassword
                    ? AppGlyph.eye
                    : AppGlyph.eyeOff,
                color: context.colors.muted,
              ),
            ),
          ),
          validator: (value) {
            final text = value ?? '';
            if (text.length < 8 || text.length > 128) {
              return copy(
                ne: 'कम्तीमा ८ अक्षरको पासवर्ड लेख्नुहोस्।',
                en: 'Enter a password of at least 8 characters.',
              );
            }
            return null;
          },
        ),
        ),
      ],
    );
  }

  Widget _buildOtpFields(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The same opening as the other sign-in pages: name, heading, one line.
        if (!widget.linkEmail) _appName(context),
        Text(
          _email
              ? copy(ne: 'इमेल पुष्टि गर्नुहोस्', en: 'Verify your email')
              : copy(ne: 'नम्बर पुष्टि गर्नुहोस्', en: 'Verify your number'),
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        const SizedBox(height: 6),
        Text(
          '${copy(ne: 'छ अङ्कको कोड लेख्नुहोस्।', en: 'Enter the six-digit code.')}\n${_destination.text.trim()}',
          style: Theme.of(context)
              .textTheme
              .bodyLarge
              ?.copyWith(color: context.colors.muted),
        ),
        const SizedBox(height: 28),
        TextFormField(
          key: const Key('sign-in-code'),
          controller: _code,
          enabled: !_busy,
          autofocus: true,
          // Six digits are the whole code: no button needed.
          onChanged: (value) {
            if (value.trim().length == 6) _submit();
          },
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          textAlign: TextAlign.center,
          maxLength: 6,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          style: TextStyle(
            fontSize: 24,
            letterSpacing: 12,
            color: context.colors.text,
          ),
          decoration: InputDecoration(
            labelText: copy(ne: 'पुष्टि कोड', en: 'Verification code'),
            counterText: '',
            hintText: '······',
          ),
          validator: (value) =>
              RegExp(r'^[0-9]{6}$').hasMatch(value?.trim() ?? '')
                  ? null
                  : copy(
                      ne: 'छ अङ्कको कोड लेख्नुहोस्।',
                      en: 'Enter the six-digit code.',
                    ),
        ),
        if (_email) ...[
          const SizedBox(height: 12),
          Text(
            copy(
              ne: 'कोड आएन? अनावश्यक इमेलको बाकस (Spam) हेर्नुहोस् वा इमेल बदल्नुहोस्।',
              en: 'No code? Check Spam or change your email.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final media = MediaQuery.of(context);
    final keyboardOpen = media.viewInsets.bottom > 0;
    final showWelcomeChrome = !widget.linkEmail &&
        (_step == _SignInStep.password || _step == _SignInStep.codeRequest);
    final availableHeight = media.size.height - media.viewInsets.bottom;
    final largeShort =
        media.textScaler.scale(10) >= 15 && availableHeight < 700;
    final photoHeight = !showWelcomeChrome
        ? 0.0
        : keyboardOpen || availableHeight < 520 || largeShort
            ? 0.0
            : (media.size.height -
                    (_step == _SignInStep.password ? 610 : 500))
                .clamp(120.0, 340.0);

    final submitKey = _step == _SignInStep.choosePassword
        ? const Key('new-password-save')
        : const Key('sign-in-submit');

    final submitLabel = _busy
        ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
        : switch (_step) {
            _SignInStep.password => copy(ne: 'साइन इन', en: 'Sign in'),
            _SignInStep.codeRequest =>
              copy(ne: 'कोड पठाउनुहोस्', en: 'Send code'),
            _SignInStep.codeVerify => copy(
                ne: 'पुष्टि गर्नुहोस्',
                en: widget.linkEmail ? 'Verify email' : 'Verify and sign in',
              ),
            _SignInStep.choosePassword => copy(ne: 'पासवर्ड राख्नुहोस्', en: 'Set password'),
          };

    // The phone's Back goes to the page before, keeping what was typed.
    final VoidCallback? back = switch (_step) {
      _SignInStep.codeVerify => _changeDestination,
      _SignInStep.codeRequest when _usePasswordMode => _backToPassword,
      // Already signed in by now: Back means "Later".
      _SignInStep.choosePassword => _finishSignIn,
      _ => null,
    };
    return PopScope(
      // Waiting for a code may be left at any time. A code being checked or a
      // password being saved is finished first.
      canPop: back == null || (_busy && _step == _SignInStep.codeRequest),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) back?.call();
      },
      // The photo starts with a pale sky: dark status bar icons over it in
      // both light and dark themes.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: photoHeight > 0
          ? pageBars(context).copyWith(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              statusBarBrightness: Brightness.light,
              systemNavigationBarColor:
                  Theme.of(context).brightness == Brightness.dark
                      ? context.colors.background
                      : null,
              systemNavigationBarIconBrightness:
                  Theme.of(context).brightness == Brightness.dark
                      ? Brightness.light
                      : Brightness.dark,
            )
          : pageBars(context),
      child: Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: showWelcomeChrome
          ? null
          : AppBar(
              title: widget.linkEmail
                  ? Text(copy(ne: 'इमेल जोड्नुहोस्', en: 'Link email'))
                  : null,
              actions: [
                if (widget.onLanguageSelected != null)
                  LanguageMenu(onSelected: widget.onLanguageSelected!),
              ],
            ),
      body: Column(
        children: [
          if (showWelcomeChrome) ...[
            _buildHeroPhoto(
              context,
              height: photoHeight,
              reduceMotion: reduceMotion,
            ),
            if (photoHeight == 0) SizedBox(height: media.padding.top),
          ],
          Expanded(
            child: SingleChildScrollView(
              // A new key starts each step at the top, with its heading.
              key: ValueKey('sign-in-page-${_step.name}'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                24,
                _typingTight(media) ? 2 : (showWelcomeChrome ? 8 : 12),
                24,
                24 + media.padding.bottom,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Form(
                    key: _form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.accountDeletionConfirmed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                accountDeletionLabels(
                                  nepali: context.usesNepali,
                                )['done']!,
                                key: const Key('account-deletion-confirmed'),
                              ),
                            ),
                          ),
                        if (!widget.linkEmail &&
                            !widget.accountDeletionConfirmed &&
                            widget.apiService.sessionEndReason != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _whyEnded(widget.apiService.sessionEndReason!),
                                key: const Key('session-ended-reason'),
                              ),
                            ),
                          ),
                        if (!widget.linkEmail)
                          ListenableBuilder(
                            listenable: widget.apiService.joinInvitation,
                            builder: (context, _) =>
                                widget.apiService.joinInvitation.token == null
                                    ? const SizedBox.shrink()
                                    : Container(
                                        key: const Key('sign-in-invited'),
                                        margin:
                                            const EdgeInsets.only(bottom: 16),
                                        padding: const EdgeInsets.all(16),
                                        decoration: BoxDecoration(
                                          color: context.colors.softPeach,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          copy(
                                            ne: 'तपाईंलाई निम्तो आएको छ। खोल्न साइन इन गर्नुहोस्।',
                                            en: 'You have an invitation. Sign in to open it.',
                                          ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyLarge,
                                        ),
                                      ),
                          ),
                        if (_step == _SignInStep.choosePassword)
                          _buildChoosePasswordFields(context)
                        else if (_step == _SignInStep.codeVerify)
                          _buildOtpFields(context)
                        else
                          _buildDestinationFields(context),
                        if (_error != null)
                          Container(
                            margin: const EdgeInsets.only(top: 14),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.softPeach,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppIcon(
                                    AppGlyph.warning,
                                    size: 18,
                                    color: context.colors.accent,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _error!,
                                      key: const Key('sign-in-error'),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: context.colors.text),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        SizedBox(height: _typingTight(media) ? 6 : 18),
                        FilledButton(
                          key: submitKey,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.sindoor,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(54),
                            padding: _typingTight(media)
                                ? const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 4)
                                : null,
                          ),
                          onPressed: _busy ? null : () => _submit(),
                          child: Text(submitLabel),
                        ),
                        if (_step == _SignInStep.password &&
                            _usePasswordMode) ...[
                          SizedBox(height: _typingTight(media) ? 0 : 8),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 4,
                            children: [
                              TextButton(style: context.redWords, 
                                key: const Key('sign-in-create'),
                                onPressed: _busy
                                    ? null
                                    : () => _openCodeFlow(forgot: false),
                                child: Text(
                                  copy(
                                    ne: 'नयाँ खाता बनाउनुहोस्',
                                    en: 'Create an account',
                                  ),
                                ),
                              ),
                              TextButton(style: context.redWords, 
                                key: const Key('sign-in-forgot'),
                                onPressed: _busy
                                    ? null
                                    : () => _openCodeFlow(forgot: true),
                                child: Text(
                                  copy(
                                    ne: 'पासवर्ड बिर्सनुभयो?',
                                    en: 'Forgot password?',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (_step == _SignInStep.codeRequest &&
                            _usePasswordMode)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: ListenableBuilder(
                              listenable: widget.apiService.joinInvitation,
                              builder: (context, _) {
                                final invited = !widget.linkEmail &&
                                    !_forgotFlow &&
                                    widget.apiService.joinInvitation.token !=
                                        null;
                                return TextButton(style: context.redWords, 
                                  key: const Key('sign-in-back-to-password'),
                                  onPressed: _busy ? null : _backToPassword,
                                  child: Text(
                                    invited
                                        ? copy(
                                            ne: 'मेरो खाता पहिले नै छ',
                                            en: 'I already have an account',
                                          )
                                        : copy(
                                            ne: 'पासवर्डबाट साइन इन गर्नुहोस्',
                                            en: 'Sign in with password',
                                          ),
                                  ),
                                );
                              },
                            ),
                          ),
                        if (_step == _SignInStep.codeRequest &&
                            _usePasswordMode &&
                            !_forgotFlow &&
                            !widget.linkEmail &&
                            _largeShort(media))
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: _codeLaterWords(context),
                          ),
                        if (_step == _SignInStep.choosePassword)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: TextButton(
                              key: const Key('new-password-later'),
                              onPressed: _busy ? null : _finishSignIn,
                              child: Text(copy(ne: 'पछि', en: 'Later')),
                            ),
                          ),
                        if (_step == _SignInStep.codeVerify)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              children: [
                                TextButton(style: context.redWords, 
                                  key: const Key('sign-in-resend'),
                                  onPressed: _busy || _cooldown > 0
                                      ? null
                                      : () => _submit(resend: true),
                                  child: Text(
                                    _cooldown > 0
                                        ? copy(
                                            ne: 'फेरि पठाउन ${localDigits('$_cooldown', nepali: true)} सेकेन्ड',
                                            en: 'Resend in $_cooldown s',
                                          )
                                        : copy(
                                            ne: 'कोड फेरि पठाउनुहोस्',
                                            en: 'Resend code',
                                          ),
                                  ),
                                ),
                                TextButton(style: context.redWords, 
                                  key: const Key('sign-in-change-destination'),
                                  onPressed: _busy ? null : _changeDestination,
                                  child: Text(
                                    _email
                                        ? copy(
                                            ne: 'इमेल बदल्नुहोस्',
                                            en: 'Change email',
                                          )
                                        : copy(
                                            ne: 'नम्बर बदल्नुहोस्',
                                            en: 'Change number',
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (showWelcomeChrome) ...[
                          if (_qrOffered) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const Key('sign-in-scan-qr'),
                              style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(56)),
                              onPressed: _busy ? null : _openQrScan,
                              icon: const AppIcon(AppGlyph.scan),
                              label: Text(
                                  copy(
                                      ne: 'परिवारको कोड स्क्यान गर्नुहोस्',
                                      en: 'Scan a family member’s code'),
                                  textAlign: TextAlign.center),
                            ),
                          ],
                          // With an invitation already waiting, the banner
                          // above says so.
                          if (_linkOffered)
                            ListenableBuilder(
                              listenable: widget.apiService.joinInvitation,
                              builder: (context, _) =>
                                  widget.apiService.joinInvitation.token != null
                                      ? const SizedBox.shrink()
                                      : _inviteLinkRow(context),
                            ),
                          const SizedBox(height: 8),
                          _buildInlineLanguageRow(context),
                          TextButton(style: context.redWords, 
                            key: const ValueKey('sign-in-help'),
                            onPressed: _busy
                                ? null
                                : () => Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(
                                        builder: (_) => HelpScreen(
                                          api: widget.apiService,
                                          onLanguageSelected:
                                              widget.onLanguageSelected,
                                        ),
                                      ),
                                    ),
                            child: Text(copy(ne: 'मद्दत', en: 'Help')),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    )));
  }
}
