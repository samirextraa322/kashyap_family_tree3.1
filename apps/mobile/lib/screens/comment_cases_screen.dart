import 'package:flutter/material.dart';
import 'community/community_format.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';

class CommentCasesScreen extends StatefulWidget {
 final GenealogyApiService api; final String postId;
 const CommentCasesScreen({super.key,required this.api,required this.postId});
 @override
 State<CommentCasesScreen> createState()=>_CommentCasesScreenState();
}
class _CommentCasesScreenState extends State<CommentCasesScreen>{
 Map? _page; String? _error; bool _busy=false;
 @override
 void initState(){super.initState();_load();}
 Future<void> _load([String? before]) async {
  setState(()=>_busy=true);
  try {final page=await widget.api.requestJson('/community/posts/${widget.postId}/comment-reports${before==null?'':'?before=${Uri.encodeComponent(before)}'}');if(mounted){setState((){_page=page as Map;_error=null;});}}
  catch(e){if(mounted){setState((){_page=null;_error=friendlyError(e, nepali: context.usesNepali);});}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 Future<void> _review(Map c,String decision) async {
  final result=await Navigator.push<Map>(context,MaterialPageRoute(builder:(_)=>const CommentReportEditor(review:true)));
  if(!mounted||result==null){return;}
  setState(()=>_busy=true);
  try{await widget.api.requestJson('/community/posts/${widget.postId}/comment-reports/${c['sequence']}/review',method:'POST',data:{'decision':decision,'notes':result['reason']});if(mounted){await _load();}}
  catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 Future<void> _restore(Map c) async {
  final result=await Navigator.push<Map>(context,MaterialPageRoute(builder:(_)=>const CommentReportEditor(restoration:true)));
  if(!mounted||result==null){return;}
  setState(()=>_busy=true);
  try{await widget.api.requestJson('/community/posts/${widget.postId}/comments/${c['commentId']}/restore',method:'POST',data:{'version':c['moderationVersion'],'reason':result['reason']});if(mounted){await _load();}}
  catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 @override
 Widget build(BuildContext context){
  final copy = context.launchText;
  final items = (_page?['items'] as List?) ?? const [];
  return Scaffold(
    appBar: AppBar(
      leading: Navigator.maybeOf(context)?.canPop() == true
          ? IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybeOf(context)?.pop(),
              icon: const AppIcon(AppGlyph.back, size: 24),
            )
          : null,
      title: Text(copy(ne: 'रिपोर्ट गरिएका टिप्पणी', en: 'Reported comments')),
      actions: [
        IconButton(
          tooltip: copy(ne: 'फेरि लोड गर्नुहोस्', en: 'Refresh'),
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : () => _load(),
        ),
      ],
    ),
    body: ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
      if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: BusyLine()),
      if (_error != null)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: context.colors.softPeach,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            _error!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.colors.accent),
          ),
        ),
      if (!_busy && _error == null && _page != null && items.isEmpty)
        HeritageEmpty(
          icon: Icons.chat_bubble_outline,
          message: copy(
            ne: 'अहिले कुनै रिपोर्ट गरिएको टिप्पणी छैन।',
            en: 'There are no reported comments right now.',
          ),
        ),
      for (final c in items)
        SoftCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c['content'] != null)
                  Text('${c['content']}', style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 6),
                Text(
                  '${communityReportText(c['category'], nepali: context.usesNepali)} · ${c['reason'] ?? ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    communityStatusText(c['status'], nepali: context.usesNepali),
                    if (c['reviewNotes'] != null) '${c['reviewNotes']}',
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (c['removed'] == true) ...[
                  const SizedBox(height: 6),
                  Text(copy(ne: 'यो टिप्पणी हटाइएको छ', en: 'This comment has been removed')),
                ],
                if (c['canRestore'] == true || (c['status'] == 'OPEN' && c['removed'] != true)) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (c['canRestore'] == true)
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              backgroundColor: context.colors.raised),
                          onPressed: _busy ? null : () => _restore(c as Map),
                          child: Text(copy(ne: 'फेरि राख्नुहोस्', en: 'Restore comment')),
                        ),
                      if (c['status'] == 'OPEN' && c['removed'] != true) ...[
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              backgroundColor: context.colors.raised),
                          onPressed: _busy ? null : () => _review(c as Map, 'KEEP'),
                          child: Text(copy(ne: 'टिप्पणी राख्नुहोस्', en: 'Keep comment')),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => _review(c as Map, 'REMOVE'),
                          child: Text(copy(ne: 'हटाउनुहोस्', en: 'Remove comment')),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      if (_page?['nextBefore'] != null) ...[
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _busy ? null : () => _load(_page!['nextBefore'] as String),
          child: Text(copy(ne: 'पुराना हेर्नुहोस्', en: 'Show older')),
        ),
      ],
    ]),
  );
 }
}
class CommentReportEditor extends StatefulWidget {
 final bool review; final bool restoration;
 const CommentReportEditor({super.key,this.review=false,this.restoration=false});
 @override
 State<CommentReportEditor> createState()=>_CommentReportEditorState();
}
class _CommentReportEditorState extends State<CommentReportEditor>{
 final _reason=TextEditingController();String _category='OTHER';
 @override
 void dispose(){_reason.dispose();super.dispose();}
 @override
 Widget build(BuildContext context){
  final copy = context.launchText;
  return Scaffold(
    appBar: AppBar(
      leading: Navigator.maybeOf(context)?.canPop() == true
          ? IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybeOf(context)?.pop(),
              icon: const AppIcon(AppGlyph.back, size: 24),
            )
          : null,
      title: Text(widget.restoration
          ? copy(ne: 'टिप्पणी फेरि राख्नुहोस्', en: 'Restore comment')
          : widget.review
              ? copy(ne: 'रिपोर्ट समीक्षा', en: 'Review report')
              : copy(ne: 'टिप्पणी रिपोर्ट गर्नुहोस्', en: 'Report comment')),
    ),
    body: ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
      if (!widget.review && !widget.restoration) ...[
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _category,
          decoration: InputDecoration(labelText: copy(ne: 'किन रिपोर्ट गर्दै हुनुहुन्छ?', en: 'Reason type')),
          items: ['ABUSE', 'PRIVACY', 'SPAM', 'OTHER']
              .map((c) => DropdownMenuItem(value: c, child: Text(communityReportText(c, nepali: context.usesNepali))))
              .toList(),
          onChanged: (v) => setState(() => _category = v!),
        ),
        const SizedBox(height: 14),
      ],
      TextField(
        controller: _reason,
        maxLength: 1000,
        maxLines: 3,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: widget.restoration
              ? copy(ne: 'फेरि राख्नुको कारण', en: 'Why restore this comment?')
              : widget.review
                  ? copy(ne: 'समीक्षा टिप्पणी', en: 'Review notes')
                  : copy(ne: 'छोटो कारण लेख्नुहोस्', en: 'Short reason'),
        ),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _reason.text.trim().length < 5
            ? null
            : () => Navigator.pop(context, {
                  'reason': _reason.text.trim(),
                  if (!widget.review && !widget.restoration) 'category': _category,
                }),
        child: Text(widget.restoration
            ? copy(ne: 'फेरि राख्नुहोस्', en: 'Restore comment')
            : widget.review
                ? copy(ne: 'समीक्षा पठाउनुहोस्', en: 'Send review')
                : copy(ne: 'रिपोर्ट पठाउनुहोस्', en: 'Send report')),
      ),
    ]),
  );
 }
}
