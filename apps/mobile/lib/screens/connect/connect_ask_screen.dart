import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/family_connections.dart';
import '../../services/friendly_error.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/phone_guard.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/qr_picture.dart';
import '../access_invite_screen.dart' show inviteShareChannel;
import '../new_family/family_page_parts.dart';
import 'connect_shared.dart';

/// Asker flow: explains what is and is never shared, makes a one-time code,
/// then shows that code once (QR + copy) without ever storing or logging it.
class ConnectAskScreen extends StatefulWidget {
  const ConnectAskScreen({
    super.key,
    required this.api,
    this.activeFamily,
  });

  final GenealogyApiService api;
  final Family? activeFamily;

  @override
  State<ConnectAskScreen> createState() => _ConnectAskScreenState();
}

class _ConnectAskScreenState extends State<ConnectAskScreen> {
  late final int _session;
  bool _busy = false;
  bool _noMarriage = false;
  bool _returnedFromAddSpouse = false;
  bool _copied = false;
  bool _shared = false;
  String? _error;
  bool _lostAnswer = false;
  bool _chooseFamily = false;
  List<Family> _myFamilies = const [];
  String? _selectedFamilyId;
  FamilyConnectionCode? _issued;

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
    if (_issued != null) {
      unawaited(hideScreen(false));
      _issued = null;
    }
    super.dispose();
  }

  void _changed() {
    if (mounted && !_current) {
      final hadCode = _issued != null;
      setState(() {
        _issued = null;
        _copied = false;
        _shared = false;
        _myFamilies = const [];
      });
      if (hadCode) unawaited(hideScreen(false));
    }
  }

  Future<void> _makeCode() async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _noMarriage = false;
      _returnedFromAddSpouse = false;
      _lostAnswer = false;
    });
    try {
      final code = await askFamilyConnection(
        widget.api,
        familyId: _chooseFamily ? _selectedFamilyId : null,
      );
      if (!_current) return;
      unawaited(hideScreen(true));
      setState(() {
        _issued = code;
        _copied = false;
        _shared = false;
        _chooseFamily = false;
      });
    } catch (error) {
      if (!_current) return;
      final errorCode = error is ApiRequestException ? error.errorCode : null;
      if (errorCode == 'CONNECT_NO_MARRIAGE') {
        setState(() => _noMarriage = true);
      } else if (errorCode == 'CONNECT_CHOOSE_FAMILY') {
        await _loadOwnFamilies();
      } else if (isConnectionProblem(error)) {
        setState(() {
          _lostAnswer = true;
          _error = context.launchText(
            ne: 'जवाफ आएन। पहिले "मेरो परिवार" मा बनेको छ कि छैन हेर्नुहोस्, वा फेरि प्रयास गर्नुहोस्।',
            en: 'No answer came. Check My family to see if a request was made, or try again.',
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

  Future<void> _addSpouse() async {
    if (!_current || _busy) return;
    final chosenFamily = _chooseFamily
        ? _myFamilies
            .where((f) => f.id == _selectedFamilyId)
            .firstOrNull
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

  Future<void> _shareCode(String code) async {
    if (!_current) return;
    final copy = context.launchText;
    final text = copy(
      ne: 'हाम्रो परिवार जोड्नको लागि यो एक पटक चल्ने कोड हो (३ दिनसम्म चल्छ)। तपाईंको लागि मात्र; अरूलाई नपठाउनुहोला। एपमा "मेरो परिवार" → "मसँग जीवनसाथीको कोड छ" खोलेर यो कोड राख्नुहोस्:\n$code',
      en: 'This is a one-time code to connect our families (works for 3 days). Only for you; do not pass it on. Open the app → My family → "I have a code from my spouse" and paste:\n$code',
    );
    final chooserTitle = copy(ne: 'कोड पठाउनुहोस्', en: 'Share code');
    try {
      final result = await inviteShareChannel.invokeMethod<Object?>(
        'shareText',
        {'text': text, 'chooserTitle': chooserTitle},
      );
      if (!mounted || !_current) return;
      if (result != false) {
        setState(() => _shared = true);
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              copy(
                ne: 'पठाउन सकिएन। कोड कपी गरेर पठाउनुहोस्।',
                en: 'Could not share. Copy the code and send it instead.',
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (!mounted || !_current) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            copy(
              ne: 'पठाउन सकिएन। कोड कपी गरेर पठाउनुहोस्।',
              en: 'Could not share. Copy the code and send it instead.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _copyCode(String code) async {
    if (!_current) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted || !_current) return;
    setState(() => _copied = true);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          context.launchText(ne: 'कोड कपी भयो।', en: 'Code copied.'),
        ),
      ),
    );
  }

  Future<void> _leaveCodePage() async {
    if (!_current) return;
    if (_copied || _shared) {
      Navigator.pop(context, true);
      return;
    }
    final copy = context.launchText;
    final close = await showConnectConfirmDialog(
      context,
      title: copy(
        ne: 'कोड कपी वा पठाउनुभयो?',
        en: 'Did you copy or share the code?',
      ),
      body: copy(
        ne: 'यो पाना बन्द गरेपछि यो कोड फेरि देखिँदैन।',
        en: 'Once you close this page, this code will not be shown again.',
      ),
      yesLabel: copy(ne: 'बन्द गर्नुहोस्', en: 'Close'),
      noLabel: copy(ne: 'यहीँ बस्नुहोस्', en: 'Stay here'),
      yesKey: const Key('connect-code-close-yes'),
    );
    if (close && mounted && _current) {
      Navigator.pop(context, true);
    }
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
    final issued = _issued;
    if (issued != null) return _buildCodePage(context, issued);
    return _buildAskPage(context);
  }

  Widget _buildAskPage(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        left: false,
        right: false,
        child: SingleChildScrollView(
          padding: balancedPageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              ConnectPageTopBar(
                title: copy(
                  ne: 'जीवनसाथीको परिवारसँग जोड्नुहोस्',
                  en: "Connect with my spouse's family",
                ),
                onBack: () => Navigator.pop(context),
                backKey: const Key('connect-ask-back'),
              ),
              const SizedBox(height: 20),
              const ConnectScopeCard(),
              const SizedBox(height: 14),
              const ConnectNeverCard(),
              const SizedBox(height: 16),
              FamilyInfoNote(
                glyph: AppGlyph.lock,
                text: copy(
                  ne: 'तपाईंले एक पटक चल्ने कोड पाउनुहुनेछ। जीवनसाथीले सहमति दिएपछि तपाईंले कसले जवाफ दियो भनेर पक्का गर्नुहुन्छ, अनि दुवै परिवारका व्यवस्थापकलाई ७ दिन आपत्ति जनाउने समय हुन्छ।',
                  en: 'You will get a one-time code. After your spouse says yes, you check who answered, and admins of both families have 7 days to object.',
                ),
              ),
              const SizedBox(height: 12),
              FamilyInfoNote(
                key: const Key('connect-ask-precondition'),
                icon: Icons.info_outline,
                text: copy(
                  ne: 'तपाईंको जीवनसाथी पहिले नै यस परिवारको वंशवृक्षमा जीवनसाथीका रूपमा हुनुपर्छ, र जवाफ दिन उहाँसँग एप र आफ्नै परिवार हुनुपर्छ।',
                  en: "Your spouse must already be in this family's tree as your spouse, and they need the app and a family of their own to answer.",
                ),
              ),
              if (_chooseFamily && _myFamilies.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  copy(
                    ne: 'कुन परिवारबाट अनुरोध गर्ने?',
                    en: 'Which family is asking?',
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
                          ? context.colors.softPeach
                          : null,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: Key('connect-family-choice-${fam.id}'),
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
                                  color: context.colors.accent,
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
                  color: context.colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      copy(
                        ne: 'जीवनसाथी थप्ने अनुरोध पठाइएको भए प्रमाणित भएपछि यहाँ फर्केर कोड बनाउनुहोस्।',
                        en: 'If you sent a request to add your spouse, come back and make a code once it is verified.',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: context.colors.text,
                      ),
                    ),
                  ),
                ),
              ],
              if (_noMarriage) ...[
                const SizedBox(height: 16),
                ConnectNoMarriageCard(
                  onAddSpouse: _addSpouse,
                  busy: _busy,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 16),
                FamilyErrorCard(
                  key: const Key('connect-ask-error'),
                  message: _error!,
                  busy: _busy,
                  retryKey: _lostAnswer
                      ? const Key('connect-ask-retry')
                      : null,
                  onRetry: _lostAnswer ? _makeCode : null,
                ),
              ],
              if (_lostAnswer) ...[
                const SizedBox(height: 10),
                FamilySecondaryButton(
                  buttonKey: const Key('connect-check-my-family'),
                  label: copy(ne: 'मेरो परिवार हेर्नुहोस्', en: 'Check My family'),
                  onPressed: _busy ? null : () => Navigator.pop(context),
                ),
              ],
              const SizedBox(height: 24),
              FamilyPrimaryButton(
                buttonKey: const Key('connect-make-code'),
                label: copy(ne: 'कोड बनाउनुहोस्', en: 'Make a code'),
                onPressed: (_busy || _lostAnswer) ? null : _makeCode,
              ),
              const SizedBox(height: 6),
              FamilyTertiaryButton(
                buttonKey: const Key('connect-ask-cancel'),
                label: copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'),
                onPressed: _busy ? null : () => Navigator.pop(context),
              ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCodePage(BuildContext context, FamilyConnectionCode issued) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final expiresText = connectDateText(context, issued.expiresAt);
    final groups = formatConnectCodeGroups(issued.code);
    return PopScope(
      canPop: _copied || _shared,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveCodePage();
      },
      child: Scaffold(
        body: SafeArea(
          left: false,
          right: false,
          child: SingleChildScrollView(
            padding: balancedPageInsets(
              context,
              const EdgeInsets.fromLTRB(20, 8, 20, 24),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                ConnectPageTopBar(
                  title: copy(ne: 'तपाईंको कोड', en: 'Your code'),
                  onBack: _leaveCodePage,
                  backKey: const Key('connect-code-back'),
                ),
                const SizedBox(height: 16),
                SoftCard(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        QrPicture(
                          key: const Key('connect-qr-picture'),
                          data: connectQrLink(issued.code),
                          label: copy(
                            ne: 'परिवार जोड्ने QR कोड',
                            en: 'QR code to connect families',
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: colors.field,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          // A screen reader must never read the 43 characters out.
                          child: Semantics(
                            key: const Key('connect-code-text'),
                            label: copy(
                              ne: 'एक पटक चल्ने कोड। पठाउन वा कपी गर्न बटन थिच्नुहोस्।',
                              en: 'One-time code. Use the share or copy button.',
                            ),
                            excludeSemantics: true,
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 6,
                              children: [
                                for (final group in groups)
                                  Text(
                                    group,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontFamily: 'Mukta',
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        FamilyPrimaryButton(
                          buttonKey: const Key('connect-share-code'),
                          label: copy(ne: 'कोड पठाउनुहोस्', en: 'Share code'),
                          icon: const Icon(Icons.share_outlined, size: 20),
                          onPressed: () => _shareCode(issued.code),
                        ),
                        const SizedBox(height: 10),
                        FamilySecondaryButton(
                          buttonKey: const Key('connect-copy-code'),
                          background: colors.raised,
                          label: copy(ne: 'कोड कपी गर्नुहोस्', en: 'Copy code'),
                          icon: const Icon(Icons.copy_outlined, size: 20),
                          onPressed: () => _copyCode(issued.code),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SoftCard(
                  margin: EdgeInsets.zero,
                  color: colors.softPeach,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          copy(
                            ne: 'यो जीवनसाथीलाई मात्र दिनुहोस्। यो एक पटक मात्र चल्छ, ३ दिनसम्म।',
                            en: 'Give it only to your spouse. It works once, for 3 days.',
                          ),
                          key: const Key('connect-code-warning'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          copy(
                            ne: 'यो कोड अहिले मात्र देखिन्छ। कतै पनि सुरक्षित राखिँदैन।',
                            en: 'This code is shown only now. It is not saved anywhere.',
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.text,
                          ),
                        ),
                        if (expiresText != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            copy(
                              ne: 'अन्तिम मिति: $expiresText',
                              en: 'Expires on $expiresText',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                FamilySecondaryButton(
                  buttonKey: const Key('connect-code-done'),
                  label: copy(ne: 'ठीक छ', en: 'Done'),
                  onPressed: _leaveCodePage,
                ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
