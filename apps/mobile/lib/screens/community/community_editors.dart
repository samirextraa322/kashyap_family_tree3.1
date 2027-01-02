import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/friendly_error.dart';
import '../../services/friendly_time.dart';
import '../../localization/launch_copy.dart';
import '../../localization/member_name.dart';
import '../../services/genealogy_api_service.dart';
import '../../services/post_audience.dart';
import '../../services/several_events.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/draft_keeper.dart';
import '../../widgets/family_places_view.dart';
import 'community_audience.dart';
import 'community_filters.dart';
import 'community_format.dart';
import 'community_photo.dart';
import '../../widgets/content_report_dialog.dart'
    show minReasonLetters, reasonTooShort;
import '../../widgets/look/look_parts.dart';
import '../../widgets/look/quiet_loading.dart';
import '../../widgets/look/app_icon.dart';
import '../../widgets/throw_away_question.dart';

const communityReelChannel = MethodChannel('kashyap/chat_attachments');

/// True when a change to this post waits for a check before others see it.
/// The server says so; a server from before that answer always checked.
bool communityChangesAreReviewed(Map post) =>
    post['changesAreReviewed'] != false;

/// Said only where the check really happens.
class CommunityReviewNote extends StatelessWidget {
  const CommunityReviewNote({super.key});

  @override
  Widget build(BuildContext context) => Text(
        context.launchText(
          ne: 'यो परिवर्तन अरूले देख्नुअघि जाँच गरिन्छ।',
          en: 'This change is checked before others see it.',
        ),
      );
}

class CommunityPostEditor extends StatefulWidget {
  const CommunityPostEditor(
      {super.key,
      required this.api,
      this.post,
      this.category,
      this.pickPhoto = false});

  final GenealogyApiService api;
  final Map? post;

  /// What a new post starts as.
  final String? category;

  /// Opens the phone's photos at once.
  final bool pickPhoto;

  @override
  State<CommunityPostEditor> createState() => _CommunityPostEditorState();
}

/// One box to write in and, for a new post, one button for a photo. The title
/// and the category stay under "More"; without a title the first line is sent.
/// Pops the request body, plus a [CommunityPickedPhoto] under `photo`.
class _CommunityPostEditorState extends State<CommunityPostEditor> {
  final _title = TextEditingController();
  final _content = TextEditingController();
  final _reason = TextEditingController();
  final _form = GlobalKey<FormState>();
  String _category = 'DISCUSSION';
  final _photos = <CommunityPickedPhoto>[];
  String? _photoError;
  int _photoSelection = 0;
  final _removedPhotos = <String>[];
  List<Map> get _existingPhotos => widget.post == null
      ? []
      : communityPhotos(widget.post!)
          .where((p) => !_removedPhotos.contains(p['assetId']))
          .toList();
  int get _photoCount => _existingPhotos.length + _photos.length;
  bool _more = false;
  bool _canFullMembersOnly = false;
  bool _fullMembersOnly = false;

  /// A new post being written is kept until it is sent or thrown away.
  DraftKeeper? _draft;

  /// Chosen destination family when the account belongs to several families.
  String? _targetFamilyId;
  bool _targetPickedByUser = false;

  /// The words in the box were written earlier.
  bool _broughtBack = false;

  bool get _severalNew =>
      widget.post == null && widget.api.familyPlaces.several;

  Map<String, dynamic>? _words() =>
      _content.text.trim().isEmpty && _title.text.trim().isEmpty
          ? null
          : {
              'title': _title.text,
              'content': _content.text,
              'category': _category,
            };

  Future<void> _restore([DraftKeeper? keeper]) async {
    final draft = keeper ?? _draft;
    if (draft == null) return;
    final kept = await draft.read();
    if (!mounted || !identical(draft, _draft) || kept == null || _words() != null) {
      return;
    }
    final category = kept['category'];
    setState(() {
      _title.text = '${kept['title'] ?? ''}';
      _content.text = '${kept['content'] ?? ''}';
      // A kind chosen for this page wins; announcements have their own door.
      if (widget.category == null &&
          category is String &&
          category != 'ANNOUNCEMENT') {
        _category = category;
      }
      _broughtBack = true;
    });
  }

  void _attachDraft(String? familyId) {
    final previous = _draft;
    if (previous != null) {
      _title.removeListener(previous.changed);
      _content.removeListener(previous.changed);
      previous.cancel();
      previous.dispose();
    }
    final op = familyId != null && widget.api.familyPlaces.contains(familyId)
        ? widget.api.captureFamilyFor(familyId)
        : null;
    final next = DraftKeeper(widget.api, 'post', _words, family: op);
    _draft = next;
    _title.addListener(next.changed);
    _content.addListener(next.changed);
  }

  Future<void> _selectTargetFamily(String familyId,
      {bool byUser = true}) async {
    if (!widget.api.familyPlaces.contains(familyId)) return;
    if (familyId == _targetFamilyId) return;
    if (byUser) _targetPickedByUser = true;
    // Save any words written for the previous family inside its own partition
    // before clearing the controllers, and cancel the old timer so nothing
    // overwrites the saved draft with null.
    final oldDraft = _draft;
    final savedWords = _words();
    if (oldDraft != null) {
      _title.removeListener(oldDraft.changed);
      _content.removeListener(oldDraft.changed);
      oldDraft.cancel();
      if (savedWords != null) {
        oldDraft.family.unsentWords.write('post', savedWords).ignore();
      }
    }
    if (!mounted) return;
    setState(() {
      _targetFamilyId = familyId;
      _photoSelection++;
      _photos.clear();
      _photoError = null;
      _title.clear();
      _content.clear();
      _broughtBack = false;
      _category = widget.category ?? 'DISCUSSION';
    });
    _attachDraft(familyId);
    await _restore(_draft);
  }

  void _discard() {
    setState(() {
      _title.clear();
      _content.clear();
      _photos.clear();
      _category = widget.category ?? 'DISCUSSION';
      _broughtBack = false;
    });
    _draft!.drop();
  }

  /// What leaving now would lose: a chosen photo, or changes to a post.
  bool get _wouldLose {
    final post = widget.post;
    if (post == null) return _photos.isNotEmpty;
    return _photos.isNotEmpty ||
        _removedPhotos.isNotEmpty ||
        _content.text != post['content'] ||
        _title.text !=
            (communityShowsTitle(post) ? post['title'] as String : '') ||
        _category != post['category'];
  }

