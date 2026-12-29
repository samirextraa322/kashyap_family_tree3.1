import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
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
                      await loadMyFamilies(widget.api);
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
              if (places.several) ...[
                Semantics(
                    header: true,
                    child: Text(copy(ne: 'मेरा परिवारहरू', en: 'My families'),
                        style: Theme.of(context).textTheme.titleLarge)),
                for (final place in places.places) ...[
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      minVerticalPadding: 12,
                      leading: HeritageAvatar(
                          name: (place.name(context.usesNepali) ?? '?')
                              .characters
                              .first,
                          size: 48,
                          photo: place.photoUrl == null
                              ? null
                              : NetworkImage(place.photoUrl!)),
                      title: Text(place.name(context.usesNepali) ??
                          copy(ne: 'परिवार', en: 'Family')),
                      subtitle: Text(place.placeLabel ??
                          copy(
                              ne: 'यहाँको स्थान उपलब्ध छैन',
                              en: 'Place here unavailable')),
                      selected: place.familyId == places.chosenFamilyId,
                      selectedColor: context.colors.text,
                      trailing: place.familyId == places.chosenFamilyId
                          ? Icon(Icons.check,
                              color: context.colors.muted,
                              semanticLabel:
                                  copy(ne: 'छानिएको', en: 'Selected'))
                          : null,
                      onTap: _busy ? null : () => _act(place)),
                  if (widget.profile)
                    TextButton(
                        style: TextButton.styleFrom(
                            foregroundColor: context.colors.muted),
                        onPressed:
                            _busy ? null : () => _act(place, leave: true),
                        child: Text(
                            copy(ne: 'परिवार छोड्नुहोस्', en: 'Leave family'))),
                ],
              ],
              if (_busy)
                Semantics(
                    liveRegion: true,
                    child: Text(copy(ne: 'पर्खनुहोस्…', en: 'Please wait…'))),
              if (_error != null)
                Semantics(liveRegion: true, child: Text(_error!)),
              TextButton.icon(
                  onPressed: _busy ? null : _join,
                  icon: const Icon(Icons.add, size: 20),
                  label: Text(copy(
                      ne: 'अर्को परिवारमा जोडिनुहोस्',
                      en: 'Join another family'))),
              if (places.several)
                TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => openStartFamily(context, widget.api),
                    icon: const Icon(Icons.group_add_outlined, size: 20),
                    label: Text(copy(
                        ne: 'परिवार सुरु गर्नुहोस्', en: 'Start a family'))),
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
                    TextButton.styleFrom(foregroundColor: context.colors.text),
                onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => SafeArea(
                        child: SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: FamilyPlacesView(api: api)))),
                child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                          chosen?.name(context.usesNepali) ??
                              context.launchText(ne: 'परिवार', en: 'Family'),
                          style: Theme.of(context).textTheme.titleLarge),
                      const Icon(Icons.expand_more, size: 20)
                    ])));
      });
}
