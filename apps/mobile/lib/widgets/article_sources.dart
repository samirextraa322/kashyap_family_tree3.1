import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/launch_copy.dart';
import '../screens/access_invite_screen.dart' show inviteShareChannel;
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';
import 'look/app_icon.dart';

/// One line of an article's sources: "Name: https://…", or words alone.
typedef ArticleSource = ({String name, Uri? link});

/// Every line the writer gave is kept, in order.
List<ArticleSource> parseArticleSources(String provenance) => [
      for (final line in provenance.split('\n').map((l) => l.trim()))
        if (line.isNotEmpty) _source(line),
    ];

ArticleSource _source(String line) {
  final found = RegExp(r'https?://\S+').firstMatch(line);
  final link = found == null ? null : Uri.tryParse(found[0]!);
  if (found == null || link == null || link.host.isEmpty) {
    return (name: line, link: null);
  }
  final name = [
    line.substring(0, found.start).replaceFirst(RegExp(r'[\s:–—-]+$'), ''),
    line.substring(found.end).trim(),
  ].where((part) => part.isNotEmpty).join(' ');
  return (name: name.isEmpty ? link.host : name, link: link);
}

/// The sources folded behind one line, "Sources (12)".
class ArticleSources extends StatefulWidget {
  const ArticleSources({super.key, required this.provenance});

  final String provenance;

  @override
  State<ArticleSources> createState() => _ArticleSourcesState();
}

class _ArticleSourcesState extends State<ArticleSources> {
  bool _open = false;

  /// The address that could not be opened and was copied instead.
  Uri? _copied;

  Future<void> _visit(Uri link) async {
    try {
      await inviteShareChannel
          .invokeMethod<bool>('openWeb', {'url': link.toString()});
      if (mounted) setState(() => _copied = null);
    } catch (_) {
      // No browser to hand it to: the address itself is not lost.
      await Clipboard.setData(ClipboardData(text: link.toString()));
      if (mounted) setState(() => _copied = link);
    }
  }

  /// The two labels the prepared articles give their photo's lines.
  String _label(BuildContext context, String name) => switch (name) {
        'Picture' => context.launchText(ne: 'फोटो', en: 'Picture'),
        'Picture licence' =>
          context.launchText(ne: 'फोटोको अनुमतिपत्र', en: 'Picture licence'),
        _ => name,
      };

  @override
  Widget build(BuildContext context) {
    final sources = parseArticleSources(widget.provenance);
    if (sources.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context).textTheme;
    final count =
        localDigits('${sources.length}', nepali: context.usesNepali);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        expanded: _open,
        child: TextButton(
          key: const ValueKey('article-sources'),
          style: TextButton.styleFrom(foregroundColor: context.colors.accent, 
              padding: EdgeInsets.zero,
              minimumSize: const Size(48, 48),
              alignment: AlignmentDirectional.centerStart),
          onPressed: () => setState(() => _open = !_open),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
                child: Text(context.launchText(
                    ne: 'स्रोत ($count)', en: 'Sources ($count)'))),
            AppIcon(_open ? AppGlyph.collapse : AppGlyph.expand),
          ]),
        ),
      ),
      if (_open)
        for (final source in sources)
          if (source.link case final link?) ...[
            InkWell(
              onTap: () => _visit(link),
              child: Semantics(
                link: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(_label(context, source.name),
                        style: theme.bodyMedium?.copyWith(
                            color: context.colors.accent,
                            decoration: TextDecoration.underline)),
                  ),
                ),
              ),
            ),
            if (_copied == link)
              Semantics(
                liveRegion: true,
                child: Text(
                    context.launchText(
                        ne: 'खोल्न सकिएन। ठेगाना कपी गरियो।',
                        en: 'Could not open it. The address is copied.'),
                    style: theme.bodySmall),
              ),
          ] else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_label(context, source.name), style: theme.bodyMedium),
            ),
    ]);
  }
}
