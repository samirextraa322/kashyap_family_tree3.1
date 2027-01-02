import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/family_code_join.dart';
import '../../services/family_code_photo.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/page_header.dart';
import '../../widgets/qr_camera.dart';
import '../new_family/family_page_parts.dart';
import '../start/qr_scan_screen.dart' show QrCameraBuilder;
import 'find_yourself_screen.dart';
import '../../widgets/look/app_icon.dart';

/// Page 1 (`code-1-enter.png`): Enter a family code (8 rounded boxes that
/// accept paste, lowercase, spaces, dashes), optional QR scan, kind error or
/// rate-limit message, then the family preview card + "See the family tree".
class EnterFamilyCodeScreen extends StatefulWidget {
  const EnterFamilyCodeScreen({
    super.key,
    required this.api,
    this.initialPreview,
    this.initialCode,
    this.camera,
    this.pickQrPhoto,
    this.onRequestSubmitted,
  });

  final GenealogyApiService api;
  final FamilyCodePreview? initialPreview;
  final String? initialCode;
  final QrCameraBuilder? camera;
  final Future<String?> Function()? pickQrPhoto;

  /// Called when the newcomer submits a request in Pages 2–4.
  final ValueChanged<FamilyCodeJoinRequest>? onRequestSubmitted;

  @override
  State<EnterFamilyCodeScreen> createState() => _EnterFamilyCodeScreenState();
}

