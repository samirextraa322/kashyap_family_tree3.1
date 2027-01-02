import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/families.dart';
import '../widgets/app_dialog.dart';
import '../widgets/family_code.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../services/review_features.dart';
import '../theme/app_theme.dart';
import '../services/relative_invitations.dart';
import '../widgets/heritage.dart';
import '../widgets/invite_relative.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import 'new_family/distant_join_flows.dart';

const inviteDownloadUrl = String.fromEnvironment('INVITE_DOWNLOAD_URL');
const inviteShareChannel = MethodChannel('kashyap/share');

/// Returns [raw] trimmed only when it is a non-empty HTTPS URL with a host.
String? normalizedInviteDownloadUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty) {
    return null;
  }
  return trimmed;
}

/// Builds a safe, plain-language invitation message containing only the
/// inviter's display name, onboarding steps and the inviter's own family code
/// — never emails, phones, IDs or tokens.
String buildInviteShareText({
  required String inviterName,
  required bool nepali,
  String downloadUrl = inviteDownloadUrl,
  String? familyCode,
  bool moreRelations = false,
}) {
  final cleanName = inviterName.trim();
  final hasName = cleanName.isNotEmpty;
  final link = normalizedInviteDownloadUrl(downloadUrl);

  final body = nepali
      ? [
          'वंशज एपमा हाम्रो परिवारसँग जोडिनुहोस्।',
          '',
          'सुरु गर्ने तरिका:',
          '१. एप इन्स्टल गर्नुहोस्।',
          '२. आफ्नो इमेलबाट साइन इन गर्नुहोस्।',
          if (familyCode == null)
            '३. पारिवारिक सम्बन्ध खोल्नुहोस्।'
          else
            '३. "पारिवारिक कोड" बाकसमा यो कोड लेख्नुहोस्: $familyCode (बाकस "तपाईंको परिवार" वा "पारिवारिक सम्बन्ध" मा हुन्छ)।',
          // Only what a newcomer is really offered after signing up.
          '४. तपाईंको नाम पहिले नै वंशावलीमा हुन सक्छ। "तपाईंको परिवार" मा "मेरो नाम पहिले नै हुन सक्छ" थिच्नुहोस्।',
          if (moreRelations)
            '५. नभेटिए "मेरा आमाबुबा", "मेरो सन्तान", "मेरो जीवनसाथी" वा "मेरो दाजुभाइ वा दिदीबहिनी" छान्नुहोस् र ${hasName ? cleanName : 'परिवारका सदस्य'} छान्नुहोस्।'
          else ...[
            '५. नभेटिए "मेरा आमाबुबा" वा "मेरो सन्तान" छान्नुहोस् र ${hasName ? cleanName : 'परिवारका सदस्य'} छान्नुहोस्।',
            'श्रीमान्/श्रीमती वा दाजुभाइ, दिदीबहिनीले "म सूचीमा छैन, थपिदिनुहोस्" थिच्नुहोस्।',
          ],
          '६. परिवारले पक्का गरेपछि तपाईं जोडिनुहुन्छ।',
          if (link != null) ...['', 'डाउनलोड: $link'],
        ].join('\n')
      : [
          'Join our family on Bansaj.',
          '',
          'Steps to get started:',
          '1. Install the app.',
          '2. Sign in with your email.',
          if (familyCode == null)
            '3. Open Family connections.'
          else
            '3. Type this code in the "Family code" box on "Your family" or "Family connections", so you can find our family: $familyCode',
          '4. Your name may already be in the family tree: on "Your family", choose "My name may already be there".',
          if (moreRelations)
            '5. If it is not, choose "My parent", "My child", "My spouse" or "My brother or sister", and pick ${hasName ? cleanName : 'your family member'}.'
          else ...[
            '5. If it is not, choose "My parent" or "My child", and pick ${hasName ? cleanName : 'your family member'}.',
            'A husband, wife, brother or sister chooses "I am not listed, add me".',
          ],
          '6. You are connected once the family confirms it.',
          if (link != null) ...['', 'Download: $link'],
        ].join('\n');

  return body;
}

/// One of the member's own family codes. The server never sends the code text
/// again; [code] is set only for the one just made on this page.
class _FamilyCode {
  const _FamilyCode(this.id, this.expiresAt, this.useCount,
      [this.code, this.maxUses]);

  factory _FamilyCode.parse(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['expiresAt'] is! String ||
        raw['useCount'] is! int) {
      throw const FormatException('Malformed family code');
    }
    final code = raw['code'];
    final maxUses = raw['maxUses'];
    return _FamilyCode(
        raw['id'] as String,
        DateTime.parse(raw['expiresAt'] as String),
        raw['useCount'] as int,
        code is String ? code : null,
        maxUses is int ? maxUses : null);
  }

  final String id;
  final DateTime expiresAt;
  final int useCount;
  final String? code;

  /// Null from a server that does not say.
  final int? maxUses;
  bool get full => maxUses != null && useCount >= maxUses!;
}

