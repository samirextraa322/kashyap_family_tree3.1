import 'package:flutter/material.dart';

import '../../localization/launch_copy.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/look/app_icon.dart';
import 'shraddha_card.dart';
import 'shraddha_data.dart';
import 'shraddha_day_form.dart';

/// "Remember every year" on the page of a relative who has passed away. It
/// shows nothing at all while the server switch is off.
class ShraddhaSection extends StatefulWidget {
  const ShraddhaSection({
    super.key,
    required this.api,
    required this.personId,
    required this.name,
    this.photoVersion,
    this.padding = EdgeInsets.zero,
  });

  final GenealogyApiService api;
  final String personId, name;
  final String? photoVersion;

  /// Applied only when there is something to show.
  final EdgeInsets padding;

  @override
  State<ShraddhaSection> createState() => _ShraddhaSectionState();
}

class _ShraddhaSectionState extends State<ShraddhaSection> {
  late final int _session = widget.api.pushSessionGeneration;
  ShraddhaPage? _page;
  bool _busy = false;
  bool _failed = false;

  bool get _current =>
      mounted && widget.api.pushSessionGeneration == _session;

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_onSession);
    _load();
  }

  void _onSession() {
    if (mounted && !_current) setState(() => _page = null);
  }

  @override
  void dispose() {
    widget.api.sessionChanges.removeListener(_onSession);
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.api.authToken == null) return;
    try {
      if (!(await widget.api.capabilities()).shraddhaReminders || !_current) {
        return;
      }
      final page = await widget.api.shraddhaPage(widget.personId);
      if (_current) setState(() => _page = page);
    } catch (_) {
      // Refused or no signal: the page stays as it was without this part.
    }
  }

  Future<void> _change(Future<ShraddhaPage> Function() change) async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final page = await change();
      if (_current) setState(() => _page = page);
    } catch (_) {
      if (_current) setState(() => _failed = true);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _openForm([ShraddhaDay? day]) async {
    final saved = await showShraddhaDayForm(context,
        api: widget.api, personId: widget.personId, day: day);
    if (!_current) return;
    if (saved != null) {
      setState(() => _page = saved);
    } else {
      // Someone else may have entered it while the sheet was open.
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    if (page == null ||
        !page.available ||
        !(page.canManage || page.day != null || page.waiting)) {
      return const SizedBox.shrink();
    }
    final copy = context.launchText;
    final text = Theme.of(context).textTheme;
    final muted = context.colors.muted;
    final day = page.day;
    return Padding(
      padding: widget.padding,
      child: Column(
        key: const Key('shraddha-section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (page.canManage)
            SwitchListTile(
              key: const Key('shraddha-remember'),
              contentPadding: EdgeInsets.zero,
              value: page.remember,
              activeThumbColor: context.colors.surface,
              activeTrackColor: muted,
              onChanged: _busy
                  ? null
                  : (on) => _change(
                      () => widget.api.shraddhaRemember(widget.personId, on)),
              title: Text(
                  copy(ne: 'हरेक वर्ष सम्झने', en: 'Remember every year')),
              subtitle: Text(
                  copy(
                      ne: 'दिन परिवारले नै लेख्छ। सम्झना पठाइन्छ।',
                      en: 'The family types the day. Reminders are sent.'),
                  style: text.bodySmall),
            ),
          if (day != null)
            ShraddhaCard(
              api: widget.api,
              personId: widget.personId,
              name: widget.name,
              photoVersion: widget.photoVersion,
              portrait: false,
              day: day,
              busy: _busy,
              onReply: (response) => _change(
                  () => widget.api.shraddhaReply(day.id, response)),
              onCorrect: page.canManage ? () => _openForm(day) : null,
            )
          else if (page.remember && page.waiting) ...[
            Row(children: [
              AppIcon(AppGlyph.diyo, size: 24, color: muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  copy(
                      ne: 'दिन अझै लेखिएको छैन',
                      en: 'Date not given yet'),
                  key: const Key('shraddha-waiting'),
                  style: text.bodyLarge,
                ),
              ),
            ]),
            if (page.canManage) ...[
              const SizedBox(height: 10),
              OutlinedButton(
                key: const Key('shraddha-enter'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: context.colors.text,
                    side: BorderSide(color: context.colors.fieldOutline)),
                onPressed: _busy ? null : _openForm,
                child: Text(
                    copy(ne: 'यो वर्षको दिन लेख्नुहोस्', en: 'Enter this year’s day'),
                    textAlign: TextAlign.center),
              ),
            ],
          ],
          if (_failed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  copy(
                      ne: 'परिवर्तन सुरक्षित भएन। फेरि प्रयास गर्नुहोस्।',
                      en: 'The change was not saved. Please try again.'),
                  style: text.bodyMedium
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
