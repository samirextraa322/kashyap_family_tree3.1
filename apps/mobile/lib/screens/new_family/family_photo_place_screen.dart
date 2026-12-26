import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../localization/launch_copy.dart';
import '../../services/families.dart';
import '../../services/friendly_time.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import 'new_family_draft.dart';

/// Photo-picking callback supplied by the caller so this screen never talks to
/// a platform picker or server directly.
typedef FamilyPhotoPicker = Future<Uint8List?> Function();

/// Screen 3 of the new-family flow: optional family photo and home place.
class FamilyPhotoPlaceScreen extends StatefulWidget {
  const FamilyPhotoPlaceScreen({
    super.key,
    this.initialPhoto,
    this.initialPlace = '',
    this.pickPhoto,
    required this.onContinue,
    required this.onSkip,
    required this.onBack,
    this.onChanged,
    this.askPhoto = true,
    this.busy = false,
    this.problem,
  });

  /// False in the real app: the server has no safe upload for it yet.
  final bool askPhoto;

  /// The answers are being sent: nothing more can be pressed.
  final bool busy;

  /// What went wrong when they were sent.
  final String? problem;

  final Uint8List? initialPhoto;
  final String initialPlace;
  final FamilyPhotoPicker? pickPhoto;
  final void Function(Uint8List? photoBytes, String? homePlace) onContinue;
  final VoidCallback onSkip;
  final VoidCallback onBack;
  final void Function(Uint8List? photoBytes, String? homePlace)? onChanged;

  @override
  State<FamilyPhotoPlaceScreen> createState() => _FamilyPhotoPlaceScreenState();
}

enum _PhotoError { permissionDenied, tooLarge, unavailable }

class _FamilyPhotoPlaceScreenState extends State<FamilyPhotoPlaceScreen> {
  late final TextEditingController _placeController;
  Uint8List? _photoBytes;
  bool _picking = false;
  _PhotoError? _photoError;

  @override
  void initState() {
    super.initState();
    _photoBytes = widget.initialPhoto;
    _placeController = TextEditingController(text: widget.initialPlace);
    _placeController.addListener(_notifyChange);
  }

  @override
  void dispose() {
    _placeController.removeListener(_notifyChange);
    _placeController.dispose();
    super.dispose();
  }

