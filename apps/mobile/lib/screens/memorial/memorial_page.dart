import 'package:flutter/material.dart';

import '../../localization/bs_calendar_labels.dart';
import '../../localization/launch_copy.dart';
import '../../services/friendly_time.dart';
import '../../services/genealogy_api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/heritage.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/look/arch_frame.dart';
import '../../widgets/look/look_parts.dart';
import '../calendar_event_detail_screen.dart';
import '../calendar_events_screen.dart';
import 'memorial_data.dart';
import 'memorial_form.dart';
import 'shraddha_section.dart';

enum _MemorialLoadState {
  loading,
  loaded,
  notFound,
  personNotFound,
  forbidden,
  offline,
  sessionChanged,
}

/// Quiet memorial page for a relative who has passed away.
///
/// Loads `GET /genealogy/people/:id/memorial` and shows dates and death Tithi
/// strictly as returned by the server without converting or guessing anything.
class MemorialPage extends StatefulWidget {
  const MemorialPage({
    super.key,
    required this.api,
    required this.personId,
    required this.name,
    this.photo,
    this.birthDateLabel,
    this.deathDateLabel,
    this.canPropose = true,
  });

  final GenealogyApiService api;
  final String personId;
  final String name;
  final ImageProvider? photo;

  /// Optional server-provided display strings from the person profile.
  /// Never computed or converted by this widget.
  final String? birthDateLabel;
  final String? deathDateLabel;

  /// Whether the caller allows offering the "Propose a memorial" button.
  final bool canPropose;

  @override
  State<MemorialPage> createState() => _MemorialPageState();
}

class _MemorialPageState extends State<MemorialPage> {
  late final GenealogyApiService _api;
  late final int _generation;
  bool _expired = false;
  bool _proposalSent = false;
  int _loadSerial = 0;
  _MemorialLoadState _state = _MemorialLoadState.loading;
  MemorialRecord? _memorial;

  bool get _current =>
      mounted &&
      !_expired &&
      identical(widget.api, _api) &&
      _api.pushSessionGeneration == _generation;

  /// The yearly remembrance replaces the one-off "add a day" button.
  bool _yearly = false;

  @override
  void initState() {
    super.initState();
    widget.api.capabilities().then((capabilities) {
      if (mounted && capabilities.shraddhaReminders) {
        setState(() => _yearly = true);
      }
    });
    _api = widget.api;
    _generation = _api.pushSessionGeneration;
    _api.sessionChanges.addListener(_onSessionChanged);
    _loadMemorial();
  }

