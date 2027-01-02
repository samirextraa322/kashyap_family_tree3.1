import 'package:flutter/material.dart';
import 'community/community_format.dart';
import '../services/friendly_error.dart';
import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/content_report_dialog.dart'
    show minReasonLetters, reasonTooShort;
import '../widgets/heritage.dart';
import '../widgets/look/look_parts.dart';
import '../widgets/look/quiet_loading.dart';
import '../widgets/look/app_icon.dart';

class CommentCasesScreen extends StatefulWidget {
 final GenealogyApiService api; final String postId;
 const CommentCasesScreen({super.key,required this.api,required this.postId});
 @override
 State<CommentCasesScreen> createState()=>_CommentCasesScreenState();
}
class _CommentCasesScreenState extends State<CommentCasesScreen>{
 Map? _page; String? _error; bool _busy=false;
 /// The report whose buttons the error belongs above; null shows it at the top.
 Object? _failed;
 @override
 void initState(){super.initState();_load();}
 Future<void> _load([String? before]) async {
  setState((){_busy=true;_failed=null;});
  try {final page=await widget.api.requestJson('/community/posts/${widget.postId}/comment-reports${before==null?'':'?before=${Uri.encodeComponent(before)}'}');if(mounted){setState((){_page=page as Map;_error=null;});}}
  catch(e){if(mounted){setState((){_failed=null;_page=null;_error=friendlyError(e, nepali: context.usesNepali);});}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 Future<void> _review(Map c,String decision) async {
  final result=await Navigator.push<Map>(context,MaterialPageRoute(builder:(_)=>CommentReviewEditor(removes:decision=='REMOVE')));
  if(!mounted||result==null){return;}
  setState(()=>_busy=true);
  try{await widget.api.requestJson('/community/posts/${widget.postId}/comment-reports/${c['sequence']}/review',method:'POST',data:{'decision':decision,'notes':result['reason']});if(mounted){await _load();}}
  catch(e){if(mounted){setState((){_failed=c['sequence'];_error=friendlyError(e, nepali: context.usesNepali);});}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 Future<void> _restore(Map c) async {
  final result=await Navigator.push<Map>(context,MaterialPageRoute(builder:(_)=>const CommentReviewEditor(restoration:true)));
  if(!mounted||result==null){return;}
  setState(()=>_busy=true);
  try{await widget.api.requestJson('/community/posts/${widget.postId}/comments/${c['commentId']}/restore',method:'POST',data:{'version':c['moderationVersion'],'reason':result['reason']});if(mounted){await _load();}}
  catch(e){if(mounted){setState((){_failed=c['sequence'];_error=friendlyError(e, nepali: context.usesNepali);});}}
  finally{if(mounted){setState(()=>_busy=false);}}
 }
 @override
 Widget build(BuildContext context){
  final copy = context.launchText;
  final items = (_page?['items'] as List?) ?? const [];
  Widget errorBox() => Container(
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
        );
  return Scaffold(
    appBar: AppBar(
      // Smaller rather than cut off at large text.
      title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(copy(ne: 'रिपोर्ट गरिएका टिप्पणी', en: 'Reported comments'))),
      actions: [
        IconButton(
          tooltip: copy(ne: 'फेरि लोड गर्नुहोस्', en: 'Refresh'),
          icon: const AppIcon(AppGlyph.refresh),
          onPressed: _busy ? null : () => _load(),
        ),
      ],
    ),
    body: ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
      if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: BusyLine()),
      if (_error != null && _failed == null) errorBox(),
      if (!_busy && _error == null && _page != null && items.isEmpty)
        HeritageEmpty(
          icon: AppGlyph.chat,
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
                  if (_error != null && _failed == c['sequence']) errorBox(),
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
                        TextButton(style: context.refusal, 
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
class CommentReviewEditor extends StatefulWidget {
 final bool restoration;
 /// For a report review: whether the comment is taken away.
 final bool? removes;
 const CommentReviewEditor({super.key,this.restoration=false,this.removes});
 @override
 State<CommentReviewEditor> createState()=>_CommentReviewEditorState();
}
class _CommentReviewEditorState extends State<CommentReviewEditor>{
 final _reason=TextEditingController();
 @override
 void dispose(){_reason.dispose();super.dispose();}
 @override
 Widget build(BuildContext context){
  final copy = context.launchText;
  return Scaffold(
    appBar: AppBar(
      title: Text(widget.restoration
          ? copy(ne: 'टिप्पणी फेरि राख्नुहोस्', en: 'Restore comment')
          : copy(ne: 'रिपोर्ट समीक्षा', en: 'Review report')),
    ),
    body: ListView(padding: pageInsets(context, const EdgeInsets.all(20)), children: [
      if (widget.removes != null) ...[
        Text(widget.removes!
            ? copy(
                ne: 'यो टिप्पणी कुराकानीबाट सबैका लागि हट्छ। रिपोर्टको सूचीबाट फेरि राख्न सकिन्छ।',
                en: 'This comment is taken out of the conversation for everybody. It can be put back from the list of reports.')
            : copy(
                ne: 'टिप्पणी जस्ताको तस्तै रहन्छ, र यो रिपोर्ट बन्द हुन्छ।',
                en: 'The comment stays, and this report is closed.')),
        const SizedBox(height: 16),
      ],
      TextField(
        controller: _reason,
        maxLength: 1000,
        maxLines: 3,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          // All of it, also with large text.
          helperMaxLines: 4,
          helperText: _reason.text.trim().length < minReasonLetters
              ? reasonTooShort(context)
              : null,
          labelText: widget.restoration
              ? copy(ne: 'फेरि राख्नुको कारण', en: 'Why restore this comment?')
              : copy(ne: 'समीक्षा टिप्पणी', en: 'Review notes'),
        ),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _reason.text.trim().length < 5
            ? null
            : () => Navigator.pop(context, {
                  'reason': _reason.text.trim(),
                }),
        child: Text(widget.restoration
            ? copy(ne: 'फेरि राख्नुहोस्', en: 'Restore comment')
            : copy(ne: 'समीक्षा पठाउनुहोस्', en: 'Send review')),
      ),
    ]),
  );
 }
}
