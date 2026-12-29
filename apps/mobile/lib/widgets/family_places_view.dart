import 'dart:async';
import 'package:flutter/material.dart';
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
          builder: (context) => AlertDialog(
                title: Text(copy(ne: 'परिवार छोड्ने?', en: 'Leave family?')),
                content: Text(copy(
                    ne: 'तपाईंका पोस्ट परिवारमै रहन्छन्। परिवार प्रमुखले पहिले जिम्मा हस्तान्तरण गर्नुपर्छ।',
                    en: 'Your posts stay in the family. An owner must hand over first.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(copy(ne: 'रद्द गर्नुहोस्', en: 'Cancel'))),
                  TextButton(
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
                      if (widget.api.pushSessionGeneration == session) await loadMyFamilies(widget.api);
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
      'BRANCH_ADMIN' => context.launchText(ne: 'शाखा व्यवस्थापक', en: 'Branch admin'),
      'MEMBER' => context.launchText(ne: 'सदस्य', en: 'Member'),
      'WAITING' => context.launchText(ne: 'पर्खँदै', en: 'Waiting'),
      _ => null,
    };
    if (name == null || name.trim().isEmpty || role == null) return null;
    final count = place.visiblePeopleCount;
    final people = count == null ? '' : context.launchText(ne: ' · ${localDigits('$count', nepali: true)} जना', en: ' · $count people');
    return Text(context.launchText(ne: 'तपाईं $name · $role$people', en: 'You are $name · $role$people'),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.muted));
  }

  Future<void> _picture(FamilyPlace place, bool remove) async {
    final session = widget.api.pushSessionGeneration;
    setState(() { _busy = true; _error = null; });
    try {
      if (remove) {
        await widget.api.withFamily(place.familyId, () => widget.api.requestJson('/families/${place.familyId}/picture', method: 'DELETE'));
        if (widget.api.pushSessionGeneration == session) await loadMyFamilies(widget.api);
      } else {
        if (!mounted) return;
        await Navigator.push<void>(context, MaterialPageRoute(builder: (context) => Scaffold(
          appBar: AppBar(title: Text(context.launchText(ne: 'परिवारको फोटो', en: 'Family photo'))),
          body: SingleChildScrollView(padding: const EdgeInsets.all(20), child: ProfilePhotoEditor(
            api: widget.api, familyId: place.familyId, displayName: place.name(context.usesNepali), friendly: true)))));
        if (widget.api.pushSessionGeneration == session) await loadMyFamilies(widget.api);
      }
    } catch (error) {
      if (mounted && widget.api.pushSessionGeneration == session) setState(() => _error = familyError(error, nepali: context.usesNepali));
    } finally {
      if (mounted && widget.api.pushSessionGeneration == session) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.api.familyPlaces,
      builder: (context, _) {
        final places = widget.api.familyPlaces;
        final copy = context.launchText;
        if (!places.supported) return const SizedBox.shrink();
        return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (places.several || (widget.profile && places.places.isNotEmpty)) ...[
                Semantics(
                    header: true,
                    child: Text(copy(ne: 'मेरा परिवारहरू', en: 'My families'),
                        style: Theme.of(context).textTheme.titleLarge)),
                for (final place in places.places) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Card(child: Padding(padding: const EdgeInsets.all(12), child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      minLeadingWidth: 48,
                      horizontalTitleGap: 12,
                      minVerticalPadding: 8,
                      leading: _FamilyPicture(api: widget.api, place: place),
                      title: Text(place.name(context.usesNepali) ?? copy(ne: 'परिवार', en: 'Family'),
                        style: Theme.of(context).textTheme.titleMedium),
                      subtitle: _description(context, place),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (place.familyId == places.chosenFamilyId)
                          Icon(Icons.check, size: 20, color: context.colors.muted,
                            semanticLabel: copy(ne: 'छानिएको', en: 'Selected')),
                        if (widget.profile) PopupMenuButton<String>(
                          enabled: !_busy,
                          tooltip: copy(ne: 'परिवारका विकल्प', en: 'Family options'),
                          icon: const Icon(Icons.more_horiz_outlined, size: 24),
                          onSelected: (value) => value == 'leave' ? _act(place, leave: true) : _picture(place, value == 'remove'),
                          itemBuilder: (_) => [
                            if (place.canEditPicture) ...[
                              PopupMenuItem(value: 'picture', child: Text(copy(ne: 'परिवारको फोटो', en: 'Family photo'))),
                              if (place.photoUrl != null) PopupMenuItem(value: 'remove', child: Text(copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo'))),
                            ],
                            PopupMenuItem(value: 'leave', child: Text(copy(ne: 'परिवार छोड्नुहोस्', en: 'Leave family'))),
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
              if (!widget.profile) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(copy(ne: 'प्रत्येक परिवार गोप्य र अलग रहन्छ।', en: 'Each family stays private and separate'), style: Theme.of(context).textTheme.bodySmall)),
              FilledButton(onPressed: _busy ? null : _join, child: Text(copy(ne: 'अर्को परिवारमा जोडिनुहोस्', en: 'Join another family'))),
              if (places.several && !widget.profile) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _busy ? null : () => openStartFamily(context, widget.api), child: Text(copy(ne: 'परिवार सुरु गर्नुहोस्', en: 'Start a family'))),
              ],
            ]);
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
        return Tooltip(
            message: context.launchText(
                ne: 'परिवार बदल्नुहोस्', en: 'Switch family'),
            child: TextButton(
                style:
                    TextButton.styleFrom(foregroundColor: context.colors.text, padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
                onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => SafeArea(
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: FamilyPlacesView(api: api)))),
                child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: Text(
                          chosen?.name(context.usesNepali) ??
                              context.launchText(ne: 'परिवार', en: 'Family'),
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge)),
                      const Icon(Icons.expand_more, size: 20)
                    ])));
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
      final bytes = await widget.api.downloadFamilyPicture(widget.place.familyId, url);
      if (!mounted || generation != _generation) return;
      setState(() => _image = MemoryImage(bytes));
    } catch (_) {
      if (mounted && generation == _generation && attempt < 2) {
        _retry = Timer(const Duration(seconds: 3), () => unawaited(_load(attempt + 1)));
      }
    }
  }
  @override
  void initState() { super.initState(); unawaited(_load()); }
  @override
  void didUpdateWidget(_FamilyPicture old) {
    super.didUpdateWidget(old);
    if (old.place.familyId != widget.place.familyId || old.place.photoUrl != widget.place.photoUrl || old.place.placeVersion != widget.place.placeVersion) unawaited(_load());
  }
  @override
  void dispose() {
    _generation++;
    _retry?.cancel();
    _image?.evict();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => HeritageAvatar(
    name: (widget.place.name(context.usesNepali) ?? '?').characters.first,
    size: 48, photo: _image);
}