  @override
  void didUpdateWidget(covariant MemorialPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api) ||
        oldWidget.personId != widget.personId) {
      _expireSession();
    }
  }

  @override
  void dispose() {
    _loadSerial++;
    _api.sessionChanges.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted && !_current) {
      _expireSession();
    }
  }

  void _expireSession() {
    _loadSerial++;
    if (!mounted) {
      _expired = true;
      return;
    }
    setState(() {
      _expired = true;
      _memorial = null;
      _proposalSent = false;
      _state = _MemorialLoadState.sessionChanged;
    });
  }

  Future<void> _loadMemorial() async {
    if (!_current) {
      _expireSession();
      return;
    }
    if (_api.authToken == null) {
      setState(() {
        _memorial = null;
        _state = _MemorialLoadState.forbidden;
      });
      return;
    }
    final serial = ++_loadSerial;
    setState(() {
      _state = _MemorialLoadState.loading;
      _memorial = null;
    });
    try {
      final path =
          '/genealogy/people/${Uri.encodeComponent(widget.personId)}/memorial';
      final raw = await _api.requestJson(
        path,
        boundAccountId: _api.chatAccountId,
      );
      if (!_current || serial != _loadSerial) {
        return;
      }
      final record = MemorialRecord.fromJson(raw);
      setState(() {
        _memorial = record;
        _state = _MemorialLoadState.loaded;
      });
    } on ApiRequestException catch (error) {
      if (!_current || serial != _loadSerial) {
        return;
      }
      setState(() {
        if (error.statusCode == 404 &&
            error.errorCode == 'MEMORIAL_NOT_FOUND') {
          _state = _MemorialLoadState.notFound;
        } else if (error.statusCode == 404 &&
            error.errorCode == 'PERSON_NOT_FOUND') {
          _state = _MemorialLoadState.personNotFound;
        } else if (error.statusCode == 403 || error.statusCode == 401) {
          _state = _MemorialLoadState.forbidden;
        } else {
          _state = _MemorialLoadState.offline;
        }
      });
    } on StateError {
      if (mounted && !_current) {
        _expireSession();
      } else if (_current && serial == _loadSerial) {
        setState(() {
          _state = _MemorialLoadState.offline;
        });
      }
    } catch (_) {
      if (!_current || serial != _loadSerial) {
        return;
      }
      setState(() {
        _state = _MemorialLoadState.offline;
      });
    }
  }

  Future<void> _openProposeForm() async {
    if (!_current || _api.authToken == null || !widget.canPropose) {
      return;
    }
    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => MemorialForm(
          api: _api,
          personId: widget.personId,
          personName: widget.name,
        ),
      ),
    );
    if (!_current) {
      return;
    }
    if (submitted == true) {
      setState(() {
        _proposalSent = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      backgroundColor: context.colors.background,
      appBar: AppBar(
        leading: IconButton(
          tooltip: copy(ne: 'पछाडि', en: 'Back'),
          icon: AppIcon(AppGlyph.back, size: 24, color: context.colors.text),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(copy(ne: 'स्मृति पृष्ठ', en: 'Memorial')),
      ),
      body: SafeArea(
        child: _buildBody(context),
      ),
    );
  }

  /// The family chooses the day each year; the app never works it out.
  Future<void> _addDay() async {
    final id = await addCalendarEvent(
      context,
      _api,
      title: context.launchText(
        ne: '${widget.name}को सम्झनाको दिन',
        en: 'Remembering ${widget.name}',
      ),
    );
    if (id == null || !mounted || _state != _MemorialLoadState.loaded) {
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CalendarEventDetailScreen(api: _api, eventId: id),
      ),
    );
  }

  Widget _yearlySection() => ShraddhaSection(
      api: _api,
      personId: widget.personId,
      name: widget.name,
      padding: const EdgeInsets.only(top: 28));

  Widget _buildBody(BuildContext context) {
    return switch (_state) {
      _MemorialLoadState.loading => const _MemorialLoadingView(),
      _MemorialLoadState.loaded => _MemorialContentView(
          name: widget.name,
          photo: widget.photo,
          memorial: _memorial!,
          birthDateLabel: widget.birthDateLabel,
          deathDateLabel: widget.deathDateLabel,
          onAddDay: _api.authToken == null || _yearly ? null : _addDay,
          yearly: _yearlySection(),
        ),
      _MemorialLoadState.notFound => _MemorialEmptyView(
          name: widget.name,
          photo: widget.photo,
          proposalSent: _proposalSent,
          canPropose:
              widget.canPropose && _api.authToken != null && !_proposalSent,
          onPropose: _openProposeForm,
          yearly: _yearlySection(),
        ),
      _MemorialLoadState.personNotFound => _MemorialStatusView(
          message: context.launchText(
            ne: 'यो व्यक्तिको स्मृति विवरण उपलब्ध छैन।',
            en: 'This person is not available.',
          ),
        ),
      _MemorialLoadState.forbidden => _MemorialStatusView(
          message: context.launchText(
            ne: 'यो स्मृति पृष्ठ हेर्ने अनुमति छैन।',
            en: 'You do not have permission to view this memorial.',
          ),
        ),
      _MemorialLoadState.sessionChanged => _MemorialStatusView(
          message: context.launchText(
            ne: 'तपाईंको साइन इन बदलियो। यो स्मृति पृष्ठ फेरि खोल्नुहोस्।',
            en: 'Your sign-in changed. Reopen this memorial page.',
          ),
        ),
      _MemorialLoadState.offline => _MemorialStatusView(
          message: context.launchText(
            ne: 'अहिले यो स्मृति पृष्ठ लोड गर्न सकिएन। इन्टरनेट जाँच गरेर फेरि प्रयास गर्नुहोस्।',
            en: 'Could not load this memorial right now. Check your connection and try again.',
          ),
          actionLabel: context.launchText(
            ne: 'फेरि प्रयास गर्नुहोस्',
            en: 'Try again',
          ),
          onAction: _loadMemorial,
        ),
    };
  }
}

