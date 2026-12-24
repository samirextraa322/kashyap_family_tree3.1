import 'package:flutter/material.dart';
import '../services/friendly_error.dart';
import '../services/friendly_time.dart';
import '../localization/launch_copy.dart';
import '../localization/member_name.dart';
import '../localization/record_labels.dart';
import '../services/genealogy_api_service.dart';
import '../models/person.dart';
import '../localization/chat_group_labels.dart';
import '../widgets/chat_parts.dart';
import '../theme/app_theme.dart';
import '../widgets/heritage.dart';
import '../widgets/look/app_icon.dart';
import '../widgets/person_finder.dart';
import '../widgets/pull_to_refresh.dart';

String _name(PersonSummary p, {required bool nepali}) {
  final preferred = nepali ? p.primaryNameNepali : p.primaryNameEnglish;
  final fallback = nepali ? p.primaryNameEnglish : p.primaryNameNepali;
  if (preferred != null && preferred.trim().isNotEmpty) {
    return preferred;
  }
  if (fallback != null && fallback.trim().isNotEmpty) {
    return fallback;
  }
  return nepali ? 'सदस्य' : 'Member';
}

/// A member's name in the app's language. The server says "Member" for a name
/// that may not be shown, which has its own word in Nepali.
String _memberLabel(Map member, {required bool nepali}) {
  final name = memberName(member, 'name', nepali: nepali) ?? '';
  return nepali && name == 'Member' ? 'सदस्य' : name;
}

/// Someone who has passed away or has no account cannot be in a chat. A name-only
/// relative says nothing about either, so no mark is made up for them.
String? _cannotJoin(PersonSummary person, {required bool nepali}) {
  if (person.livingStatus == LivingStatus.deceased) {
    return nepali ? 'दिवंगत' : 'Passed away';
  }
  if (!person.isClaimed && !person.nameOnly) {
    return nepali ? 'अहिलेसम्म एपमा छैनन्' : 'Not on the app yet';
  }
  return null;
}

class PrivateChatGroupDialog extends StatefulWidget {
  final GenealogyApiService api;
  const PrivateChatGroupDialog({super.key, required this.api});
  @override
  State<PrivateChatGroupDialog> createState() => _PrivateChatGroupDialogState();
}
class _PrivateChatGroupDialogState extends State<PrivateChatGroupDialog> {
  static const _limit = 49;
  final _title = TextEditingController();
  final Map<String, PersonSummary> _selected = {};

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _toggle(PersonSummary person) => setState(() {
        if (_selected.remove(person.id) == null && _selected.length < _limit) {
          _selected[person.id] = person;
        }
      });

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final nepali = context.usesNepali;
    final ready = _title.text.trim().isNotEmpty && _selected.isNotEmpty;
    final count = localDigits('${_selected.length}', nepali: nepali);
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: chatGroupLabels(nepali: nepali)['close'],
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text(copy(ne: 'नयाँ समूह', en: 'New group')),
        ),
        body: SoftFields(child: SafeArea(
          child: Column(children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                children: [
                  TextField(
                    key: const Key('group-name'),
                    controller: _title,
                    maxLength: 150,
                    buildCounter: (_,
                            {required currentLength,
                            required isFocused,
                            maxLength}) =>
                        null,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: copy(ne: 'समूहको नाम', en: 'Group name'),
                      hintText: copy(
                          ne: 'जस्तै: दसैंको तयारी', en: 'Like: Dashain plans'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Always one child, so the search below keeps its results.
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    for (final person in _selected.values)
                      InputChip(
                        label: Text(_name(person, nepali: nepali)),
                        deleteButtonTooltipMessage:
                            copy(ne: 'हटाउनुहोस्', en: 'Remove'),
                        onDeleted: () => _toggle(person),
                      ),
                  ]),
                  SizedBox(height: _selected.isEmpty ? 0 : 12),
                  PersonFinder(
                    api: widget.api,
                    label: copy(
                        ne: 'नामबाट आफन्त थप्नुहोस्',
                        en: 'Add relatives by name'),
                    onTap: _toggle,
                    clearOnTap: true,
                    note: (person) => _cannotJoin(person, nepali: nepali),
                    trailing: (person) => _selected.containsKey(person.id)
                        ? const Icon(Icons.check_circle)
                        : const Icon(Icons.add_circle_outline),
                  ),
                  if (_selected.length >= _limit) ...[
                    const SizedBox(height: 12),
                    Text(copy(
                        ne: 'एउटा समूहमा ५० जनासम्म हुन सक्छन्।',
                        en: 'A group can have up to 50 people.')),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('group-create'),
                  onPressed: !ready
                      ? null
                      : () => Navigator.pop(context, {
                            'type': 'GROUP',
                            'title': _title.text.trim(),
                            'description': '',
                            'memberPersonIds': _selected.keys.toList(),
                          }),
                  child: Text(_selected.isEmpty
                      ? copy(ne: 'समूह बनाउनुहोस्', en: 'Create group')
                      : copy(
                          ne: 'समूह बनाउनुहोस् ($count जना)',
                          en: 'Create group ($count added)')),
                ),
              ),
            ),
          ]),
        )),
      ),
    );
  }
}