  Future<void> _askToLeave() async {
    final copy = context.launchText;
    final editing = widget.post != null;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => AppDialog(
        scrollable: true,
        title: Text(editing
            ? copy(ne: 'नसुरक्षित गरी फर्कने?', en: 'Leave without saving?')
            : copy(ne: 'फोटो छोडेर फर्कने?', en: 'Leave the photo?')),
        content: Text(editing
            ? copy(ne: 'तपाईंका परिवर्तन हराउनेछन्।', en: 'Your changes will be lost.')
            : copy(
                ne: 'लेखेका शब्द राखिन्छन्। फोटो फेरि छान्नुपर्छ।',
                en: 'Your words are kept. You will need to choose the photo again.')),
        actions: [
          TextButton(style: context.refusal, 
            key: const ValueKey('new-post-leave'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'फर्कनुहोस्', en: 'Leave')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'यहीँ बस्नुहोस्', en: 'Stay')),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.pop(context);
  }

  @override
  void initState() {
    super.initState();
    final post = widget.post;
    if (post != null) {
      if (communityShowsTitle(post)) _title.text = post['title'] as String;
      _content.text = post['content'] as String;
      _category = post['category'] as String;
      _fullMembersOnly = post['fullMembersOnly'] == true;
    } else {
      _category = widget.category ?? _category;
      PostAudienceChoice.of(widget.api).load().ignore();
      if (_severalNew) {
        final places = widget.api.familyPlaces;
        _targetFamilyId =
            places.chosenFamilyId ?? places.places.firstOrNull?.familyId;
        _attachDraft(_targetFamilyId);
        _restore();
        loadLastPostFamily(widget.api).then((suggested) {
          if (!mounted ||
              suggested == null ||
              _targetPickedByUser ||
              _words() != null ||
              suggested == _targetFamilyId) {
            return;
          }
          _selectTargetFamily(suggested, byUser: false);
        });
      } else {
        _draft = DraftKeeper(widget.api, 'post', _words);
        _restore();
        _title.addListener(_draft!.changed);
        _content.addListener(_draft!.changed);
      }
      if (widget.pickPhoto) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pickPhoto();
        });
      }
    }
    widget.api.capabilities().then((caps) {
      if (mounted && caps.familyCodeJoin) {
        setState(() => _canFullMembersOnly = true);
      }
    });
  }

  /// Also when the new kind of post is one that is always checked.
  bool get _reviewed =>
      widget.post != null &&
      (communityChangesAreReviewed(widget.post!) ||
          isReviewedCommunityCategory(_category));

  @override
  void dispose() {
    _draft?.dispose();
    _title.dispose();
    _content.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final selection = _photoSelection;
    final session = widget.api.pushSessionGeneration;
    final tooBig = context.launchText(
      ne: 'यो फोटो पठाउन मिलेन। ५ MB सम्मको अर्को फोटो छान्नुहोस्।',
      en: 'That photo cannot be sent. Choose one up to 5 MB.',
    );
    try {
      final choice = await CommunityPickedPhoto.pickMany(6 - _photoCount);
      if (!mounted ||
          selection != _photoSelection ||
          session != widget.api.pushSessionGeneration) {
        return;
      }
      setState(() {
        _photos.addAll(choice.photos);
        _photoError = choice.message(context);
      });
    } catch (_) {
      if (mounted) setState(() => _photoError = tooBig);
    }
  }

  void _submit() {
    final draft = _draft;
    if (draft != null) {
      if (_severalNew) {
        if (!draft.family.available) return;
      } else if (!draft.family.isCurrent) {
        return;
      }
    }
    if (!_form.currentState!.validate()) return;
    final content = _content.text.trim();
    final title = _title.text.trim();
    final audience = PostAudienceChoice.of(widget.api);
    final targetFamilyId = _severalNew ? _targetFamilyId : null;
    if (targetFamilyId != null) {
      rememberLastPostFamily(widget.api, targetFamilyId).ignore();
    }
    draft?.drop();
    Navigator.pop(context, <String, dynamic>{
      'title': title.isEmpty ? communityTitleFrom(content) : title,
      'content': content,
      'category': _category,
      if (targetFamilyId != null) 'familyId': targetFamilyId,
      if (widget.post != null) 'version': widget.post!['version'],
      if (_reviewed) 'reason': _reason.text.trim(),
      if (widget.post == null && audience.supported)
        'audience': audience.selected.code,
      if (_canFullMembersOnly) 'fullMembersOnly': _fullMembersOnly,
      if (_photos.isNotEmpty) 'photos': List<CommunityPickedPhoto>.of(_photos),
      if (_removedPhotos.isNotEmpty)
        'removePhotos': List<String>.of(_removedPhotos),
    });
  }

  Widget _photoArea(BuildContext context) {
    final copy = context.launchText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_existingPhotos.isNotEmpty) ...[
          for (var i = 0; i < _existingPhotos.length; i++)
            Column(children: [
              CommunityPostPhoto(
                  api: widget.api,
                  postId: '${widget.post!['id']}',
                  assetId: '${_existingPhotos[i]['assetId']}'),
              TextButton.icon(
                  onPressed: () => setState(() =>
                      _removedPhotos.add('${_existingPhotos[i]['assetId']}')),
                  icon: const AppIcon(AppGlyph.close),
                  label: Text(copy(
                      ne: 'फोटो ${photoNumber(context, i + 1)} हटाउनुहोस्',
                      en: 'Remove photo ${i + 1}'))),
            ]),
        ],
        // One photo is shown large, as it will look in the post.
        if (_photos.length == 1 && _existingPhotos.isEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Image.memory(
                _photos.single.bytes,
                key: const ValueKey('new-post-preview'),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => ColoredBox(
                  color: context.colors.stone,
                  child: const AppIcon(AppGlyph.photo, size: 40),
                ),
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => setState(_photos.clear),
              child: Text(copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo')),
            ),
          ),
        ] else if (_photos.isNotEmpty) ...[
          CommunityChosenPhotos(
              photos: _photos,
              remove: (i) => setState(() => _photos.removeAt(i))),
          const SizedBox(height: 8),
        ],
        if (_photoCount < 6)
          OutlinedButton.icon(
            key: const ValueKey('new-post-add-photo'),
            onPressed: _pickPhoto,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            icon: const AppIcon(AppGlyph.addPhoto),
            label: Text(_photoCount == 0
                ? copy(ne: 'फोटो थप्नुहोस्', en: 'Add photos')
                : copy(ne: 'अरू फोटो थप्नुहोस्', en: 'Add more photos')),
          ),
        if (_photoCount > 0) ...[
          const SizedBox(height: 4),
          Text(copy(ne: '६ वटासम्म फोटो', en: 'Up to 6 photos'),
              style: Theme.of(context).textTheme.bodySmall),
        ],
        if (_photoError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _photoError!,
              style: TextStyle(color: context.colors.accent),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final needsPreReviewNote = isReviewedCommunityCategory(_category);
    final editing = widget.post != null;
    final targetFamilyId = _severalNew ? _targetFamilyId : null;
    final targetName = targetFamilyId == null
        ? null
        : widget.api.familyPlaces.places
                .where((p) => p.familyId == targetFamilyId)
                .firstOrNull
                ?.name(context.usesNepali) ??
            copy(ne: 'परिवार', en: 'Family');
    final targetTone = targetFamilyId == null
        ? null : familyTone(context, widget.api, targetFamilyId);
    final submitLabel = _reviewed || (!editing && needsPreReviewNote)
        ? copy(ne: 'जाँचका लागि पठाउनुहोस्', en: 'Send for review')
        : editing
        ? copy(ne: 'परिवर्तन सुरक्षित गर्नुहोस्', en: 'Save changes')
        : targetName != null
        ? copy(
            ne: '$targetNameमा पोस्ट गर्नुहोस्',
            en: 'Post to $targetName',
          )
        : copy(ne: 'पोस्ट गर्नुहोस्', en: 'Post');
    // Words are kept by themselves; only what cannot be kept is asked about.
    return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _wouldLose ? _askToLeave() : Navigator.pop(context);
        },
        child: Scaffold(
      appBar: AppBar(
        title: Text(
          editing
              ? copy(ne: 'सम्पादन', en: 'Edit post')
              : copy(ne: 'नयाँ पोस्ट', en: 'New post'),
        ),
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: FilledButton(
              key: const ValueKey('new-post-send'),
              onPressed: _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: targetTone?.wash,
                foregroundColor: targetTone?.ink,
              ),
              child: Text(submitLabel),
            ),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          children: [
            if (targetFamilyId != null) ...[
              FamilyTargetPicker(
                api: widget.api,
                selectedFamilyId: targetFamilyId,
                titleNe: 'कहाँ पोस्ट गर्ने',
                titleEn: 'Post to',
                onSelect: (id) => _selectTargetFamily(id),
              ),
              const SizedBox(height: 14),
            ],
            // The question sits above the box, so large text never cuts it.
            Text(
              editing
                  ? copy(ne: 'के लेख्ने?', en: 'What should it say?')
                  : copy(
                      ne: 'परिवारसँग साझा गर्नुहोस्',
                      en: 'Share with your family',
                    ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (targetFamilyId != null && targetName != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FamilyTag(
                    api: widget.api,
                    familyId: targetFamilyId,
                    label: copy(
                      ne: '$targetNameले मात्र यो देख्नेछ',
                      en: 'Only $targetName sees this',
                    ),
                  ),
                ),
              ),
            // The kind it was opened for is said, not hidden under "More".
            if (widget.category != null)
              if (communityTypeLabel(_category, nepali: context.usesNepali)
                  case final type?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(type,
                      key: const ValueKey('new-post-type'),
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(color: context.colors.accent)),
                ),
            if (!editing)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: NewPostAudienceLine(
                  key: const ValueKey('new-post-audience'),
                  api: widget.api,
                ),
              )
            else
              const SizedBox(height: 12),
            Text(
              copy(ne: 'के समाचार छ?', en: 'What is the news?'),
              key: const ValueKey('new-post-content-label'),
            ),
            const SizedBox(height: 4),
            TextFormField(
              key: const ValueKey('new-post-content'),
              decoration: InputDecoration(
                hintText: copy(ne: 'यहाँ समाचार लेख्नुहोस्', en: 'Write your update here'),
              ),
              controller: _content,
              // Ready to type, unless the photos are being opened.
              autofocus: !editing && !widget.pickPhoto,
              maxLength: 10000,
              buildCounter: (
                _, {
                required currentLength,
                required isFocused,
                maxLength,
              }) =>
                  currentLength < maxLength! * 0.9
                      ? null
                      : Text('$currentLength/$maxLength'),
              minLines: 4,
              maxLines: 10,
              textCapitalization: TextCapitalization.sentences,
              validator: (v) => v!.trim().isEmpty
                  ? copy(ne: 'केही शब्द लेख्नुहोस्', en: 'Write a few words')
                  : null,
            ),
            if (_broughtBack)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(copy(
                      ne: 'पहिले लेखेका शब्द फेरि ल्याइयो।',
                      en: 'Your unsent words are back.')),
                  TextButton(
                    key: const ValueKey('new-post-discard'),
                    onPressed: _discard,
                    child: Text(copy(ne: 'मेटाउनुहोस्', en: 'Discard')),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            _photoArea(context),
            if (targetFamilyId != null) ...[
              const SizedBox(height: 12),
              FamilyPrivacyNotice(
                api: widget.api,
                selectedFamilyId: targetFamilyId,
                itemNe: 'पोस्ट',
                itemEn: 'post',
              ),
            ],
            if (_reviewed) ...[
              const CommunityReviewNote(),
              const SizedBox(height: 8),
              TextFormField(
                controller: _reason,
                maxLength: 1000,
                decoration: InputDecoration(
                  labelText: copy(ne: 'सम्पादनको कारण', en: 'Edit reason'),
                ),
                validator: (v) => v!.trim().length < 5
                    ? copy(
                        ne: 'कम्तीमा ५ अक्षर आवश्यक छ',
                        en: 'At least 5 characters required',
                      )
                    : null,
              ),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('new-post-more'),
                style: TextButton.styleFrom(
                  foregroundColor: context.colors.muted,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () => setState(() => _more = !_more),
                icon: AppIcon(_more ? AppGlyph.collapse : AppGlyph.expand),
                label: Text(copy(ne: 'थप', en: 'More')),
              ),
            ),
            if (_more) ...[
              const SizedBox(height: 4),
              TextFormField(
                key: const ValueKey('new-post-title'),
                controller: _title,
                maxLength: 180,
                buildCounter: (
                  _, {
                  required currentLength,
                  required isFocused,
                  maxLength,
                }) =>
                    currentLength < maxLength! * 0.9
                        ? null
                        : Text('$currentLength/$maxLength'),
                decoration: InputDecoration(
                  labelText: copy(
                    ne: 'शीर्षक (ऐच्छिक)',
                    en: 'Title (optional)',
                  ),
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _category,
                decoration: InputDecoration(
                  labelText: copy(ne: 'प्रकार', en: 'Category'),
                ),
                items: [
                  if (widget.post?['category'] == 'ANNOUNCEMENT' ||
                      widget.category == 'ANNOUNCEMENT')
                    DropdownMenuItem(
                      value: 'ANNOUNCEMENT',
                      child: Text(copy(ne: 'सूचना', en: 'Announcement')),
                    ),
                  DropdownMenuItem(
                    value: 'DISCUSSION',
                    child: Text(copy(ne: 'छलफल', en: 'Discussion')),
                  ),
                  DropdownMenuItem(
                    value: 'MEMORY',
                    child: Text(copy(ne: 'सम्झना', en: 'Memory')),
                  ),
                  DropdownMenuItem(
                    value: 'RITUAL',
                    child: Text(copy(ne: 'परम्परा', en: 'Tradition')),
                  ),
                  DropdownMenuItem(
                    value: 'ACHIEVEMENT',
                    child: Text(copy(ne: 'उपलब्धि', en: 'Achievement')),
                  ),
                  DropdownMenuItem(
                    value: 'MISSING_PERSON',
                    child: Text(
                      copy(ne: 'हराएको व्यक्ति', en: 'Missing person'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'PROPERTY_ROOM',
                    child: Text(
                      copy(ne: 'घर / कोठा उपलब्धता', en: 'Property / room'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'ASSISTANCE',
                    child: Text(copy(ne: 'सहयोग अनुरोध', en: 'Assistance')),
                  ),
                  DropdownMenuItem(
                    value: 'COMMUNITY_PROGRAM',
                    child: Text(
                      copy(ne: 'सामुदायिक कार्यक्रम', en: 'Community program'),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => _category = v!),
              ),
              if (_canFullMembersOnly) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('new-post-full-members-only'),
                  contentPadding: EdgeInsets.zero,
                  value: _fullMembersOnly,
                  onChanged: (v) => setState(() => _fullMembersOnly = v),
                  title: Text(
                    copy(
                      ne: 'पूर्ण सदस्य मात्र',
                      en: 'Only full members',
                    ),
                  ),
                  subtitle: Text(
                    copy(
                      ne: 'स्वीकृत भएका सदस्यहरूले मात्र देख्नेछन्।',
                      en: 'People waiting for approval will not see this post.',
                    ),
                  ),
                ),
              ],
              if (needsPreReviewNote)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: SoftCard(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppIcon(AppGlyph.info, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                copy(
                                  ne: 'सुरक्षाका लागि यो प्रकारका पोस्ट प्रकाशित हुनुअघि जाँच गरिन्छ।',
                                  en: 'Posts in this category are checked before they appear.',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    ));
  }
}

/// Whether the person looking may decide on this post now.
bool communityMayReview(Map post) =>
    post['canModerate'] == true &&
    (post['moderationStatus'] == 'PENDING' ||
        post['moderationStatus'] == 'PUBLISHED' &&
            ((post['reportsCount'] as num?) ?? 0) > 0);

/// The page where a decision, an appeal or an escalation is written. Nothing is
/// sent yet: [sendPostReason] sends what this returns.
Future<Map<String, dynamic>?> askPostReason(
  BuildContext context,
  Map post, {
  bool review = false,
  bool appeal = false,
  bool escalate = false,
  String? decision,
}) =>
    Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => CommunityReviewEditor(
          title: post['title'] as String,
          review: review,
          appeal: appeal,
          escalate: escalate,
          decision: decision,
          hidden: post['moderationStatus'] != 'PUBLISHED',
        ),
      ),
    );

Future<void> sendPostReason(
  GenealogyApiService api,
  Map post,
  Map<String, dynamic> result, {
  bool review = false,
  bool escalate = false,
}) =>
    api.requestJson(
      '/community/posts/${post['id']}/${review ? 'moderate' : escalate ? 'escalate' : 'appeal'}',
      method: 'POST',
      data: {...result, 'version': post['version']},
    );

class CommunityReviewEditor extends StatefulWidget {
  const CommunityReviewEditor({
    super.key,
    required this.title,
    required this.review,
    this.appeal = false,
    this.mediaChange = false,
    this.escalate = false,
    this.decision,
    this.hidden = false,
    this.sentence,
  });

  /// Chosen before this page was opened: one sentence says what it does.
  final String? decision;

  /// That sentence, for a decision about something other than a post.
  final String? sentence;

  /// Whether the post is hidden from the family now.
  final bool hidden;

  final String title;
  final bool review;
  final bool appeal;
  final bool mediaChange;
  final bool escalate;

  @override
  State<CommunityReviewEditor> createState() => _CommunityReviewEditorState();
}

class _CommunityReviewEditorState extends State<CommunityReviewEditor> {
  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.decision != null
              ? copy(ne: 'रिपोर्ट समीक्षा', en: 'Review report')
              : widget.escalate
              ? copy(ne: 'केन्द्रीय समीक्षा', en: 'Escalate to central')
              : widget.mediaChange
                  ? copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove image')
                  : widget.review
                      ? copy(ne: 'समीक्षा', en: 'Review')
                      : copy(ne: 'अपिल', en: 'Appeal'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        children: [
          Text(widget.title),
          if (widget.decision != null) ...[
            const SizedBox(height: 12),
            Text(widget.sentence ?? (widget.decision == 'REJECTED'
                ? copy(
                    ne: 'यो पोस्ट लुकाइन्छ। लेख्ने व्यक्ति र व्यवस्थापकले मात्र देख्न सक्नुहुन्छ।',
                    en: 'The post is hidden. Only the person who wrote it and admins can still see it.')
                : widget.hidden
                    ? copy(
                        ne: 'जसका लागि लेखिएको हो, उनीहरूले पोस्ट फेरि देख्न सक्नुहुन्छ, र रिपोर्ट बन्द हुन्छ।',
                        en: 'The people it was written for see the post again, and the reports are closed.')
                    : copy(
                        ne: 'पोस्ट जस्ताको तस्तै रहन्छ, र रिपोर्ट बन्द हुन्छ।',
                        en: 'The post stays, and the reports are closed.'))),
            const SizedBox(height: 16),
          ],
          TextField(
            controller: _notes,
            minLines: 3,
            maxLines: 6,
            maxLength: 1000,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: copy(ne: 'कारण', en: 'Reason / notes'),
              // All of it, also with large text.
              helperMaxLines: 4,
              helperText: _notes.text.trim().length < minReasonLetters
                  ? reasonTooShort(context)
                  : null,
            ),
          ),
          if (widget.decision != null)
            FilledButton(
              key: const Key('post-review-send'),
              onPressed: _notes.text.trim().length < 5
                  ? null
                  : () => Navigator.pop(context, {
                        'decision': widget.decision,
                        'notes': _notes.text.trim(),
                      }),
              child: Text(copy(ne: 'समीक्षा पठाउनुहोस्', en: 'Send review')),
            )
          else if (widget.review)
            Wrap(
              spacing: 12,
              children: ['PUBLISHED', 'REJECTED']
                  .map(
                    (decision) => FilledButton(
                      style: decision == 'REJECTED' ? context.refusal : null,
                      onPressed: _notes.text.trim().length < 5
                          ? null
                          : () => Navigator.pop(context, {
                                'decision': decision,
                                'notes': _notes.text.trim(),
                              }),
                      child: Text(
                        decision == 'PUBLISHED'
                            ? copy(ne: 'प्रकाशित गर्नुहोस्', en: 'Publish')
                            : copy(ne: 'अस्वीकृत गर्नुहोस्', en: 'Reject'),
                      ),
                    ),
                  )
                  .toList(),
            )
          else
            FilledButton(
              onPressed: _notes.text.trim().length < 5
                  ? null
                  : () =>
                      Navigator.pop(context, {'reason': _notes.text.trim()}),
              child: Text(
                widget.escalate
                    ? copy(
                        ne: 'केन्द्रीय समीक्षामा पठाउनुहोस्',
                        en: 'Submit escalation',
                      )
                    : widget.mediaChange
                        ? copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove image')
                        : copy(ne: 'अपिल पठाउनुहोस्', en: 'Submit appeal'),
              ),
            ),
        ],
      ),
    );
  }
}

class CommunityRevisionScreen extends StatefulWidget {
  const CommunityRevisionScreen({
    super.key,
    required this.api,
    required this.post,
  });

  final GenealogyApiService api;
  final Map post;

  @override
  State<CommunityRevisionScreen> createState() =>
      _CommunityRevisionScreenState();
}

class _CommunityRevisionScreenState extends State<CommunityRevisionScreen> {
  List<dynamic> _rows = [];
  String? _error;
  int _page = 1;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    setState(() => _loading = true);
    try {
      final rows = await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/revisions?page=$page',
      );
      if (mounted) {
        setState(() {
          _rows = rows as List;
          _page = page;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _download(Map media) async {
    final owner = widget.api.chatAccountId;
    if (owner == null) return;
    try {
      final response = await widget.api.communityMedia(
        '/posts/${widget.post['id']}/media/${media['assetId']}?variant=display',
        owner,
      );
      if (!mounted || widget.api.chatAccountId != owner) return;
      await communityReelChannel.invokeMethod('save', {
        'dataBase64': base64Encode(response.bodyBytes),
        'mimeType': 'image/webp',
        'fileName': 'community-revision.webp',
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'संस्करण इतिहास', en: 'Revision history')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        children: [
          Text(
            copy(
              ne: 'समीक्षाका लागि यो पोस्टका सबै परिवर्तन यहाँ राखिन्छन्।',
              en: 'Every change to this post is kept here so it can be reviewed.',
            ),
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_loading)
            const LoadingRows.page()
          else
            ..._rows.map(
              (r) => SoftCard(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "${copy(ne: 'संस्करण', en: 'Version')} ${r['version']} · ${r['title']}",
                      ),
                      Text(r['content'] as String),
                      Text(
                        communityStatusText(
                          r['category'],
                          nepali: context.usesNepali,
                        ),
                      ),
                      Text("${copy(ne: 'कारण', en: 'Reason')}: ${r['reason']}"),
                      Text(
                        friendlyDateTime(
                          r['createdAt'],
                          nepali: context.usesNepali,
                        ),
                      ),
                      if (r['locality'] != null)
                        Text(
                          "${copy(ne: 'स्थान', en: 'Locality')}: ${r['locality']['district']} · ${r['locality']['municipality']} · ${r['localityVisibility']}",
                        ),
                      if (r['contactVisibility'] != null)
                        Text(
                          "${copy(ne: 'सम्पर्क साझेदारी', en: 'Contact sharing')}: ${r['contactVisibility']}",
                        ),
                      ...((r['media'] as List?) ?? []).map(
                        (m) => TextButton(style: context.redWords, 
                          onPressed: () => _download(m as Map),
                          child: Text(
                            copy(ne: 'संस्करण फोटो', en: 'Revision image'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(style: context.redWords, 
                onPressed:
                    _loading || _page == 1 ? null : () => _load(_page - 1),
                child: Text(copy(ne: 'नयाँ संस्करण', en: 'Newer versions')),
              ),
              TextButton(style: context.redWords, 
                onPressed: _loading || _rows.length < 50
                    ? null
                    : () => _load(_page + 1),
                child: Text(copy(ne: 'पुराना संस्करण', en: 'Older versions')),
              ),
              if (_error != null)
                TextButton(style: context.redWords, 
                  onPressed: _loading ? null : () => _load(_page),
                  child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class CommunityModerationHistoryScreen extends StatefulWidget {
  const CommunityModerationHistoryScreen({
    super.key,
    required this.api,
    required this.post,
  });

  final GenealogyApiService api;
  final Map post;

  @override
  State<CommunityModerationHistoryScreen> createState() =>
      _CommunityModerationHistoryScreenState();
}

class _CommunityModerationHistoryScreenState
    extends State<CommunityModerationHistoryScreen> {
  List<dynamic> _items = [];
  int? _next;
  int? _cursor;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(null);
  }

  Future<void> _load(int? cursor) async {
    setState(() {
      _loading = true;
      _error = null;
      _cursor = cursor;
    });
    try {
      final result = await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/moderation-history${cursor == null ? '' : '?beforeVersion=$cursor'}',
      ) as Map;
      if (mounted) {
        setState(() {
          _items = result['items'] as List;
          _next = result['nextBeforeVersion'] as int?;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e, nepali: context.usesNepali);
          _items = [];
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'समीक्षा इतिहास', en: 'Moderation history')),
      ),
      body: _loading
          ? const LoadingRows.page()
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              children: [
                if (_error != null) ...[
                  Text(_error!),
                  TextButton(style: context.redWords, 
                    onPressed: () => _load(_cursor),
                    child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
                  ),
                ] else ...[
                  if (_items.isEmpty)
                    Text(
                      copy(
                        ne: 'कुनै निर्णय अभिलेख छैन।',
                        en: 'No recorded decisions.',
                      ),
                    ),
                  ..._items.map(
                    (d) => SoftCard(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "${copy(ne: 'संस्करण', en: 'Version')} ${d['version']} · ${communityStatusText(d['decision'], nepali: context.usesNepali)}",
                            ),
                            Text(d['notes'] as String),
                            Text(
                              friendlyDateTime(
                                d['createdAt'],
                                nepali: context.usesNepali,
                              ),
                            ),
                            if (d['appeal'] != null) ...[
                              Text(
                                "${copy(ne: 'अपिल', en: 'Appeal')}: ${communityStatusText(d['appeal']['status'], nepali: context.usesNepali)}",
                              ),
                              Text(d['appeal']['reason'] as String),
                              Text(
                                friendlyDateTime(
                                  d['appeal']['createdAt'],
                                  nepali: context.usesNepali,
                                ),
                              ),
                              if (d['appeal']['resolvedAt'] != null)
                                Text(
                                  friendlyDateTime(
                                    d['appeal']['resolvedAt'],
                                    nepali: context.usesNepali,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  TextButton(style: context.redWords, 
                    onPressed: () => _load(null),
                    child: Text(
                      copy(ne: 'पछिल्ला निर्णय', en: 'Latest decisions'),
                    ),
                  ),
                  TextButton(style: context.redWords, 
                    onPressed: _next == null ? null : () => _load(_next),
                    child: Text(
                      copy(ne: 'पुराना निर्णय', en: 'Older decisions'),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class CommunityImageEditor extends StatefulWidget {
  const CommunityImageEditor({
    super.key,
    required this.api,
    required this.post,
  });

  final GenealogyApiService api;
  final Map post;

  @override
  State<CommunityImageEditor> createState() => _CommunityImageEditorState();
}

class _CommunityImageEditorState extends State<CommunityImageEditor> {
  final _reason = TextEditingController();
  final _photos = <CommunityPickedPhoto>[];
  CommunityPhotoDelivery? _delivery;
  String? _choiceNote;
  int get _room => 6 - communityPhotos(widget.post).length - _photos.length;
  String? _error;
  String? _owner;
  bool _busy = false;

  late final bool _reviewed = communityChangesAreReviewed(widget.post);

  @override
  void initState() {
    super.initState();
    _owner = widget.api.chatAccountId;
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final choice = await CommunityPickedPhoto.pickMany(_room);
      if (!mounted) return;
      setState(() {
        _photos.addAll(choice.photos);
        _choiceNote = choice.message(context);
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    }
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      if (_owner == null) {
        throw StateError('Sign in to upload an image');
      }
      _delivery ??= CommunityPhotoDelivery(List.of(_photos))
        ..version = widget.post['version'] as int;
      await _delivery!.send(
          api: widget.api,
          postId: '${widget.post['id']}',
          owner: _owner!,
          reason: _reviewed ? _reason.text.trim() : null,
          changed: () {
            if (mounted) setState(() {});
          });
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = friendlyError(e, nepali: context.usesNepali));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'फोटो थप्नुहोस्', en: 'Add image')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        children: [
          if (_reviewed) const CommunityReviewNote(),
          if (_error != null) Text(_error!),
          if (_photos.isNotEmpty)
            CommunityChosenPhotos(
                photos: _photos,
                remove: (i) {
                  if (!_busy && _delivery == null) {
                    setState(() => _photos.removeAt(i));
                  }
                }),
          if (_choiceNote != null) Text(_choiceNote!),
          Text(copy(ne: '६ वटासम्म फोटो', en: 'Up to 6 photos')),
          if (_room > 0)
            TextButton(style: context.redWords, 
              onPressed: _busy || _delivery != null ? null : _pick,
              child: Text(
                _photos.isEmpty
                    ? copy(ne: 'फोटो छान्नुहोस्', en: 'Choose photos')
                    : copy(ne: 'अरू फोटो थप्नुहोस्', en: 'Add more photos'),
              ),
            ),
          if (_busy && _photos.length > 1)
            Text(copy(
                ne: 'फोटो ${photoNumber(context, (_delivery?.next ?? 0) + 1)}/${photoNumber(context, _photos.length)} पठाउँदै…',
                en: 'Sending photo ${(_delivery?.next ?? 0) + 1} of ${_photos.length}…')),
          if (_reviewed) TextField(
            controller: _reason,
            enabled: !_busy && _delivery == null,
            maxLength: 1000,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: copy(
                ne: 'फोटो परिवर्तन कारण',
                en: 'Image change reason',
              ),
            ),
          ),
          FilledButton(
            onPressed: _busy ||
                    (_delivery == null &&
                        (_photos.isEmpty ||
                            _reviewed && _reason.text.trim().length < 5))
                ? null
                : _submit,
            child: Text(
              _delivery == null
                  ? _reviewed
                      ? copy(
                          ne: 'जाँचका लागि पठाउनुहोस्',
                          en: 'Submit image for review',
                        )
                      : copy(ne: 'फोटो थप्नुहोस्', en: 'Add photo')
                  : copy(ne: 'फेरि पठाउनुहोस्', en: 'Retry image upload'),
            ),
          ),
        ],
      ),
    );
  }
}

class CommunitySharingEditor extends StatefulWidget {
  const CommunitySharingEditor({super.key, required this.post});

  final Map post;

  @override
  State<CommunitySharingEditor> createState() => _CommunitySharingEditorState();
}

class _CommunitySharingEditorState extends State<CommunitySharingEditor> {
  final _district = TextEditingController();
  final _municipality = TextEditingController();
  final _reason = TextEditingController();
  late final bool _reviewed = communityChangesAreReviewed(widget.post);
  bool _shareLocality = false;
  bool _shareContact = false;

  @override
  void initState() {
    super.initState();
    _district.text = widget.post['locality']?['district'] as String? ?? '';
    _municipality.text =
        widget.post['locality']?['municipality'] as String? ?? '';
    _shareLocality =
        widget.post['sharing']?['localityVisibility'] == 'VERIFIED_COMMUNITY';
    _shareContact = widget.post['sharing']?['contactConsent'] == true;
  }

  @override
  void dispose() {
    _district.dispose();
    _municipality.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          copy(ne: 'स्थान / सम्पर्क', en: 'Location/contact sharing'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        children: [
          Text(
            copy(
              ne: 'जिल्ला र नगरपालिकाको नाम मात्र; घर नम्बर, ठेगाना वा निर्देशांक नराख्नुहोस्। निजी स्थान तपाईं र समीक्षकलाई मात्र देखिन्छ।',
              en: 'District and municipality names only; no street address, house numbers or coordinates. Private locality is visible to you and scoped moderators.',
            ),
          ),
          TextField(
            controller: _district,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: copy(ne: 'जिल्ला', en: 'District'),
            ),
          ),
          TextField(
            controller: _municipality,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: copy(ne: 'नगरपालिका', en: 'Municipality'),
            ),
          ),
          SwitchListTile(
            title: Text(
              copy(
                ne: 'प्रमाणित पाठकसँग अनुमानित स्थान साझा गर्नुहोस्',
                en: 'Share approximate locality with verified post readers',
              ),
            ),
            value: _shareLocality,
            onChanged: (v) => setState(() => _shareLocality = v),
          ),
          SwitchListTile(
            title: Text(
              copy(
                ne: 'प्रमाणित पाठकसँग मेरो फोन नम्बर साझा गर्न सहमत छु',
                en: 'I consent to share my verified phone with verified post readers',
              ),
            ),
            value: _shareContact,
            onChanged: (v) => setState(() => _shareContact = v),
          ),
          Text(
            copy(
              ne: 'तपाईंको ठेगाना र फोन नम्बर तपाईंको गोपनीयता सेटिङअनुसार देखिन्छ। पोस्टको पुरानो रूपमा फोन नम्बर राखिँदैन।',
              en: 'Your address and phone number follow your own privacy settings. Old versions of the post do not keep the phone number.',
            ),
          ),
          if (_reviewed)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: CommunityReviewNote(),
            ),
          if (_reviewed) TextField(
            controller: _reason,
            maxLength: 1000,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: copy(ne: 'कारण', en: 'Sharing change reason'),
            ),
          ),
          FilledButton(
            onPressed: _reviewed && _reason.text.trim().length < 5
                ? null
                : () => Navigator.pop(context, {
                      'version': widget.post['version'],
                      if (_reviewed) 'reason': _reason.text.trim(),
                      'locality': _district.text.trim().isEmpty &&
                              _municipality.text.trim().isEmpty
                          ? null
                          : {
                              'district': _district.text.trim(),
                              'municipality': _municipality.text.trim(),
                            },
                      'localityVisibility':
                          _shareLocality ? 'VERIFIED_COMMUNITY' : 'PRIVATE',
                      'contactVisibility':
                          _shareContact ? 'VERIFIED_COMMUNITY' : 'PRIVATE',
                      'contactConsent': _shareContact,
                    }),
            child: Text(
              copy(ne: 'साझेदारी सुरक्षित गर्नुहोस्', en: 'Save sharing'),
            ),
          ),
        ],
      ),
    );
  }
}

class CommunityReportEvidenceScreen extends StatefulWidget {
  const CommunityReportEvidenceScreen({
    super.key,
    required this.api,
    required this.post,
    this.decide = false,
  });

  final GenealogyApiService api;
  final Map post;

  /// Opened from the list of things to review: [post] need only name the post.
  /// The page shows it, takes the decision and closes with what was decided.
  final bool decide;

  @override
  State<CommunityReportEvidenceScreen> createState() =>
      _CommunityReportEvidenceScreenState();
}

class _CommunityReportEvidenceScreenState
    extends State<CommunityReportEvidenceScreen> {
  Map? _page;

  /// The post itself, read only where it is decided here.
  Map? _post;
  String? _error;

  /// Why the decision was not taken.
  String? _refused;
  String? _before;
  String? _beforeEscalation;
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _decide(String decision) async {
    final post = _post;
    if (post == null || _sending) return;
    final result = await askPostReason(context, post,
        review: true, decision: decision);
    if (result == null || !mounted) return;
    setState(() {
      _sending = true;
      _refused = null;
    });
    try {
      await sendPostReason(widget.api, post, result, review: true);
      if (mounted) Navigator.pop(context, decision);
    } catch (e) {
      if (!mounted) return;
      setState(() => _refused = friendlyError(e, nepali: context.usesNepali));
      // The next try is about the post as it is now.
      await _load();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _load({String? before, String? beforeEscalation}) async {
    setState(() {
      _loading = true;
      _error = null;
      _before = before;
      _beforeEscalation = beforeEscalation;
    });
    final query = Uri(
      queryParameters: {
        if (before != null) 'before': before,
        if (beforeEscalation != null) 'beforeEscalation': beforeEscalation,
      },
    ).query;
    try {
      final post = widget.decide
          ? await widget.api
              .requestJson('/community/posts/${widget.post['id']}') as Map
          : null;
      final result = await widget.api.requestJson(
        '/community/posts/${widget.post['id']}/reports?$query',
      ) as Map;
      if (mounted) {
        setState(() {
          _post = post;
          _page = result;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e, nepali: context.usesNepali);
          _page = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return Scaffold(
      appBar: AppBar(
        title: widget.decide
            // Smaller rather than cut off at large text.
            ? FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(copy(
                    ne: 'रिपोर्ट गरिएको पोस्ट', en: 'Reported post')))
            : Text(copy(ne: 'रिपोर्ट प्रमाण', en: 'Report evidence')),
      ),
      body: _loading
          ? const LoadingRows.page()
          : ListView(
              padding: widget.decide
                  ? pageInsets(context, const EdgeInsets.all(20))
                  : const EdgeInsets.fromLTRB(20, 16, 20, 16),
              children: [
                if (_refused != null) ...[
                  Semantics(
                      liveRegion: true,
                      child: Text(_refused!,
                          key: const Key('post-review-refused'),
                          style: TextStyle(color: context.colors.accent))),
                  const SizedBox(height: 12),
                ],
                if (_error != null) ...[
                  Text(_error!),
                  TextButton(style: context.redWords, 
                    onPressed: () => _load(
                      before: _before,
                      beforeEscalation: _beforeEscalation,
                    ),
                    child: Text(copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Retry')),
                  ),
                ],
                if (widget.decide && _page != null && _post != null)
                  ..._decision(context, _post!, _page!),
                if (!widget.decide && _page != null) ...[
                  Text(
                    copy(
                      ne: "हालको पोस्ट संस्करण: ${_page!['version']}। रिपोर्टकर्ताको पहिचान गोप्य रहन्छ।",
                      en: "Current post version: ${_page!['version']}. Reporter identities are private. Inspect revision and moderation history before deciding.",
                    ),
                  ),
                  Text(copy(ne: 'रिपोर्टहरू', en: 'Reports')),
                  if ((_page!['reports']['items'] as List).isEmpty)
                    Text(
                      copy(
                        ne: 'कुनै रिपोर्ट अभिलेख छैन।',
                        en: 'No recorded reports.',
                      ),
                    ),
                  ...(_page!['reports']['items'] as List).map(
                    (r) => SoftCard(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "${communityStatusText(r['status'], nepali: context.usesNepali)} · ${copy(ne: 'रिपोर्ट संस्करण', en: 'Reported version')}: ${r['reportedVersion'] ?? copy(ne: 'उपलब्ध छैन', en: 'Unavailable for historical report')}",
                            ),
                            Text(r['reason'] as String),
                            Text(
                              friendlyDateTime(
                                r['createdAt'],
                                nepali: context.usesNepali,
                              ),
                            ),
                            if (r['reviewNotes'] != null)
                              Text(
                                "${copy(ne: 'निर्णय', en: 'Resolution')}: ${r['reviewNotes']}",
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  TextButton(style: context.redWords, 
                    onPressed: _page!['reports']['nextBefore'] == null
                        ? null
                        : () => _load(
                              before: _page!['reports']['nextBefore'] as String,
                              beforeEscalation: _beforeEscalation,
                            ),
                    child: Text(
                      copy(ne: 'पुराना रिपोर्ट', en: 'Older reports'),
                    ),
                  ),
                  Text(
                    copy(ne: 'केन्द्रीय समीक्षा', en: 'Central escalations'),
                  ),
                  if ((_page!['escalations']['items'] as List).isEmpty)
                    Text(
                      copy(
                        ne: 'कुनै केन्द्रीय समीक्षा अभिलेख छैन।',
                        en: 'No recorded escalations.',
                      ),
                    ),
                  ...(_page!['escalations']['items'] as List).map(
                    (r) => SoftCard(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "${communityStatusText(r['status'], nepali: context.usesNepali)} · ${copy(ne: 'पेश संस्करण', en: 'Submitted version')}: ${r['submittedVersion']}",
                            ),
                            Text(r['reason'] as String),
                            Text(
                              friendlyDateTime(
                                r['createdAt'],
                                nepali: context.usesNepali,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  TextButton(style: context.redWords, 
                    onPressed: _page!['escalations']['nextBefore'] == null
                        ? null
                        : () => _load(
                              before: _before,
                              beforeEscalation:
                                  _page!['escalations']['nextBefore'] as String,
                            ),
                    child: Text(
                      copy(
                        ne: 'पुराना केन्द्रीय समीक्षा',
                        en: 'Older escalations',
                      ),
                    ),
                  ),
                  TextButton(style: context.redWords, 
                    onPressed: () => _load(),
                    child: Text(
                      copy(ne: 'पछिल्ला प्रमाण', en: 'Latest evidence'),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  /// The post, why it was reported, and the two answers.
  List<Widget> _decision(BuildContext context, Map post, Map page) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final text = Theme.of(context).textTheme;
    final words = post['content']?.toString() ?? '';
    final photos = communityPhotos(post);
    final reports = page['reports']['items'] as List;
    final older = page['reports']['nextBefore'] as String?;
    final sentOn = [
      for (final r in page['escalations']['items'] as List)
        if (r['status'] == 'OPEN') r
    ];
    return [
      SoftCard(
        key: const Key('reported-post'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  communityAuthorAndTime(
                      authorName:
                          memberName(post, 'authorName', nepali: nepali),
                      createdAt: post['createdAt'],
                      nepali: nepali),
                  style: text.bodySmall),
              if (communityShowsTitle(post)) ...[
                const SizedBox(height: 8),
                Text('${post['title']}', style: text.titleMedium),
              ],
              if (words.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(words, style: text.bodyLarge),
              ],
              if (photos.isNotEmpty) ...[
                const SizedBox(height: 12),
                CommunityPostPhotos(
                    api: widget.api,
                    postId: '${post['id']}',
                    photos: photos),
              ],
              if (post['reel'] != null) ...[
                const SizedBox(height: 8),
                Text(copy(
                    ne: 'यो पोस्टमा भिडियो पनि छ।',
                    en: 'This post also has a video.')),
              ],
            ],
          ),
        ),
      ),
      if (post['moderationStatus'] == 'PENDING') ...[
        const SizedBox(height: 12),
        Text(
            copy(
                ne: 'अहिले यो पोस्ट लेख्ने व्यक्ति र व्यवस्थापकले मात्र देख्न सक्नुहुन्छ।',
                en: 'Right now only the writer and admins can see this post.'),
            style: text.bodyLarge),
      ],
      const SizedBox(height: 20),
      Text(copy(ne: 'किन रिपोर्ट गरियो', en: 'Why it was reported'),
          style: text.titleMedium),
      const SizedBox(height: 4),
      Text(
          copy(
              ne: 'रिपोर्ट गर्ने व्यक्तिको नाम गोप्य रहन्छ।',
              en: 'Who reported it is kept private.'),
          style: text.bodySmall),
      for (final r in reports)
        if (r['status'] == 'OPEN') ...[
          const SizedBox(height: 8),
          SoftCard(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(r['reason'] as String, style: text.bodyLarge),
                  const SizedBox(height: 4),
                  Text(friendlyRelative(r['createdAt'], nepali: nepali),
                      style: text.bodySmall),
                ],
              ),
            ),
          ),
        ],
      if (older != null)
        TextButton(style: context.redWords, 
          onPressed: () => _load(before: older),
          child: Text(copy(ne: 'पुराना रिपोर्ट', en: 'Older reports')),
        ),
      for (final r in sentOn) ...[
        const SizedBox(height: 12),
        Text(copy(
            ne: 'केन्द्रीय समीक्षामा पठाइएको: ${r['reason']}',
            en: 'Sent to the central admins: ${r['reason']}')),
      ],
      const SizedBox(height: 20),
      if (communityMayReview(post)) ...[
        if (_sending) const BusyLine(),
        FilledButton(
          key: const Key('post-review-keep'),
          onPressed: _sending ? null : () => _decide('PUBLISHED'),
          child: Text(copy(ne: 'पोस्ट राख्नुहोस्', en: 'Keep post'),
              textAlign: TextAlign.center),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('post-review-hide'),
          style: context.refusal,
          onPressed: _sending ? null : () => _decide('REJECTED'),
          child: Text(copy(ne: 'पोस्ट लुकाउनुहोस्', en: 'Hide post'),
              textAlign: TextAlign.center),
        ),
      ] else
        Text(
            post['canModerate'] == true
                ? copy(
                    ne: 'यसमा अघि नै निर्णय भइसक्यो। तपाईंले केही गर्नु पर्दैन।',
                    en: 'This has already been decided. You do not need to do anything.')
                : copy(
                    ne: 'यसको निर्णय अर्को व्यवस्थापकले गर्नुपर्छ।',
                    en: 'Another admin has to decide this.'),
            style: text.bodyLarge),
    ];
  }
}

class CommunityReelEditor extends StatefulWidget {
  const CommunityReelEditor({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<CommunityReelEditor> createState() => _CommunityReelEditorState();
}

class _CommunityReelEditorState extends State<CommunityReelEditor> {
  final _caption = TextEditingController();
  late final String? _owner;
  late final int _session;
  Uint8List? _video;
  bool _comments = true;
  bool _busy = false;
  String? _error;
  String? _uploadId;
  double _uploadProgress = 0;

  @override
  void initState() {
    super.initState();
    final api = widget.api;
    _owner = api.chatAccountId;
    _session = api.pushSessionGeneration;
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await communityReelChannel.invokeMethod<Uint8List>(
        'pickReel',
      );
      if (mounted && picked != null) {
        setState(() => _video = picked);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = friendlyError(error, nepali: context.usesNepali),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _newUploadId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> _upload() async {
    final owner = _owner;
    final video = _video;
    final caption = _caption.text.trim();
    if (owner == null || video == null || caption.isEmpty) {
      setState(
        () => _error = context.launchText(
          ne: 'भिडियो छानेर छोटो विवरण लेख्नुहोस्।',
          en: 'Choose a video and add a caption.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _uploadProgress = 0;
    });
    try {
      await widget.api.uploadCommunityReel(
        owner: owner,
        session: _session,
        uploadId: _uploadId ??= _newUploadId(),
        caption: caption,
        commentsEnabled: _comments,
        video: video,
        onProgress: (value) {
          if (mounted && _busy) {
            setState(() => _uploadProgress = value);
          }
        },
      );
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = friendlyError(error, nepali: context.usesNepali),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    return AskBeforeThrowingAway(
      typed: () => _video != null || _caption.text.trim().isNotEmpty,
      child: Scaffold(
      appBar: AppBar(
        title: Text(copy(ne: 'नयाँ भिडियो', en: 'New reel')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        children: [
          Text(
            copy(
              ne: 'सामुदायिक दर्शक · MP4 · अधिकतम ५ मिनेट र २० MiB',
              en: 'Community audience · MP4 · Up to 5 minutes and 20 MiB',
            ),
          ),
          OutlinedButton(
            onPressed: _busy || _uploadId != null ? null : _pick,
            child: Text(
              _video == null
                  ? copy(ne: 'भिडियो छान्नुहोस्', en: 'Choose video')
                  : copy(
                      ne: 'अर्को भिडियो छान्नुहोस्',
                      en: 'Replace selected video',
                    ),
            ),
          ),
          TextField(
            controller: _caption,
            enabled: !_busy && _uploadId == null,
            maxLength: 2000,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: copy(ne: 'विवरण', en: 'Caption'),
            ),
          ),
          SwitchListTile(
            title: Text(
              copy(ne: 'टिप्पणी अनुमति दिनुहोस्', en: 'Allow comments'),
            ),
            value: _comments,
            onChanged: _busy || _uploadId != null
                ? null
                : (value) => setState(() => _comments = value),
          ),
          if (_busy && _uploadId != null) ...[
            LinearProgressIndicator(
              value: _uploadProgress < 1 ? _uploadProgress : null,
            ),
            Text(
              _uploadProgress < 1
                  ? copy(ne: 'भिडियो अपलोड हुँदैछ…', en: 'Uploading video…')
                  : copy(
                      ne: 'भिडियो जाँच हुँदैछ…',
                      en: 'Scanning and validating video…',
                    ),
            ),
          ],
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          FilledButton(
            onPressed: _busy ? null : _upload,
            child: Text(
              _uploadId == null
                  ? copy(
                      ne: 'समीक्षाको लागि पठाउनुहोस्',
                      en: 'Send for moderation',
                    )
                  : copy(ne: 'फेरि पठाउनुहोस्', en: 'Retry upload'),
            ),
          ),
          if (!_busy && _uploadId != null)
            TextButton(style: context.redWords, 
              onPressed: () => setState(() => _uploadId = null),
              child: Text(
                copy(
                  ne: 'पठाउनुअघि मस्यौदा सम्पादन गर्नुहोस्',
                  en: 'Edit draft before sending',
                ),
              ),
            ),
        ],
      ),
    ));
  }
}
