import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_connections.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/qr_camera.dart';
import '../new_family/family_page_parts.dart';
import '../start/qr_scan_screen.dart' show QrCameraBuilder;
import 'connect_detail_screen.dart';
import 'connect_shared.dart';

enum _Step { enter, scanning, cameraDenied, cameraUnavailable, preview, declined }

/// Answer flow opened from My family by "I have a code from my spouse": paste
/// or scan a connection code, look at the couple and family name, then answer
/// Yes or No without showing "has agreed" or "has an account" of the partner.
class ConnectAnswerFlowScreen extends StatefulWidget {
  const ConnectAnswerFlowScreen({
    super.key,
    required this.api,
    this.activeFamily,
    this.camera,
  });

  final GenealogyApiService api;
  final Family? activeFamily;
  final QrCameraBuilder? camera;

  @visibleForTesting
  static QrCameraBuilder? testCamera;

  @override
  State<ConnectAnswerFlowScreen> createState() =>
      _ConnectAnswerFlowScreenState();
}

class _ConnectAnswerFlowScreenState extends State<ConnectAnswerFlowScreen> {
  late final int _session;
  final _input = TextEditingController();
  _Step _step = _Step.enter;
  String? _code;
  FamilyConnectionPreview? _preview;
  bool _busy = false;
  bool _noMarriage = false;
  bool _noFamily = false;
  bool _returnedFromAddSpouse = false;
  bool _chooseFamily = false;
  bool _lostAnswer = false;
  bool? _lastAccept;
  List<Family> _myFamilies = const [];
  String? _selectedFamilyId;
  String? _error;

