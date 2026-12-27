import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/article_writing.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import 'community/community_photo.dart';

/// Where somebody the server allows writes an article for everyone. It goes to
/// another person for a check; nobody publishes their own. Returns true once
/// it is sent.
class WriteArticleScreen extends StatefulWidget {
  const WriteArticleScreen({super.key, required this.api, this.old});

  final GenealogyApiService api;

  /// An article that was sent back with a note; null for a new one.
  final MyArticle? old;

  @override
  State<WriteArticleScreen> createState() => _WriteArticleScreenState();
}

class _WriteArticleScreenState extends State<WriteArticleScreen> {
  final _titleNepali = TextEditingController();
  final _contentNepali = TextEditingController();
  final _titleEnglish = TextEditingController();
  final _contentEnglish = TextEditingController();
  final _source = TextEditingController();
  final _photoAbout = TextEditingController();
  final _photoBy = TextEditingController();
  late final List<TextEditingController> _all = [
    _titleNepali, _contentNepali, _titleEnglish, _contentEnglish, //
    _source, _photoAbout, _photoBy,
  ];

  late final String? _owner = widget.api.chatAccountId;
  String? _category;
  String _slug = 'story-${communityUploadId()}';
  CommunityPickedPhoto? _photo;
  String _uploadId = communityUploadId();
  String? _uploadedId;
  late String? _sentPicture = widget.old?.pictureId;
  bool _photoLost = false;
  bool _ready = false, _sending = false, _changed = false;

  /// Sent or thrown away: nothing is kept any more.
  bool _sent = false;
  String? _error, _photoError;
  Timer? _saving;

  String? get _articleId => widget.old?.id;
  bool get _hasPhoto => _photo != null || _sentPicture != null;

