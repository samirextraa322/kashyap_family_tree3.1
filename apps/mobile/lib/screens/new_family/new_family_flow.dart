import 'package:flutter/material.dart';

import 'family_name_screen.dart';
import 'family_photo_place_screen.dart';
import 'first_people_screen.dart';
import 'new_family_draft.dart';
import 'start_choice_screen.dart';

/// Walks through the four new-family setup pages completely in memory.
///
/// Back keeps every answer typed so far, Skip clears only the skipped step's
/// answers and moves forward, and finishing passes the resulting
/// [NewFamilyDraft] to [onFinished]. No server calls are made here.
class NewFamilyFlow extends StatefulWidget {
  const NewFamilyFlow({
    super.key,
    required this.onFinished,
    this.onInvited,
    this.onChangeLanguage,
    this.pickPhoto,
    this.selfName,
    this.initialDraft,
    this.isOffline = false,
  });

  final ValueChanged<NewFamilyDraft> onFinished;
  final VoidCallback? onInvited;
  final VoidCallback? onChangeLanguage;
  final FamilyPhotoPicker? pickPhoto;

  /// Optional existing name of the person starting the tree. Never invented.
  final String? selfName;
  final NewFamilyDraft? initialDraft;
  final bool isOffline;

  @override
  State<NewFamilyFlow> createState() => _NewFamilyFlowState();
}

class _NewFamilyFlowState extends State<NewFamilyFlow> {
  int _step = 0;
  late NewFamilyDraft _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initialDraft ?? NewFamilyDraft();
  }

  void _goBack() {
    if (_step > 0) {
      setState(() => _step -= 1);
    }
  }

  void _finish(NewFamilyDraft draft) {
    setState(() => _draft = draft);
    widget.onFinished(draft);
  }

  @override
  Widget build(BuildContext context) {
    final screen = switch (_step) {
      0 => StartChoiceScreen(
          key: const ValueKey('new-family-step-0'),
          isOffline: widget.isOffline,
          onInvited: widget.onInvited ?? () {},
          onStartNew: () => setState(() => _step = 1),
          onChangeLanguage: widget.onChangeLanguage,
        ),
      1 => FamilyNameScreen(
          key: const ValueKey('new-family-step-1'),
          initialName: _draft.familyName ?? '',
          onChanged: (name) => _draft = _draft.copyWith(
            familyName: name,
            clearFamilyName: name == null,
          ),
          onBack: _goBack,
          onSkip: () {
            setState(() {
              _draft = _draft.copyWith(clearFamilyName: true);
              _step = 2;
            });
          },
          onContinue: (name) {
            setState(() {
              _draft = _draft.copyWith(
                familyName: name,
                clearFamilyName: name == null,
              );
              _step = 2;
            });
          },
        ),
      2 => FamilyPhotoPlaceScreen(
          key: const ValueKey('new-family-step-2'),
          initialPhoto: _draft.photoBytes,
          initialPlace: _draft.homePlace ?? '',
          pickPhoto: widget.pickPhoto,
          onChanged: (photo, place) => _draft = _draft.copyWith(
            photoBytes: photo,
            clearPhoto: photo == null,
            homePlace: place,
            clearHomePlace: place == null,
          ),
          onBack: _goBack,
          onSkip: () {
            setState(() {
              _draft = _draft.copyWith(
                clearPhoto: true,
                clearHomePlace: true,
              );
              _step = 3;
            });
          },
          onContinue: (photo, place) {
            setState(() {
              _draft = _draft.copyWith(
                photoBytes: photo,
                clearPhoto: photo == null,
                homePlace: place,
                clearHomePlace: place == null,
              );
              _step = 3;
            });
          },
        ),
      _ => FirstPeopleScreen(
          key: const ValueKey('new-family-step-3'),
          familyName: _draft.familyName,
          selfName: widget.selfName,
          initialPeople: _draft.people,
          onChanged: (people) => _draft = _draft.copyWith(people: people),
          onBack: _goBack,
          onSkip: () => _finish(_draft.copyWith(people: const [])),
          onFinish: (people) => _finish(_draft.copyWith(people: people)),
        ),
    };

    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) {
          _goBack();
        }
      },
      child: screen,
    );
  }
}
