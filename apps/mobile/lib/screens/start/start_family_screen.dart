import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../models/person.dart';
import '../../services/families.dart';
import '../../services/family_code_join.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/notification_invite.dart';
import '../add_close_family_screen.dart';
import '../community/community_photo.dart' show communityUploadId;
import '../new_family/family_name_screen.dart';
import '../new_family/family_photo_place_screen.dart';
import '../new_family/first_people_screen.dart';
import '../new_family/new_family_draft.dart';
import '../personal_profile_onboarding.dart';
import 'waiting_screen.dart';

/// What [StartFamilyScreen] answers when the person chose to join instead.
const joinInstead = 'join';

/// Offers the pages that start a family. Answers [joinInstead] or nothing.
Future<String?> openStartFamily(BuildContext context, GenealogyApiService api,
        {Future<void> Function()? onSignOut}) =>
    Navigator.push<String>(
        context,
        MaterialPageRoute<String>(
            builder: (_) =>
                StartFamilyScreen(api: api, onSignOut: onSignOut)));

enum _Step { opening, failed, refused, name, place, people }

/// Name, home place, then the first people. The family is made after the place,
/// with one id that stays the same however often it has to be sent.
class StartFamilyScreen extends StatefulWidget {
  const StartFamilyScreen({super.key, required this.api, this.onSignOut});

  final GenealogyApiService api;
  final Future<void> Function()? onSignOut;

  @override
  State<StartFamilyScreen> createState() => _StartFamilyScreenState();
}

class _StartFamilyScreenState extends State<StartFamilyScreen> {
  late final int _session;
  late final int _links;
  _Step _step = _Step.opening;
  String _name = '', _place = '';
  String? _refusal, _nameProblem, _placeProblem, _openProblem;
  bool _sending = false;