class ChatGroupManagementScreen extends StatefulWidget {
  final GenealogyApiService api;
  final String conversationId;
  const ChatGroupManagementScreen({super.key,required this.api,required this.conversationId});
  @override
  State<ChatGroupManagementScreen> createState()=>_ChatGroupManagementState();
}
class _ChatGroupManagementState extends State<ChatGroupManagementScreen> {
  final _title=TextEditingController(),_description=TextEditingController(),_query=TextEditingController();
  Map<String,dynamic>? _info;
  List<PersonSummary> _people=[];
  bool _busy=false,_nobody=false;
  String? _error;
  String get _path=>'/chat/conversations/${widget.conversationId}';
  @override
  void initState(){super.initState();_reload();}
  @override
  void dispose(){_title.dispose();_description.dispose();_query.dispose();super.dispose();}
  Future<void> _reload()async{
    try{final info=await widget.api.requestJson(_path) as Map<String,dynamic>;if(mounted){setState((){_info=info;_title.text=info['title'];_description.text=info['description']??'';});}}
    catch(e){if(mounted){setState((){_info=null;_error=friendlyError(e, nepali: context.usesNepali);});}}
  }
  Future<void> _change(String path,String method,Map<String,dynamic> data,{String? confirm})async{
    if(_busy||_info==null){return;}
    if(confirm!=null){
      final labels = chatGroupLabels(nepali: context.usesNepali);
      final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(confirm),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx,false),child:Text(labels['close']!)),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(labels['confirm']!))]));if(accepted!=true||!mounted){return;}}
    setState((){_busy=true;_error=null;});
    try{await widget.api.requestJson('$_path$path',method:method,data:{...data,'version':_info!['version']});}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
    // The next name starts from an empty box.
    if(mounted&&path=='/members'&&method=='POST'&&_error==null){setState((){_query.clear();_people=[];});}
    await _reload();if(mounted){setState(()=>_busy=false);}
  }
  Future<void> _search()async{
    setState((){_busy=true;_error=null;_nobody=false;});
    try{final people=await widget.api.searchPersons(query:_query.text);if(mounted){setState((){_people=people;_nobody=people.isEmpty;});}}
    catch(e){if(mounted){setState(()=>_error=friendlyError(e, nepali: context.usesNepali));}}
    finally{if(mounted){setState(()=>_busy=false);}}
  }
  @override
  Widget build(BuildContext context){
    final usesNepali = context.usesNepali;
    final copy = context.launchText;
    final labels = chatGroupLabels(nepali: usesNepali);
    return Scaffold(
      appBar: AppBar(
        leading: Navigator.maybeOf(context)?.canPop() == true
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.maybeOf(context)?.pop(),
                icon: const AppIcon(AppGlyph.back, size: 24),
              )
            : null,
        title: Text(labels['info']!),
      ),
      body: SoftFields(child: PullToRefresh(
        onRefresh: () async { if (!_busy) await _reload(); },
        label: context.launchText(ne: 'समूह पुनः लोड गर्नुहोस्', en: 'Refresh group'),
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), 
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.colors.softPeach,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 20,
                    color: context.colors.accent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _error!,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: context.colors.text),
                    ),
                  ),
                ],
              ),
            ),
          if (_info != null) ...[
            Text(
              [
                (_info!['title'] ?? '').toString(),
                if (groupRoleLabel(context, _info!['myRole']) case final role?)
                  role,
                copy(
                  ne: '${localDigits('${_info!['memberCount']}', nepali: true)} जना',
                  en: _info!['memberCount'] == 1
                      ? '1 person'
                      : '${_info!['memberCount']} people',
                ),
              ].join(' · '),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if ((_info!['description'] as String? ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _info!['description'] as String,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_info!['canManage'] == true) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                maxLength: 150,
                decoration: InputDecoration(labelText: labels['title']),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _description,
                maxLength: 1000,
                decoration: InputDecoration(labelText: labels['description']),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _change('', 'PATCH', {
                          'title': _title.text.trim(),
                          'description': _description.text.trim(),
                        }),
                child: Text(labels['save']!),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) {
                  if (!_busy && _query.text.trim().length >= 2) _search();
                },
                decoration: InputDecoration(
                  labelText: labels['search'],
                  suffixIcon: IconButton(
                    tooltip: copy(ne: 'खोज्नुहोस्', en: 'Search'),
                    onPressed:
                        _busy || _query.text.trim().length < 2 ? null : _search,
                    icon: const AppIcon(AppGlyph.search, size: 22),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_nobody)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(context.launchText(
                      ne: 'यो नामको कोही भेटिएन। अर्को हिज्जेले खोज्नुहोस्।',
                      en: 'No one found with this name. Try another spelling.')),
                ),
              for (final p in _people)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy || _cannotJoin(p, nepali: usesNepali) != null
                        ? null
                        : () => _change('/members', 'POST', {'personId': p.id}),
                    child: Text(switch (_cannotJoin(p, nepali: usesNepali)) {
                      null => '${labels['add']}: ${_name(p, nepali: usesNepali)}',
                      final why => '${_name(p, nepali: usesNepali)} · $why',
                    }),
                  ),
                ),
            ],
            const SizedBox(height: 16),
            for (final m in _info!['members'] as List) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        HeritageAvatar(
                          name: _memberLabel(m, nepali: usesNepali),
                          size: 40,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            [_memberLabel(m, nepali: usesNepali), if (groupRoleLabel(context, m['role']) case final role?) role].join(' · '),
                            style: Theme.of(context).textTheme.bodyLarge,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (_info!['isOwner'] == true && m['role'] != 'OWNER') ...[
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _change(
                                      '/members/${m['userId']}',
                                      'PATCH',
                                      {
                                        'role': m['role'] == 'ADMIN'
                                            ? 'MEMBER'
                                            : 'ADMIN',
                                      },
                                    ),
                            child: Text(
                              labels[m['role'] == 'ADMIN'
                                  ? 'demote'
                                  : 'promote']!,
                            ),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _change(
                                      '/owner',
                                      'POST',
                                      {'userId': m['userId']},
                                      confirm: labels['transfer'],
                                    ),
                            child: Text(labels['transfer']!),
                          ),
                        ],
                        if (_info!['canManage'] == true &&
                            m['role'] != 'OWNER' &&
                            (_info!['isOwner'] == true ||
                                m['role'] == 'MEMBER'))
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _change(
                                      '/members/${m['userId']}',
                                      'DELETE',
                                      {},
                                      confirm: labels['remove'],
                                    ),
                            child: Text(labels['remove']!),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: context.colors.outline),
            ],
            const SizedBox(height: 16),
            Text(
              labels['historyNote']!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Text(
              labels['transferNote']!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ))),
    );
  }
}
