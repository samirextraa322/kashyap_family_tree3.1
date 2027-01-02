import 'package:flutter/material.dart';
import '../services/bs_calendar.dart';
import '../services/family_code_join.dart';
import '../widgets/date_typing.dart';
import '../services/calendar_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/home_preloader.dart';
import '../services/friendly_time.dart';
import '../services/friendly_error.dart';
import '../services/review_features.dart';
import '../localization/launch_copy.dart';
import '../localization/bs_calendar_labels.dart';
import '../theme/app_theme.dart';
import '../widgets/family_date_picker.dart';
import '../widgets/gender_choice.dart';
import '../widgets/look/app_icon.dart';
import '../services/relative_invitations.dart';
import 'family_code_join/half_approved_shell.dart';
import 'start/family_step.dart';
import '../widgets/old_account.dart';
import 'start/join_invitation_screen.dart';
import 'new_family/start_choice_screen.dart';
import 'start/start_family_screen.dart';
import 'member_account_screen.dart';
import '../widgets/look/quiet_loading.dart';

enum _Choice { asking, offered }

/// Runs after authentication/MFA. Self-reported details grant no family access.
class PersonalProfileGate extends StatefulWidget {
  const PersonalProfileGate(
      {super.key,
      required this.api,
      required this.content,
      required this.onSignOut,
      this.onLanguageSelected});
  final GenealogyApiService api;
  final Widget Function(bool findFamilyOnOpen, bool canFindFamily) content;
  final Future<void> Function() onSignOut;
  final ValueChanged<Locale>? onLanguageSelected;

  @override
  State<PersonalProfileGate> createState() => _PersonalProfileGateState();
}

class _PersonalProfileGateState extends State<PersonalProfileGate> {
  late final int _session;
  Map<String, dynamic>? _profile;
  bool _ready = false;
  bool _canFindFamily = false;
  // Only set by a save in this run, so the family step is offered once.
  bool _showFamilyStep = false;
  /// A newcomer holding a join link is not asked whether they were invited.
  bool _leftStepForLink = false;
  bool _findMyself = false;
  FamilyCodeJoinRequest? _waitingCodeJoin;
  bool _checkingWaiting = false;

  /// What comes before the family step for a newcomer, when starting a family
  /// is on: asked, then offered. Null is the family step as it always was.
  _Choice? _choice;