  Family? _family;
  PersonDetail? _me;
  bool _peopleFailed = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _links = widget.api.joinInvitation.serial;
    widget.api.sessionChanges.addListener(_changed);
    widget.api.joinInvitation.addListener(_invited);
    _open();
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    widget.api.joinInvitation.removeListener(_invited);
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) setState(() {});
  }

  /// An invitation arrived while these pages were open: they make way for it.
  void _invited() {
    if (!_current ||
        _sending ||
        _step == _Step.people ||
        widget.api.joinInvitation.serial == _links ||
        widget.api.joinInvitation.token == null) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null) Navigator.of(context).removeRoute(route);
  }

  Future<void> _open() async {
    setState(() {
      _step = _Step.opening;
      _openProblem = null;
    });
    try {
      final mine = await loadMyFamilies(widget.api);
      if (!_current) return;
      // Sent before and never answered: it was made after all.
      final pending = await widget.api.lastSeen.get(startFamilyKey);
      if (!_current) return;
      if (pending != null && mine.active != null) {
        await _started(mine.active!);
      } else if (mine.canStart) {
        setState(() => _step = _Step.name);
      } else {
        setState(() {
          _refusal = mine.cannotStart;
          _step = _Step.refused;
        });
      }
    } catch (error) {
      if (!_current) return;
      setState(() {
        _openProblem = familyError(error, nepali: context.usesNepali);
        _step = _Step.failed;
      });
    }
  }

  Future<void> _start() async {
    if (!_current || _sending) return;
    setState(() {
      _sending = true;
      _placeProblem = null;
    });
    try {
      final saved = await widget.api.lastSeen.get(startFamilyKey);
      if (!_current) return;
      final kept = saved?.value;
      final id = kept is String ? kept : communityUploadId();
      await widget.api.lastSeen.put(startFamilyKey, id);
      if (!_current) return;
      final answer = await widget.api.requestJson('/families',
          method: 'POST',
          boundAccountId: widget.api.chatAccountId,
          data: {
            'clientRequestId': id,
            if (_name.isNotEmpty) ...familyNameFields(_name),
            if (_place.isNotEmpty) 'originPlace': _place,
          });
      if (!_current) return;
      if (answer is! Map || answer['familyId'] is! String) {
        throw const FormatException('Unexpected family answer');
      }
      var family = Family.fromJson(answer);
      family = await _asTyped(family);
      if (!_current) return;
      await _started(family);
    } catch (error) {
      if (!_current) return;
      _refused(error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// An earlier try may have made the family with other words than are on the
  /// screen now; what is on the screen is what was meant.
  Future<Family> _asTyped(Family family) async {
    final nameDiffers = _name.isNotEmpty &&
        family.nameNepali != _name &&
        family.nameEnglish != _name;
    final placeDiffers = (family.originPlace ?? '') != _place;
    if (!nameDiffers && !placeDiffers) return family;
    try {
      return await familyRequest(widget.api, family.id, method: 'PATCH', data: {
        if (nameDiffers) ...{
          'nameNepali': '',
          'nameEnglish': '',
          ...familyNameFields(_name),
        },
        if (placeDiffers) 'originPlace': _place,
      });
    } catch (_) {
      return family; // It can be changed on the family page.
    }
  }

  void _refused(Object error) {
    final nepali = context.usesNepali;
    final code = error is ApiRequestException ? error.errorCode : null;
    setState(() {
      if (_refusalCodes.contains(code)) {
        _refusal = code;
        _step = _Step.refused;
      } else if (code == 'NAME_TOO_LONG' || code == 'NAME_INVALID') {
        // The server does not always say which; the name is the likelier one.
        _nameProblem = familyError(error, nepali: nepali);
        _step = _Step.name;
      } else {
        _placeProblem = isConnectionProblem(error)
            ? context.launchText(
                ne: 'जवाफ आएन। फेरि थिच्नुहोस्; परिवार एउटा मात्र बन्छ।',
                en: 'No answer came. Press again; only one family is made.')
            : familyError(error, nepali: nepali);
      }
    });
  }

  Future<void> _started(Family family) async {
    markNotificationWorthyAct(widget.api);
    setState(() {
      _family = family;
      _step = _Step.people;
    });
    // Drops what was saved from before there was a family, the id with it.
    await widget.api.familyStarted();
    if (!_current) return;
    await _loadPeople();
  }

  Future<void> _loadPeople() async {
    final id = _family?.personId;
    if (id == null || !_current) return;
    try {
      final me = await widget.api.getPerson(id);
      final family = await familyRequest(widget.api, _family!.id);
      if (!_current) return;
      setState(() {
        _me = me;
        _family = family;
        _peopleFailed = false;
      });
    } catch (_) {
      if (_current) setState(() => _peopleFailed = true);
    }
  }

  Future<void> _add(DraftRelation relation) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => AddCloseFamilyScreen(
                api: widget.api,
                personId: _family?.personId,
                countsAtOnce: _family?.additionsCountAtOnce,
                focus: switch (relation) {
                  DraftRelation.father => 'f',
                  DraftRelation.mother => 'm',
                  DraftRelation.spouse => 's',
                  DraftRelation.child => 'c',
                })));
    await _loadPeople();
  }

  void _seeTree() {
    final id = _family?.personId;
    if (id == null) return;
    widget.api.requestTreeTab(id);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  List<DraftPerson> _people(bool nepali) {
    final me = _me;
    if (me == null) return const [];
    String names(Iterable<PersonSummary?> people) => [
          for (final person in people.whereType<PersonSummary>())
            person.displayName(nepali)
        ].join(', ');
    Iterable<PersonSummary?> parents(Gender gender) =>
        me.parents.map((r) => r.person).where((p) => p?.gender == gender);
    return [
      for (final (relation, name) in [
        (DraftRelation.father, names(parents(Gender.male))),
        (DraftRelation.mother, names(parents(Gender.female))),
        (DraftRelation.spouse, names(me.spouses.map((r) => r.person))),
        (DraftRelation.child, names(me.children.map((r) => r.person))),
      ])
        if (name.isNotEmpty) DraftPerson(relation: relation, name: name),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    if (!_current) {
      return Scaffold(
          appBar: AppBar(),
          body: Center(
              child: Text(copy(
                  ne: 'तपाईंको साइन इन बदलियो।',
                  en: 'Your sign-in changed.'))));
    }
    final page = switch (_step) {
      _Step.opening => Scaffold(
          appBar: AppBar(),
          body: const Padding(
              padding: EdgeInsets.all(20), child: LoadingFaces())),
      _Step.failed => _Notice(
          title: copy(ne: 'खोल्न सकिएन', en: 'Could not open this'),
          body: _openProblem ?? '',
          action: copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
          onAction: _open),
      _Step.refused => _refusalPage(context),
      _Step.name => FamilyNameScreen(
          initialName: _name,
          problem: _nameProblem,
          onChanged: (name) {
            _name = name?.trim() ?? '';
            _nameProblem = null;
          },
          onBack: () => Navigator.pop(context),
          onSkip: () => setState(() {
            _name = '';
            _step = _Step.place;
          }),
          onContinue: (name) => setState(() {
            _name = name ?? '';
            _step = _Step.place;
          }),
        ),
      _Step.place => FamilyPhotoPlaceScreen(
          askPhoto: false,
          initialPlace: _place,
          busy: _sending,
          problem: _placeProblem,
          onChanged: (_, place) => _place = place ?? '',
          onBack: () => setState(() => _step = _Step.name),
          onSkip: () {
            _place = '';
            _start();
          },
          onContinue: (_, place) {
            _place = place ?? '';
            _start();
          },
        ),
      _Step.people => FirstPeopleScreen(
          familyName: _family?.name(nepali),
          selfName: _me?.displayName(nepali),
          initialPeople: _people(nepali),
          countsAtOnce: _family?.additionsCountAtOnce ?? false,
          onSlot: _add,
          problem: _peopleFailed
              ? TextButton(style: context.redWords, 
                  key: const Key('first-people-retry'),
                  onPressed: _loadPeople,
                  child: Text(
                      copy(
                          ne: 'नाम देखाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
                          en: 'Could not show the names. Try again.'),
                      textAlign: TextAlign.center))
              : null,
          onBack: () => Navigator.pop(context),
          onFinish: (_) => _seeTree(),
        ),
    };
    return PopScope(
      canPop: !_sending && _step != _Step.place,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_sending && _step == _Step.place) {
          setState(() => _step = _Step.name);
        }
      },
      child: page,
    );
  }

  static const _refusalCodes = {
    'ACCOUNT_NOT_VERIFIED',
    'PROFILE_REQUIRED',
    'MINOR_NOT_ALLOWED',
    'ADULT_AGE_NOT_KNOWN',
    'ALREADY_IN_A_FAMILY',
    'JOIN_ALREADY_ASKED',
    'WITHDRAW_FAMILY_CODE_REQUEST_FIRST',
    'FAMILY_LIMIT_REACHED',
    'FAMILY_TOO_SOON',
  };

  /// The member's own details: the name and birth date they signed up with.
  Future<void> _fillDetails() async {
    try {
      final profile = await widget.api.getMyProfile();
      if (!mounted || !_current) return;
      await Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (page) => PersonalProfileOnboarding(
                  api: widget.api,
                  profile: profile,
                  onCompleted: (_) => Navigator.pop(page),
                  onSignOut: widget.onSignOut ?? widget.api.logout)));
      if (_current) await _open();
    } catch (error) {
      if (!mounted || !_current) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(familyError(error, nepali: context.usesNepali))));
    }
  }

  Future<void> _seeRequest() async {
    await Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => WaitingScreen(api: widget.api)));
    if (_current) await _open();
  }

  Future<void> _withdrawCodeRequest() async {
    if (!_current || _sending) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        title: Text(
          copy(
            ne: 'अनुरोध फिर्ता लिने?',
            en: 'Withdraw your request?',
          ),
        ),
        content: Text(
          copy(
            ne: 'फिर्ता लिएपछि पारिवारिक कोडको प्रतीक्षा बन्द हुन्छ र तपाईं आफ्नै परिवार सुरु गर्न सक्नुहुन्छ।',
            en: 'Your waiting family code request will end, and you can start your own family.',
          ),
        ),
        actions: [
          TextButton(style: context.refusal, 
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'यहीँ राख्नुहोस्', en: 'Keep waiting')),
          ),
          FilledButton(
            key: const Key('start-family-withdraw-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'फिर्ता लिनुहोस्', en: 'Withdraw')),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current) return;
    setState(() => _sending = true);
    try {
      final items = await loadMyFamilyCodeJoinRequests(widget.api);
      if (!_current) return;
      final waiting = items.where((r) => r.status.isWaiting).firstOrNull;
      if (waiting != null) {
        await withdrawFamilyCodeJoinRequest(widget.api, waiting.id);
        await widget.api.clearLocalFamilyData();
        familyCodeJoinStatusPulse.value++;
      }
      if (!_current) return;
      setState(() => _sending = false);
      await _open();
    } catch (error) {
      if (!_current || !mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            familyCodeJoinErrorText(error, nepali: context.usesNepali),
          ),
        ),
      );
    }
  }

  Future<void> _goHome() async {
    final navigator = Navigator.of(context);
    await widget.api.familyStarted();
    navigator.popUntil((route) => route.isFirst);
  }

  Widget _refusalPage(BuildContext context) {
    final copy = context.launchText;
    final join = copy(
        ne: 'परिवारमा जोडिनुहोस्', en: 'Join your family instead');
    void toJoin() => Navigator.pop(context, joinInstead);
    final (String title, String body, String? action, VoidCallback onAction) =
        switch (_refusal) {
      'ACCOUNT_NOT_VERIFIED' => (
          copy(
              ne: 'पहिले इमेल वा फोन पुष्टि गर्नुहोस्',
              en: 'First confirm your email or phone'),
          copy(
              ne: 'साइन आउट गर्नुहोस्, अनि इमेल वा फोनमा आउने कोडले फेरि साइन इन गर्नुहोस्।',
              en: 'Sign out, then sign in again with the code sent to your email or phone.'),
          widget.onSignOut == null
              ? null
              : copy(ne: 'साइन आउट', en: 'Sign out'),
          () => widget.onSignOut?.call(),
        ),
      'PROFILE_REQUIRED' => (
          copy(ne: 'पहिले आफ्नो विवरण भर्नुहोस्', en: 'First fill in your details'),
          copy(
              ne: 'तपाईंको नाम र जन्म मिति चाहिन्छ।',
              en: 'We need your name and birth date.'),
          copy(ne: 'विवरण भर्नुहोस्', en: 'Fill in my details'),
          _fillDetails,
        ),
      'ADULT_AGE_NOT_KNOWN' => (
          copy(ne: 'जन्म मिति चाहिन्छ', en: 'Your birth date is needed'),
          copy(
              ne: 'परिवार सुरु गर्नेको उमेर १८ वर्ष पुगेको हुनुपर्छ। जन्म साल, महिना र गते राख्नुहोस्।',
              en: 'Whoever starts a family must be 18 or over. Add your birth day, month, and year.'),
          copy(ne: 'जन्म मिति भर्नुहोस्', en: 'Add my birth date'),
          _fillDetails,
        ),
      'MINOR_NOT_ALLOWED' => (
          copy(
              ne: '१८ वर्ष पुगेपछि सुरु गर्न सकिन्छ',
              en: 'You can start one at 18'),
          copy(
              ne: 'अहिले आमाबुबा वा आफन्तको निम्तोबाट परिवारमा जोडिन सक्नुहुन्छ।',
              en: 'For now you can join your family when a parent or relative invites you.'),
          join,
          toJoin,
        ),
      'ALREADY_IN_A_FAMILY' => (
          copy(
              ne: 'तपाईं पहिले नै परिवारमा हुनुहुन्छ',
              en: 'You are already in a family'),
          copy(
              ne: 'अहिले एक जना एउटै परिवारमा रहन सक्छन्।',
              en: 'For now a person can be in one family.'),
          copy(ne: 'गृह पृष्ठमा जानुहोस्', en: 'Go to Home'),
          _goHome,
        ),
      'JOIN_ALREADY_ASKED' => (
          copy(
              ne: 'तपाईंले जोडिन अनुरोध गर्नुभएको छ',
              en: 'You have asked to join a family'),
          copy(
              ne: 'जवाफ पर्खनुहोस्, वा आफ्नो परिवार सुरु गर्न पहिले अनुरोध फिर्ता लिनुहोस्।',
              en: 'Wait for the answer, or take the request back to start your own.'),
          copy(ne: 'मेरो अनुरोध हेर्नुहोस्', en: 'See my request'),
          _seeRequest,
        ),
      'WITHDRAW_FAMILY_CODE_REQUEST_FIRST' => (
          copy(
              ne: 'पहिले पारिवारिक कोडको अनुरोध फिर्ता लिनुहोस्',
              en: 'Withdraw your family code request first'),
          copy(
              ne: 'तपाईंले पारिवारिक कोडबाट जोडिन अनुरोध गरिसक्नुभएको छ। आफ्नै परिवार सुरु गर्न पहिले त्यो अनुरोध फिर्ता लिनुहोस्।',
              en: 'You already asked to join a family with a code. Withdraw that request first to start your own family.'),
          copy(ne: 'अनुरोध फिर्ता लिनुहोस्', en: 'Withdraw request'),
          _withdrawCodeRequest,
        ),
      'FAMILY_LIMIT_REACHED' => (
          copy(
              ne: 'अब अर्को परिवार सुरु गर्न मिल्दैन',
              en: 'You cannot start more families'),
          copy(
              ne: 'आफन्तको निम्तोबाट परिवारमा जोडिन सक्नुहुन्छ।',
              en: 'You can still join a family when a relative invites you.'),
          join,
          toJoin,
        ),
      'FAMILY_TOO_SOON' => (
          copy(ne: 'भोलि फेरि आउनुहोस्', en: 'Come back tomorrow'),
          copy(
              ne: 'तपाईंले आज एउटा परिवार सुरु गर्नुभयो। अर्को भोलि सुरु गर्न सकिन्छ।',
              en: 'You started a family today. You can start another tomorrow.'),
          join,
          toJoin,
        ),
      _ => (
          copy(ne: 'अहिले सुरु गर्न मिल्दैन', en: 'You cannot start one now'),
          copy(
              ne: 'आफन्तको निम्तोबाट परिवारमा जोडिन सक्नुहुन्छ।',
              en: 'You can join a family when a relative invites you.'),
          join,
          toJoin,
        ),
    };
    return _Notice(
        title: title, body: body, action: action, onAction: onAction);
  }
}