class _MemorialLoadingView extends StatelessWidget {
  const _MemorialLoadingView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: context.colors.accent),
            const SizedBox(height: 16),
            Text(
              context.launchText(
                ne: 'स्मृति पृष्ठ लोड हुँदैछ…',
                en: 'Loading memorial…',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _MemorialHeader extends StatelessWidget {
  const _MemorialHeader({
    required this.name,
    this.photo,
    this.datesLine,
  });

  final String name;
  final ImageProvider? photo;
  final String? datesLine;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ArchFrame(
          width: 140,
          height: 174,
          child: HeritageAvatar(
            name: name,
            size: 140,
            photo: photo,
            deceased: true,
            arch: true,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          name,
          key: const Key('memorial-name'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 4),
        Text(
          context.launchText(ne: 'स्मृतिमा', en: 'In memory'),
          key: const Key('memorial-in-memory'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (datesLine != null) ...[
          const SizedBox(height: 6),
          Text(
            datesLine!,
            key: const Key('memorial-dates'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: context.colors.muted,
                ),
          ),
        ],
      ],
    );
  }
}

class _MemorialContentView extends StatelessWidget {
  const _MemorialContentView({
    required this.name,
    required this.memorial,
    this.photo,
    this.birthDateLabel,
    this.deathDateLabel,
    this.onAddDay,
    required this.yearly,
  });

  final String name;
  final ImageProvider? photo;
  final MemorialRecord memorial;
  final String? birthDateLabel;
  final String? deathDateLabel;
  final VoidCallback? onAddDay;
  final Widget yearly;

  String? _datesLine(BuildContext context) {
    final deathBs = memorial.deathDateBs;
    final birth = birthDateLabel?.trim();
    final serverDeath = deathBs != null
        ? context.bsText(deathBs)
        : friendlyDateOnly(memorial.deathDateAd ?? '',
                nepali: context.usesNepali, includeYear: true) ??
            memorial.deathDateAd?.trim();
    final passedDeath = deathDateLabel?.trim();
    final death = (serverDeath != null && serverDeath.isNotEmpty)
        ? serverDeath
        : (passedDeath != null && passedDeath.isNotEmpty ? passedDeath : null);
    final parts = <String>[
      if (birth != null && birth.isNotEmpty) birth,
      if (death != null && death.isNotEmpty) death,
    ];
    if (parts.isEmpty) {
      return null;
    }
    return parts.join(' — ');
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final tithi = memorial.deathTithi;
    final biography = memorial.biography?.trim();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MemorialHeader(
                name: name,
                photo: photo,
                datesLine: _datesLine(context),
              ),
              yearly,
              if (tithi != null) ...[
                const SizedBox(height: 28),
                _DeathTithiCard(tithi: tithi),
              ],
              if (biography != null && biography.isNotEmpty) ...[
                const SizedBox(height: 28),
                Text(
                  copy(ne: 'जीवन कथा', en: 'Life story'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                Text(
                  biography,
                  key: const Key('memorial-biography'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ],
              if (onAddDay != null) ...[
                const SizedBox(height: 28),
                OutlinedButton.icon(
                  key: const Key('memorial-add-day'),
                  onPressed: onAddDay,
                  icon: const AppIcon(AppGlyph.event, size: 22),
                  label: Text(
                    copy(
                      ne: 'यो वर्षको सम्झनाको दिन थप्नुहोस्',
                      en: 'Add this year’s remembrance day',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  copy(
                    ne: 'श्राद्ध वा सम्झनाको मिति परिवारले नै छान्छ।',
                    en: 'The family chooses the day.',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 32),
              Text(
                copy(
                  ne: 'मिति र तिथि परिवारले साझा गरे अनुसार नै देखाइएको छ।',
                  en: 'Dates and Tithi are shown as shared by the family.',
                ),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeathTithiCard extends StatelessWidget {
  const _DeathTithiCard({required this.tithi});

  final MemorialDeathTithi tithi;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final note = tithi.note?.trim();
    return Container(
      key: const Key('memorial-tithi-card'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                copy(ne: 'पुण्यतिथि', en: 'Death Tithi'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              SoftPill(
                key: const Key('memorial-tithi-status'),
                tithi.verified
                    ? copy(ne: 'प्रमाणित', en: 'Verified')
                    : copy(ne: 'अपुष्ट', en: 'Not yet verified'),
                background:
                    tithi.verified ? context.colors.surface : context.colors.marigoldSoft,
                foreground:
                    tithi.verified ? context.colors.green : context.colors.marigoldInk,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            tithi.text,
            key: const Key('memorial-tithi-text'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            '${copy(ne: 'स्रोत', en: 'Source')}: ${tithiSourceLabel(context, tithi.source)}',
            key: const Key('memorial-tithi-source'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (note != null && note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              note,
              key: const Key('memorial-tithi-note'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _MemorialEmptyView extends StatelessWidget {
  const _MemorialEmptyView({
    required this.name,
    required this.canPropose,
    required this.proposalSent,
    required this.onPropose,
    required this.yearly,
    this.photo,
  });

  final String name;
  final ImageProvider? photo;
  final bool canPropose;
  final bool proposalSent;
  final VoidCallback onPropose;
  final Widget yearly;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MemorialHeader(name: name, photo: photo),
              yearly,
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: context.colors.stone,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  children: [
                    Text(
                      proposalSent
                          ? copy(
                              ne: 'तपाईंको स्मृति प्रस्ताव समीक्षाका लागि पठाइयो। परिवार समीक्षकहरूले स्वीकृत गरेपछि यहाँ देखिनेछ।',
                              en: 'Your memorial proposal was sent for review. It will appear here once family reviewers approve it.',
                            )
                          : copy(
                              ne: 'यस व्यक्तिका लागि अहिलेसम्म स्मृति पृष्ठ थपिएको छैन।',
                              en: 'No memorial has been added yet.',
                            ),
                      key: Key(
                        proposalSent
                            ? 'memorial-proposal-sent'
                            : 'memorial-empty-message',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: context.colors.muted,
                          ),
                    ),
                    if (canPropose) ...[
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const Key('memorial-propose-button'),
                          onPressed: onPropose,
                          child: Text(
                            copy(
                              ne: 'स्मृति पृष्ठ थप्नुहोस्',
                              en: 'Add a memorial page',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemorialStatusView extends StatelessWidget {
  const _MemorialStatusView({
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                message,
                key: const Key('memorial-status-message'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.colors.muted,
                    ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 20),
                OutlinedButton(
                  key: const Key('memorial-retry-button'),
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
