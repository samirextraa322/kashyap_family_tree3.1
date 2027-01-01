import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/genealogy_api_service.dart';
import '../services/person_photo_cache.dart';
import 'heritage.dart';

/// A relative's avatar. Initials show first; the photo fades in when the server
/// gave a [photoVersion] and the download succeeds.
class PersonAvatar extends StatefulWidget {
  const PersonAvatar(
      {super.key,
      required this.api,
    this.family,
      required this.personId,
      required this.name,
      required this.photoVersion,
      this.size = 52,
      this.deceased = false,
      this.decorative = false});

  final GenealogyApiService api;
  final FamilyOperation? family;
  final String personId;
  final String name;

  /// Null when there is no photo this account may see: nothing is requested.
  final String? photoVersion;
  final double size;
  final bool deceased;
  final bool decorative;

  @override
  State<PersonAvatar> createState() => _PersonAvatarState();
}

class _PersonAvatarState extends State<PersonAvatar> {
  String? _owner;
  Uint8List? _bytes;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    widget.api.sessionChanges.addListener(_drop);
    _load();
  }

  @override
  void didUpdateWidget(PersonAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.api, widget.api)) {
      oldWidget.api.sessionChanges.removeListener(_drop);
      widget.api.sessionChanges.addListener(_drop);
    } else if (oldWidget.personId == widget.personId &&
        oldWidget.photoVersion == widget.photoVersion &&
        oldWidget.family?.familyId == widget.family?.familyId) {
      return;
    }
    _load();
  }

  void _load() {
    final serial = ++_serial;
    _owner = widget.api.chatAccountId;
    _bytes = null;
    final version = widget.photoVersion;
    if (version == null || _owner == null) {
      return;
    }
    final cache = PersonPhotoCache.of(widget.api);
    final familyId = widget.family?.familyId;
    _bytes = widget.family == null
        ? cache.peek(widget.personId, version)
        : cache.peek(widget.personId, version, familyId: familyId);
    if (_bytes != null) {
      return;
    }
    unawaited((widget.family
                ?.run(() => cache.load(widget.personId, version, familyId: familyId)) ??
            cache.load(widget.personId, version))
        .catchError((Object _) => null)
        .then((bytes) {
      if (mounted &&
          serial == _serial &&
          bytes != null &&
          widget.api.chatAccountId == _owner) {
        setState(() => _bytes = bytes);
      }
    }));
  }

  /// The session changed: the photo goes at once. The screen's next load says
  /// what the new account may see.
  void _drop() {
    _serial++;
    if (mounted) {
      setState(() => _bytes = null);
    }
  }

  @override
  void dispose() {
    _serial++;
    widget.api.sessionChanges.removeListener(_drop);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.api.chatAccountId == _owner ? _bytes : null;
    // Decode only as many pixels as are drawn, so a large tree stays light.
    final pixels = (widget.size * MediaQuery.devicePixelRatioOf(context))
        .round();
    return AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: HeritageAvatar(
            key: ValueKey(bytes != null),
            name: widget.name,
            size: widget.size,
            deceased: widget.deceased,
            decorative: widget.decorative,
            photo: bytes == null
                ? null
                : ResizeImage(MemoryImage(bytes), width: pixels)));
  }
}

/// The avatar of a member a server row talks about. [photo] is the row's
/// `{personId, version}`, present only when this account may see it.
class MemberAvatar extends StatelessWidget {
  const MemberAvatar(
      {super.key,
      required this.api,
    this.family,
      required this.photo,
      required this.name,
      this.size = 46,
      this.decorative = false});

  final GenealogyApiService api;
  final FamilyOperation? family;
  final Object? photo;
  final String name;
  final double size;
  final bool decorative;

  @override
  Widget build(BuildContext context) {
    final value = photo;
    final personId = value is Map ? value['personId'] : null;
    final version = value is Map ? value['version'] : null;
    if (personId is! String || version is! String) {
      return HeritageAvatar(name: name, size: size, decorative: decorative);
    }
    return PersonAvatar(
        api: api,
        family: family,
        personId: personId,
        photoVersion: version,
        name: name,
        size: size,
        decorative: decorative);
  }
}