  String? get _currentPlace {
    final trimmed = _placeController.text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  bool get _tooLong =>
      (_currentPlace?.runes.length ?? 0) > familyPlaceLimit;

  void _notifyChange() {
    widget.onChanged?.call(_photoBytes, _currentPlace);
    setState(() {});
  }

  Future<void> _choosePhoto() async {
    if (_picking) return;
    final picker = widget.pickPhoto;
    if (picker == null) {
      setState(() => _photoError = _PhotoError.unavailable);
      return;
    }
    setState(() {
      _picking = true;
      _photoError = null;
    });
    try {
      final bytes = await picker();
      if (!mounted) return;
      if (bytes == null) return;
      if (bytes.isEmpty) {
        setState(() => _photoError = _PhotoError.unavailable);
        return;
      }
      if (bytes.length > NewFamilyDraft.maxPhotoBytes) {
        setState(() => _photoError = _PhotoError.tooLarge);
        return;
      }
      setState(() {
        _photoBytes = bytes;
        _photoError = null;
      });
      widget.onChanged?.call(_photoBytes, _currentPlace);
    } on PlatformException catch (error) {
      if (!mounted) return;
      final code = error.code.toLowerCase();
      setState(() {
        _photoError =
            code.contains('permission') || code.contains('denied')
                ? _PhotoError.permissionDenied
                : _PhotoError.unavailable;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _photoError = _PhotoError.unavailable);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _removePhoto() {
    setState(() {
      _photoBytes = null;
      _photoError = null;
    });
    widget.onChanged?.call(null, _currentPlace);
  }

  void _selectChip(String place) {
    final next = _currentPlace == place ? '' : place;
    _placeController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  String _errorMessage(BuildContext context, _PhotoError error) {
    final copy = context.launchText;
    return switch (error) {
      _PhotoError.permissionDenied => copy(
          ne: 'फोटो छान्न फोनको सेटिङमा अनुमति दिनुहोस्, वा अहिले छोड्नुहोस्।',
          en: 'Allow photo access in phone settings to pick an image, or skip for now.',
        ),
      _PhotoError.tooLarge => copy(
          ne: 'त्यो फोटो अलि ठूलो भयो। सानो फोटो छान्नुहोस् वा बिना फोटो अगाडि बढ्नुहोस्।',
          en: 'That photo is too large. Try a smaller photo or continue without one.',
        ),
      _PhotoError.unavailable => copy(
          ne: 'त्यो फोटो खोल्न सकिएन। अर्को छान्नुहोस् वा अहिले छोड्नुहोस्।',
          en: 'Could not open that photo. Try another one or skip for now.',
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final theme = Theme.of(context);
    final stepText = copy(
      ne: 'चरण ${localDigits('2', nepali: true)} / ${localDigits('3', nepali: true)}',
      en: 'Step 2 of 3',
    );
    final chips = [
      copy(ne: 'काठमाडौं', en: 'Kathmandu'),
      copy(ne: 'पोखरा', en: 'Pokhara'),
      copy(ne: 'धरान', en: 'Dharan'),
    ];
    final selectedPlace = _currentPlace;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: pageInsets(
            context,
            const EdgeInsets.fromLTRB(20, 8, 20, 24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StepTopBar(
                backKey: const Key('photo-place-back'),
                skipKey: const Key('photo-place-skip-top'),
                onBack: widget.busy ? () {} : widget.onBack,
                onSkip: widget.busy ? () {} : widget.onSkip,
              ),
              const SizedBox(height: 12),
              _StepProgressBar(
                step: 2,
                total: 3,
                semanticLabel: stepText,
              ),
              const SizedBox(height: 18),
              Text(
                stepText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                header: true,
                child: Text(
                  copy(
                    ne: widget.askPhoto ? 'फोटो र घरगाउँको नाम' : 'घरगाउँको नाम',
                    en: widget.askPhoto ? 'A photo and home place' : 'Your home place',
                  ),
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.askPhoto
                    ? copy(
                        ne: 'आफन्तलाई परिवार चिन्न सजिलो हुन्छ। दुवै अहिले छोड्न पनि सकिन्छ।',
                        en: 'Help relatives recognize your family. You can skip either one for now.',
                      )
                    : copy(
                        ne: 'आफन्तलाई परिवार चिन्न सजिलो हुन्छ। अहिले छोड्न पनि सकिन्छ।',
                        en: 'Help relatives recognize your family. You can skip this for now.',
                      ),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colors.muted,
                ),
              ),
              const SizedBox(height: 24),
              if (widget.askPhoto) ...[
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            copy(ne: 'परिवारको फोटो', en: 'Family photo'),
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            copy(ne: 'ऐच्छिक', en: 'Optional'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _PhotoPreviewBox(
                        photoBytes: _photoBytes,
                        picking: _picking,
                        onAddPhoto: _choosePhoto,
                      ),
                      if (_photoBytes != null) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          alignment: WrapAlignment.center,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: _picking ? null : _choosePhoto,
                              child: Text(
                                copy(ne: 'फोटो बदल्नुहोस्', en: 'Change photo'),
                              ),
                            ),
                            TextButton(
                              key: const Key('photo-place-remove-photo'),
                              style: TextButton.styleFrom(
                                foregroundColor: colors.muted,
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: _picking ? null : _removePhoto,
                              child: Text(
                                copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo'),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_photoError != null) ...[
                        const SizedBox(height: 10),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _errorMessage(context, _photoError!),
                            key: const Key('photo-place-error'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                        copy(
                          ne: 'घर, गाउँको दृश्य वा परिवारको सम्झनाको फोटो',
                          en: 'A home, a village view, or a family keepsake',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ],
              SoftCard(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        copy(
                          ne: 'कुन ठाउँ घर जस्तो लाग्छ?',
                          en: 'Which place feels like home?',
                        ),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('photo-place-input'),
                        controller: _placeController,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(
                          prefixIcon: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: AppIcon(
                              AppGlyph.pin,
                              size: 20,
                              color: colors.accent,
                            ),
                          ),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          hintText: copy(
                            ne: 'गाउँ, सहर वा जिल्ला',
                            en: 'Village, city, or district',
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < chips.length; i++)
                            ChoiceChip(
                              key: Key('photo-place-chip-$i'),
                              label: Text(chips[i]),
                              selected: selectedPlace == chips[i],
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              onSelected: (_) => _selectChip(chips[i]),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 28),
              if (_tooLong || widget.problem != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _tooLong
                        ? copy(
                            ne: 'ठाउँको नाम अलि छोटो लेख्नुहोस्।',
                            en: 'Write the place shorter.',
                          )
                        : widget.problem!,
                    key: const Key('photo-place-problem'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (widget.busy) const BusyLine(),
              FilledButton(
                key: const Key('photo-place-continue'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                ),
                onPressed: widget.busy || _tooLong
                    ? null
                    : () => widget.onContinue(_photoBytes, _currentPlace),
                child: Text(
                  copy(ne: 'अगाडि बढ्नुहोस्', en: 'Continue'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('photo-place-skip-bottom'),
                style: TextButton.styleFrom(
                  foregroundColor: colors.muted,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: widget.busy ? null : widget.onSkip,
                child: Text(
                  copy(ne: 'अहिले छोड्नुहोस्', en: 'Skip for now'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoPreviewBox extends StatelessWidget {
  const _PhotoPreviewBox({
    required this.photoBytes,
    required this.picking,
    required this.onAddPhoto,
  });

  final Uint8List? photoBytes;
  final bool picking;
  final VoidCallback onAddPhoto;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;

    final placeholder = Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          child: CustomPaint(
            painter: _MountainPlaceholderPainter(
              sky: colors.field,
              farRidge: colors.outline,
              nearRidge: colors.branch.withValues(alpha: 0.35),
            ),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: OutlinedButton.icon(
              key: const Key('photo-place-add-photo'),
              style: OutlinedButton.styleFrom(
                backgroundColor: colors.raised,
                foregroundColor: colors.text,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
              ),
              onPressed: picking ? null : onAddPhoto,
              icon: AppIcon(AppGlyph.camera, size: 20, color: colors.text),
              label: Text(
                copy(ne: 'फोटो थप्नुहोस्', en: 'Add a photo'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ],
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 156, maxHeight: 200),
        child: SizedBox(
          width: double.infinity,
          height: 156,
          child: photoBytes == null
              ? placeholder
              : Semantics(
                  label: copy(
                    ne: 'छानिएको परिवारको फोटो',
                    en: 'Selected family photo',
                  ),
                  image: true,
                  child: Image.memory(
                    photoBytes!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => placeholder,
                  ),
                ),
        ),
      ),
    );
  }
}

class _MountainPlaceholderPainter extends CustomPainter {
  const _MountainPlaceholderPainter({
    required this.sky,
    required this.farRidge,
    required this.nearRidge,
  });

  final Color sky;
  final Color farRidge;
  final Color nearRidge;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = sky);

    final far = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, size.height * 0.72)
      ..lineTo(size.width * 0.24, size.height * 0.32)
      ..lineTo(size.width * 0.48, size.height * 0.62)
      ..lineTo(size.width * 0.66, size.height * 0.42)
      ..lineTo(size.width * 0.88, size.height * 0.36)
      ..lineTo(size.width, size.height * 0.56)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(far, Paint()..color = farRidge);

    final near = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width * 0.16, size.height * 0.78)
      ..lineTo(size.width * 0.42, size.height * 0.56)
      ..lineTo(size.width * 0.64, size.height * 0.82)
      ..lineTo(size.width * 0.84, size.height * 0.62)
      ..lineTo(size.width, size.height * 0.74)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(near, Paint()..color = nearRidge);
  }

  @override
  bool shouldRepaint(_MountainPlaceholderPainter oldDelegate) =>
      oldDelegate.sky != sky ||
      oldDelegate.farRidge != farRidge ||
      oldDelegate.nearRidge != nearRidge;
}

class _StepTopBar extends StatelessWidget {
  const _StepTopBar({
    required this.backKey,
    required this.skipKey,
    required this.onBack,
    required this.onSkip,
  });

  final Key backKey;
  final Key skipKey;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final copy = context.launchText;

    return Row(
      children: [
        Semantics(
          button: true,
          label: MaterialLocalizations.of(context).backButtonTooltip,
          excludeSemantics: true,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Material(
                color: colors.stone,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: backKey,
                  onTap: onBack,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: AppIcon(
                        AppGlyph.back,
                        size: 22,
                        color: colors.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: skipKey,
              style: TextButton.styleFrom(
                foregroundColor: colors.muted,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: onSkip,
              child: Text(
                copy(ne: 'छोड्नुहोस्', en: 'Skip'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StepProgressBar extends StatelessWidget {
  const _StepProgressBar({
    required this.step,
    required this.total,
    required this.semanticLabel,
  });

  final int step;
  final int total;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Row(
        children: [
          for (var i = 1; i <= total; i++) ...[
            if (i > 1) const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 4,
                decoration: BoxDecoration(
                  color: i <= step ? colors.accent : colors.outline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
