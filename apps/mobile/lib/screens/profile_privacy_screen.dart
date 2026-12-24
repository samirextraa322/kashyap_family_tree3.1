import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_visibility_choice.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/my_birth_date.dart';
import '../widgets/profile_photo_editor.dart';
import 'account_deletion_screen.dart';

class ProfilePrivacyScreen extends StatefulWidget {
  final GenealogyApiService apiService;

  const ProfilePrivacyScreen({super.key, required this.apiService});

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
  family('IMMEDIATE_FAMILY', 'नजिकको परिवार मात्र', 'Close family only'),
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
          ne: 'तपाईंले आफ्नो पोस्टमा नम्बर साझा गर्न रोज्दा त्यो पोस्टमा तपाईंको नाम देख्ने सबैले देख्छन्।',
          en: 'Seen on a post of yours where you choose to share it, by everyone who sees your name there.');
    }
    return scope == _Visibility.community
        ? copy(
            ne: 'तपाईंले आफ्नो पोस्टमा नम्बर साझा गर्न रोज्दा मात्र नातेदारले देख्छन्।',
            en: 'Relatives see it only on a post of yours where you choose to share your number.',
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
        ne: 'आमाबुबा, छोराछोरी, श्रीमान्/श्रीमती र पारिवारिक एडमिनले देख्न सक्छन्।',
        en: 'Your parents, children, spouse and family admins can see it.'),
    _Visibility.private => birthday
        ? copy(
            ne: 'अरू कसैले दिन देख्दैन र जन्मदिनको सम्झना पठाइँदैन।',
            en: 'No one else sees the day, and no birthday reminder is sent.')
        : copy(
            ne: 'अरू सदस्यले देख्दैनन्।', en: 'Other members cannot see it.'),
    _ => birthday
        ? copy(
            ne: 'नातेदार र पारिवारिक एडमिनले देख्न सक्छन्, र नातेदारले सम्झना पाउन सक्छन्।',
            en: 'Relatives and family admins can see it, and relatives can be reminded.')
        : copy(
            ne: 'नातेदार र पारिवारिक एडमिनले देख्न सक्छन्।',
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
  final _savedScopes = <String, _Visibility>{};
  final _unknownScopes = <String, String>{};
  final _scopes = <String, _Visibility>{};

  /// Null when the server does not know this choice yet.
  bool? _savedInLine, _inLine;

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
    _savedScopes.clear();
    _unknownScopes.clear();
    _scopes.clear();
    _avatarAsset = _nameNepali = _nameEnglish = null;
    _profile = null;
    _notice = null;
    _savedInLine = _inLine = null;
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
            _savedScopes[key] = matched;
          } else if (raw is String && raw.isNotEmpty) {
            _unknownScopes[key] = raw;
          }
        }
        _scopes.addAll(_savedScopes);
        _savedInLine = _inLine = privacy['showInFamilyLine'] as bool?;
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

  Future<void> _saveSettings() async {
    if (!_editable) return;
    final changedScopes = <String, Object>{
      for (final entry in _scopes.entries)
        if (entry.value != _savedScopes[entry.key]) entry.key: entry.value.code,
      if (_inLine != null && _inLine != _savedInLine)
        'showInFamilyLine': _inLine!,
    };
    setState(() {
      _saving = true;
      _notice = null;
    });

    try {
      await _api.updateProfileDetails(
        currentAddress: _controllers['currentAddress']!.text.trim(),
        occupation: _controllers['occupation']!.text.trim(),
        education: _controllers['education']!.text.trim(),
        biography: _controllers['biography']!.text.trim(),
        privacy: changedScopes.isEmpty ? null : changedScopes,
      );
      if (_current) {
        setState(() {
          _savedScopes.addAll(_scopes);
          _savedInLine = _inLine;
          for (final key in _scopes.keys) {
            _unknownScopes.remove(key);
          }
          _notice = _Notice.saved;
        });
      }
    } catch (_) {
      if (_current) setState(() => _notice = _Notice.saveFailed);
    } finally {
      if (_current) setState(() => _saving = false);
    }
  }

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
      helper = _meaning(context, key, _shownAs(key, value));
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
              for (final scope in _choices(key, _savedScopes[key]))
                  DropdownMenuItem(
                    value: scope,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(scope.label(context)),
                    ),
                  ),
            ],
            onChanged: !_editable || (value == null && !hasUnknown)
                ? null
                : (selected) {
                    if (_editable && selected != null && selected != shown) {
                      setState(() => _scopes[key] = selected);
                    }
                  },
          ),
          const SizedBox(height: 6),
          Text(helper, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _detailsField(String key, String label, {int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: _controllers[key],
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
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'प्रोफाइल र गोपनीयता', en: 'Profile privacy')),
        actions: [
          IconButton(
            key: const Key('account-deletion-open'),
            tooltip: copy(ne: 'खाता मेटाउने विकल्प', en: 'Account deletion'),
            icon: const Icon(Icons.person_remove_outlined),
            onPressed: !_current
                ? null
                : () {
                    if (!_current) {
                      return;
                    }
                    Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AccountDeletionScreen(api: _api),
                    ));
                  },
          ),
        ],
      ),
      body: _buildBody(context),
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
    if (_loading) return const Center(child: CircularProgressIndicator());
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
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      child: Column(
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
              wasEveryone:
                  _savedScopes['profileVisibility'] == _Visibility.public,
              onChanged: !_editable ||
                      (_scopes['profileVisibility'] == null &&
                          !_unknownScopes.containsKey('profileVisibility'))
                  ? null
                  : (choice) {
                      if (!_editable) return;
                      setState(() {
                        if (_inLine != null) _inLine = choice.showInFamilyLine;
                        _scopes['profileVisibility'] = _Visibility.values
                            .firstWhere((v) => v.code == choice.scope);
                      });
                    },
            ),
            const SizedBox(height: 18),
            _scopeField('contactVisibility',
                copy(ne: 'मेरो फोन नम्बर', en: 'My phone number')),
            _scopeField(
                'addressVisibility', copy(ne: 'मेरो ठेगाना', en: 'My address')),
            _scopeField(
                'dobVisibility', copy(ne: 'मेरो जन्मदिन', en: 'My birthday')),
          ],
          HeritageHeading(copy(ne: 'व्यक्तिगत विवरण', en: 'Personal details')),
          ProfilePhotoEditor(
              api: _api,
              initialAsset: _avatarAsset,
              displayName: context.usesNepali
                  ? _nameNepali ?? _nameEnglish
                  : _nameEnglish ?? _nameNepali),
          const SizedBox(height: 12),
          _detailsField('currentAddress',
              copy(ne: 'हालको ठेगाना', en: 'Current address')),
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
                borderRadius: BorderRadius.circular(14),
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  key: notice == _Notice.saved
                      ? const Key('profile-privacy-saved')
                      : null,
                  _noticeText(context, notice),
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
            onPressed: _editable ? _saveSettings : null,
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
          // Saved on its own button, apart from the details above.
          if (_linked && _profile != null) ...[
            const SizedBox(height: 28),
            MyBirthDateCard(api: _api, profile: _profile!, enabled: _editable),
          ],
        ],
      ),
    );
  }
}
