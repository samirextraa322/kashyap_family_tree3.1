import 'dart:async';
import '../screens/family_code_join/family_code_tree_view.dart';
import 'package:flutter/material.dart';
import 'app_dialog.dart';
import 'profile_photo_editor.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';
import '../services/families.dart';
import '../services/family_places.dart';
import '../services/family_code_join.dart';
import '../screens/family_code_join/half_approved_shell.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../screens/family_code_join/enter_family_code_screen.dart';
import '../screens/start/start_family_screen.dart';
import 'heritage.dart';
import 'look/app_icon.dart';

class FamilyPlacesView extends StatefulWidget {
  const FamilyPlacesView({super.key, required this.api, this.profile = false});
  final GenealogyApiService api;
  final bool profile;
  @override
  State<FamilyPlacesView> createState() => _FamilyPlacesViewState();
}

class _FamilyPlacesViewState extends State<FamilyPlacesView> {
  bool _busy = false;
  String? _error;
  Future<void> _act(FamilyPlace place, {bool leave = false}) async {
    final copy = context.launchText;
    final session = widget.api.pushSessionGeneration;
    if (leave) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AppDialog(
                title: Text(copy(ne: 'परिवार छोड्ने?', en: 'Leave family?')),
                content: Text(copy(
                    ne: 'तपाईंका पोस्ट परिवारमै रहन्छन्। परिवार प्रमुखले पहिले जिम्मा हस्तान्तरण गर्नुपर्छ।',
                    en: 'Your posts stay in the family. An owner must hand over first.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(
                          copy(ne: 'परिवार छोड्नुहोस्', en: 'Leave family')))
                ],
              ));
      if (yes != true ||
          !mounted ||
          widget.api.pushSessionGeneration != session) {
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (leave) {
        await widget.api.withFamily(
            place.familyId,
            () => widget.api.requestJson('/families/${place.familyId}/leave',
                method: 'POST'));
      } else {
        await widget.api.familyPlaces.choose(place.familyId);
        if (mounted &&
            widget.api.pushSessionGeneration == session &&
            !widget.profile) {
          Navigator.pop(context);
        }
      }
    } catch (error) {
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _error = familyError(error, nepali: context.usesNepali));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    final session = widget.api.pushSessionGeneration;
    FamilyCodeJoinRequest? request;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final requests = await loadMyFamilyCodeJoinRequests(widget.api);
      request = requests.where((r) => r.status.isWaiting).firstOrNull;
    } catch (error) {
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _error =
            familyCodeJoinErrorText(error, nepali: context.usesNepali));
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || widget.api.pushSessionGeneration != session) return;
    request ??= await Navigator.push<FamilyCodeJoinRequest>(
        context,
        MaterialPageRoute<FamilyCodeJoinRequest>(
            builder: (_) => EnterFamilyCodeScreen(api: widget.api)));
    if (!mounted ||
        request == null ||
        widget.api.pushSessionGeneration != session) {
      return;
    }
    final submitted = request;
    await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
            builder: (waitingContext) => HalfApprovedShell(
                  api: widget.api,
                  initialRequest: submitted,
                  preserveExistingFamily: true,
                  onApproved: () async {
                    try {
                      if (widget.api.pushSessionGeneration == session) {
                        await loadMyFamilies(widget.api);
                      }
                    } catch (error) {
                      if (mounted &&
                          widget.api.pushSessionGeneration == session) {
                        setState(() => _error =
                            familyError(error, nepali: context.usesNepali));
                      }
                    }
                    if (waitingContext.mounted &&
                        widget.api.pushSessionGeneration == session) {
                      Navigator.pop(waitingContext);
                    }
                  },
                  onEnded: (_) => Navigator.pop(waitingContext),
                  onSignOut: widget.api.logout,
                )));
  }

  Widget? _description(BuildContext context, FamilyPlace place) {
    final name = place.own(context.usesNepali);
    final role = switch (place.placeRole) {
      'OWNER' => context.launchText(ne: 'प्रमुख', en: 'Owner'),
      'ADMIN' => context.launchText(ne: 'व्यवस्थापक', en: 'Admin'),
      'BRANCH_ADMIN' =>
        context.launchText(ne: 'शाखा व्यवस्थापक', en: 'Branch admin'),
      'MEMBER' => context.launchText(ne: 'सदस्य', en: 'Member'),
      _ => null,
    };
    if (name == null ||
        name.trim().isEmpty ||
        role == null && place.placeRole != 'WAITING') {
      return place.visiblePeopleCount == null
          ? null
          : Text(context.launchText(
              ne: '${localDigits('${place.visiblePeopleCount}', nepali: true)} जना',
              en: '${place.visiblePeopleCount} people'));
    }
    final count = place.visiblePeopleCount;
    final people = count == null
        ? ''
        : context.launchText(
            ne: ' · ${localDigits('$count', nepali: true)} जना',
            en: ' · $count people');
    final roleLabel = role == null ? '' : ' · $role';
    return Text(
        context.launchText(
            ne: 'तपाईं $name$roleLabel$people',
            en: 'You are $name$roleLabel$people'),
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: context.colors.muted));
  }

  Future<void> _picture(FamilyPlace place, bool remove) async {
    final session = widget.api.pushSessionGeneration;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (remove) {
        await widget.api.withFamily(
            place.familyId,
            () => widget.api.requestJson('/families/${place.familyId}/picture',
                method: 'DELETE'));
        if (widget.api.pushSessionGeneration == session) {
          await loadMyFamilies(widget.api);
        }
      } else {
        if (!mounted) return;
        await Navigator.push<void>(
            context,
            MaterialPageRoute(
                builder: (context) => Scaffold(
                    appBar: AppBar(
                        title: Text(context.launchText(
                            ne: 'परिवारको फोटो', en: 'Family photo'))),
                    body: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: ProfilePhotoEditor(
                            api: widget.api,
                            familyId: place.familyId,
                            displayName: place.name(context.usesNepali),
                            friendly: true)))));
        if (widget.api.pushSessionGeneration == session) {
          await loadMyFamilies(widget.api);
        }
      }
    } catch (error) {
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _error = familyError(error, nepali: context.usesNepali));
      }
    } finally {
      if (mounted && widget.api.pushSessionGeneration == session) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.api.familyPlaces,
      builder: (context, _) {
        final places = widget.api.familyPlaces;
        final copy = context.launchText;
        final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
        if (!places.supported) return const SizedBox.shrink();
        return SingleChildScrollView(clipBehavior: Clip.none, child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (places.several ||
                  (widget.profile && places.places.isNotEmpty)) ...[
                Semantics(
                    header: true,
                    child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                              copy(ne: 'मेरा परिवारहरू', en: 'My families'),
                              style: Theme.of(context).textTheme.titleLarge),
                          if (widget.profile)
                            TextButton(style: context.redWords, 
                                onPressed: _busy ? null : _join,
                                child: Text(copy(
                                    ne: 'अर्को परिवारमा जोडिनुहोस्',
                                    en: 'Join another')))
                        ])),
                for (final place in places.places) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Card(
                        child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                minLeadingWidth: 48,
                                horizontalTitleGap: 12,
                                minVerticalPadding: 8,
                                leading: _FamilyPicture(
                                    api: widget.api, place: place),
                                title: Text(
                                    place.name(context.usesNepali) ??
                                        copy(ne: 'परिवार', en: 'Family'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (_description(context, place)
                                          case final description?)
                                        description,
                                      if (largeText &&
                                          place.familyId ==
                                              places.chosenFamilyId)
                                        _PlaceStatus(
                                            label: copy(
                                                ne: 'अहिले खुला',
                                                en: 'Open now')),
                                      if (largeText &&
                                          place.placeRole == 'WAITING' &&
                                          place.familyId !=
                                              places.chosenFamilyId)
                                        _PlaceStatus(
                                            label: copy(
                                                ne: 'पर्खँदै', en: 'Waiting'))
                                    ]),
                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!largeText &&
                                          place.familyId ==
                                              places.chosenFamilyId)
                                        _PlaceStatus(
                                            label: copy(
                                                ne: 'अहिले खुला',
                                                en: 'Open now')),
                                      if (!largeText &&
                                          place.placeRole == 'WAITING' &&
                                          place.familyId !=
                                              places.chosenFamilyId)
                                        _PlaceStatus(
                                            label: copy(
                                                ne: 'पर्खँदै', en: 'Waiting')),
                                      if (widget.profile)
                                        PopupMenuButton<String>(
                                            enabled: !_busy,
                                            tooltip: copy(
                                                ne: 'परिवारका विकल्प',
                                                en: 'Family options'),
                                            icon: const AppIcon(
                                                AppGlyph.moreAcross,
                                                size: 24),
                                            onSelected: (value) => value ==
                                                    'leave'
                                                ? _act(place, leave: true)
                                                : _picture(
                                                    place, value == 'remove'),
                                            itemBuilder: (_) => [
                                                  if (place.canEditPicture) ...[
                                                    PopupMenuItem(
                                                        value: 'picture',
                                                        child: Text(copy(
                                                            ne: 'परिवारको फोटो',
                                                            en: 'Family photo'))),
                                                    if (place.photoUrl != null)
                                                      PopupMenuItem(
                                                          value: 'remove',
                                                          child: Text(copy(
                                                              ne: 'फोटो हटाउनुहोस्',
                                                              en: 'Remove photo'))),
                                                  ],
                                                  PopupMenuItem(
                                                      value: 'leave',
                                                      child: Text(copy(
                                                          ne: 'परिवार छोड्नुहोस्',
                                                          en: 'Leave family'))),
                                                ]),
                                    ]),
                                onTap: _busy ? null : () => _act(place)))),
                  ),
                ],
              ],
              if (_busy)
                Semantics(
                    liveRegion: true,
                    child: Text(copy(ne: 'पर्खनुहोस्…', en: 'Please wait…'))),
              if (_error != null)
                Semantics(liveRegion: true, child: Text(_error!)),
              const SizedBox(height: 14),
              if (!widget.profile)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                        copy(
                            ne: 'प्रत्येक परिवार गोप्य र अलग रहन्छ।',
                            en: 'Each family stays private and separate'),
                        style: Theme.of(context).textTheme.bodySmall)),
              if (!widget.profile)
                FilledButton(
                    onPressed: _busy ? null : _join,
                    child: Text(copy(
                        ne: 'अर्को परिवारमा जोडिनुहोस्',
                        en: 'Join another family'))),
              if (places.several && !widget.profile) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => openStartFamily(context, widget.api),
                    child: Text(copy(
                        ne: 'परिवार सुरु गर्नुहोस्', en: 'Start a family'))),
              ],
            ]));
      });
}