class _Invite {
  const _Invite(this.id, this.hint, this.status, this.expiresAt);

  factory _Invite.parse(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['destinationHint'] is! String ||
        raw['status'] is! String ||
        raw['expiresAt'] is! String) {
      throw const FormatException('Malformed invite');
    }
    return _Invite(
      raw['id'] as String,
      raw['destinationHint'] as String,
      raw['status'] as String,
      DateTime.parse(raw['expiresAt'] as String),
    );
  }

  final String id;
  final String hint;
  final String status;
  final DateTime expiresAt;
}

/// Lets a linked member share instructions to join via any messaging app, or
/// allow an email address to sign in. The server only opens the door: it sends
/// no email and adds nobody to the family tree.
class AccessInviteScreen extends StatefulWidget {
  const AccessInviteScreen({
    super.key,
    required this.api,
    this.inviterName,
  });

  final GenealogyApiService api;
  final String? inviterName;

  @override
  State<AccessInviteScreen> createState() => _AccessInviteScreenState();
}

class _AccessInviteScreenState extends State<AccessInviteScreen> {
  static final _emailFormat = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  final _email = TextEditingController();
  late final int _session;
  late final GenealogyApiService _api;
  List<_Invite> _invites = [];
  String? _cursor;
  String? _error;
  String? _shareError;
  String? _invitedHint;
  bool _busy = false;
  bool _sharing = false;
  bool _loading = true;
  bool _listFailed = false;
  int _loadSerial = 0;

  /// True when this member may make family codes.
  bool _codesOn = false;
  Family? _sharingFamily;
  bool _familyCodeJoin = false;
  Family? _qrFamily;
  List<_FamilyCode> _codes = [];
  _FamilyCode? _made;
  bool _codesLoading = true;
  bool _codesChecked = false;
  bool _codesFailed = false;
  int _codeSerial = 0;
  final _scroll = ScrollController();

  /// Email invites are offered only while signing in needs one.
  bool _emailOn = false;

  /// The server says personal links are switched off.
  bool _linksOff = false;

  /// PLACE-46: distant relatives & place not known yet.
  bool _distantOn = false;

