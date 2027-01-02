import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../services/event_card_image.dart';
import '../theme/app_theme.dart';
import '../screens/new_family/family_page_parts.dart' show FamilyQrGlyph;
import 'look/app_logo.dart';
import 'qr_picture.dart';
import 'look/app_icon.dart';

/// The caller supplies only the code currently visible in memory.
class FamilyCodePictureButton extends StatelessWidget {
  const FamilyCodePictureButton(
      {super.key,
      required this.code,
      required this.familyName,
      required this.familyCodeJoin,
      this.onPrepare,
      this.resolveFamilyName,
      this.enabled = true});
  final String code, familyName;
  final bool familyCodeJoin;
  final Future<String?> Function()? onPrepare;
  final bool enabled;
  final String Function()? resolveFamilyName;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        key: const Key('family-code-share-qr'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: FamilyQrGlyph(color: context.colors.accent, size: 20),
        label: Text(context.launchText(ne: 'QR पठाउनुहोस्', en: 'Share QR')),
        onPressed: !enabled
            ? null
            : () async {
                final prepared = onPrepare == null ? code : await onPrepare!();
                if (!context.mounted || prepared == null) return;
                await showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    showDragHandle: true,
                    builder: (_) => _PictureSheet(
                        code: prepared,
                        familyName: resolveFamilyName?.call() ?? familyName,
                        familyCodeJoin: familyCodeJoin));
              },
      );
}

class FamilyCodePictureCard extends StatelessWidget {
  const FamilyCodePictureCard(
      {super.key, required this.code, required this.familyName});
  final String code, familyName;
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: context.colors.surface,
        child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const AppLogo(size: 44),
              const SizedBox(height: 12),
              Text(familyName,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              QrPicture(
                  data: code,
                  label: context.launchText(
                      ne: 'पारिवारिक कोड', en: 'Family code')),
              const SizedBox(height: 12),
              FittedBox(
                  child: Text(code,
                      style: Theme.of(context).textTheme.headlineSmall)),
              const SizedBox(height: 12),
              Text(
                  context.launchText(
                      ne: 'वंशज खोल्नुहोस्, ‘मसँग पारिवारिक कोड छ’ थिच्नुहोस्',
                      en: 'Open Bansaj, tap I have a family code'),
                  textAlign: TextAlign.center),
            ])),
      );
}

class _PictureSheet extends StatefulWidget {
  const _PictureSheet(
      {required this.code,
      required this.familyName,
      required this.familyCodeJoin});
  final String code, familyName;
  final bool familyCodeJoin;
  @override
  State<_PictureSheet> createState() => _PictureSheetState();
}

class _PictureSheetState extends State<_PictureSheet> {
  final _card = GlobalKey();
  bool _busy = false, _failed = false;
  Future<void> _share() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final bytes = await captureBoundaryPng(_card, pixelRatio: 2);
      if (bytes == null) throw StateError('Picture unavailable');
      await const MethodChannel('kashyap/share').invokeMethod<Object?>(
          'shareImage', {
        'bytes': bytes,
        'text': '',
        'chooserTitle': 'Bansaj',
        'memoryOnly': true
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RepaintBoundary(
                key: _card,
                child: FamilyCodePictureCard(
                    code: widget.code, familyName: widget.familyName)),
            const SizedBox(height: 16),
            Text(context.launchText(
                    ne: 'यो आफ्नै परिवारलाई मात्र पठाउनुहोस्।',
                    en: 'Send this only to your family.') +
                (widget.familyCodeJoin
                    ? context.launchText(
                        ne: ' यो कोड भएका मानिसले तपाईंको वंशवृक्षका नाम हेर्न सक्छन्।',
                        en: ' People with this code can see the names in your tree.')
                    : '')),
            if (_failed)
              Text(context.launchText(
                  ne: 'फोटो पठाउन सकिएन। फेरि प्रयास गर्नुहोस्।',
                  en: 'Could not share the picture. Please try again.')),
            const SizedBox(height: 12),
            FilledButton.icon(
                key: const Key('family-code-picture-send'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _busy ? null : _share,
                icon: const AppIcon(AppGlyph.share),
                label: Text(
                    context.launchText(ne: 'QR पठाउनुहोस्', en: 'Share QR'))),
          ]));
}
