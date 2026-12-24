import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_visibility_choice.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/profile_photo_editor.dart';
import 'account_deletion_screen.dart';

class ProfilePrivacyScreen extends StatefulWidget {
  final GenealogyApiService apiService;

  const ProfilePrivacyScreen({super.key, required this.apiService});

  @override
  State<ProfilePrivacyScreen> createState() => _ProfilePrivacyScreenState();
}

enum _Visibility {
  private('PRIVATE', 'गोप्य', 'Private'),
  family('IMMEDIATE_FAMILY', 'प्रमाणित नजिकको परिवार',
      'Verified immediate family'),
  relatives('RELATIVES', 'नातेदार', 'Relatives'),
  community('VERIFIED_COMMUNITY', 'प्रमाणित समुदाय', 'Verified community'),
  public('PUBLIC', 'सार्वजनिक', 'Public');

  const _Visibility(this.code, this.ne, this.en);

  final String code;
  final String ne;
  final String en;

  String label(BuildContext context) => context.launchText(ne: ne, en: en);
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
          'addressVisibility'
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

  Widget _scopeField(String key, String title, String description) {
    final value = _scopes[key];
    final hasUnknown = _unknownScopes.containsKey(key);
    final copy = context.launchText;
    final String helper;
    if (value == null) {
      helper = hasUnknown
          ? copy(
              ne: 'हालको सर्भर मान चिनिएन। तपाईंले नबदलेसम्म यो यथावत् रहनेछ।',
              en: 'Current setting is unrecognised and will stay unchanged unless you choose another.',
            )
          : copy(
              ne: 'दायरा पुष्टि भएन। विवरण मात्र सुरक्षित गर्न सक्नुहुन्छ।',
              en: 'Visibility unavailable. You can still save your details.',
            );
    } else if (value == _Visibility.relatives) {
      helper =
          '$description ${copy(ne: '“नातेदार” मा तोकिएको पुस्तासम्मका आफन्त पर्छन्, नजिकको परिवार मात्र होइन।', en: '“Relatives” includes wider family up to a set number of generations, not only your close family.')}';
    } else {
      helper = description;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DropdownButtonFormField<_Visibility>(
        key: ValueKey(key),
        initialValue: value,
        isExpanded: true,
        hint: value == null && hasUnknown
            ? Text(
                copy(
                  ne: 'अज्ञात विकल्प (यथावत् राखिएको)',
                  en: 'Unrecognised option (kept unchanged)',
                ),
                overflow: TextOverflow.ellipsis,
              )
            : null,
        decoration: InputDecoration(
          labelText: title,
          helperText: helper,
          helperMaxLines: 4,
        ),
        items: [
          for (final scope in _Visibility.values)
            DropdownMenuItem(
              value: scope,
              child:
                  Text(scope.label(context), overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: !_editable || (value == null && !hasUnknown)
            ? null
            : (selected) {
                if (_editable && selected != null) {
                  setState(() => _scopes[key] = selected);
                }
              },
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
                    ne: 'कसले के देख्ने भनी छान्नुहोस्। “नातेदार” मा तोकिएको पुस्तासम्मका आफन्त पर्छन्। सुरक्षा र उमेरसम्बन्धी नियमले अझ कम व्यक्तिलाई देखाउन सक्छन्।',
                    en: 'Choose who can see each kind of information. “Relatives” means family up to a set number of generations. Safety and age rules can show it to even fewer people.',
                  )
                : copy(
                    ne: 'तपाईंको ठेगाना, पेशा, शिक्षा र परिचय समुदायको प्रोफाइलमा देखाइँदैनन्। परिवारसँग जोडिएपछि वंशावलीमा भएका विवरणको पहुँच यहाँ हेर्न र बदल्न सक्नुहुन्छ।',
                    en: 'Your address, occupation, education and biography stay off the community profile. Once your family link is complete, you can review and change visibility for your genealogy record here.',
                  ),
          ),
          if (_linked) ...[
            if (_inLine != null) ...[
              FamilyVisibilityChoice(
                value: FamilyVisibility.of(
                    _scopes['profileVisibility']?.code, _inLine!),
                onChanged: !_editable
                    ? null
                    : (choice) => setState(() {
                          _inLine = choice.showInFamilyLine;
                          _scopes['profileVisibility'] = _Visibility.values
                              .firstWhere((v) => v.code == choice.scope);
                        }),
              ),
              const SizedBox(height: 16),
            ],
            _scopeField(
              'profileVisibility',
              copy(ne: 'वंशावली प्रोफाइल', en: 'Genealogy profile'),
              copy(
                  ne: 'नाम, परिचय, पेशा र शिक्षाजस्ता प्रोफाइल विवरण।',
                  en: 'Profile details such as your name, biography, occupation and education.'),
            ),
            _scopeField(
              'contactVisibility',
              copy(ne: 'फोन नम्बर', en: 'Phone number'),
              copy(
                  ne: 'तपाईंको फोन नम्बर कसले हेर्न सक्छ।',
                  en: 'Who can see your phone number.'),
            ),
            _scopeField(
              'addressVisibility',
              copy(ne: 'हालको ठेगाना', en: 'Current address'),
              copy(
                  ne: 'तपाईंको हालको ठेगाना कसले हेर्न सक्छ।',
                  en: 'Who can see your current address.'),
            ),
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
        ],
      ),
    );
  }
}