class FamilyPlaceTitle extends StatelessWidget {
  const FamilyPlaceTitle({super.key, required this.api, required this.legacy});
  final GenealogyApiService api;
  final Widget legacy;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: api.familyPlaces,
      builder: (context, _) {
        final places = api.familyPlaces;
        if (!places.several) return legacy;
        final chosen = places.places
            .where((p) => p.familyId == places.chosenFamilyId)
            .firstOrNull;
        void open() => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => SafeArea(
                child: SingleChildScrollView(
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
                    child: FamilyPlacesView(api: api))));
        final own = chosen?.own(context.usesNepali);
        final role = switch (chosen?.placeRole) {
          'OWNER' => context.launchText(ne: 'प्रमुख', en: 'Owner'),
          'ADMIN' => context.launchText(ne: 'व्यवस्थापक', en: 'Admin'),
          'BRANCH_ADMIN' =>
            context.launchText(ne: 'शाखा व्यवस्थापक', en: 'Branch admin'),
          'MEMBER' => context.launchText(ne: 'सदस्य', en: 'Member'),
          _ => null,
        };
        return InkWell(
            onTap: open,
            child: LayoutBuilder(builder: (context, box) {
              final narrow = box.maxWidth /
                      MediaQuery.textScalerOf(context).scale(1) <
                  250;
              final info = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        chosen?.name(context.usesNepali) ??
                            context.launchText(ne: 'परिवार', en: 'Family'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium),
                    if (own != null && role != null)
                      Text(
                          context.launchText(
                              ne: 'तपाईं $own · $role',
                              en: 'You are $own · $role'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                  ]);
              final switchButton = TextButton(
                  onPressed: open,
                  style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
                      backgroundColor: context.colors.field,
                      padding: const EdgeInsets.symmetric(horizontal: 10)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(context.launchText(ne: 'बदल्नुहोस्', en: 'Switch')),
                    const AppIcon(AppGlyph.expand, size: 18)
                  ]));
              final headerRow = Row(children: [
                if (chosen != null) _FamilyPicture(api: api, place: chosen),
                if (chosen != null) const SizedBox(width: 10),
                Expanded(child: info),
                if (!narrow) ...[
                  const SizedBox(width: 6),
                  switchButton,
                ],
              ]);
              if (!narrow) return headerRow;
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    headerRow,
                    const SizedBox(height: 8),
                    Align(
                        alignment: Alignment.centerLeft, child: switchButton),
                  ]);
            }));
      });
}

