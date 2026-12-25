import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../localization/member_name.dart';
import '../services/friendly_error.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/quiet_loading.dart';

/// Shared confirmation dialog before blocking another member in community or chat.
/// [name] is what the viewer sees of them; without one they stay "this person".
Future<bool> confirmBlockMember(BuildContext context, {String? name}) async {
  final copy = context.launchText;
  final who = name?.trim() ?? '';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(who.isEmpty
          ? copy(ne: 'यो व्यक्तिलाई रोक्ने?', en: 'Block this person?')
          : copy(ne: '$who लाई रोक्ने?', en: 'Block $who?')),
      content: Text(
        copy(
          ne: 'रोकेपछि तपाईंहरू एकअर्कालाई सन्देश पठाउन र एकअर्काको पोस्ट र टिप्पणी देख्न सक्नुहुने छैन। पछि सेटिङको "रोकिएका व्यक्ति" बाट फेरि खोल्न सक्नुहुन्छ।',
          en: 'You can no longer write to each other, or see each other’s posts and comments. You can undo this later in Settings under Blocked people.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(copy(ne: 'रद्द', en: 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(copy(ne: 'रोक्नुहोस्', en: 'Block')),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Lists people the current member has blocked and lets them undo a block.
class BlockedPeopleScreen extends StatefulWidget {
  const BlockedPeopleScreen({super.key, required this.api});

  final GenealogyApiService api;

  @override
  State<BlockedPeopleScreen> createState() => _BlockedPeopleScreenState();
}

class _BlockedPeopleScreenState extends State<BlockedPeopleScreen> {
  List<Map<dynamic, dynamic>> _items = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await widget.api.requestJson(
        '/chat/blocks',
        boundAccountId: widget.api.chatAccountId,
      );
      if (!mounted) return;
      final raw = response is Map ? response['items'] : null;
      setState(() {
        _items = raw is List ? raw.whereType<Map>().toList() : [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e, nepali: context.usesNepali);
        _loading = false;
      });
    }
  }

  Future<void> _unblock(Map<dynamic, dynamic> row) async {
    if (_busy) return;
    final userId = row['userId'];
    if (userId is! String || userId.isEmpty) return;
    final copy = context.launchText;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(copy(ne: 'रोक हटाउने?', en: 'Unblock this person?')),
        content: Text(
          copy(
            ne: 'फेरि सन्देश पठाउन र पोस्ट र टिप्पणी देख्न सक्नुहुनेछ।',
            en: 'You can write to each other and see each other’s posts and comments again.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(copy(ne: 'रद्द', en: 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(copy(ne: 'फेरि खोल्नुहोस्', en: 'Unblock')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.requestJson(
        '/chat/blocks/${Uri.encodeComponent(userId)}',
        method: 'DELETE',
        boundAccountId: widget.api.chatAccountId,
      );
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e, nepali: context.usesNepali));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final usesNepali = context.usesNepali;
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(copy(ne: 'रोकिएका व्यक्ति', en: 'Blocked people')),
      ),
      body: _loading
          ? const LoadingRows.page()
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                if (_error != null) ...[
                  Text(
                    _error!,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(color: context.colors.accent),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _load,
                      child: Text(
                        copy(ne: 'फेरि प्रयास गर्नुहोस्', en: 'Try again'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_items.isEmpty && _error == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      copy(
                        ne: 'तपाईंले कसैलाई रोक्नुभएको छैन।',
                        en: 'You have not blocked anyone.',
                      ),
                      style: Theme.of(context)
                          .textTheme
                          .bodyLarge
                          ?.copyWith(color: context.colors.muted),
                    ),
                  ),
                for (final row in _items) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 260),
                          child: Text(
                            memberName(row, 'name', nepali: usesNepali) ??
                                copy(ne: 'सदस्य', en: 'Member'),
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ),
                        TextButton(
                          key: ValueKey('unblock-${row['userId']}'),
                          onPressed: _busy ? null : () => _unblock(row),
                          child: Text(
                            copy(ne: 'फेरि खोल्नुहोस्', en: 'Unblock'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: context.colors.outline),
                ],
              ],
            ),
    );
  }
}