/// One plain message with a way forward and a way back.
class _Notice extends StatelessWidget {
  const _Notice(
      {required this.title, required this.body, this.action, this.onAction});

  final String title, body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    const size = Size.fromHeight(52);
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
                key: const Key('start-family-notice'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                      child: AppIcon(AppGlyph.family,
                          size: 40, color: context.colors.accent)),
                  const SizedBox(height: 16),
                  Semantics(
                      header: true,
                      liveRegion: true,
                      child: Text(title,
                          textAlign: TextAlign.center,
                          style: theme.titleLarge)),
                  const SizedBox(height: 10),
                  Text(body,
                      textAlign: TextAlign.center,
                      style: theme.bodyLarge
                          ?.copyWith(color: context.colors.muted)),
                  const SizedBox(height: 24),
                  if (action != null)
                    FilledButton(
                        key: const Key('start-family-action'),
                        style: FilledButton.styleFrom(minimumSize: size),
                        onPressed: onAction,
                        child: Text(action!, textAlign: TextAlign.center)),
                  const SizedBox(height: 8),
                  TextButton(
                      key: const Key('start-family-back'),
                      style: TextButton.styleFrom(minimumSize: size),
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.launchText(
                          ne: 'पछाडि जानुहोस्', en: 'Go back'))),
                ]),
          ),
        ),
      ),
    );
  }
}
