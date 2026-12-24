import 'dart:async';
import 'package:flutter/material.dart';
import '../localization/launch_copy.dart';
import '../localization/member_name.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/chat_parts.dart';
import '../widgets/look/app_icon.dart';

/// Server-backed search inside a single conversation.
/// Never logs search words or message text.
class ChatSearchScreen extends StatefulWidget {
  const ChatSearchScreen({
    super.key,
    required this.api,
    required this.conversationId,
    required this.conversationTitle,
    required this.userId,
  });

  final GenealogyApiService api;
  final String conversationId;
  final String conversationTitle;
  final String userId;

  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _results = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loading = false;
  String _lastTerm = '';
  String? _error;
  int _requestToken = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.characters.length < 2) {
      setState(() {
        _results = [];
        _hasMore = false;
        _lastTerm = '';
        _error = null;
        _loading = false;
        _requestToken++;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 280), () {
      unawaited(_search(trimmed, page: 1, append: false));
    });
  }

  Future<void> _search(String term, {required int page, required bool append}) async {
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
      if (!append) _lastTerm = term;
    });
    try {
      final path =
          '/chat/conversations/${widget.conversationId}/messages/search'
          '?q=${Uri.encodeQueryComponent(term)}&page=$page';
      final response = await widget.api.requestJson(
        path,
        boundAccountId: widget.userId,
      );
      if (!mounted || token != _requestToken) return;
      final map = response is Map ? response : const {};
      final rawItems = map['items'] is List ? map['items'] as List : const [];
      final items = rawItems
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _results = append ? [..._results, ...items] : items;
        _page = page;
        _hasMore = map['hasMore'] == true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e, nepali: context.usesNepali);
      });
    }
  }

  Widget _highlightedText(BuildContext context, String text, String term) {
    final baseStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.colors.text,
        );
    final lowerText = text.toLowerCase();
    final lowerTerm = term.toLowerCase();
    final idx = lowerTerm.isEmpty ? -1 : lowerText.indexOf(lowerTerm);
    if (idx < 0) {
      return Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }
    final end = (idx + term.length).clamp(0, text.length);
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (idx > 0) TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, end),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              backgroundColor: context.colors.softPeach,
              color: context.colors.text,
            ),
          ),
          if (end < text.length) TextSpan(text: text.substring(end)),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final trimmed = _query.text.trim();
    final tooShort = trimmed.isNotEmpty && trimmed.characters.length < 2;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: MediaQuery.textScalerOf(context)
            .scale(kToolbarHeight)
            .clamp(kToolbarHeight, 92),
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          icon: const AppIcon(AppGlyph.back, size: 24),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              copy(ne: 'सन्देश खोज्नुहोस्', en: 'Search messages'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (widget.conversationTitle.isNotEmpty)
              Text(
                widget.conversationTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              key: const Key('chat-search-input'),
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: (value) {
                final t = value.trim();
                if (t.characters.length >= 2) {
                  _debounce?.cancel();
                  unawaited(_search(t, page: 1, append: false));
                }
              },
              decoration: InputDecoration(
                filled: true,
                fillColor: context.colors.stone,
                hintText: copy(ne: 'सन्देश खोज्नुहोस्', en: 'Search messages'),
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(12),
                  child: AppIcon(
                    AppGlyph.search,
                    size: 20,
                    color: context.colors.muted,
                  ),
                ),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: copy(ne: 'खाली गर्नुहोस्', en: 'Clear'),
                        onPressed: () {
                          _query.clear();
                          _onChanged('');
                        },
                        icon: Icon(Icons.close, color: context.colors.muted),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(25),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(25),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(25),
                  borderSide: BorderSide(
                    color: context.colors.accent,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading && _results.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      )
                    : tooShort
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              copy(
                                ne: 'कम्तीमा २ अक्षर लेख्नुहोस्।',
                                en: 'Type at least 2 characters.',
                              ),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: context.colors.muted,
                                  ),
                            ),
                          )
                        : _lastTerm.isEmpty
                            ? _SearchHint(
                                icon: Icons.search,
                                message: copy(
                                  ne: 'यो कुराकानीभित्रका पुराना सन्देश खोज्नुहोस्।',
                                  en: 'Find older messages inside this chat.',
                                ),
                              )
                            : _results.isEmpty
                                ? _SearchHint(
                                    icon: Icons.chat_bubble_outline,
                                    message: copy(
                                      ne: 'मिल्दो सन्देश भेटिएन।',
                                      en: 'No matching messages.',
                                    ),
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                                    itemCount:
                                        _results.length + (_hasMore ? 1 : 0),
                                    separatorBuilder: (_, __) => Divider(
                                      height: 1,
                                      color: context.colors.outline,
                                    ),
                                    itemBuilder: (context, index) {
                                      if (index == _results.length) {
                                        return Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 12),
                                          child: Center(
                                            child: TextButton(
                                              onPressed: _loading
                                                  ? null
                                                  : () => _search(
                                                        _lastTerm,
                                                        page: _page + 1,
                                                        append: true,
                                                      ),
                                              child: Text(copy(
                                                ne: 'थप हेर्नुहोस्',
                                                en: 'Load more',
                                              )),
                                            ),
                                          ),
                                        );
                                      }
                                      final item = _results[index];
                                      final own = item['senderUserId'] ==
                                          widget.userId;
                                      final who = own
                                          ? copy(ne: 'तपाईं', en: 'You')
                                          : memberName(item, 'senderName',
                                                  nepali: context.usesNepali) ??
                                              copy(ne: 'सदस्य', en: 'Member');
                                      final wall = chatWallTime(item);
                                      final when = wall == null
                                          ? ''
                                          : friendlyDate(wall,
                                              nepali: context.usesNepali);
                                      final kind =
                                          item['kind']?.toString() ?? 'TEXT';
                                      final text = kind == 'TEXT'
                                          ? (item['content']?.toString() ?? '')
                                          : chatQuotePreview(
                                              context,
                                              kind: kind,
                                              content:
                                                  item['content']?.toString(),
                                            );
                                      return InkWell(
                                        key: ValueKey(
                                            'chat-search-result-${item['id']}'),
                                        onTap: () => Navigator.pop(context, {
                                          'id': item['id'],
                                          'sequence': item['sequence'],
                                        }),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 12, horizontal: 4),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      who,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .titleSmall
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w700,
                                                          ),
                                                    ),
                                                  ),
                                                  if (when.isNotEmpty) ...[
                                                    const SizedBox(width: 8),
                                                    Text(
                                                      when,
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .bodySmall,
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              _highlightedText(
                                                  context, text, _lastTerm),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
          ),
        ],
      ),
    );
  }
}

/// A few words at the top of the page, with no box around them.
class _SearchHint extends StatelessWidget {
  final IconData icon;
  final String message;
  const _SearchHint({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          Icon(icon, size: 32, color: context.colors.muted),
          const SizedBox(height: 12),
          Text(message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall),
        ]),
      );
}