  bool get _current =>
      mounted &&
      _scopeValid &&
      identical(widget.api, _api) &&
      widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_changed);
    widget.api.localDataCleared.addListener(_scopeChanged);
    _loadEmailInvites();
    _loadCodes();
    _checkLinks();
    _shareAtOnce();
  }

  /// With nothing on this page but the Share button, the phone's own share
  /// opens by itself. Never when sharing would make a family code: a code
  /// opens the family's names, so it is made only when the member asks.
  Future<void> _shareAtOnce() async {
    try {
      final server = await widget.api.capabilities();
      // An unanswered question is not a "no".
      if (identical(server, Capabilities.none) ||
          server.familyCodes ||
          server.accessInvitesEnforced) {
        return;
      }
      if ((await widget.api.getMyProfile())['personId'] is! String) return;
      // Relatives to invite one by one are on the page: nothing opens over it.
      if ((await widget.api.relativeInvitations()).relatives.isNotEmpty) return;
    } catch (_) {
      return;
    }
    if (_current && !_sharing) await _shareInvitation(asked: false);
  }

  Future<void> _checkLinks() async {
    final server = await widget.api.capabilities();
    // No answer is not "switched off".
    if (_current && !identical(server, Capabilities.none)) {
      setState(() {
        _linksOff = !server.relativeInvites;
        _distantOn = server.familyDistantJoin;
      });
    }
  }

  Future<void> _loadEmailInvites() async {
    final enforced = (await widget.api.capabilities()).accessInvitesEnforced;
    if (!_current || !enforced) return;
    setState(() => _emailOn = true);
    await _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _api.sessionChanges.removeListener(_changed);
    _api.localDataCleared.removeListener(_scopeChanged);
    _email.dispose();
    super.dispose();
  }

  bool _scopeValid = true;
  void _scopeChanged() {
    if (!mounted) return;
    setState(() {
      _scopeValid = false;
      _codes = [];
      _made = null;
      _qrFamily = null;
    });
  }

  void _changed() {
    if (mounted && !_current) {
      _email.clear();
      setState(() {
        _invites = [];
        _invitedHint = null;
        _error = null;
        _shareError = null;
        _codesOn = false;
        _sharingFamily = null;
        _codes = [];
        _made = null;
        _emailOn = false;
      });
    }
  }

  Future<Family?> _activeCodeFamily() async {
    final capabilities = await widget.api.capabilities();
    if (!capabilities.familiesStart) return null;
    final active = (await loadMyFamilies(widget.api)).active;
    if (!_current || active == null) return null;
    return familyRequest(widget.api, active.id);
  }

  /// The server takes family codes and this account is in the tree.
  Future<bool> _mayHaveCodes() async {
    final capabilities = await widget.api.capabilities();
    if (identical(capabilities, Capabilities.none)) {
      throw StateError('Availability unavailable');
    }
    if (!capabilities.familyCodes) return false;
    if (_current) _familyCodeJoin = capabilities.familyCodeJoin;
    if ((await widget.api.getMyProfile())['personId'] is! String) return false;
    final family = await _activeCodeFamily();
    if (_current) {
      setState(() {
        if (_sharingFamily?.id != family?.id) {
          _made = null;
          _codes = [];
          _qrFamily = null;
        }
        _sharingFamily = family;
      });
    }
    return family?.mayShareCode ?? true;
  }

  Future<void> _loadCodes({bool quiet = false}) async {
    final serial = ++_codeSerial;
    if (!quiet) setState(() => _codesLoading = true);
    try {
      final may = await _mayHaveCodes();
      if (!_current || serial != _codeSerial) return;
      setState(() {
        _codesOn = may;
        _codesLoading = may && !quiet;
        _codesChecked = true;
        _codesFailed = false;
      });
      if (!may) {
        setState(() => _codesLoading = false);
        return;
      }
      final familyId = _sharingFamily?.id;
      final result = await widget.api.requestJson(
          '/genealogy/family-codes/mine',
          boundAccountId: widget.api.chatAccountId);
      final currentFamily = await _activeCodeFamily();
      if (!_current || serial != _codeSerial) return;
      if (currentFamily?.id != familyId) {
        _scopeChanged();
        return;
      }
      if (result is! Map || result['items'] is! List) {
        throw const FormatException('Malformed family code list');
      }
      final codes = (result['items'] as List).map(_FamilyCode.parse).toList();
      setState(() {
        // A just-issued code remains visible if this read lags behind the write.
        // Explicit reloads still remove codes the server no longer returns.
        _codes = [
          if (quiet && _made != null && !codes.any((c) => c.id == _made!.id))
            _made!,
          ...codes,
        ];
        _codesLoading = false;
        // A full code is not shown or shared again.
        if ((!quiet && !codes.any((code) => code.id == _made?.id)) ||
            codes.any((code) => code.id == _made?.id && code.full)) {
          _made = null;
        }
      });
    } catch (_) {
      if (_current && serial == _codeSerial) {
        setState(() {
          _codesLoading = false;
          _codesFailed = true;
        });
      }
    }
  }

  /// The code to send: the one made on this page, else a new one. Null when
  /// this account cannot make one; throws when making it failed.
  Future<String?> _codeToShare() async {
    // No answer from the server: the plain invitation can still be sent.
    if (identical(await widget.api.capabilities(), Capabilities.none)) {
      return null;
    }
    if (!await _mayHaveCodes() || !_current) return null;
    final made = _made;
    if (made != null && made.expiresAt.isAfter(DateTime.now())) {
      return made.code;
    }
    try {
      final familyId = _sharingFamily?.id;
      ++_codeSerial; // Discard list reads started before this write.
      final created = _FamilyCode.parse(await widget.api
          .requestJson('/genealogy/family-codes', method: 'POST',
              boundAccountId: widget.api.chatAccountId));
      if (created.code == null) throw const FormatException('No family code');
      final familyNow = await _activeCodeFamily();
      if (!_current) return null;
      if (familyNow?.id != familyId) {
        _scopeChanged();
        return null;
      }
      if (_current) {
        setState(() {
          _codesOn = true;
          _made = created;
          _codes = [created, ..._codes.where((c) => c.id != created.id)];
        });
        _loadCodes(quiet: true);
      }
      try {
        final family = (await loadMyFamilies(widget.api)).active;
        if (_current) setState(() => _qrFamily = family);
      } catch (_) {/* Use a neutral label when the name is unavailable. */}
      return _current ? created.code : null;
    } on ApiRequestException catch (error) {
      // Not a member who may make codes (for example under 18).
      if (error.statusCode != 403) rethrow;
      if (_current) setState(() => _codesOn = false);
      return null;
    }
  }

  Future<String> _resolveInviterName({required bool nepali}) async {
    final provided = widget.inviterName?.trim();
    if (provided != null && provided.isNotEmpty) return provided;
    try {
      final profile = await widget.api.getMyProfile();
      final person = profile['person'];
      if (person is Map) {
        final preferred =
            person[nepali ? 'primaryNameNepali' : 'primaryNameEnglish'];
        final fallback =
            person[nepali ? 'primaryNameEnglish' : 'primaryNameNepali'];
        if (preferred is String && preferred.trim().isNotEmpty) {
          return preferred.trim();
        }
        if (fallback is String && fallback.trim().isNotEmpty) {
          return fallback.trim();
        }
      }
      final personal = profile['personalProfile'];
      if (personal is Map &&
          personal['fullName'] is String &&
          (personal['fullName'] as String).trim().isNotEmpty) {
        return (personal['fullName'] as String).trim();
      }
    } catch (_) {
      // Fall back to neutral wording so sharing still works.
    }
    return '';
  }

  Future<void> _shareInvitation({bool asked = true}) async {
    if (!_current || _sharing) return;
    final usesNepali = context.usesNepali;
    final chooserTitle = context.launchText(
      ne: 'निमन्त्रणा साझा गर्नुहोस्',
      en: 'Share invitation',
    );
    final noAppMessage = context.launchText(
      ne: 'साझा गर्न मिल्ने कुनै एप भेटिएन। सन्देश कपी गरेर पठाउन सक्नुहुन्छ।',
      en: 'No app is available to share right now.',
    );
    final failedMessage = context.launchText(
      ne: 'अहिले साझा गर्न सकिएन। कृपया फेरि प्रयास गर्नुहोस्।',
      en: 'Could not open sharing right now. Please try again.',
    );
    final codeFailed = context.launchText(
      ne: 'पारिवारिक कोड बनाउन सकिएन, त्यसैले केही पठाइएन। फेरि प्रयास गर्नुहोस्।',
      en: 'Could not make your family code, so nothing was shared. Try again.',
    );
    final tooMany = context.launchText(
      ne: 'तपाईंका धेरै कोड छन्। तल एउटा पुरानो कोड रद्द गर्नुहोस्।',
      en: 'You have too many codes. Cancel an old one below.',
    );
    final dayLimit = context.launchText(
      ne: 'आज धेरै कोड बनिसके। भोलि फेरि प्रयास गर्नुहोस्।',
      en: 'You have made many codes today. Try again tomorrow.',
    );
    setState(() {
      _sharing = true;
      _shareError = null;
    });
    try {
      final String? code;
      try {
        code = await _codeToShare();
      } catch (error) {
        final reason = error is ApiRequestException ? error.errorCode : null;
        if (_current) {
          setState(() => _shareError = switch (reason) {
                'FAMILY_CODE_LIMIT' => tooMany,
                'FAMILY_CODE_DAILY_LIMIT' => dayLimit,
                _ => codeFailed,
              });
        }
        return;
      }
      final inviterName = await _resolveInviterName(nepali: usesNepali);
      if (!_current) return;
      final server = await widget.api.capabilities();
      final text = buildInviteShareText(
        inviterName: inviterName,
        nepali: usesNepali,
        familyCode: code,
        moreRelations: server.relativeInvites,
      );
      await inviteShareChannel.invokeMethod<Object?>(
        'shareText',
        {'text': text, 'chooserTitle': chooserTitle},
      );
    } on PlatformException catch (error) {
      if (_current && asked) {
        setState(
          () => _shareError =
              error.code == 'NO_APP' ? noAppMessage : failedMessage,
        );
      }
    } catch (_) {
      if (_current && asked) {
        setState(() => _shareError = failedMessage);
      }
    } finally {
      if (_current) {
        setState(() => _sharing = false);
      }
    }
  }

  /// From a full code further down: the new one shows at the top.
  Future<void> _makeNewCode() async {
    setState(() => _made = null);
    await _showCode();
    if (_current && _scroll.hasClients) {
      await _scroll.animateTo(0,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  /// Shows the code on screen, to read out to a relative.
  Future<String?> _showCode() async {
    if (!_current || _sharing) return null;
    final failed = context.launchText(
      ne: 'कोड बनाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
      en: 'Could not make your code. Try again.',
    );
    final tooMany = context.launchText(
      ne: 'तपाईंका धेरै कोड छन्। तल एउटा पुरानो कोड रद्द गर्नुहोस्।',
      en: 'You have too many codes. Cancel an old one below.',
    );
    setState(() {
      _sharing = true;
      _shareError = null;
    });
    try {
      return await _codeToShare();
    } catch (error) {
      if (_current) {
        setState(() => _shareError = error is ApiRequestException &&
                error.errorCode == 'FAMILY_CODE_LIMIT'
            ? tooMany
            : failed);
      }
    } finally {
      if (_current) setState(() => _sharing = false);
    }
    return null;
  }

  /// Keep the sharing actions in place while making or refreshing a code.
  Widget _hero(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final code = _made?.code;
    final share = FilledButton.icon(
      key: const Key('access-invite-share'),
      onPressed: _sharing ? null : () => _shareInvitation(),
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      icon: const AppIcon(AppGlyph.share),
      label: Text(
        copy(ne: 'निमन्त्रणा साझा गर्नुहोस्', en: 'Share invitation'),
        textAlign: TextAlign.center,
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_codesOn) ...[
            Text(
              copy(ne: 'तपाईंको पारिवारिक कोड', en: 'Your family code'),
              textAlign: TextAlign.center,
              style: theme.titleMedium,
            ),
            const SizedBox(height: 6),
            // One line at any text size: a split code is misread.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: code == null
                  ? Text(
                      '••••-••••',
                      style: theme.displaySmall
                          ?.copyWith(color: context.colors.muted),
                    )
                  : SelectableText(
                      code,
                      key: const Key('family-code-made'),
                      maxLines: 1,
                      style: theme.displaySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2,
                      ),
                    ),
            ),
            const SizedBox(height: 6),
          ],
          Text(
            _codesOn
                ? copy(
                    ne: 'आफन्तले एपमा साइन इन गरेर यो कोड लेख्दा हाम्रो परिवार भेट्छन्। आफ्नै आफन्तलाई मात्र दिनुहोस्।',
                    en: 'Your relative signs in to the app and types this code to find our family. Give it only to relatives.',
                  )
                : copy(
                    ne: 'व्हाट्सएप, भाइबर वा एसएमएसबाट परिवारलाई सरल निर्देशन पठाउनुहोस्।',
                    en: 'Send simple steps to your family by WhatsApp, Viber or SMS.',
                  ),
            textAlign: TextAlign.center,
            style: theme.bodyMedium,
          ),
          const SizedBox(height: 16),
          share,
          if (_codesOn) ...[
            const SizedBox(height: 12),
            FamilyCodePictureButton(
                code: code ?? '',
                enabled: !_sharing,
                onPrepare: _showCode,
                resolveFamilyName: () =>
                    _qrFamily?.name(context.usesNepali) ??
                    copy(
                        ne: 'परिवारको नाम उपलब्ध छैन',
                        en: 'Family name unavailable'),
                familyName: _qrFamily?.name(context.usesNepali) ??
                    copy(
                        ne: 'परिवारको नाम उपलब्ध छैन',
                        en: 'Family name unavailable'),
                familyCodeJoin: _familyCodeJoin),
          ],
          if (_codesOn)
            // Gone once the code shows; its space stays so the page never jumps.
            Visibility(
              visible: code == null,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: TextButton(
                key: const Key('family-code-show'),
                style: TextButton.styleFrom(foregroundColor: context.colors.accent, minimumSize: const Size(48, 48)),
                onPressed: _sharing ? null : _showCode,
                child: Text(copy(
                    ne: 'कोड मात्र देखाउनुहोस्', en: 'Just show the code')),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _load({bool more = false}) async {
    final serial = ++_loadSerial;
    setState(() {
      _loading = true;
      _listFailed = false;
    });
    try {
      final cursor = more ? _cursor : null;
      final result = await widget.api.requestJson(
        '/auth/access-invites/mine?limit=20${cursor == null ? '' : '&cursor=${Uri.encodeQueryComponent(cursor)}'}',
      );
      if (!_current || serial != _loadSerial) return;
      if (result is! Map || result['items'] is! List) {
        throw const FormatException('Malformed invite list');
      }
      final items = (result['items'] as List).map(_Invite.parse).toList();
      final next = result['nextCursor'];
      setState(() {
        _invites = more ? [..._invites, ...items] : items;
        _cursor = next is String ? next : null;
        _loading = false;
      });
    } catch (_) {
      if (_current && serial == _loadSerial) {
        setState(() {
          _loading = false;
          _listFailed = true;
        });
      }
    }
  }

  String _failure(Object error) {
    final status = error is ApiRequestException ? error.statusCode : null;
    final copy = context.launchText;
    return switch (status) {
      400 => copy(
          ne: 'इमेल ठेगाना मिलेन। जाँचेर फेरि प्रयास गर्नुहोस्।',
          en: 'Check the email address and try again.',
        ),
      403 => copy(
          ne: 'यो खाताबाट निमन्त्रणा दिन मिल्दैन।',
          en: 'This account cannot send invites.',
        ),
      409 => copy(
          ne: 'यो इमेललाई पहिल्यै निमन्त्रणा दिइएको छ।',
          en: 'This email already has an active invite.',
        ),
      429 => copy(
          ne: 'अहिले धेरै निमन्त्रणा दिइसकियो। पछि फेरि प्रयास गर्नुहोस्।',
          en: 'You have reached the invite limit for now. Try again later.',
        ),
      _ => copy(
          ne: 'अहिले काम पूरा भएन। केही समयपछि फेरि प्रयास गर्नुहोस्।',
          en: 'That did not go through. Wait a moment and try again.',
        ),
    };
  }

  Future<void> _send() async {
    if (!_current || _busy) return;
    final email = _email.text.trim();
    if (!_emailFormat.hasMatch(email)) {
      setState(
        () => _error = context.launchText(
          ne: 'पूरा इमेल ठेगाना राख्नुहोस्।',
          en: 'Enter a complete email address.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _invitedHint = null;
    });
    try {
      final result = await widget.api.requestJson(
        '/auth/access-invites',
        method: 'POST',
        data: {'channel': 'email', 'destination': email},
      );
      if (!_current) return;
      final invite = _Invite.parse(result);
      _email.clear();
      setState(() => _invitedHint = invite.hint);
      _load();
    } catch (error) {
      if (_current) setState(() => _error = _failure(error));
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _copyMessage() async {
    final message = context.launchText(
      ne: 'तपाईंलाई हाम्रो परिवारको एपमा निमन्त्रणा छ। एप खोल्नुहोस् र मैले निमन्त्रणा दिएको इमेलबाट साइन इन गर्नुहोस्।',
      en: 'You are invited to our family app. Open the app and sign in with the email address I invited.',
    );
    final done = context.launchText(ne: 'सन्देश कपी भयो', en: 'Message copied');
    final failed = context.launchText(
      ne: 'सन्देश कपी भएन',
      en: 'Could not copy the message',
    );
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: message));
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  Future<void> _revoke(_Invite invite) async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        title: Text(
          copy(ne: 'निमन्त्रणा रद्द गर्ने?', en: 'Cancel this invite?'),
        ),
        content: Text(invite.hint),
        actions: [
          TextButton(style: context.refusal, 
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it')),
          ),
          FilledButton(
            key: const Key('access-invite-revoke-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel invite')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_current || _busy) return;
    // The list is far below the top of the page, so a failure is said here.
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _invitedHint = null;
    });
    try {
      await widget.api.requestJson(
        '/auth/access-invites/${Uri.encodeComponent(invite.id)}/revoke',
        method: 'POST',
      );
    } catch (error) {
      if (mounted && _current) {
        messenger.showSnackBar(SnackBar(content: Text(_failure(error))));
      }
    } finally {
      if (_current) {
        setState(() => _busy = false);
        _load();
      }
    }
  }

  Future<void> _cancelCode(_FamilyCode code) async {
    if (!_current || _busy) return;
    final copy = context.launchText;
    final messenger = ScaffoldMessenger.of(context);
    var canRemoveWaiting = false;
    try {
      canRemoveWaiting = (await widget.api.capabilities()).familyCodeJoin;
    } catch (_) {
      canRemoveWaiting = false;
    }
    if (!mounted || !_current) return;
    var removeWaiting = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialogState) => AppDialog(
          title: Text(copy(ne: 'यो कोड रद्द गर्ने?', en: 'Cancel this code?')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(copy(
                  ne: 'यो कोड पाउने कसैले पनि यसबाट परिवार खोज्न सक्ने छैनन्।',
                  en: 'Nobody can use it to find your family any more.')),
              if (canRemoveWaiting) ...[
                const SizedBox(height: 12),
                CheckboxListTile(
                  key: const Key('family-code-cancel-remove-waiting'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: removeWaiting,
                  onChanged: (v) =>
                      setDialogState(() => removeWaiting = v == true),
                  title: Text(
                    copy(
                      ne: 'यो कोडबाट आएर पर्खिरहेका सबैलाई पनि हटाउनुहोस्',
                      en: 'Also remove everybody waiting who came with it',
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(style: context.refusal, 
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(copy(ne: 'राख्नुहोस्', en: 'Keep it')),
            ),
            FilledButton(
              key: const Key('family-code-cancel-confirm'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel code')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !_current || _busy) return;
    final failed = copy(
        ne: 'कोड रद्द भएन। फेरि प्रयास गर्नुहोस्।',
        en: 'The code was not cancelled. Try again.');
    setState(() => _busy = true);
    try {
      await widget.api.requestJson(
        '/genealogy/family-codes/${Uri.encodeComponent(code.id)}/revoke',
        method: 'POST',
        data: canRemoveWaiting ? {'removeWaiting': removeWaiting} : null,
      );
      if (_current && _made?.id == code.id) setState(() => _made = null);
    } catch (_) {
      if (_current) messenger.showSnackBar(SnackBar(content: Text(failed)));
    } finally {
      if (_current) {
        setState(() => _busy = false);
        _loadCodes();
      }
    }
  }

  /// The code's last day, the BS date first as elsewhere in the app.
  String _lastDay(BuildContext context, DateTime day) {
    final bs = BsDay.fromAd(day);
    final both = [
      if (bs != null) context.bsDate(bs),
      friendlyDate(day, nepali: context.usesNepali),
    ].join(' · ');
    return context.launchText(ne: '$both सम्म चल्छ', en: 'Works until $both');
  }

  String _useLine(BuildContext context, _FamilyCode code,
      {required bool nepali}) {
    final copy = context.launchText;
    final used = localDigits('${code.useCount}', nepali: nepali);
    if (code.maxUses case final max?) {
      return copy(
          ne: '${localDigits('$max', nepali: nepali)} मध्ये $used पटक प्रयोग भयो',
          en: 'Used ${code.useCount} of $max times');
    }
    if (code.useCount == 0) {
      return copy(ne: 'अहिलेसम्म प्रयोग भएको छैन', en: 'Not used yet');
    }
    return copy(
        ne: '$used पटक प्रयोग भयो',
        en: code.useCount == 1 ? 'Used once' : 'Used ${code.useCount} times');
  }

  List<Widget> _familyCodes(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    return [
      const SizedBox(height: 12),
      HeritageHeading(copy(ne: 'मेरा पारिवारिक कोड', en: 'My family codes')),
      for (final code in _codes)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          // Stacked, so large text keeps the full width.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_lastDay(context, code.expiresAt.toLocal())),
              Text(
                _useLine(context, code, nepali: nepali),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (code.full) ...[
                const SizedBox(height: 4),
                Text(
                    copy(
                        ne: 'यो कोड भरियो। नयाँ बनाउनुहोस्।',
                        en: 'This code is full. Make a new one.'),
                    key: Key('family-code-full-${code.id}')),
                const SizedBox(height: 8),
                FilledButton(
                  key: Key('family-code-new-${code.id}'),
                  style:
                      FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: _sharing || _busy ? null : _makeNewCode,
                  child: Text(
                      copy(ne: 'नयाँ कोड बनाउनुहोस्', en: 'Make a new code')),
                ),
              ],
              TextButton(
                key: Key('family-code-cancel-${code.id}'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _busy ? null : () => _cancelCode(code),
                child: Text(
                    copy(ne: 'यो कोड रद्द गर्नुहोस्', en: 'Cancel this code')),
              ),
            ],
          ),
        ),
      if (_codesLoading)
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
              height: 80, child: ColoredBox(color: context.colors.stone)),
        )
      else if (_codesFailed) ...[
        Text(
            copy(ne: 'कोडहरू देखाउन सकिएन।', en: 'Could not show your codes.')),
        TextButton(style: context.redWords, 
          key: const Key('family-code-retry'),
          onPressed: _loadCodes,
          child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
        ),
      ] else if (_codes.isEmpty)
        Text(copy(
            ne: 'अहिले कुनै कोड छैन। निमन्त्रणा साझा गर्दा नयाँ कोड बन्छ।',
            en: 'No codes now. Sharing the invitation makes one.')),
    ];
  }

  Widget _codePlaceholder(BuildContext context) => Semantics(
        label: context.launchText(ne: 'लोड हुँदैछ…', en: 'Loading…'),
        child: Column(key: const Key('invite-code-loading'), children: [
          for (final height in [240.0, 24.0, 100.0])
            Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Container(
                    height: height,
                    decoration: BoxDecoration(
                        color: context.colors.stone,
                        borderRadius: BorderRadius.circular(20)))),
        ]),
      );

  Widget _codeRetry(BuildContext context) => TextButton(style: context.redWords, 
        key: const Key('invite-code-load-retry'),
        onPressed: _loadCodes,
        child: Text(context.launchText(
            ne: 'लोड हुन सकेन। फेरि प्रयास गर्नुहोस्।',
            en: 'Could not load. Try again.')),
      );

  String _statusLabel(_Invite invite) {
    final copy = context.launchText;
    final date =
        friendlyDate(invite.expiresAt.toLocal(), nepali: context.usesNepali);
    return switch (invite.status) {
      'issued' => copy(ne: 'खुला · $date सम्म', en: 'Open · until $date'),
      'used' => copy(ne: 'प्रयोग भयो', en: 'Used'),
      'revoked' => copy(ne: 'रद्द गरियो', en: 'Cancelled'),
      'expired' => copy(ne: 'म्याद सकियो', en: 'Expired'),
      _ => copy(ne: 'स्थिति उपलब्ध छैन', en: 'Status unavailable'),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(
        body: Center(
          child: Text(
            context.launchText(
                ne: _scopeValid
                    ? 'तपाईंको साइन इन बदलियो'
                    : 'परिवारको पहुँच बदलियो। यो पृष्ठ फेरि खोल्नुहोस्।',
                en: _scopeValid
                    ? 'Your sign-in changed'
                    : 'Family access changed. Open this page again.'),
          ),
        ),
      );
    }
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: BarTitle(
          copy(ne: 'परिवारको सदस्यलाई निम्तो', en: 'Invite family member'),
        ),
      ),
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          children: [
            InviteList(api: widget.api),
            if (_linksOff)
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                      copy(
                          ne: 'एक जनाका लागि बनाइने निम्तो लिङ्क अहिले बन्द छ। तलको सन्देश${_codesOn ? ' र पारिवारिक कोड' : ''} अझै पठाउन सकिन्छ।',
                          en: 'Personal invitation links are switched off for now. You can still send the message${_codesOn ? ' and family code' : ''} below.'),
                      key: const Key('invite-links-off'))),
            if (!_codesChecked && _codesLoading)
              _codePlaceholder(context)
            else if (!_codesChecked && _codesFailed) ...[
              _codeRetry(context),
              _hero(context),
            ] else if (_sharingFamily?.mayShareCode != false)
              _hero(context),
            if (_shareError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _shareError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            if (_sharingFamily case final family?
                when !family.mayShareCode) ...[
              const SizedBox(height: 12),
              SoftCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(copy(
                            ne: 'तपाईंको परिवारका व्यवस्थापकले मात्र कोड बाँड्नुहुन्छ। उहाँहरूमध्ये एक जनालाई सोध्नुहोस्।',
                            en: 'Only admins of your family share the code. Ask one of them.')),
                        for (final admin in family.codeSharers)
                          Text(admin.name(context.usesNepali)),
                      ]),
                ),
              ),
            ],
            if (_codesOn) ..._familyCodes(context),
            if (_distantOn) ...[
              const SizedBox(height: 12),
              SoftCard(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: LinkRow(
                  key: const Key('access-invite-distant'),
                  glyph: AppGlyph.tree,
                  title: copy(
                    ne: 'उहाँको नाता के पर्छ?',
                    en: 'How are they related?',
                  ),
                  subtitle: copy(
                    ne: 'टाढाका आफन्त वा स्थान थाहा नभएका व्यक्तिलाई जोड्नुहोस्',
                    en: 'Invite a distant relative or someone without a known place',
                  ),
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          DistantInviteChoiceScreen(api: widget.api),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_emailOn) ...[
              HeritageHeading(
                copy(ne: 'इमेलबाट अनुमति दिनुहोस्', en: 'Allow by email'),
              ),
              Text(
                copy(
                  ne: 'निमन्त्रणाले साइन इन गर्न मात्र दिन्छ। यसले वंशवृक्षमा नाम थप्दैन।',
                  en: 'An invite only lets someone sign in. It does not add them to the family tree.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('access-invite-email'),
                controller: _email,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  labelText: copy(ne: 'उहाँको इमेल', en: 'Their email address'),
                ),
              ),
              const SizedBox(height: 12),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              FilledButton(
                key: const Key('access-invite-send'),
                onPressed: _busy ? null : _send,
                child: Text(
                  _busy
                      ? copy(ne: 'पर्खनुहोस्…', en: 'Please wait…')
                      : copy(ne: 'निमन्त्रणा दिनुहोस्', en: 'Invite'),
                ),
              ),
              if (_invitedHint != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    copy(
                      ne: '$_invitedHint अब साइन इन गर्न सक्नुहुन्छ। हामी इमेल पठाउँदैनौं, त्यसैले एप खोलेर यही इमेलबाट साइन इन गर्न आफैं भन्नुहोस्।',
                      en: '$_invitedHint can now sign in. We do not email them, so tell them to open the app and sign in with that email.',
                    ),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(style: context.redWords, 
                    key: const Key('access-invite-copy'),
                    onPressed: _copyMessage,
                    icon: const AppIcon(AppGlyph.copy),
                    label: Text(
                      copy(ne: 'सन्देश कपी गर्नुहोस्', en: 'Copy message'),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              HeritageHeading(copy(ne: 'मेरा निमन्त्रणाहरू', en: 'My invites')),
              for (final invite in _invites)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(invite.hint),
                  subtitle: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: SoftPill(
                      _statusLabel(invite),
                      background: context.colors.stone,
                    ),
                  ),
                  trailing: invite.status == 'issued'
                      ? TextButton(
                          key: Key('access-invite-revoke-${invite.id}'),
                          onPressed: _busy ? null : () => _revoke(invite),
                          child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel')),
                        )
                      : null,
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_listFailed) ...[
                Text(
                  copy(
                    ne: 'निमन्त्रणाहरू देखाउन सकिएन।',
                    en: 'Could not show your invites.',
                  ),
                ),
                TextButton(style: context.redWords, 
                  key: const Key('access-invite-retry'),
                  onPressed: () => _load(),
                  child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again')),
                ),
              ] else if (_invites.isEmpty)
                Text(
                  copy(
                    ne: 'अहिलेसम्म निमन्त्रणा दिनुभएको छैन।',
                    en: 'You have not invited anyone yet.',
                  ),
                )
              else if (_cursor != null)
                TextButton(style: context.redWords, 
                  onPressed: () => _load(more: true),
                  child: Text(copy(ne: 'अझै हेर्नुहोस्', en: 'Load more')),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