  /// They chose "My family invited me", so the next page has a way back.
  bool _saidInvited = false;
  String? _error;
  /// The link last put on screen, so closing it does not open it again.
  int _offeredLink = 0;
  bool _linkOpen = false;
  int _loadRequest = 0;
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    widget.api.joinInvitation.addListener(_offerInvitation);
    widget.api.joinedByCode.addListener(_joinedByCode);
    familyCodeJoinStatusPulse.addListener(_checkWaitingCodeJoin);
    _load();
  }

  /// Opens the invitation this phone was opened with, once the member's own
  /// details are saved.
  Future<void> _offerInvitation() async {
    final link = widget.api.joinInvitation;
    if (!_current || !_ready || _linkOpen || link.token == null) return;
    if (link.serial == _offeredLink) return;
    _linkOpen = true;
    try {
      if (!await widget.api.relativeInvitesOn()) {
        // This server cannot open the link, so the question is asked after all.
        if (_current && _leftStepForLink) {
          setState(() {
            _leftStepForLink = false;
            _showFamilyStep = true;
          });
        }
        return;
      }
      final token = link.token;
      if (!mounted || !_current || token == null) return;
      _offeredLink = link.serial;
      final asked = await Navigator.of(context).push<bool>(MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => JoinInvitationScreen(api: widget.api, token: token)));
      if (!_current || asked != true) return;
      // Home now says who was asked, so nothing else is offered first.
      setState(() {
        _showFamilyStep = false;
        _homeEpoch++;
      });
    } finally {
      _linkOpen = false;
    }
    // Another link may have arrived while this one was open.
    if (_current) await _offerInvitation();
  }

  /// Asks whether starting a family is on. Unread means off, and a slow
  /// answer is not waited for.
  Future<void> _askChoice() async {
    final offered = await widget.api
        .capabilities()
        .timeout(const Duration(seconds: 4), onTimeout: () => Capabilities.none);
    if (!_current || _choice != _Choice.asking) return;
    setState(
        () => _choice = offered.familiesStart ? _Choice.offered : null);
  }

  void _leaveFamilyStep() {
    if (_current) setState(() => _showFamilyStep = false);
  }

  Future<void> _startFamily() async {
    final said = await openStartFamily(context, widget.api,
        onSignOut: widget.onSignOut);
    if (_current && said == joinInstead) setState(() => _choice = null);
  }

  /// Changes when Home must ask the server again.
  int _homeEpoch = 0;

  /// The account has its place now: Home is built again.
  void _joinedByCode() {
    if (!_current) return;
    setState(() {
      _showFamilyStep = false;
      _canFindFamily = false;
      _findMyself = false;
      _homeEpoch++;
    });
  }

  void _changed() {
    if (mounted && !_current) {
      setState(() {
        _profile = null;
        _ready = false;
        _error = null;
      });
    }
  }

  // Older APIs do not advertise onboarding; preserve rolling compatibility.
  static bool _done(Object? onboarding) =>
      onboarding is! Map ||
      onboarding['required'] != true ||
      onboarding['completed'] == true;

  void _use(Map<String, dynamic> profile) {
    final onboarding = profile['onboarding'];
    setState(() {
      if (!_ready || (!_canFindFamily && onboarding is Map &&
          onboarding['familyStatus'] == 'UNLINKED')) {
        _checkingWaiting = true;
      }
      _profile = profile;
      _ready = _done(onboarding);
      _canFindFamily = onboarding is Map &&
          onboarding['completed'] == true &&
          onboarding['familyStatus'] == 'UNLINKED';
    });
    _offerInvitation();
    if (_canFindFamily) {
      _checkWaitingCodeJoin();
    } else {
      _checkingWaiting = false;
      if (_ready) widget.api.lastSeen.remove(_waitingKey);
      if (_waitingCodeJoin != null) setState(() => _waitingCodeJoin = null);
    }
  }

  /// The request last seen waiting, so a slow or silent server does not send
  /// somebody back to "did your family invite you?".
  static const _waitingKey = '/family-code-join/waiting';

  Future<void> _checkWaitingCodeJoin() async {
    if (!_current || !_ready) return;
    try {
      final saved = await widget.api.lastSeen.get(_waitingKey);
      if (!_current) return;
      final kept = saved?.value;
      if (kept is Map && _canFindFamily && _waitingCodeJoin == null) {
        setState(
            () => _waitingCodeJoin = FamilyCodeJoinRequest.fromJson(kept));
      }
      final caps = await widget.api.capabilities();
      // With a copy kept, the request itself is asked for: no answer keeps it.
      if (!_current || (!caps.familyCodeJoin && kept == null)) return;
      final items = await loadMyFamilyCodeJoinRequests(widget.api);
      if (!_current) return;
      final waiting = items.where((r) => r.status.isWaiting).firstOrNull;
      if (waiting == null) {
        widget.api.lastSeen.remove(_waitingKey);
      } else {
        widget.api.lastSeen.put(_waitingKey, waiting.toSavedCopy());
      }
      if (waiting != null && !_canFindFamily) {
        // An approval may just have been undone: refresh profile cleanly so
        // the account falls back to the half-approved shell with no error.
        try {
          final profile = await widget.api.getMyProfile();
          if (!_current) return;
          final onboarding = profile['onboarding'];
          final unlinked = onboarding is Map &&
              onboarding['completed'] == true &&
              onboarding['familyStatus'] == 'UNLINKED';
          if (unlinked) {
            setState(() {
              _profile = profile;
              _canFindFamily = true;
              _waitingCodeJoin = waiting;
            });
            return;
          }
        } catch (_) {
          // Stay calm if the profile refresh fails transiently.
          return;
        }
      }
      if (waiting?.id != _waitingCodeJoin?.id ||
          waiting?.status != _waitingCodeJoin?.status ||
          waiting?.reviewState != _waitingCodeJoin?.reviewState) {
        setState(() => _waitingCodeJoin = waiting);
      }
    } catch (error) {
      if (_current && const {403, 404, 410}.contains(failureStatus(error))) {
        widget.api.lastSeen.remove(_waitingKey);
        if (_waitingCodeJoin != null) setState(() => _waitingCodeJoin = null);
      }
      // Never break startup if the optional route fails or is absent.
    } finally {
      if (_current) setState(() => _checkingWaiting = false);
    }
  }

  Future<void> _load() async {
    if (!_current) {
      return;
    }
    final request = ++_loadRequest;
    setState(() => _error = null);
    // Someone who finished signing up sees the app at once.
    final saved = await widget.api.lastSeen.get('/profile/me');
    if (!_current || request != _loadRequest) return;
    if (saved != null && _done(saved.value['onboarding'])) {
      _use(Map<String, dynamic>.from(saved.value as Map));
    }
    try {
      final profile = await HomePreloader.of(widget.api)
          .myProfile(refresh: request > 1);
      if (!_current || request != _loadRequest) {
        return;
      }
      _use(profile);
    } catch (error) {
      if (request != _loadRequest) return;
      if (_current &&
          _ready &&
          !const {403, 404}.contains(failureStatus(error))) {
        return; // The screens say for themselves that they show a saved copy.
      }
      if (_current) {
        _ready = false;
        setState(() => _error = context.launchText(
            ne: 'प्रोफाइल लोड भएन। फेरि प्रयास गर्नुहोस्।',
            en: 'Could not load your profile. Please retry.'));
      }
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    widget.api.joinInvitation.removeListener(_offerInvitation);
    widget.api.joinedByCode.removeListener(_joinedByCode);
    familyCodeJoinStatusPulse.removeListener(_checkWaitingCodeJoin);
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
    if (_checkingWaiting && _waitingCodeJoin == null && _canFindFamily) {
      return const StartPage();
    }
    // Somebody holding an invitation is never led away from it.
    if (_showFamilyStep &&
        _choice != null &&
        _canFindFamily &&
        widget.api.joinInvitation.token == null) {
      if (_choice == _Choice.asking) return const StartPage();
      final language = widget.onLanguageSelected;
      return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _leaveFamilyStep();
          },
          child: StartChoiceScreen(
              onInvited: () => setState(() {
                    _choice = null;
                    _saidInvited = true;
                  }),
              onStartNew: _startFamily,
              onLater: _leaveFamilyStep,
              onChangeLanguage: language == null
                  ? null
                  : () => language(Locale(context.usesNepali ? 'en' : 'ne'))));
    }
    if (_showFamilyStep) {
      return FamilyStep(
          api: widget.api,
          canAddChild: !_canFindFamily,
          onBack: _saidInvited && _canFindFamily
              ? () {
                  if (!_current) return;
                  setState(() {
                    _saidInvited = false;
                    _choice = _Choice.offered;
                  });
                }
              : null,
          onFind: () {
            if (_current) {
              setState(() {
                _findMyself = true;
                _showFamilyStep = false;
              });
            }
          },
          onDone: () {
            if (_current) setState(() => _showFamilyStep = false);
          });
    }
    if (_ready && _waitingCodeJoin != null && _canFindFamily) {
      return HalfApprovedShell(
        key: ValueKey('fcjoin-shell-${_waitingCodeJoin!.id}'),
        api: widget.api,
        initialRequest: _waitingCodeJoin!,
        onLanguageSelected: widget.onLanguageSelected,
        onSignOut: widget.onSignOut,
        onApproved: () {
          if (!_current) return;
          widget.api.lastSeen.remove(_waitingKey);
          setState(() {
            _waitingCodeJoin = null;
            _homeEpoch++;
          });
          _load();
        },
        onEnded: (_) {
          if (!_current) return;
          widget.api.lastSeen.remove(_waitingKey);
          setState(() {
            _waitingCodeJoin = null;
            _homeEpoch++;
          });
          _load();
        },
      );
    }
    if (_ready) {
      return KeyedSubtree(
          key: ValueKey(_homeEpoch),
          child: widget.content(_findMyself, _canFindFamily));
    }
    if (_profile != null && _error == null) {
      return PersonalProfileOnboarding(
          api: widget.api,
          profile: _profile!,
          onCompleted: (alreadyLinked) {
            if (_current) {
              setState(() {
                _ready = true;
                _leftStepForLink =
                    !alreadyLinked && widget.api.joinInvitation.token != null;
                _showFamilyStep = !_leftStepForLink;
                _canFindFamily = !alreadyLinked;
                _choice = !alreadyLinked && !_leftStepForLink
                    ? _Choice.asking
                    : null;
              });
              if (_choice != null) _askChoice();
              _offerInvitation();
            }
          },
          onLanguageSelected: widget.onLanguageSelected,
          onSignOut: widget.onSignOut);
    }
    if (_error == null) return StartPage(onRetry: _load);
    return Scaffold(
        body: Center(
            child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!),
                        TextButton(style: context.redWords, 
                            onPressed: _load,
                            child: Text(context.launchText(
                                ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry'))),
                        TextButton(style: context.redWords, 
                            onPressed: widget.onSignOut,
                            child: Text(context.launchText(
                                ne: 'साइन आउट', en: 'Sign out')))
                      ]))));
  }
}

