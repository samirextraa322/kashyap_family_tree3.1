import 'package:flutter/material.dart';
import '../services/genealogy_api_service.dart';
import '../localization/launch_copy.dart';
import '../widgets/heritage.dart';
import 'member_account_screen.dart';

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
  bool _findFamilyOnOpen = false;
  bool _canFindFamily = false;
  String? _error;
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    _load();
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

  Future<void> _load() async {
    if (!_current) {
      return;
    }
    setState(() => _error = null);
    try {
      final profile = await widget.api.getMyProfile();
      if (!_current) {
        return;
      }
      final onboarding = profile['onboarding'];
      setState(() {
        _profile = profile;
        // Older APIs do not advertise onboarding; preserve rolling compatibility.
        _ready = onboarding is! Map ||
            onboarding['required'] != true ||
            onboarding['completed'] == true;
        _canFindFamily = onboarding is Map &&
            onboarding['completed'] == true &&
            onboarding['familyStatus'] == 'UNLINKED';
      });
    } catch (_) {
      if (_current) {
        setState(() => _error = context.launchText(
            ne: 'प्रोफाइल लोड भएन। फेरि प्रयास गर्नुहोस्।',
            en: 'Could not load your profile. Please retry.'));
      }
    }
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(
          body: Center(
              child: Text(context.launchText(
                  ne: 'सत्र बदलियो', en: 'Session changed'))));
    }
    if (_ready) {
      return widget.content(_findFamilyOnOpen, _canFindFamily);
    }
    if (_profile != null && _error == null) {
      return PersonalProfileOnboarding(
          api: widget.api,
          profile: _profile!,
          onCompleted: (alreadyLinked) {
            if (_current) {
              setState(() {
                _ready = true;
                _findFamilyOnOpen = !alreadyLinked;
                _canFindFamily = !alreadyLinked;
              });
            }
          },
          onLanguageSelected: widget.onLanguageSelected,
          onSignOut: widget.onSignOut);
    }
    return Scaffold(
        body: Center(
            child: Padding(
                padding: const EdgeInsets.all(24),
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!),
                        TextButton(
                            onPressed: _load,
                            child: Text(context.launchText(
                                ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry'))),
                        TextButton(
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
  String _language = 'ne';
  String _calendar = 'AD';
  String? _error;
  bool _busy = false;
  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    final personal = widget.profile['personalProfile'];
    if (personal is Map) {
      _name.text = personal['fullName']?.toString() ?? '';
      _language = personal['nameLanguage'] == 'en' ? 'en' : 'ne';
      _father.text = personal['fatherName']?.toString() ?? '';
      _mother.text = personal['motherName']?.toString() ?? '';
      final birth = personal['birthDate'];
      if (birth is Map) {
        _calendar = birth['calendar'] == 'BS' ? 'BS' : 'AD';
        _birth.text = birth['value']?.toString() ?? '';
      }
    }
  }

  String _birthValue(String input) => input.trim().replaceAllMapped(
      RegExp(r'[०-९]'),
      (match) => (match[0]!.codeUnitAt(0) - 0x0966).toString());

  String? _validateBirth(String? input) {
    final value = _birthValue(input ?? '');
    final copy = context.launchText;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return copy(
          ne: 'पूरा जन्ममिति YYYY-MM-DD ढाँचामा लेख्नुहोस्।',
          en: 'Enter your complete birth date in YYYY-MM-DD format.');
    }
    if (_calendar == 'BS') return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null ||
        parsed.year == 0 ||
        parsed.toIso8601String().substring(0, 10) != value) {
      return copy(
          ne: 'मान्य ईस्वी जन्ममिति लेख्नुहोस्।',
          en: 'Enter a valid Gregorian birth date.');
    }
    final nepalNow =
        DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 45));
    if (value.compareTo(nepalNow.toIso8601String().substring(0, 10)) > 0) {
      return copy(
          ne: 'जन्ममिति भविष्यको हुन सक्दैन।',
          en: 'Birth date cannot be in the future.');
    }
    return null;
  }

  Future<void> _save() async {
    if (!_current || _busy) {
      return;
    }
    final invalidFields = _form.currentState!.validateGranularly();
    if (invalidFields.isNotEmpty) {
      Scrollable.ensureVisible(invalidFields.first.context);
      return;
    }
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
          motherName: _mother.text.trim());
      if (_current) {
        widget.onCompleted(profile['onboarding']['familyStatus'] == 'LINKED');
      }
    } catch (error) {
      if (_current) {
        setState(() => _error = error is ApiRequestException &&
                error.statusCode == 503 &&
                _calendar == 'BS'
            ? context.launchText(
                ne:
                    'प्रमाणित विक्रम संवत् मिति उपलब्ध छैन। आफ्नो सही ईस्वी जन्ममिति थाहा भए मात्र ईस्वी रोज्नुहोस्।',
                en:
                    'Approved BS dates are unavailable. Choose AD only if you know your exact Gregorian birth date.')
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

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
        appBar: AppBar(
            title: Text(copy(ne: 'तपाईंको प्रोफाइल', en: 'Your profile')),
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
                  icon: const Icon(Icons.manage_accounts_outlined)),
              TextButton(
                  onPressed: _busy ? null : widget.onSignOut,
                  child: Text(copy(ne: 'साइन आउट', en: 'Sign out')))
            ]),
        body: SafeArea(
            child: HeritagePaper(
                child: Form(
                    key: _form,
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                  copy(
                                      ne: 'आफ्नो विवरण राख्नुहोस्',
                                      en: 'Complete your personal profile'),
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall),
                              const SizedBox(height: 12),
                              Text(copy(
                                  ne: 'सुरु गर्न आफ्नो पूरा नाम र जन्ममिति राख्नुहोस्। त्यसपछि परिवारको अभिलेख खोज्न वा समीक्षकको निमन्त्रणा प्रयोग गर्न सक्नुहुन्छ।',
                                  en: 'Start with your full name and birth date. Then you can search existing family records or use a reviewer’s invitation.')),
                              HeritageHeading(
                                copy(
                                    ne: 'तपाईंको खाताको विवरण',
                                    en: 'Your account details'),
                                icon: Icons.lock_outline,
                                subtitle: copy(
                                    ne: 'यो विवरण खाताका लागि हो। यसबाट वंशवृक्षमा नयाँ अभिलेख बन्दैन र परिवारसँग स्वतः जोडिँदैन।',
                                    en: 'Saving these details sets up your account. Your family connection is verified separately.'),
                              ),
                              const SizedBox(height: 20),
                              TextFormField(
                                  key: const Key('onboarding-name'),
                                  controller: _name,
                                  enabled: !_busy,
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
                              DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: _language,
                                  decoration: InputDecoration(
                                      labelText: copy(
                                          ne: 'नामको भाषा',
                                          en: 'Name language')),
                                  items: const [
                                    DropdownMenuItem(
                                        value: 'ne', child: Text('नेपाली')),
                                    DropdownMenuItem(
                                        value: 'en', child: Text('English'))
                                  ],
                                  onChanged: _busy
                                      ? null
                                      : (v) => setState(() => _language = v!)),
                              const SizedBox(height: 16),
                              DropdownButtonFormField<String>(
                                  isExpanded: true,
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
                                      : (v) => setState(() {
                                            _calendar = v!;
                                            _birth.clear();
                                            _error = null;
                                          })),
                              const SizedBox(height: 12),
                              TextFormField(
                                  key: const Key('onboarding-birth'),
                                  controller: _birth,
                                  enabled: !_busy,
                                  decoration: InputDecoration(
                                      labelText: copy(
                                          ne: 'जन्ममिति', en: 'Birth date'),
                                      hintText: 'YYYY-MM-DD'),
                                  validator: _validateBirth),
                              if (_calendar == 'BS')
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(copy(
                                      ne: 'विक्रम संवत् जन्ममिति पुष्टि गर्न स्वीकृत पात्रो आवश्यक छ। सही ईस्वी मिति थाहा भए मात्र प्रयोग गर्नुहोस्।',
                                      en: 'BS birth dates require approved calendar data. Use AD only if you know your exact Gregorian date.')),
                                ),
                              const SizedBox(height: 16),
                              ExpansionTile(
                                title: Text(copy(
                                    ne: 'परिवार पहिचानका लागि थप विवरण',
                                    en: 'Family clues (optional)')),
                                initiallyExpanded: _father.text.isNotEmpty ||
                                    _mother.text.isNotEmpty,
                                children: [
                                  Text(copy(
                                      ne: 'खोज सुरु गर्न चाहनुहुन्छ भने अभिभावकको नाम राख्नुहोस्। यो चरण पछि पनि गर्न सक्नुहुन्छ।',
                                      en: 'Add a parent’s name if it helps you start. You can skip this and search for any relative next.')),
                                  const SizedBox(height: 12),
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
                              if (_error != null)
                                Semantics(
                                    liveRegion: true,
                                    child: Text(_error!,
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error))),
                              const SizedBox(height: 16),
                              FilledButton(
                                  key: const Key('onboarding-save'),
                                  onPressed: _busy ? null : _save,
                                  child: Text(_busy
                                      ? copy(
                                          ne: 'सुरक्षित हुँदैछ…', en: 'Saving…')
                                      : copy(
                                          ne: 'सुरक्षित गरी परिवार खोज्नुहोस्',
                                          en: 'Save and find my family'))),
                            ]))))));
  }
}
