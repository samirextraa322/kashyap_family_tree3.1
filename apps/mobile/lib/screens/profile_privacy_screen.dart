import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_visibility_choice.dart';
import '../widgets/heritage.dart';
import '../widgets/my_birth_date.dart';
import '../widgets/my_gender.dart';
import '../widgets/profile_photo_editor.dart';
import 'account_deletion_screen.dart';
import 'change_request_screen.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/app_icon.dart';

class ProfilePrivacyScreen extends StatefulWidget {
  final GenealogyApiService apiService;

  /// Opened from "Edit profile": photo and details first, visibility after.
  final bool editDetails;

  const ProfilePrivacyScreen(
      {super.key,
      required this.apiService,
      this.editDetails = false,
      this.focusField});

  /// The detail the member tapped, such as `occupation`: it is ready to type in.
  final String? focusField;

  @override
  State<ProfilePrivacyScreen> createState() => _ProfilePrivacyScreenState();
}

/// The server's scopes, widest first, in plain words. PUBLIC is offered only
/// to someone who already has it on their name and details: the server treats
/// it like "everyone" for the other fields.
enum _Visibility {
  public('PUBLIC', 'जोसुकैले', 'Anyone'),
  community('VERIFIED_COMMUNITY', 'मेरा नातेदार', 'My relatives'),
  relatives('RELATIVES', 'मेरा नातेदार', 'My relatives'),
  // Narrower than "Close family only" for the name: no siblings, no grandparents.
  family('IMMEDIATE_FAMILY', 'आमाबुबा, छोराछोरी, श्रीमान्/श्रीमती',
      'Parents, children, spouse'),
  private('PRIVATE', 'म मात्र', 'Only me');

  const _Visibility(this.code, this.ne, this.en);

  final String code;
  final String ne;
  final String en;

  String label(BuildContext context) => context.launchText(ne: ne, en: en);
}

/// The choices that differ for one field, widest first. "Anyone" is not offered
/// here; it is shown only while it is still what the server keeps.
List<_Visibility> _choices(String field, _Visibility? saved) => [
      if (saved == _Visibility.public) _Visibility.public,
      if (field == 'contactVisibility')
        _Visibility.community
      else ...[_Visibility.relatives, _Visibility.family],
      _Visibility.private,
    ];

/// The choice on the page for what the server keeps.
_Visibility _shownAs(String field, _Visibility saved) {
  if (saved == _Visibility.public) return saved;
  if (field == 'contactVisibility') {
    return saved == _Visibility.community ? saved : _Visibility.private;
  }
  return saved == _Visibility.community ? _Visibility.relatives : saved;
}

/// What the server does with one choice for one field. Keep these in step with
/// the privacy engine, the birthday policy and community sharing: never
/// promise more or less than they do.
String _meaning(BuildContext context, String field, _Visibility scope) {
  final copy = context.launchText;
  if (field == 'contactVisibility') {
    if (scope == _Visibility.public) {
      return copy(
          ne: 'तपाईंको पृष्ठ खोल्ने सबै सदस्यले तपाईंलाई फोन गर्न सक्छन्। नम्बर साझा गरेको पोस्टमा पनि देखिन्छ।',
          en: 'Every member who opens your page can call you. It also shows on a post where you share it.');
    }
    return scope == _Visibility.community
        ? copy(
            ne: 'नातेदारले तपाईंको पृष्ठबाट फोन गर्न सक्छन्। नम्बर साझा गरेको पोस्टमा पनि देख्छन्।',
            en: 'Relatives can call you from your page. They also see it on a post where you share it.',
          )
        : copy(
            ne: 'अरू सदस्यले तपाईंको नम्बर देख्दैनन्, तपाईंका पोस्टमा पनि देखिँदैन।',
            en: 'Other members cannot see your number, not on your posts either.',
          );
  }
  final birthday = field == 'dobVisibility';
  final seen = switch (scope) {
    _Visibility.public => copy(
        ne: 'तपाईंको प्रोफाइल खोल्न सक्ने सबैले देख्न सक्छन्।',
        en: 'Everyone who can open your profile can see it.'),
    _Visibility.family => copy(
        ne: 'आमाबुबा, छोराछोरी, श्रीमान्/श्रीमती र परिवारको व्यवस्थापकले देख्न सक्छन्।',
        en: 'Your parents, children, spouse and family admins can see it.'),
    _Visibility.private => birthday
        ? copy(
            ne: 'अरू कसैले दिन देख्दैन र जन्मदिनको सम्झना पठाइँदैन।',
            en: 'No one else sees the day, and no birthday reminder is sent.')
        : copy(
            ne: 'अरू सदस्यले देख्दैनन्।', en: 'Other members cannot see it.'),
    _ => birthday
        ? copy(
            ne:
                'नातेदार र परिवारको व्यवस्थापकले देख्न सक्छन्, र नातेदारले सम्झना पाउन सक्छन्।',
            en:
                'Relatives and family admins can see it, and relatives can be reminded.')
        : copy(
            ne: 'नातेदार र परिवारको व्यवस्थापकले देख्न सक्छन्।',
            en: 'Relatives and family admins can see it.'),
  };
  if (!birthday ||
      scope == _Visibility.relatives ||
      scope == _Visibility.public) {
    return seen;
  }
  return '$seen ${copy(ne: 'जन्म वर्ष भने देखिन सक्छ।', en: 'Your birth year can still be shown.')}';
}