  bool get _current => mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.pushSessionGeneration;
    _selectedFamilyId = widget.activeFamily?.id;
    widget.api.sessionChanges.addListener(_changed);
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_changed);
    _code = null;
    _preview = null;
    _input.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      _input.clear();
      setState(() {
        _code = null;
        _preview = null;
        _myFamilies = const [];
        _step = _Step.enter;
      });
    }
  }

  Future<void> _look(String raw, {bool fromQr = false}) async {
    if (!_current || _busy) return;
    final parsed = fromQr ? connectCodeFromQr(raw) : connectCodeFromPaste(raw);
    if (parsed == null) {
      setState(() {
        _step = _Step.enter;
        _error = fromQr
            ? context.launchText(
                ne: 'यो परिवार जोड्ने कोड होइन। जीवनसाथीको फोनमा देखिएको जोड्ने कोड स्क्यान गर्नुहोस्।',
                en: 'This is not a family connection code. Scan the connection code on your spouse’s phone.',
              )
            : context.launchText(
                ne: 'यो कोड मिलेको देखिएन। जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'This code does not look right. Check it and try again.',
              );
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _noMarriage = false;
      _noFamily = false;
      _returnedFromAddSpouse = false;
      _chooseFamily = false;
      _lostAnswer = false;
      _step = _Step.enter;
    });
    try {
      final preview = await lookFamilyConnection(widget.api, parsed);
      if (!_current) return;
      setState(() {
        _code = parsed;
        _preview = preview;
        _step = _Step.preview;
      });
    } catch (error) {
      if (!_current) return;
      setState(() {
        _error = isConnectionProblem(error)
            ? context.launchText(
                ne: 'जवाफ आएन। इन्टरनेट जाँचेर फेरि प्रयास गर्नुहोस्।',
                en: 'No answer came. Check your internet and try again.',
              )
            : familyConnectionError(error, nepali: context.usesNepali);
      });
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  void _onQrText(String text) {
    if (_step != _Step.scanning || _busy) return;
    _look(text, fromQr: true);
  }

  Future<void> _answer(bool accept) async {
    final code = _code;
    if (!_current || _busy || code == null) return;
    setState(() {
      _busy = true;
      _lastAccept = accept;
      _error = null;
      _noMarriage = false;
      _noFamily = false;
      _returnedFromAddSpouse = false;
      _lostAnswer = false;
    });
    try {
      final connection = await answerFamilyConnection(
        widget.api,
        code: code,
        accept: accept,
        familyId: accept && _chooseFamily ? _selectedFamilyId : null,
      );
      if (!mounted || !_current) return;
      _code = null;
      _input.clear();
      if (!accept) {
        setState(() {
          _preview = null;
          _step = _Step.declined;
        });
        return;
      }
      if (connection != null) {
        await Navigator.pushReplacement(
          context,
          MaterialPageRoute<bool>(
            builder: (_) => ConnectDetailScreen(
              api: widget.api,
              initial: connection,
              activeFamily: widget.activeFamily,
            ),
          ),
        );
      } else {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (!_current) return;
      final errorCode = error is ApiRequestException ? error.errorCode : null;
      if (errorCode == 'CONNECT_NO_FAMILY') {
        setState(() {
          _noFamily = true;
          _noMarriage = false;
        });
      } else if (errorCode == 'CONNECT_NO_MARRIAGE') {
        await _checkNoMarriageOrNoFamily();
      } else if (errorCode == 'CONNECT_CHOOSE_FAMILY') {
        await _loadOwnFamilies();
      } else if (isConnectionProblem(error)) {
        setState(() {
          _lostAnswer = true;
          _error = context.launchText(
            ne: 'तपाईंको जवाफ पुगेको पक्का भएन। त्यही जवाफ फेरि पठाउनुहोस्।',
            en: 'We could not confirm your answer. Send the same answer again.',
          );
        });
      } else {
        setState(() {
          _error = familyConnectionError(error, nepali: context.usesNepali);
        });
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _loadOwnFamilies() async {
    try {
      final mine = await loadMyFamilies(widget.api);
      if (!_current) return;
      setState(() {
        _myFamilies = mine.families;
        _chooseFamily = true;
        _selectedFamilyId ??= mine.active?.id ?? mine.families.firstOrNull?.id;
        _error = context.launchText(
          ne: 'यो तपाईंको कुन परिवारका लागि हो, छान्नुहोस्।',
          en: 'Choose which of your families this is for.',
        );
      });
    } catch (_) {
      if (!_current) return;
      setState(() {
        _error = context.launchText(
          ne: 'यो तपाईंको कुन परिवारका लागि हो, छान्नुहोस्।',
          en: 'Choose which of your families this is for.',
        );
      });
    }
  }

  Future<void> _checkNoMarriageOrNoFamily() async {
    try {
      final mine = await loadMyFamilies(widget.api);
      if (!_current) return;
      if (mine.families.isEmpty) {
        setState(() {
          _noFamily = true;
          _noMarriage = false;
        });
        return;
      }
      setState(() {
        _noFamily = false;
        _noMarriage = true;
      });
    } catch (_) {
      if (!_current) return;
      setState(() {
        if (widget.activeFamily == null) {
          _noFamily = true;
          _noMarriage = false;
        } else {
          _noMarriage = true;
        }
      });
    }
  }

  Future<void> _pasteCode() async {
    if (!_current || _busy) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || !_current) return;
    final raw = data?.text ?? '';
    if (raw.trim().isEmpty) {
      setState(() {
        _error = context.launchText(
          ne: 'क्लिपबोर्ड खाली छ।',
          en: 'Nothing to paste.',
        );
      });
      return;
    }
    final parsed = connectCodeFromPaste(raw);
    if (parsed == null) {
      setState(() {
        _error = context.launchText(
          ne: 'यो कोड मिलेको देखिएन। जाँचेर फेरि प्रयास गर्नुहोस्।',
          en: 'This code does not look right. Check it and try again.',
        );
      });
      return;
    }
    setState(() {
      _input.text = parsed;
      _error = null;
    });
  }

  Future<void> _goStart() async {
    if (!_current || _busy) return;
    // Keep the entered code only in memory while the user visits Start.
    await openStartFromConnect(context, api: widget.api);
  }

  void _backToEnter() {
    if (!_current || _busy) return;
    setState(() {
      _error = null;
      _noMarriage = false;
      _noFamily = false;
      _returnedFromAddSpouse = false;
      _lostAnswer = false;
      _step = _Step.enter;
    });
  }

  Future<void> _addSpouse() async {
    if (!_current || _busy) return;
    final chosenFamily = _chooseFamily
        ? _myFamilies.where((f) => f.id == _selectedFamilyId).firstOrNull
        : widget.activeFamily;
    final selfName = chosenFamily?.admins
        .where((a) => a.personId == chosenFamily.personId)
        .firstOrNull
        ?.name(context.usesNepali);
    await openAddSpouseFromConnect(
      context,
      api: widget.api,
      personId: chosenFamily?.personId,
      personName: selfName,
    );
    if (!mounted || !_current) return;
    setState(() {
      _noMarriage = false;
      _error = null;
      _returnedFromAddSpouse = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    if (!_current) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Text(
            copy(ne: 'तपाईंको साइन इन बदलियो।', en: 'Your sign-in changed.'),
          ),
        ),
      );
    }
    return switch (_step) {
      _Step.enter => _buildEnter(context),
      _Step.scanning => _buildScanning(context),
      _Step.cameraDenied => _buildCameraMessage(
          context,
          title: copy(
            ne: 'क्यामेरा चलाउन दिइएन',
            en: 'The camera is not allowed',
          ),
          body: copy(
            ne: 'कोड स्क्यान गर्न क्यामेरा चाहिन्छ, वा माथि फर्केर कोड राख्नुहोस्।',
            en: 'Scanning needs the camera, or go back and paste the code instead.',
          ),
        ),
      _Step.cameraUnavailable => _buildCameraMessage(
          context,
          title: copy(
            ne: 'क्यामेरा खोल्न सकिएन',
            en: 'Could not open the camera',
          ),
          body: copy(
            ne: 'कोड कपी गरेर राख्नुहोस्।',
            en: 'Paste the code instead.',
          ),
        ),
      _Step.preview => _buildPreview(context, _preview!),
      _Step.declined => _buildDeclined(context),
    };
  }

  Widget _buildEnter(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectPageTopBar(
                title: copy(
                  ne: 'जीवनसाथीको कोड राख्नुहोस्',
                  en: "Use your spouse's code",
                ),
                onBack: () => Navigator.pop(context),
                backKey: const Key('connect-enter-back'),
              ),
              const SizedBox(height: 20),
              Text(
                copy(
                  ne: 'जीवनसाथीले दिनुभएको कोड यहाँ राख्नुहोस् वा QR कोड स्क्यान गर्नुहोस्।',
                  en: 'Paste the code your spouse gave you, or scan its QR code.',
                ),
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('connect-code-input'),
                controller: _input,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (v) => _look(v),
                decoration: InputDecoration(
                  labelText: copy(ne: 'कोड', en: 'Code'),
                  hintText: copy(ne: 'कोड यहाँ राख्नुहोस्', en: 'Paste the code'),
                  hintMaxLines: 2,
                ),
              ),
              const SizedBox(height: 10),
              FamilySecondaryButton(
                buttonKey: const Key('connect-code-paste'),
                label: copy(ne: 'पेस्ट गर्नुहोस्', en: 'Paste'),
                icon: const Icon(Icons.content_paste_outlined, size: 20),
                onPressed: _busy ? null : _pasteCode,
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                FamilyErrorCard(
                  key: const Key('connect-enter-error'),
                  message: _error!,
                  busy: _busy,
                ),
              ],
              const SizedBox(height: 20),
              FamilyPrimaryButton(
                buttonKey: const Key('connect-code-look'),
                label: copy(ne: 'कोड हेर्नुहोस्', en: 'Check code'),
                onPressed: _busy ? null : () => _look(_input.text),
              ),
              const SizedBox(height: 10),
              FamilySecondaryButton(
                buttonKey: const Key('connect-code-scan'),
                label: copy(ne: 'QR कोड स्क्यान गर्नुहोस्', en: 'Scan QR code'),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _error = null;
                          _step = _Step.scanning;
                        }),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScanning(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final camera = widget.camera ??
        ConnectAnswerFlowScreen.testCamera ??
        (onText, onProblem) => QrCamera(onText: onText, onProblem: onProblem);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectPageTopBar(
                title: copy(ne: 'QR कोड स्क्यान गर्नुहोस्', en: 'Scan QR code'),
                onBack: () => setState(() => _step = _Step.enter),
                backKey: const Key('connect-scan-back'),
              ),
              const SizedBox(height: 16),
              Text(
                copy(
                  ne: 'जीवनसाथीको फोनमा देखिएको जोड्ने QR कोड यो घेराभित्र राख्नुहोस्।',
                  en: 'Hold the connection QR code on your spouse’s phone in the frame.',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 16),
              Semantics(
                label: copy(ne: 'क्यामेरा', en: 'Camera'),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: AspectRatio(
                    aspectRatio: 3 / 4,
                    child: camera(
                      _onQrText,
                      (problem) {
                        if (!_current) return;
                        setState(() {
                          _step = problem == QrCameraProblem.denied
                              ? _Step.cameraDenied
                              : _Step.cameraUnavailable;
                        });
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              FamilySecondaryButton(
                buttonKey: const Key('connect-scan-stop'),
                label: copy(ne: 'कोड राख्न फर्कनुहोस्', en: 'Paste instead'),
                onPressed: () => setState(() => _step = _Step.enter),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCameraMessage(
    BuildContext context, {
    required String title,
    required String body,
  }) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectPageTopBar(
                title: title,
                onBack: () => setState(() => _step = _Step.enter),
              ),
              const SizedBox(height: 24),
              Icon(
                Icons.no_photography_outlined,
                size: 56,
                color: context.colors.accent,
              ),
              const SizedBox(height: 16),
              Text(
                body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 24),
              FamilyPrimaryButton(
                buttonKey: const Key('connect-camera-back-paste'),
                label: copy(ne: 'कोड राख्नुहोस्', en: 'Paste the code'),
                onPressed: () => setState(() => _step = _Step.enter),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context, FamilyConnectionPreview preview) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final colors = context.colors;
    final theme = Theme.of(context);
    final familyName = preview.familyName(nepali);
    final personName = preview.personName(nepali);
    final spouseName = preview.spouseName(nepali);
    final expiresText = connectDateText(context, preview.expiresAt);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _backToEnter();
      },
      child: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: pageInsets(
              context,
              const EdgeInsets.fromLTRB(20, 8, 20, 24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConnectPageTopBar(
                  title: copy(
                    ne: 'परिवार जोड्ने अनुरोध',
                    en: 'Family connection request',
                  ),
                  onBack: _busy ? null : _backToEnter,
                  backKey: const Key('connect-answer-back'),
                ),
              const SizedBox(height: 20),
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      HeritageAvatar(name: familyName, size: 56),
                      const SizedBox(height: 14),
                      Text(
                        familyName,
                        key: const Key('connect-preview-family'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        copy(
                          ne: '$personName र $spouseNameको विवाहबाट',
                          en: 'Through the marriage of $personName and $spouseName',
                        ),
                        key: const Key('connect-preview-couple'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                      if (expiresText != null) ...[
                        const SizedBox(height: 8),
                        SoftPill(
                          copy(
                            ne: 'अन्तिम मिति: $expiresText',
                            en: 'Works until $expiresText',
                          ),
                          background: colors.field,
                          foreground: colors.muted,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const ConnectScopeCard(),
              const SizedBox(height: 14),
              const ConnectNeverCard(),
              const SizedBox(height: 14),
              FamilyInfoNote(
                glyph: AppGlyph.bell,
                text: copy(
                  ne: 'तपाईंले हुन्छ भनेपछि अनुरोध गर्नेले कसले जवाफ दियो भनेर पक्का गर्नुहुन्छ। त्यसपछि दुवै परिवारका व्यवस्थापकलाई ७ दिन आपत्ति जनाउने समय हुन्छ।',
                  en: 'After you say yes, the person who asked checks who answered. Then admins of both families have 7 days to object.',
                ),
              ),
              if (_chooseFamily && _myFamilies.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  copy(
                    ne: 'कुन परिवार जोड्ने?',
                    en: 'Which of your families is this for?',
                  ),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                for (final fam in _myFamilies)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SoftCard(
                      margin: EdgeInsets.zero,
                      color: fam.id == _selectedFamilyId
                          ? colors.softPeach
                          : null,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: Key('connect-answer-family-${fam.id}'),
                        onTap: _busy
                            ? null
                            : () => setState(() => _selectedFamilyId = fam.id),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  fam.name(nepali),
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              if (fam.id == _selectedFamilyId)
                                AppIcon(
                                  AppGlyph.check,
                                  size: 20,
                                  color: colors.accent,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
              if (_returnedFromAddSpouse) ...[
                const SizedBox(height: 16),
                SoftCard(
                  key: const Key('connect-returned-add-spouse'),
                  margin: EdgeInsets.zero,
                  color: colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      copy(
                        ne: 'जीवनसाथी थप्ने अनुरोध पठाइएको भए प्रमाणित भएपछि यहाँ फर्केर फेरि प्रयास गर्नुहोस्।',
                        en: 'If you sent a request to add your spouse, come back and try again once it is verified.',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.text,
                      ),
                    ),
                  ),
                ),
              ],
              if (_noFamily) ...[
                const SizedBox(height: 16),
                ConnectNoFamilyCard(
                  onGoStart: _goStart,
                  busy: _busy,
                ),
              ] else if (_noMarriage) ...[
                const SizedBox(height: 16),
                ConnectNoMarriageCard(
                  onAddSpouse: _addSpouse,
                  busy: _busy,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                FamilyErrorCard(
                  key: const Key('connect-answer-error'),
                  message: _error!,
                  busy: _busy,
                  retryKey: _lostAnswer && _lastAccept != null
                      ? const Key('connect-answer-retry')
                      : null,
                  onRetry: _lostAnswer && _lastAccept != null
                      ? () => _answer(_lastAccept!)
                      : null,
                ),
              ],
              const SizedBox(height: 24),
              ConnectEqualButtons(
                firstKey: const Key('connect-answer-yes'),
                firstLabel: copy(ne: 'हुन्छ, जोड्नुहोस्', en: 'Yes, connect'),
                onFirst: (_busy || _lostAnswer) ? null : () => _answer(true),
                secondKey: const Key('connect-answer-no'),
                secondLabel: copy(ne: 'होइन', en: 'No'),
                onSecond: (_busy || _lostAnswer) ? null : () => _answer(false),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildDeclined(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Icon(
                    Icons.check_circle_outline,
                    size: 48,
                    color: context.colors.muted,
                  ),
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    copy(ne: 'तपाईंले होइन भन्नुभयो।', en: 'You said no.'),
                    textAlign: TextAlign.center,
                    style: theme.titleLarge,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  copy(
                    ne: 'कुनै परिवार जोडिएन।',
                    en: 'No families were connected.',
                  ),
                  textAlign: TextAlign.center,
                  style: theme.bodyLarge?.copyWith(color: context.colors.muted),
                ),
                const SizedBox(height: 24),
                FamilyPrimaryButton(
                  buttonKey: const Key('connect-declined-done'),
                  label: copy(ne: 'ठीक छ', en: 'Done'),
                  onPressed: () => Navigator.pop(context, true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