class _EnterFamilyCodeScreenState extends State<EnterFamilyCodeScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _seeTreeKey = GlobalKey();
  late final int _session;
  FamilyCodePreview? _preview;
  bool _busy = false;
  String? _checkedCode;
  String? _error;

  /// The server said the code itself is wrong: sending it again cannot help.
  bool _wrongCode = false;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;
  String get _normalized => normalizeFamilyCodeInput(_input.text);

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    widget.api.sessionChanges.addListener(_sessionChanged);
    _preview = widget.initialPreview;
    if (widget.initialCode != null) {
      _input.text = normalizeFamilyCodeInput(widget.initialCode!);
    }
    _input.addListener(_onChanged);
  }

  void _sessionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_sessionChanged);
    _input.removeListener(_onChanged);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged() {
    final clean = normalizeFamilyCodeInput(_input.text);
    if (clean != _input.text) {
      _input.value = TextEditingValue(
        text: clean,
        selection: TextSelection.collapsed(offset: clean.length),
      );
      return;
    }
    setState(() {
      _error = null;
      if (clean != _checkedCode) _preview = null;
    });
    if (clean.length == familyCodeLength && _preview == null && !_busy) {
      _checkCode(clean);
    }
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final raw = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (!_current || raw.trim().isEmpty) return;
      final extracted = extractFamilyCode(raw) ?? raw;
      final clean = normalizeFamilyCodeInput(extracted);
      _input.text = clean;
    } catch (_) {
      // Typing still works.
    }
  }

  Future<void> _scanQr() async {
    final scanned = await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(
        fullscreenDialog: true,
        builder: (_) => _FamilyCodeQrScanner(camera: widget.camera),
      ),
    );
    if (!_current || scanned == null || scanned.trim().isEmpty) return;
    _acceptQr(scanned);
  }

  void _acceptQr(String scanned) {
    final code = familyCodeQrPayload(scanned);
    if (code != null) {
      _input.text = code;
    } else {
      setState(() => _error = context.launchText(
          ne: 'यो पारिवारिक कोड होइन। आफन्तसँग पारिवारिक कोड माग्नुहोस्।',
          en: 'This is not a family code. Ask your relative for a family code.'));
    }
  }

  Future<void> _gallery() async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    String? text;
    try {
      text = await (widget.pickQrPhoto ?? pickFamilyCodePhoto)();
    } catch (_) {
      text = '';
    }
    if (!_current) return;
    setState(() => _busy = false);
    if (text == null) return;
    if (text.isEmpty) {
      setState(() => _error = context.launchText(
          ne: 'यो फोटोमा QR कोड भेटिएन। अर्को फोटो छान्नुहोस् वा कोड लेख्नुहोस्।',
          en: 'No QR code in this photo. Try another photo or type the code.'));
    } else {
      _acceptQr(text);
    }
  }

  Future<void> _checkCode(String normalized) async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _wrongCode = false;
      _checkedCode = normalized;
    });
    try {
      final preview = await previewFamilyCode(widget.api, normalized);
      if (!_current) return;
      if (_normalized != normalized) return;
      setState(() {
        _preview = preview;
        _busy = false;
      });
      // The answer and its button come below the boxes: the keyboard goes and
      // they are brought into view, so nobody waits at a page that did work.
      _focus.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final found = _seeTreeKey.currentContext;
        if (found != null) Scrollable.ensureVisible(found, alignment: 1);
      });
      familyCodeJoinStatusPulse.value++;
    } catch (error) {
      if (!_current || _normalized != normalized) return;
      setState(() {
        _busy = false;
        _preview = null;
        _wrongCode = error is ApiRequestException &&
            error.errorCode == 'FAMILY_CODE_INVALID';
        _error = familyCodeJoinErrorText(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current && _normalized != normalized) {
        setState(() => _busy = false);
        if (_normalized.length == familyCodeLength) _checkCode(_normalized);
      }
    }
  }

  Future<void> _openTree() async {
    final preview = _preview;
    if (preview == null || !_current) return;
    final submitted = await Navigator.push<FamilyCodeJoinRequest>(
      context,
      MaterialPageRoute<FamilyCodeJoinRequest>(
        builder: (_) => FindYourselfScreen(
          api: widget.api,
          familyId: preview.familyId,
          familyNameNepali: preview.familyNameNepali,
          familyNameEnglish: preview.familyNameEnglish,
          peopleCount: preview.peopleCount,
        ),
      ),
    );
    if (!_current || submitted == null || !mounted) return;
    familyCodeJoinStatusPulse.value++;
    if (widget.onRequestSubmitted != null) {
      widget.onRequestSubmitted!(submitted);
    } else {
      Navigator.pop(context, submitted);
    }
  }

  Widget _codeBoxes(BuildContext context) {
    final colors = context.colors;
    final code = _normalized;
    final hasFocus = _focus.hasFocus;
    final screenW = MediaQuery.sizeOf(context).width;
    final boxW = ((screenW - 40 - 7 * 6) / familyCodeLength).clamp(28.0, 42.0);
    final boxH = (boxW * 1.32).clamp(48.0, 56.0);
    final fontSize = (boxW * 0.56).clamp(16.0, 23.0);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focus.requestFocus(),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 8,
            children: [
              for (var i = 0; i < familyCodeLength; i++)
                Container(
                  key: Key('fcjoin-box-$i'),
                  width: boxW,
                  height: boxH,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == code.length && hasFocus
                        ? colors.softPeach
                        : (isDark ? colors.raised : colors.surface),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: colors.shadow.withValues(alpha: 0.22),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Text(
                    i < code.length ? code[i] : '',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                      height: 1.0,
                    ),
                  ),
                ),
            ],
          ),
          // Invisible backing field handles typing, paste, selection, keyboard,
          // and screen readers reliably across Android/iOS.
          Positioned.fill(
            child: Opacity(
              opacity: 0.0,
              // Unseen, but still the box a screen reader types into.
              alwaysIncludeSemantics: true,
              child: TextField(
                key: const Key('fcjoin-code-input'),
                controller: _input,
                focusNode: _focus,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.done,
                keyboardType: TextInputType.text,
                onSubmitted: (_) {
                  if (_normalized.length == familyCodeLength) {
                    _checkCode(_normalized);
                  }
                },
                decoration: InputDecoration(
                  labelText: context.launchText(
                    ne: 'पारिवारिक कोड',
                    en: 'Family code',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) {
      return Scaffold(body: Center(child: Text(context.launchText(
        ne: 'तपाईंको साइन इन बदलियो', en: 'Your sign-in changed'))));
    }

    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context);
    final preview = _preview;
    final countText = preview == null
        ? ''
        : localDigits('${preview.peopleCount}', nepali: nepali);

    return Theme(
      data: AppTheme.tabLook(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: context.colors.background,
          body: Column(
            children: [
              PageHeader(
                compact: true,
                leading: const HeaderBack(),
                child: PageTitle(
                  widget.api.familyPlaces.places.isEmpty
                    ? copy(ne: 'परिवारमा जोडिनुहोस्', en: 'Join your family')
                    : copy(ne: 'अर्को परिवारमा जोडिनुहोस्', en: 'Join another family'),
                  subtitle: copy(
                    ne: 'आफन्तले दिनुभएको कोड लेख्नुहोस्',
                    en: 'Type the code a relative gave you',
                  ),
                  compact: true,
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: pageInsets(
                    context,
                    const EdgeInsets.fromLTRB(20, 18, 20, 24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.api.familyPlaces.places.isNotEmpty) ...[
                        SoftCard(child: Padding(padding: const EdgeInsets.all(14), child: Text(
                          copy(ne: 'तपाईंको हालको परिवार खुलै रहन्छ।', en: 'Your current family stays open.'),
                          style: Theme.of(context).textTheme.bodyMedium))),
                        const SizedBox(height: 16),
                      ],
                      _codeBoxes(context),
                      const SizedBox(height: 8),
                      if (preview == null) Text(
                        copy(ne: 'कोड लेख्न बाकसहरू थिच्नुहोस्', en: 'Tap the boxes to type'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      if (preview == null) Align(
                        alignment: Alignment.center,
                        child: TextButton.icon(
                          key: const Key('fcjoin-paste'),
                          style: TextButton.styleFrom(
                            foregroundColor: context.colors.accent,
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _busy ? null : _pasteFromClipboard,
                          icon: const AppIcon(AppGlyph.paste, size: 20),
                          label: Text(
                              copy(ne: 'कोड टाँस्नुहोस्', en: 'Paste code')),
                        ),
                      ),
                      if (preview == null) ...[
                      const SizedBox(height: 4),
                      Text(
                        copy(
                          ne: 'वा उहाँको फोनको QR कोड स्क्यान गर्नुहोस्',
                          en: 'Or scan the QR code on their phone',
                        ),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      FamilySecondaryButton(
                        buttonKey: const Key('fcjoin-scan-qr'),
                        icon:
                            FamilyQrGlyph(color: context.colors.text, size: 20),
                        label: copy(
                            ne: 'QR कोड स्क्यान गर्नुहोस्', en: 'Scan QR code'),
                        background:
                            context.colors.softPeach.withValues(alpha: 0.65),
                        onPressed: _busy ? null : _scanQr,
                      ),
                      TextButton.icon(
                        key: const Key('fcjoin-gallery'),
                        style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                            minimumSize: const Size(48, 48)),
                        onPressed: _busy ? null : _gallery,
                        icon: const AppIcon(AppGlyph.photo),
                        label: Text(copy(
                            ne: 'ग्यालरीबाट छान्नुहोस्',
                            en: 'Choose from gallery')),
                      ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 18),
                        Semantics(
                          liveRegion: true,
                          child: SoftCard(
                            key: const Key('fcjoin-error'),
                            margin: EdgeInsets.zero,
                            color: context.colors.softPeach,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(
                                      color: context.colors.text,
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (_busy) ...[
                        const SizedBox(height: 22),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            copy(ne: 'कोड जाँच्दै…', en: 'Checking code…'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                      if (preview != null) ...[
                        const SizedBox(height: 26),
                        SoftCard(
                          key: const Key('fcjoin-preview-card'),
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                HeritageAvatar(name: preview.familyName(nepali: nepali).characters.first, size: 44),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        preview.familyName(nepali: nepali),
                                        style: theme.textTheme.titleLarge,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _previewSubtitle(
                                          context,
                                          countText: countText,
                                          inviter: preview.inviterFirstName,
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        FamilyPrimaryButton(
                          key: _seeTreeKey,
                          buttonKey: const Key('fcjoin-see-tree'),
                          label: copy(
                            ne: widget.api.familyPlaces.places.isEmpty ? 'वंशवृक्ष हेर्नुहोस्' : '${preview.familyName(nepali: true)}मा जोडिन अनुरोध गर्नुहोस्',
                            en: widget.api.familyPlaces.places.isEmpty ? 'See the family tree' : 'Ask to join ${preview.familyName(nepali: false)}',
                          ),
                          onPressed: _busy ? null : _openTree,
                        ),
                      ] else if (_normalized.length == familyCodeLength &&
                          !_busy &&
                          !_wrongCode &&
                          _error != null) ...[
                        const SizedBox(height: 16),
                        FamilyPrimaryButton(
                          buttonKey: const Key('fcjoin-retry'),
                          label: copy(
                              ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                          onPressed: () => _checkCode(_normalized),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _previewSubtitle(
    BuildContext context, {
    required String countText,
    required String? inviter,
  }) {
    final copy = context.launchText;
    final cleanInviter = inviter?.trim();
    if (cleanInviter != null && cleanInviter.isNotEmpty) {
      return copy(
        ne: 'वृक्षमा $countText जना · $cleanInviterले बोलाउनुभएको',
        en: '$countText people in the tree · invited by $cleanInviter',
      );
    }
    return copy(
      ne: 'वृक्षमा $countText जना',
      en: '$countText people in the tree',
    );
  }
}

class _FamilyCodeQrScanner extends StatefulWidget {
  const _FamilyCodeQrScanner({this.camera});

  final QrCameraBuilder? camera;

  @override
  State<_FamilyCodeQrScanner> createState() => _FamilyCodeQrScannerState();
}

class _FamilyCodeQrScannerState extends State<_FamilyCodeQrScanner> {
  QrCameraProblem? _problem;
  bool _returned = false;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final builder = widget.camera ??
        (onText, onProblem) => QrCamera(onText: onText, onProblem: onProblem);

    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'QR कोड स्क्यान गर्नुहोस्', en: 'Scan QR code')),
      ),
      body: _problem != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _problem == QrCameraProblem.denied
                          ? copy(
                              ne: 'क्यामेरा चलाउने अनुमति छैन। कोड टाइप गरेर पनि जान सक्नुहुन्छ।',
                              en: 'Camera permission is turned off. You can type the code instead.',
                            )
                          : copy(
                              ne: 'क्यामेरा उपलब्ध छैन। कोड टाइप गरेर पनि जान सक्नुहुन्छ।',
                              en: 'Camera is not available. You can type the code instead.',
                            ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(
                          copy(ne: 'कोड टाइप गर्नुहोस्', en: 'Type the code')),
                    ),
                  ],
                ),
              ),
            )
          : builder(
              (text) {
                if (_returned || !mounted) return;
                _returned = true;
                Navigator.pop(context, text);
              },
              (problem) {
                if (mounted) setState(() => _problem = problem);
              },
            ),
    );
  }
}