  ArticleDraft get _words => ArticleDraft(
        titleNepali: _titleNepali.text,
        contentNepali: _contentNepali.text,
        titleEnglish: _titleEnglish.text,
        contentEnglish: _contentEnglish.text,
        category: _category,
        source: _source.text,
        photoAbout: _photoAbout.text,
        photoBy: _photoBy.text,
        hadPhoto: _photo != null || _photoLost,
        slug: _slug,
      );

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final kept = await widget.api.articleDrafts.get(_articleId);
    if (!mounted) return;
    setState(() {
      _fill(kept ?? widget.old?.words ?? const ArticleDraft());
      _slug = kept?.slug ?? _slug;
      _photoLost = kept?.hadPhoto ?? false;
      _changed = kept != null;
      _ready = true;
    });
  }

  void _fill(ArticleDraft words) {
    _titleNepali.text = words.titleNepali;
    _contentNepali.text = words.contentNepali;
    _titleEnglish.text = words.titleEnglish;
    _contentEnglish.text = words.contentEnglish;
    _source.text = words.source;
    _photoAbout.text = words.photoAbout;
    _photoBy.text = words.photoBy;
    _category = words.category;
  }

  @override
  void dispose() {
    final waiting = _saving?.isActive ?? false;
    _saving?.cancel();
    // The last words typed, unless another account is here by now.
    if (waiting && !_sent && widget.api.chatAccountId == _owner) _keep();
    for (final field in _all) {
      field.dispose();
    }
    super.dispose();
  }

  void _keep() {
    final words = _words;
    unawaited(widget.api.articleDrafts
        .put(_articleId, words.isEmpty ? null : words));
  }

  void _edited() {
    setState(() => _changed = true);
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 400), _keep);
  }

  Future<void> _pickPhoto() async {
    final refused = context.launchText(
        ne: 'यो फोटो पठाउन मिलेन। ५ MB सम्मको अर्को फोटो छान्नुहोस्।',
        en: 'That photo cannot be sent. Choose one up to 5 MB.');
    try {
      final photo = await CommunityPickedPhoto.pick();
      if (!mounted || photo == null) return;
      // Words about the earlier photo do not describe this one.
      if (_hasPhoto) {
        _photoAbout.clear();
        _photoBy.clear();
      }
      _photo = photo;
      _sentPicture = _uploadedId = _photoError = null;
      _uploadId = communityUploadId();
      _photoLost = false;
      _edited();
    } catch (_) {
      if (mounted) setState(() => _photoError = refused);
    }
  }

  void _removePhoto() {
    _photo = null;
    _sentPicture = _uploadedId = null;
    _photoLost = false;
    _photoAbout.clear();
    _photoBy.clear();
    _edited();
  }

  String? _missing() {
    final copy = context.launchText;
    bool empty(TextEditingController field) => field.text.trim().isEmpty;
    if (empty(_titleNepali)) {
      return copy(ne: 'शीर्षक नेपालीमा लेख्नुहोस्।', en: 'Write the title in Nepali.');
    }
    if (empty(_contentNepali)) {
      return copy(ne: 'लेख नेपालीमा लेख्नुहोस्।', en: 'Write the article in Nepali.');
    }
    if (_category == null) {
      return copy(ne: 'यो कस्तो लेख हो, छान्नुहोस्।', en: 'Choose what kind of article it is.');
    }
    if (empty(_source)) {
      return copy(ne: 'यो कुरा कहाँबाट थाहा भयो, लेख्नुहोस्।', en: 'Write where you know this from.');
    }
    if (_hasPhoto && empty(_photoAbout)) {
      return copy(ne: 'फोटोमा के छ, लेख्नुहोस्।', en: 'Write what the photo shows.');
    }
    if (_hasPhoto && empty(_photoBy)) {
      return copy(ne: 'फोटो कसले खिच्नुभयो, लेख्नुहोस्।', en: 'Write who took the photo.');
    }
    return null;
  }

  Future<void> _send() async {
    final missing = _missing();
    if (missing != null) {
      setState(() => _error = missing);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final photo = _photo;
      if (photo != null) {
        _uploadedId ??= await uploadArticlePhoto(widget.api,
            uploadId: _uploadId,
            mimeType: photo.mimeType,
            dataBase64: photo.dataBase64);
      }
      await sendArticle(widget.api, _words,
          old: widget.old, pictureId: _uploadedId ?? _sentPicture);
      _sent = true;
      _saving?.cancel();
      await widget.api.articleDrafts.put(_articleId, null);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = friendlyError(error, nepali: context.usesNepali);
      });
    }
  }

  Future<void> _throwAway() async {
    final copy = context.launchText;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy(ne: 'लेखेको कुरा हटाउने?', en: 'Throw this away?')),
        content: Text(copy(
            ne: 'तपाईंले लेखेको कुरा पठाइएको छैन।',
            en: 'What you wrote has not been sent.')),
        actions: [
          TextButton(
              key: const Key('article-throw-away-yes'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(copy(ne: 'हटाउनुहोस्', en: 'Throw away'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(copy(ne: 'लेख्दै गर्नुहोस्', en: 'Keep writing'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    _sent = true; // Nothing of it is saved again on the way out.
    _saving?.cancel();
    await widget.api.articleDrafts.put(_articleId, null);
    if (mounted) Navigator.pop(context, false);
  }

  Widget _field(String key, TextEditingController field, String label,
          {int max = 255, int lines = 1, String? help}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextField(
          key: Key(key),
          controller: field,
          enabled: !_sending,
          minLines: lines,
          maxLines: null,
          maxLength: max,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => _edited(),
          // The number is noise until the limit is near.
          buildCounter: (context,
                  {required currentLength, required isFocused, maxLength}) =>
              currentLength > max * .9
                  ? Text('$currentLength/$maxLength')
                  : null,
          decoration: InputDecoration(
              labelText: label,
              helperText: help,
              helperMaxLines: 4,
              alignLabelWithHint: true),
        ),
      );

  List<Widget> _photoPart(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final photo = _photo;
    return [
      Text(copy(ne: 'फोटो', en: 'Photo'), style: theme.titleMedium),
      const SizedBox(height: 8),
      if (photo != null)
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: Image.memory(
              photo.bytes,
              key: const Key('article-photo'),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (context, _, __) => ColoredBox(
                  color: context.colors.stone,
                  child: const SizedBox(
                      height: 160, child: AppIcon(AppGlyph.photo, size: 40))),
            ),
          ),
        )
      else if (_sentPicture != null)
        Text(
            copy(
                ne: 'तपाईंले पहिले पठाएको फोटो यसै लेखमा छ।',
                en: 'The photo you sent before is still with this article.'),
            style: theme.bodyLarge)
      else if (_photoLost)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
              copy(
                  ne: 'लेखेको कुरा राखिएको छ। फोटो भने फेरि छान्नुहोस्।',
                  en: 'Your words were kept. Please choose the photo again.'),
              key: const Key('article-photo-again'),
              style: theme.bodyLarge),
        ),
      if (_hasPhoto) ...[
        Wrap(spacing: 16, children: [
          TextButton(
              onPressed: _sending ? null : _pickPhoto,
              child: Text(copy(ne: 'अर्को फोटो', en: 'Another photo'))),
          TextButton(
              onPressed: _sending ? null : _removePhoto,
              child: Text(copy(ne: 'फोटो हटाउनुहोस्', en: 'Remove photo'))),
        ]),
        const SizedBox(height: 8),
        _field('article-photo-about', _photoAbout,
            copy(ne: 'फोटोमा के छ?', en: 'What does the photo show?'),
            max: 300),
        _field('article-photo-by', _photoBy,
            copy(ne: 'फोटो कसले खिच्नुभयो?', en: 'Who took the photo?'),
            max: 300,
            help: copy(
                ne: 'आफ्नो वा अनुमति पाएको फोटो मात्र राख्नुहोस्।',
                en: 'Use only your own photo, or one you may share.')),
      ] else
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: OutlinedButton.icon(
            key: const Key('article-add-photo'),
            onPressed: _sending ? null : _pickPhoto,
            icon: const AppIcon(AppGlyph.photo, size: 20),
            label: Text(copy(ne: 'फोटो राख्नुहोस्', en: 'Add a photo')),
          ),
        ),
      if (_photoError != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text(_photoError!,
              style: theme.bodyMedium?.copyWith(color: context.colors.accent)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context).textTheme;
    final note = widget.old?.note;
    return PopScope(
      canPop: !_sending || _sent,
      onPopInvokedWithResult: (popped, _) {
        if (!popped || _sent || !(_saving?.isActive ?? false)) return;
        _saving?.cancel();
        _keep();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => Navigator.maybePop(context),
            icon: const AppIcon(AppGlyph.back, size: 24),
          ),
          title: Text(copy(ne: 'लेख लेख्नुहोस्', en: 'Write an article')),
        ),
        body: !_ready
            ? const SizedBox.shrink()
            // Not a lazy list: a field scrolled away must keep its place.
            : SingleChildScrollView(
                padding:
                    pageInsets(context, const EdgeInsets.fromLTRB(20, 12, 20, 28)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (note != null) ...[
                      Text(
                          copy(
                              ne: 'जाँच्नेले भन्नुभयो: $note',
                              en: 'The checker says: $note'),
                          key: const Key('article-note'),
                          style: theme.bodyLarge),
                      const SizedBox(height: 20),
                    ],
                    _field('article-title', _titleNepali,
                        copy(ne: 'शीर्षक', en: 'Title in Nepali')),
                    _field('article-text', _contentNepali,
                        copy(ne: 'लेख', en: 'Article in Nepali'),
                        max: 50000, lines: 7),
                    DropdownButtonFormField<String>(
                      key: const Key('article-category'),
                      isExpanded: true,
                      itemHeight: null,
                      initialValue: _category,
                      decoration: InputDecoration(
                          labelText: copy(ne: 'कस्तो लेख?', en: 'What kind?')),
                      items: [
                        for (final (code, nepali, english) in articleCategories)
                          DropdownMenuItem(
                              value: code,
                              child: Text(copy(ne: nepali, en: english))),
                      ],
                      onChanged: _sending
                          ? null
                          : (value) {
                              _category = value;
                              _edited();
                            },
                    ),
                    const SizedBox(height: 16),
                    _field('article-source', _source,
                        copy(ne: 'कहाँबाट थाहा भयो?', en: 'Where do you know this from?'),
                        max: 4000,
                        help: copy(
                            ne: 'किताब, वेबसाइट वा सुनाउने व्यक्तिको नाम। पाठकले पनि देख्छन्।',
                            en: 'A book, a website or who told you. Readers see it too.')),
                    ..._photoPart(context),
                    Theme(
                      data: Theme.of(context)
                          .copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        key: const Key('article-english'),
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(top: 8),
                        maintainState: true,
                        initiallyExpanded: _titleEnglish.text.isNotEmpty ||
                            _contentEnglish.text.isNotEmpty,
                        title: Text(copy(
                            ne: 'अंग्रेजीमा पनि (चाहे मात्र)',
                            en: 'In English too (if you like)')),
                        children: [
                          _field('article-title-english', _titleEnglish,
                              copy(ne: 'अंग्रेजी शीर्षक', en: 'Title in English')),
                          _field('article-text-english', _contentEnglish,
                              copy(ne: 'अंग्रेजी लेख', en: 'Article in English'),
                              max: 50000, lines: 5),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                        copy(
                            ne: 'पहिले अर्को एक जनाले जाँच्नुहुन्छ। त्यसपछि तपाईंको परिवारका सबै जनाले पढ्न सक्छन्।',
                            en: 'Another person checks it first. Then everyone in your family can read it.'),
                        style: theme.bodyMedium
                            ?.copyWith(color: context.colors.muted)),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: true,
                        child: Text(_error!,
                            key: const Key('article-error'),
                            style: theme.bodyLarge
                                ?.copyWith(color: context.colors.accent)),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      key: const Key('article-send'),
                      onPressed: _sending ? null : _send,
                      child: Text(_sending
                          ? copy(ne: 'पठाउँदै…', en: 'Sending…')
                          : copy(
                              ne: 'जाँचका लागि पठाउनुहोस्',
                              en: 'Send for a check')),
                    ),
                    if (_changed) ...[
                      const SizedBox(height: 8),
                      Text(
                          copy(
                              ne: 'लेखेको कुरा यसै फोनमा रहन्छ। पछि आएर पूरा गर्न सक्नुहुन्छ।',
                              en: 'Your words stay on this phone. You can come back and finish later.'),
                          textAlign: TextAlign.center,
                          style: theme.bodySmall),
                      TextButton(
                          key: const Key('article-throw-away'),
                          onPressed: _sending ? null : _throwAway,
                          child: Text(copy(
                              ne: 'लेखेको कुरा हटाउनुहोस्',
                              en: 'Throw this away'))),
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}