enum _Notice { loadFailed, saved, saveFailed }

/// The visibility choices as the server keeps them.
typedef _Kept = ({Map<String, _Visibility> scopes, bool? inLine});

class _ProfilePrivacyScreenState extends State<ProfilePrivacyScreen> {
  late final GenealogyApiService _api;
  late final int _generation;
  bool _expired = false;
  bool _loading = false;
  bool _saving = false;
  bool _loaded = false;
  bool _linked = false;
  String? _avatarAsset, _nameNepali, _nameEnglish;
  Map<String, dynamic>? _profile;
  _Notice? _notice;
  String? _saveErrorText;

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.apiService, _api) &&
      _api.authToken != null &&
      _api.pushSessionGeneration == _generation;
  bool get _editable => _current && _loaded && !_loading && !_saving;

  final _controllers = {
    'currentAddress': TextEditingController(),
    'occupation': TextEditingController(),
    'education': TextEditingController(),
    'biography': TextEditingController(),
  };
  final _savedDetails = <String, String>{};
  final _unknownScopes = <String, String>{};
  final _scopes = <String, _Visibility>{};

  /// Null when the server does not know this choice yet.
  bool? _inLine;

  /// The choice being saved or just answered, and what it was before.
  String? _choiceField;
  // Failed: no certain answer came. Refused: the server said no, nothing changed.
  bool _choiceSaving = false, _choiceFailed = false, _choiceRefused = false;
  _Kept? _undo;

  bool get _choosable => _editable && !_choiceSaving && !_choiceFailed;
  bool get _detailsChanged =>
      _loaded &&
      _controllers.entries
          .any((e) => e.value.text.trim() != (_savedDetails[e.key] ?? ''));

  @override
  void initState() {
    super.initState();
    _api = widget.apiService;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_sessionChanged);
    _loadProfile();
  }

  void _clearPrivateState() {
    for (final controller in _controllers.values) {
      controller.clear();
    }
    _savedDetails.clear();
    _unknownScopes.clear();
    _scopes.clear();
    _choiceField = _undo = null;
    _choiceSaving = _choiceFailed = _choiceRefused = false;
    _avatarAsset = _nameNepali = _nameEnglish = null;
    _profile = null;
    _notice = null;
    _inLine = null;
    _linked = _loaded = false;
  }

  void _sessionChanged() {
    if (mounted && !_current) {
      setState(() {
        _expired = true;
        _clearPrivateState();
        _loading = _saving = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant ProfilePrivacyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.apiService, widget.apiService)) {
      _sessionChanged();
    }
  }

  Future<void> _loadProfile() async {
    if (!_current || _loading || _saving) return;
    setState(() {
      _clearPrivateState();
      _loading = true;
    });
    try {
      final profile = await _api.getMyProfile();
      if (!_current) return;

      _profile = profile;
      _avatarAsset = profile['avatarAssetId'] as String?;
      _linked = profile['personId'] is String &&
          (profile['personId'] as String).isNotEmpty;
      final person = profile['person'] as Map<String, dynamic>? ?? {};
      final own = profile['personalProfile'];
      final given = own is Map ? own['fullName'] as String? : null;
      _nameNepali = person['primaryNameNepali'] as String? ?? given;
      _nameEnglish = person['primaryNameEnglish'] as String? ?? given;
      for (final entry in _controllers.entries) {
        entry.value.text = person[entry.key] as String? ?? '';
        _savedDetails[entry.key] = entry.value.text.trim();
      }

      if (_linked) {
        final privacy = profile['privacy'] as Map<String, dynamic>? ?? {};
        for (final key in [
          'profileVisibility',
          'contactVisibility',
          'addressVisibility',
          'dobVisibility'
        ]) {
          final raw = privacy[key];
          _Visibility? matched;
          for (final scope in _Visibility.values) {
            if (raw == scope.code) {
              matched = scope;
              break;
            }
          }
          if (matched != null) {
            _scopes[key] = matched;
          } else if (raw is String && raw.isNotEmpty) {
            _unknownScopes[key] = raw;
          }
        }
        _inLine = privacy['showInFamilyLine'] as bool?;
      }
      _loaded = true;
    } catch (_) {
      if (_current) {
        _clearPrivateState();
        _notice = _Notice.loadFailed;
      }
    } finally {
      if (_current) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _api.sessionChanges.removeListener(_sessionChanged);
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// A visibility choice counts at once: leaving the page must never lose it.
  Future<void> _choose(String field,
      {Map<String, _Visibility> scopes = const {},
      bool? inLine,
      bool undoing = false}) async {
    if (!_choosable) return;
    final before = (scopes: Map.of(_scopes), inLine: _inLine);
    final knownBefore = scopes.keys.every(_scopes.containsKey);
    final changed = <String, Object>{
      for (final entry in scopes.entries)
        if (_scopes[entry.key] != entry.value) entry.key: entry.value.code,
      if (inLine != null && inLine != _inLine) 'showInFamilyLine': inLine,
    };
    if (changed.isEmpty) return;
    setState(() {
      _scopes.addAll(scopes);
      _inLine = inLine ?? _inLine;
      _choiceField = field;
      _choiceSaving = true;
      _choiceFailed = _choiceRefused = false;
      _undo = null;
    });
    var failed = false, refused = false;
    try {
      await _api.updateProfileDetails(privacy: changed);
    } catch (error) {
      failed = true;
      final status = failureStatus(error) ?? 0;
      refused = status >= 400 && status < 500 && status != 408;
    }
    if (!_current) return;
    setState(() {
      _choiceSaving = false;
      _choiceFailed = failed && !refused;
      _choiceRefused = refused;
      if (failed) {
        _scopes
          ..clear()
          ..addAll(before.scopes);
        _inLine = before.inLine;
      } else {
        scopes.keys.forEach(_unknownScopes.remove);
        if (knownBefore && !undoing) _undo = before;
      }
    });
  }

  Future<void> _checkChoice() async {
    if (!_current || _choiceSaving) return;
    setState(() => _choiceSaving = true);
    try {
      final profile = await _api.getMyProfile();
      if (!_current) return;
      final privacy = profile['privacy'];
      if (privacy is! Map) throw const FormatException('Privacy unavailable');
      final checked = <String, _Visibility>{};
      for (final key in _scopes.keys) {
        final raw = privacy[key];
        for (final scope in _Visibility.values) {
          if (raw == scope.code) checked[key] = scope;
        }
      }
      setState(() {
        _scopes
          ..removeWhere((key, _) => !checked.containsKey(key))
          ..addAll(checked);
        _inLine = privacy['showInFamilyLine'] as bool?;
        _choiceFailed = false;
        _choiceField = null;
      });
    } catch (_) {
      // A failed read cannot confirm who sees the detail.
    } finally {
      if (_current) setState(() => _choiceSaving = false);
    }
  }

  void _undoChoice() {
    final before = _undo;
    final field = _choiceField;
    if (before == null || field == null) return;
    _choose(field, scopes: before.scopes, inLine: before.inLine, undoing: true);
  }

  Future<bool> _saveDetails() async {
    if (!_editable) return false;
    final sent = {
      for (final entry in _controllers.entries)
        entry.key: entry.value.text.trim(),
    };
    setState(() {
      _saving = true;
      _notice = null;
    });
    var saved = false;
    String? errorText;
    try {
      await _api.updateProfileDetails(
        currentAddress: sent['currentAddress'],
        occupation: sent['occupation'],
        education: sent['education'],
        biography: sent['biography'],
      );
      saved = true;
    } catch (error) {
      if (mounted) errorText = friendlyError(error, nepali: context.usesNepali);
    }
    if (!_current) return false;
    setState(() {
      _saving = false;
      if (saved) _savedDetails.addAll(sent);
      _notice = saved ? _Notice.saved : _Notice.saveFailed;
      _saveErrorText = saved ? null : errorText;
    });
    return saved;
  }

  /// Asked only when something typed would be lost.
  Future<void> _leave() async {
    final copy = context.launchText;
    final save = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title:
            Text(copy(ne: 'लेखेको कुरा राख्ने?', en: 'Save what you wrote?')),
        actions: [
          TextButton(
            key: const Key('profile-leave-discard'),
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'नराख्नुहोस्', en: 'Don’t save')),
          ),
          FilledButton(
            key: const Key('profile-leave-save'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'राख्नुहोस्', en: 'Save')),
          ),
        ],
      ),
    );
    if (save == null || !_current) return;
    if (save && !await _saveDetails()) return;
    if (!mounted) return;
    if (!save) {
      setState(() {
        for (final entry in _controllers.entries) {
          entry.value.text = _savedDetails[entry.key] ?? '';
        }
      });
    }
    // The route learns that it may close on the next frame.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  void _askToChangeName() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ChangeRequestScreen(
          personId: _profile!['personId'] as String,
          personName: _name(context) ?? '',
          recordedName: (
            nepali: _nameNepali ?? '',
            english: _nameEnglish ?? '',
          ),
          apiService: _api,
        ),
      ));

  String? _name(BuildContext context) => context.usesNepali
      ? _nameNepali ?? _nameEnglish
      : _nameEnglish ?? _nameNepali;

  String _noticeText(BuildContext context, _Notice notice) {
    final copy = context.launchText;
    return switch (notice) {
      _Notice.loadFailed => copy(
          ne: 'प्रोफाइल खोल्न सकिएन। फेरि प्रयास गर्नुहोस्।',
          en: 'We couldn’t open your profile. Please try again.',
        ),
      _Notice.saved =>
        copy(ne: 'परिवर्तनहरू सुरक्षित भए।', en: 'Changes saved.'),
      _Notice.saveFailed => copy(
          ne: 'परिवर्तन सुरक्षित भएको पुष्टि भएन। फेरि प्रयास गर्नुहोस्।',
          en: 'We couldn’t confirm the save. Please try again.',
        ),
    };
  }

  /// Right under the choice it is about, with one tap to go back.
  Widget _choiceResult(String field) {
    if (_choiceField != field) return const SizedBox.shrink();
    final copy = context.launchText;
    final text = _choiceSaving
        ? copy(ne: 'राख्दै…', en: 'Saving…')
        : _choiceFailed
            ? copy(
                ne: 'राखिएको पुष्टि भएन। कसले देख्छ जाँच्नुहोस्।',
                en: 'Save not confirmed. Check who can see it.')
            : _choiceRefused
            ? copy(
                ne: 'राख्न सकिएन। पहिलेकै छनोट देखाइएको छ। फेरि प्रयास गर्नुहोस्।',
                en: 'Could not save. Your earlier choice is shown. Please try again.')
            : copy(ne: 'राखियो।', en: 'Saved.');
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            text,
            key: const Key('privacy-choice-result'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: _choiceFailed || _choiceRefused
                      ? context.colors.accent
                      : context.colors.green,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
        if (_choiceFailed)
          TextButton(
            key: const Key('privacy-check'),
            onPressed: _choiceSaving ? null : _checkChoice,
            child: Text(copy(ne: 'फेरि जाँच्नुहोस्', en: 'Check again')),
          ),
        if (_undo != null)
          TextButton(
            key: const Key('privacy-choice-undo'),
            onPressed: _choosable ? _undoChoice : null,
            child: Text(copy(ne: 'पहिलेकै राख्नुहोस्', en: 'Undo')),
          ),
      ],
    );
  }

  Widget _scopeField(String key, String title) {
    final value = _scopes[key];
    final hasUnknown = _unknownScopes.containsKey(key);
    final copy = context.launchText;
    final String helper;
    if (value == null) {
      helper = hasUnknown
          ? copy(
              ne: 'हालको सेटिङ चिनिएन। तपाईंले नबदलेसम्म यो यथावत् रहनेछ।',
              en: 'Your current setting is not recognised. It stays as it is unless you choose another.',
            )
          : copy(
              ne: 'यो सेटिङ अहिले देखिएन। अरू विवरण सुरक्षित गर्न सक्नुहुन्छ।',
              en: 'This setting could not be read. You can still save your details.',
            );
    } else {
      helper = _choiceFailed
          ? copy(
              ne: 'कसले देख्छ भन्ने पुष्टि भएको छैन।',
              en: 'Who can see it is unconfirmed.')
          : _meaning(context, key, _shownAs(key, value));
    }
    final shown = value == null ? null : _shownAs(key, value);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          DropdownButtonFormField<_Visibility>(
            key: ValueKey(key),
            initialValue: shown,
            isExpanded: true,
            // Large text wraps onto a second line instead of being cut.
            isDense: false,
            itemHeight: null,
            hint: value == null && hasUnknown
                ? Text(copy(
                    ne: 'अज्ञात विकल्प (यथावत् राखिएको)',
                    en: 'Unrecognised option (kept unchanged)',
                  ))
                : null,
            items: [
              for (final scope in _choices(key, _scopes[key]))
                DropdownMenuItem(
                  value: scope,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(scope.label(context)),
                  ),
                ),
            ],
            onChanged: !_choosable || (value == null && !hasUnknown)
                ? null
                : (selected) {
                    if (selected != null && selected != shown) {
                      _choose(key, scopes: {key: selected});
                    }
                  },
          ),
          const SizedBox(height: 6),
          Text(helper, style: Theme.of(context).textTheme.bodySmall),
          _choiceResult(key),
        ],
      ),
    );
  }

  Widget _detailsField(String key, String label, {int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: _controllers[key],
          autofocus: widget.focusField == key,
          enabled: _editable,
          maxLines: lines,
          decoration: InputDecoration(
            labelText: label,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return ListenableBuilder(
      listenable: Listenable.merge(_controllers.values),
      builder: (context, page) => PopScope(
        canPop: !_detailsChanged,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && !_saving) _leave();
        },
        child: page!,
      ),
      child: Scaffold(
        appBar: AppBar(
          // Whole at any text size, in the words Settings and Help use.
          title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(widget.editDetails
                ? copy(ne: 'प्रोफाइल सम्पादन', en: 'Edit profile')
                : copy(
                    ne: 'मेरो विवरण कसले देख्छ', en: 'Who can see my details')),
          ),
        ),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final copy = context.launchText;
    if (!_current) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(copy(
            ne: 'तपाईंको साइन इन बदलियो। फेरि साइन इन गरेर प्रोफाइल खोल्नुहोस्।',
            en: 'Your sign-in changed. Sign in and reopen your profile.',
          )),
        ),
      );
    }
    if (_loading) return const LoadingRows.page();
    if (!_loaded) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: HeritageEmpty(
          icon: Icons.lock_outline,
          message: _noticeText(context, _Notice.loadFailed),
          action: TextButton(
            onPressed: _loadProfile,
            child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: pageInsets(context, const EdgeInsets.fromLTRB(20, 4, 20, 28)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.editDetails) ...[
            _detailsSection(context),
            const SizedBox(height: 20),
            LinkRow(
              glyph: AppGlyph.lock,
              title: copy(
                  ne: 'मेरो विवरण कसले देख्छ', en: 'Who can see my details'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ProfilePrivacyScreen(apiService: _api))),
            ),
          ] else ...[
            _visibilitySection(context),
            _detailsSection(context),
          ],
          const SizedBox(height: 28),
          const SizedBox(height: 8),
          // Last and in words, so nobody presses it by mistake.
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('account-deletion-open'),
              style: TextButton.styleFrom(foregroundColor: context.colors.text),
              onPressed: () {
                if (!_current) return;
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => AccountDeletionScreen(api: _api),
                ));
              },
              icon: const AppIcon(AppGlyph.bin),
              label: Text(
                  copy(ne: 'मेरो खाता मेटाउनुहोस्', en: 'Delete my account')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _visibilitySection(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HeritageHeading(
          copy(ne: 'कसले के देख्न सक्छ?', en: 'Who can see what?'),
          icon: Icons.lock_outline,
          subtitle: _linked
              ? copy(
                  ne: '“मेरा नातेदार” मा तोकिएको पुस्तासम्मका आफन्त पर्छन्। उमेर र सुरक्षाका नियमले अझ कम व्यक्तिलाई देखाउन सक्छन्।',
                  en: '“My relatives” means family up to a set number of generations. Age and safety rules can show it to even fewer people.',
                )
              : copy(
                  ne: 'तपाईंको ठेगाना, पेशा, शिक्षा र परिचय समुदायको प्रोफाइलमा देखाइँदैनन्। परिवारसँग जोडिएपछि वंशावलीमा भएका विवरणको पहुँच यहाँ हेर्न र बदल्न सक्नुहुन्छ।',
                  en: 'Your address, occupation, education and biography stay off the community profile. Once your family link is complete, you can review and change visibility for your genealogy record here.',
                ),
        ),
        if (_linked) ...[
          FamilyVisibilityChoice(
            value: _scopes['profileVisibility'] == null
                ? null
                : FamilyVisibility.of(
                    _scopes['profileVisibility']!.code, _inLine ?? false),
            // An older server does not know the family line yet.
            lineKnown: _inLine != null,
            // Kept while "Undo" can still bring it back.
            wasEveryone: _scopes['profileVisibility'] == _Visibility.public ||
                _undo?.scopes['profileVisibility'] == _Visibility.public,
            onChanged: !_choosable ||
                    (_scopes['profileVisibility'] == null &&
                        !_unknownScopes.containsKey('profileVisibility'))
                ? null
                : (choice) {
                    _choose(
                      'profileVisibility',
                      scopes: {
                        'profileVisibility': _Visibility.values
                            .firstWhere((v) => v.code == choice.scope),
                      },
                      inLine: _inLine == null ? null : choice.showInFamilyLine,
                    );
                  },
          ),
          _choiceResult('profileVisibility'),
          const SizedBox(height: 18),
          _scopeField('contactVisibility',
              copy(ne: 'मेरो फोन नम्बर', en: 'My phone number')),
          _scopeField(
              'addressVisibility', copy(ne: 'मेरो ठेगाना', en: 'My address')),
          _scopeField(
              'dobVisibility', copy(ne: 'मेरो जन्मदिन', en: 'My birthday')),
        ],
      ],
    );
  }

  Widget _detailsSection(BuildContext context) {
    final copy = context.launchText;
    final name = _name(context)?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HeritageHeading(copy(ne: 'व्यक्तिगत विवरण', en: 'Personal details')),
        ProfilePhotoEditor(
            api: _api, initialAsset: _avatarAsset, displayName: _name(context)),
        const SizedBox(height: 12),
        if (name.isNotEmpty) ...[
          Text(copy(ne: 'मेरो नाम', en: 'My name'),
              style: Theme.of(context).textTheme.titleMedium),
          Text(name,
              key: const Key('profile-own-name'),
              style: Theme.of(context).textTheme.bodyLarge),
          // The family record is changed by asking, like the birth date.
          if (_linked)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('profile-name-change'),
                style: TextButton.styleFrom(
                    foregroundColor: context.colors.text,
                    padding: EdgeInsets.zero),
                onPressed: _editable ? _askToChangeName : null,
                child: Text(copy(
                    ne: 'सच्याउन अनुरोध गर्नुहोस्', en: 'Ask to change it')),
              ),
            ),
          const SizedBox(height: 12),
        ],
        _detailsField(
            'currentAddress', copy(ne: 'हालको ठेगाना', en: 'Current address')),
        _detailsField('occupation', copy(ne: 'पेशा', en: 'Occupation')),
        _detailsField('education', copy(ne: 'शिक्षा', en: 'Education')),
        _detailsField('biography', copy(ne: 'परिचय', en: 'Biography'),
            lines: 2),
        if (_notice case final notice?)
          Container(
            margin: const EdgeInsets.only(top: 4, bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: notice == _Notice.saved
                  ? context.colors.green.withValues(alpha: 0.1)
                  : context.colors.softPeach,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                key: notice == _Notice.saved
                    ? const Key('profile-privacy-saved')
                    : null,
                notice == _Notice.saveFailed && _saveErrorText != null
                    ? _saveErrorText!
                    : _noticeText(context, notice),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: notice == _Notice.saved
                          ? context.colors.green
                          : context.colors.accent,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
        ElevatedButton(
          key: const Key('profile-privacy-save'),
          onPressed: _editable ? _saveDetails : null,
          child: _saving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(color: Colors.white),
                )
              : Text(copy(
                  ne: 'परिवर्तन सुरक्षित गर्नुहोस्',
                  en: 'Save changes',
                )),
        ),
        if (_profile != null) ...[
          const SizedBox(height: 20),
          MyGenderCard(api: _api, profile: _profile!, enabled: _editable),
        ],
        // Saved on its own button, apart from the details above.
        if (_linked && _profile != null) ...[
          const SizedBox(height: 28),
          MyBirthDateCard(api: _api, profile: _profile!, enabled: _editable),
        ],
      ],
    );
  }
}