class _FamilyPicture extends StatefulWidget {
  const _FamilyPicture({required this.api, required this.place});
  final GenealogyApiService api;
  final FamilyPlace place;
  @override
  State<_FamilyPicture> createState() => _FamilyPictureState();
}

class _FamilyPictureState extends State<_FamilyPicture> {
  MemoryImage? _image;
  Timer? _retry;
  int _generation = 0;
  Future<void> _load([int attempt = 0]) async {
    final generation = ++_generation;
    final url = widget.place.photoUrl;
    _retry?.cancel();
    _image?.evict();
    _image = null;
    if (url == null) return;
    try {
      final bytes =
          await widget.api.downloadFamilyPicture(widget.place.familyId, url);
      if (!mounted || generation != _generation) return;
      setState(() => _image = MemoryImage(bytes));
    } catch (_) {
      if (mounted && generation == _generation && attempt < 2) {
        _retry = Timer(
            const Duration(seconds: 3), () => unawaited(_load(attempt + 1)));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_FamilyPicture old) {
    super.didUpdateWidget(old);
    if (old.place.familyId != widget.place.familyId ||
        old.place.photoUrl != widget.place.photoUrl ||
        old.place.placeVersion != widget.place.placeVersion) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _generation++;
    _retry?.cancel();
    _image?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.place.placeRole == 'WAITING'
      ? FamilyCodeFaceCircle(
          name: widget.place.name(context.usesNepali) ?? '?',
          toneKey: widget.place.familyId,
          initialsOverride:
              (widget.place.name(context.usesNepali) ?? '?').characters.first,
          size: 48,
          waiting: true)
      : HeritageAvatar(
          name: (widget.place.name(context.usesNepali) ?? '?').characters.first,
          size: 48,
          photo: _image);
}

class _PlaceStatus extends StatelessWidget {
  const _PlaceStatus({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
          color: context.colors.field, borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: Theme.of(context).textTheme.labelSmall));
}

/// Deterministic tonal colors for a family dot/tag, safe in light and dark.
({Color wash, Color ink}) familyTone(
    BuildContext context, GenealogyApiService api, String familyId) {
  final tone = faceToneFor(familyId,
      dark: Theme.of(context).brightness == Brightness.dark);
  return (wash: tone.bg, ink: tone.ink);
}

/// Small colored circle and family name pill matching the approved Events and
/// New Post designs.
class FamilyTag extends StatelessWidget {
  const FamilyTag({
    super.key,
    required this.api,
    required this.familyId,
    required this.label,
  });

  final GenealogyApiService api;
  final String familyId;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tone = familyTone(context, api, familyId);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: tone.wash,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: tone.ink,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tone.ink,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Filter pills for "All families / one family" on Events and Calendar.
class FamilyFilterChips extends StatelessWidget {
  const FamilyFilterChips({
    super.key,
    required this.api,
    required this.selectedFamilyId,
    required this.onSelect,
    this.allCount,
  });

  final GenealogyApiService api;
  final String? selectedFamilyId;
  final ValueChanged<String?> onSelect;
  final int? allCount;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final places = api.familyPlaces.places;
    final countText = allCount == null
        ? ''
        : ' (${localDigits('$allCount', nepali: context.usesNepali)})';

    Widget pill({
      required Key key,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      ({Color wash, Color ink})? tone,
    }) =>
        Semantics(
          button: true,
          selected: selected,
          inMutuallyExclusiveGroup: true,
          child: Material(
            key: key,
            color: selected
                ? tone?.wash ?? context.colors.marigoldSoft
                : context.colors.field,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tone != null) ...[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: tone.ink,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.labelLarge?.copyWith(
                                    color: selected
                                        ? tone?.ink ?? context.colors.marigoldInk
                                        : context.colors.text,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                  ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

    return Semantics(
      label: copy(
        ne: 'परिवारअनुसार छान्नुहोस्',
        en: 'Filter by family',
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          pill(
            key: const ValueKey('events-filter-all'),
            label: '${copy(ne: 'सबै', en: 'All')}$countText',
            selected: selectedFamilyId == null,
            onTap: () => onSelect(null),
          ),
          for (final place in places)
            pill(
              key: ValueKey('events-filter-${place.familyId}'),
              label: place.name(context.usesNepali) ??
                  copy(ne: 'परिवार', en: 'Family'),
              selected: selectedFamilyId == place.familyId,
              tone: familyTone(context, api, place.familyId),
              onTap: () => onSelect(place.familyId),
            ),
        ],
      ),
    );
  }
}

/// "Post to" / "Add in" selector card matching the approved New Post screen.
class FamilyTargetPicker extends StatelessWidget {
  const FamilyTargetPicker({
    super.key,
    required this.api,
    required this.selectedFamilyId,
    required this.onSelect,
    required this.titleNe,
    required this.titleEn,
    this.enabled = true,
  });

  final GenealogyApiService api;
  final String selectedFamilyId;
  final ValueChanged<String> onSelect;
  final String titleNe;
  final String titleEn;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final places = api.familyPlaces.places;
    final colors = context.colors;
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('family-target-picker'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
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
                copy(ne: titleNe, en: titleEn),
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                copy(ne: 'एउटा छान्नुहोस्', en: 'Choose one'),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final place in places) ...[
            Builder(builder: (context) {
              final selected = place.familyId == selectedFamilyId;
              final name = place.name(context.usesNepali) ??
                  copy(ne: 'परिवार', en: 'Family');
              final tone = familyTone(context, api, place.familyId);
              final count = place.visiblePeopleCount;
              final own = place.own(context.usesNepali);
              final parts = <String>[
                if (count != null)
                  copy(
                    ne: '${localDigits('$count', nepali: true)} जना',
                    en: '$count people',
                  ),
                if (own != null && own.trim().isNotEmpty) own.trim(),
              ];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  button: true,
                  selected: selected,
                  inMutuallyExclusiveGroup: true,
                  child: Material(
                    key: ValueKey('family-target-${place.familyId}'),
                    color: selected ? tone.wash : colors.field,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: enabled ? () => onSelect(place.familyId) : null,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 56),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  shape: BoxShape.circle,
                                ),
                                child: Text(
                                  name.characters.first,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: tone.ink,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      name,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                              fontWeight: FontWeight.w700),
                                    ),
                                    if (parts.isNotEmpty)
                                      Text(
                                        parts.join(' · '),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: colors.muted),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              AppIcon(
                                selected
                                    ? AppGlyph.ringChosen
                                    : AppGlyph.ring,
                                color: selected ? tone.ink : colors.muted,
                                size: 22,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

/// Quiet reminder that the other family will not see this post or event.
class FamilyPrivacyNotice extends StatelessWidget {
  const FamilyPrivacyNotice({
    super.key,
    required this.api,
    required this.selectedFamilyId,
    required this.itemNe,
    required this.itemEn,
  });

  final GenealogyApiService api;
  final String selectedFamilyId;
  final String itemNe;
  final String itemEn;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final colors = context.colors;
    final tone = familyTone(context, api, selectedFamilyId);
    final others = api.familyPlaces.places
        .where((p) => p.familyId != selectedFamilyId)
        .toList();
    final text = others.length == 1
        ? copy(
            ne: '${others.single.name(true) ?? 'अर्को परिवार'}ले यो $itemNe देख्ने छैन।',
            en: '${others.single.name(false) ?? 'Your other family'} will not see this $itemEn.',
          )
        : copy(
            ne: 'अरू परिवारले यो $itemNe देख्ने छैनन्।',
            en: 'Other families will not see this $itemEn.',
          );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tone.wash,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          AppIcon(AppGlyph.lock, size: 20, color: tone.ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: colors.text),
            ),
          ),
        ],
      ),
    );
  }
}