class PersonalProfileOnboarding extends StatefulWidget {
  const PersonalProfileOnboarding(
      {super.key,
      required this.api,
      required this.profile,
      required this.onCompleted,
      required this.onSignOut,
      this.onLanguageSelected});
  final GenealogyApiService api;
  final Map<String, dynamic> profile;
  final ValueChanged<bool> onCompleted;
  final Future<void> Function() onSignOut;
  final ValueChanged<Locale>? onLanguageSelected;

  @override
  State<PersonalProfileOnboarding> createState() =>
      _PersonalProfileOnboardingState();
}

class _PersonalProfileOnboardingState extends State<PersonalProfileOnboarding> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _birth = TextEditingController();
  final _father = TextEditingController();
  final _mother = TextEditingController();
  late final int _session;
  /// Read from the letters typed, so nobody is asked.
  String get _language =>
      RegExp(r'[\u0904-\u0939\u0958-\u0961\u0972-\u097F]').hasMatch(_name.text)
          ? 'ne'
          : 'en';
  String _calendar = 'AD';

  /// Null until the person says; never filled in from the name.
  String? _gender;

  /// True once the server says it accepts Nepali birth dates.
  bool _bsApproved = false;
  String? _error;
  bool _busy = false;
  int _step = 0;
  /// Name, then birth date. The photo is asked for later, on Home.
  static const _steps = 2;
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  /// Typed but not yet saved, so going back or closing the app keeps it.
  static const _draftKey = 'draft/onboarding';
  bool _keepDraft = false;

  List<TextEditingController> get _typed => [_name, _birth, _father, _mother];

  Future<void> _restoreDraft() async {
    final before = [for (final field in _typed) field.text];
    final saved = await widget.api.lastSeen.get(_draftKey);
    if (!_current) return;
    final draft = saved?.value;
    final untouched = [
      for (var i = 0; i < before.length; i++) _typed[i].text == before[i]
    ].every((same) => same);
    if (draft is Map && untouched) {
      setState(() {
        _name.text = draft['name']?.toString() ?? '';
        _birth.text = draft['birth']?.toString() ?? '';
        _father.text = draft['father']?.toString() ?? '';
        _mother.text = draft['mother']?.toString() ?? '';
        _calendar = draft['calendar'] == 'BS' ? 'BS' : 'AD';
        _gender = draft['gender']?.toString();
        // The same step again, once the name before it is there.
        if (draft['step'] == 1 && _name.text.trim().isNotEmpty) _step = 1;
      });
    }
    _keepDraft = true;
    for (final field in _typed) {
      field.addListener(_storeDraft);
    }
    // Anything typed while the draft was being read.
    if (!untouched) _storeDraft();
  }

  void _storeDraft() {
    if (!_keepDraft || !_current) return;
    if (_typed.every((field) => field.text.isEmpty) && _gender == null) {
      widget.api.lastSeen.remove(_draftKey);
      return;
    }
    widget.api.lastSeen.put(_draftKey, {
      'name': _name.text,
      'birth': _birth.text,
      'father': _father.text,
      'mother': _mother.text,
      'calendar': _calendar,
      if (_gender != null) 'gender': _gender,
      'step': _step,
    });
  }

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    final personal = widget.profile['personalProfile'];
    if (personal is Map) {
      _name.text = personal['fullName']?.toString() ?? '';
      _father.text = personal['fatherName']?.toString() ?? '';
      _mother.text = personal['motherName']?.toString() ?? '';
      _gender = personal['gender']?.toString();
      final birth = personal['birthDate'];
      if (birth is Map) {
        _calendar = birth['calendar'] == 'BS' ? 'BS' : 'AD';
        _birth.text = birth['value']?.toString() ?? '';
      }
    }
    _restoreDraft();
    _checkBs();
  }

  /// Most families remember the Nepali date, so it comes first when accepted.
  Future<void> _checkBs() async {
    final Capabilities capabilities;
    try {
      capabilities = await widget.api.capabilities();
    } catch (_) {
      return;
    }
    if (!mounted || !_current || !capabilities.bsConversionApproved) return;
    setState(() {
      _bsApproved = true;
      if (_birth.text.isEmpty) _calendar = 'BS';
    });
  }

  String _birthValue(String input) => input.trim().replaceAllMapped(
      RegExp(r'[०-९]'),
      (match) => (match[0]!.codeUnitAt(0) - 0x0966).toString());

  String _formatAdIso(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _pickBirthDate() async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    final normalized = _birthValue(_birth.text);
    final initial = _calendar == 'BS'
        ? BsDay.parse(normalized)?.ad
        : parseIsoDateOnly(normalized);
    final nepalNow = nepalWallClock(DateTime.now());
    final today = DateTime.utc(nepalNow.year, nepalNow.month, nepalNow.day);

    final picked = await showFamilyDatePicker(
      context,
      initial: initial,
      first: DateTime.utc(1900, 1, 1),
      last: today,
      startInBs: _calendar == 'BS',
      startWithYear: true,
      title: copy(ne: 'जन्ममिति छान्नुहोस्', en: 'Choose birth date'),
    );
    if (!_current || picked == null) return;
    setState(() {
      if (_calendar == 'BS') {
        final bs = picked.bs ?? BsDay.fromAd(picked.ad);
        if (bs != null) {
          _birth.text = bs.iso;
        } else {
          _calendar = 'AD';
          _birth.text = _formatAdIso(picked.ad);
        }
      } else {
        _birth.text = _formatAdIso(picked.ad);
      }
      _error = null;
    });
  }

  String? _validateBirth(String? input) {
    final value = _birthValue(input ?? '');
    final copy = context.launchText;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return copy(
          ne: 'साल, महिना र दिन तीनै लेख्नुहोस्।',
          en: 'Enter your complete birth date: year, month and day.');
    }
    if (_calendar == 'BS') return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null ||
        parsed.year == 0 ||
        parsed.toIso8601String().substring(0, 10) != value) {
      return copy(
          ne: 'यो मिति हुँदैन। फेरि हेर्नुहोस्।',
          en: 'This date does not exist. Please check it.');
    }
    final nepalNow =
        DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 45));
    if (value.compareTo(nepalNow.toIso8601String().substring(0, 10)) > 0) {
      return copy(
          ne: 'यो मिति आउन बाँकी छ। यो वि.सं. हो भने माथि विक्रम संवत् छान्नुहोस्।',
          en: 'This date is in the future. If it is a Nepali date, choose BS above.');
    }
    return null;
  }

  /// Checks only the fields on the current step before moving on.
  void _next() {
    if (!_current || _busy) return;
    final invalidFields = _form.currentState!.validateGranularly();
    if (invalidFields.isNotEmpty) {
      Scrollable.ensureVisible(invalidFields.first.context);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _step++;
      _error = null;
    });
    _storeDraft();
  }

  void _back() {
    if (!_current || _busy || _step == 0) return;
    FocusScope.of(context).unfocus();
    setState(() => _step--);
    _storeDraft();
  }

  Future<void> _save() async {
    if (!_current || _busy) {
      return;
    }
    if (_form.currentState!.validateGranularly().isNotEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final profile = await widget.api.completePersonalProfile(
          fullName: _name.text.trim(),
          nameLanguage: _language,
          calendar: _calendar,
          birthDate: _birthValue(_birth.text),
          fatherName: _father.text.trim(),
          motherName: _mother.text.trim(),
          gender: _gender);
      _keepDraft = false;
      await widget.api.lastSeen.remove(_draftKey);
      if (_current) {
        widget.onCompleted(profile['onboarding']['familyStatus'] == 'LINKED');
      }
    } catch (error) {
      if (_current) {
        setState(() => _error = isConnectionProblem(error)
            ? offlineMessage(nepali: context.usesNepali)
            : error is ApiRequestException && error.errorCode == 'MINOR_BIRTH_DATE_LOCKED'
            ? friendlyError(error, nepali: context.usesNepali)
            : error is ApiRequestException &&
                const {400, 503}.contains(error.statusCode) &&
                _calendar == 'BS'
            ? context.launchText(
                ne: 'यो वि.सं. मिति सुरक्षित गर्न सकिएन। सही ईस्वी मिति थाहा भए त्यो लेख्नुहोस्।',
                en: 'This BS date could not be saved. Use AD if you know your exact AD date.')
            : context.launchText(
                ne: 'प्रोफाइल सुरक्षित भएन। विवरण जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'Profile was not saved. Check your details and retry.'));
      }
    } finally {
      if (_current) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _birth.dispose();
    _father.dispose();
    _mother.dispose();
    super.dispose();
  }

  List<Widget> _nameStep(BuildContext context) {
    final copy = context.launchText;
    return [
      Text(copy(ne: 'तपाईंको नाम', en: 'Your name'),
          style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      TextFormField(
          key: const Key('onboarding-name'),
          controller: _name,
          enabled: !_busy,
          autofocus: _name.text.isEmpty,
          textInputAction: TextInputAction.next,
          onFieldSubmitted: (_) => _next(),
          maxLength: 200,
          decoration: InputDecoration(
              labelText:
                  copy(ne: 'पूरा नाम', en: 'Full name'),
              counterText: ''),
          validator: (v) =>
              v == null || v.trim().isEmpty
                  ? copy(
                      ne: 'पूरा नाम आवश्यक छ',
                      en: 'Full name is required')
                  : null),
      const SizedBox(height: 16),
      GenderChoice(
          value: _gender,
          onChanged: _busy
              ? null
              : (value) {
                  setState(() => _gender = value);
                  _storeDraft();
                }),
      const SizedBox(height: 16),
      ExpansionTile(
        title: Text(copy(
            ne: 'आमाबुबाको नाम (चाहनुहुन्छ भने)',
            en: 'Parents’ names (if you wish)')),
        initiallyExpanded: _father.text.isNotEmpty ||
            _mother.text.isNotEmpty,
        children: [
          TextFormField(
              key: const Key('onboarding-father'),
              controller: _father,
              enabled: !_busy,
              maxLength: 200,
              decoration: InputDecoration(
                  labelText: copy(
                      ne: 'बुबाको नाम',
                      en: 'Father’s name'),
                  counterText: '')),
          const SizedBox(height: 12),
          TextFormField(
              key: const Key('onboarding-mother'),
              controller: _mother,
              enabled: !_busy,
              maxLength: 200,
              decoration: InputDecoration(
                  labelText: copy(
                      ne: 'आमाको नाम',
                      en: 'Mother’s name'),
                  counterText: '')),
        ],
      ),
          ];
  }

  List<Widget> _birthStep(BuildContext context) {
    final copy = context.launchText;
    final parsedAd =
        _calendar == 'AD' ? parseIsoDateOnly(_birthValue(_birth.text)) : null;
    final matchingBs = parsedAd == null ? null : BsDay.fromAd(parsedAd);
    return [
      Text(copy(ne: 'तपाईंको जन्ममिति', en: 'Your birth date'),
          style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      DropdownButtonFormField<String>(
          isExpanded: true,
          // A dense choice is only as tall as its letter size, which cuts the
          // bottom of large Nepali letters. Usual text stays as it was.
          isDense: MediaQuery.textScalerOf(context).scale(16) <= 21,
          itemHeight: MediaQuery.textScalerOf(context).scale(16) <= 21
              ? kMinInteractiveDimension
              : null,
          key: ValueKey('birth-calendar-$_calendar'),
          initialValue: _calendar,
          decoration: InputDecoration(
              labelText: copy(
                  ne: 'जन्ममितिको पात्रो',
                  en: 'Birth date calendar')),
          items: [
            DropdownMenuItem(
                value: 'AD',
                child: Text(copy(
                    ne: 'ईस्वी संवत्',
                    en: 'AD (Gregorian)'))),
            DropdownMenuItem(
                value: 'BS',
                child: Text(copy(
                    ne: 'विक्रम संवत्',
                    en: 'BS (Bikram Sambat)')))
          ],
          onChanged: _busy
              ? null
              : (v) {
                  setState(() {
                    _calendar = v!;
                    _birth.clear();
                    _error = null;
                  });
                  _storeDraft();
                }),
      const SizedBox(height: 12),
      TextFormField(
          key: const Key('onboarding-birth'),
          controller: _birth,
          enabled: !_busy,
          autofocus: _birth.text.isEmpty,
          onFieldSubmitted: (_) => _save(),
          textInputAction: TextInputAction.done,
          keyboardType: TextInputType.number,
          inputFormatters: dateTyping,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
              labelText: copy(
                  ne: 'जन्ममिति', en: 'Birth date'),
              hintText: dateTypingHint(context, bs: _calendar == 'BS'),
              // The example is the help; half of it is no help.
              hintMaxLines: 3,
              // Once typed, the box is no taller than what was typed.
              maintainHintSize: false,
              helper: TypedDateWords(_birth, bs: _calendar == 'BS'),
              suffixIcon: IconButton(
                key: const Key('onboarding-birth-date-pick'),
                tooltip:
                    copy(ne: 'पात्रोबाट छान्नुहोस्', en: 'Pick from calendar'),
                icon: const AppIcon(AppGlyph.calendar),
                onPressed: _busy ? null : _pickBirthDate,
              )),
          validator: _validateBirth),
      if (matchingBs != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            context.bsDate(matchingBs),
            key: const Key('onboarding-birth-bs-match'),
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: context.colors.muted),
          ),
        ),
      if (_calendar == 'BS' && !_bsApproved)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(copy(
              ne: 'वि.सं. जन्ममिति अहिले सुरक्षित गर्न मिल्दैन। सही ईस्वी मिति थाहा भए त्यो लेख्नुहोस्।',
              en: 'Nepali (BS) birth dates cannot be saved yet. Use AD if you know your exact AD date.')),
        ),
      const SizedBox(height: 16),
      ListenableBuilder(
        listenable: widget.api.joinInvitation,
        builder: (context, _) => widget.api.joinInvitation.token != null
            ? const SizedBox.shrink()
            : Text(
                copy(
                    ne: 'यो तपाईंको खाताको विवरण हो। परिवारसँग जोडिन अर्को व्यक्तिले पुष्टि गर्नुपर्छ।',
                    en: 'This sets up your account. Someone in the family confirms before you are connected.'),
                style: Theme.of(context).textTheme.bodySmall),
      ),
          ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final last = _step == _steps - 1;
    final progress = copy(
        ne: '${context.bsNumber(_steps)} मध्ये ${context.bsNumber(_step + 1)}',
        en: '${_step + 1} of $_steps');
    return PopScope(
        canPop: _step == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Scaffold(
        appBar: AppBar(
            // Each page names itself; a title here only got cut off.
            actions: [
              IconButton(
                  tooltip:
                      copy(ne: 'खाता र गोपनीयता', en: 'Account and privacy'),
                  onPressed: _busy
                      ? null
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => MemberAccountScreen(
                                  api: widget.api,
                                  onLanguageSelected: widget.onLanguageSelected,
                                  onSignOut: widget.onSignOut))),
                  icon: const AppIcon(AppGlyph.idCard)),
              TextButton(style: context.redWords, 
                  onPressed: _busy ? null : widget.onSignOut,
                  child: Text(copy(ne: 'साइन आउट', en: 'Sign out')))
            ]),
        body: SafeArea(
            child: Form(
                key: _form,
                child: SingleChildScrollView(
                    // A new key starts each step at the top.
                    key: ValueKey('onboarding-step-$_step'),
                    padding: const EdgeInsets.all(24),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(progress,
                              style: Theme.of(context).textTheme.bodySmall),
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: (_step + 1) / _steps,
                              minHeight: 6,
                              backgroundColor: context.colors.stone,
                              color: context.colors.accent,
                              semanticsLabel: progress,
                            ),
                          ),
                          const SizedBox(height: 24),
                          ListenableBuilder(
                            listenable: widget.api.joinInvitation,
                            builder: (context, _) =>
                                widget.api.joinInvitation.token == null
                                    ? const SizedBox.shrink()
                                    : Container(
                                        key: const Key('onboarding-invited'),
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
                                            ne: 'तपाईंलाई निम्तो आएको छ। यो विवरण भरेपछि निम्तो खुल्नेछ।',
                                            en: 'You have an invitation. It opens right after these details.',
                                          ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyLarge,
                                        ),
                                      ),
                          ),
                          ...switch (_step) {
                            0 => _nameStep(context),
                            _ => _birthStep(context),
                          },
                          if (_error != null)
                            Container(
                              margin: const EdgeInsets.only(top: 12),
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
                                child: Text(
                                  _error!,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: context.colors.accent),
                                ),
                              ),
                            ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                              key: Key(last
                                  ? 'onboarding-save'
                                  : 'onboarding-next'),
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52)),
                              onPressed: _busy
                                  ? null
                                  : last
                                      ? _save
                                      : _next,
                              icon: last
                                  ? const AppIcon(
                                      AppGlyph.check,
                                      size: 20,
                                      color: Colors.white,
                                    )
                                  : const AppIcon(AppGlyph.forward),
                              label: Text(!last
                                  ? copy(ne: 'अगाडि', en: 'Next')
                                  : _busy
                                      ? copy(
                                          ne: 'सुरक्षित हुँदैछ…',
                                          en: 'Saving…')
                                      : copy(
                                          ne: 'राख्नुहोस्',
                                          en: 'Save'))),
                          // Said before anything is typed: a new number or
                          // e-mail has made a new, empty account.
                          if (_step == 0) ...[
                            const SizedBox(height: 8),
                            TextButton(style: context.redWords, 
                                key: const Key('onboarding-used-before'),
                                onPressed: _busy
                                    ? null
                                    : () => showOldAccountHelp(context,
                                        api: widget.api,
                                        onSignOut: widget.onSignOut,
                                        canAsk: false),
                                child: Text(
                                    copy(
                                        ne: 'पहिले पनि एप चलाएको थिएँ',
                                        en: 'I used the app before'),
                                    textAlign: TextAlign.center)),
                          ],
                          if (_step > 0) ...[
                            const SizedBox(height: 8),
                            TextButton.icon(
                                key: const Key('onboarding-back'),
                                style: TextButton.styleFrom(
                                    foregroundColor: context.colors.muted,
                                    minimumSize: const Size.fromHeight(48)),
                                onPressed: _busy ? null : _back,
                                icon: AppIcon(
                                  AppGlyph.back,
                                  size: 20,
                                  color: context.colors.muted,
                                ),
                                label: Text(copy(ne: 'पछाडि', en: 'Back'))),
                          ],
                        ]))))));
  }
}
