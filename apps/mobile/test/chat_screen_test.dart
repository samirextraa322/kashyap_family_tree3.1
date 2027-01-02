import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'native_session_test.dart' show MemorySessionStore;
import 'chat_outbox_test.dart' show MemoryChatOutboxStore, conversation;

class FakeChatConnection implements ChatConnection {
  final events=StreamController<Map<String,dynamic>>();
  final sent=<Map<String,dynamic>>[];
  @override
  Stream<Map<String,dynamic>> get frames=>events.stream;
  @override
  int? get closeCode=>null;
  @override
  void send(Map<String,dynamic> frame){sent.add(frame);}
  @override
  Future<void> close()async{await events.close();}
}
class ChatTestApi extends GenealogyApiService {
  final FakeChatConnection connection;
  ChatTestApi(this.connection,http.Client client):super(client:client,sessionStore:MemorySessionStore(),chatOutboxStore:MemoryChatOutboxStore());
  @override
  Future<ChatConnection> openChatConnection()async=>connection;
  /// Fixed capabilities keep request-recording tests deterministic; null asks the server.
  Capabilities? caps=Capabilities.none;
  @override
  Future<Capabilities> capabilities()=>caps==null?super.capabilities():Future.value(caps!);
}
Map<String, dynamic> _message(String id, String sender, int sequence, String content,
        {String? name, String? at, bool deleted = false}) =>
    {
      'id': id,
      'senderUserId': sender,
      'senderName': name,
      'sequence': sequence,
      'content': content,
      'createdAt': at,
      'isDeleted': deleted,
      'readByUserIds': <String>[],
      'deliveredToUserIds': <String>[],
    };

/// Shows a conversation for 'viewer' and returns the requests it then makes.
Future<List<http.Request>> _openChat(WidgetTester tester,
    {required String type,
    List<Map<String, dynamic>>? messages,
    FakeChatConnection? connection}) async {
  final chat = connection ?? FakeChatConnection();
  final requests = <http.Request>[];
  final api = ChatTestApi(chat, MockClient((request) async {
    requests.add(request);
    return http.Response('{}', 200);
  }));
  api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature');
  addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(
    home: ChatConversationScreen(
      api: api,
      conversation: {'id': conversation, 'title': 'Fictional family', 'type': type, 'isParticipant': true},
      userId: 'viewer',
    ),
  ));
  await tester.pump();
  if (messages != null) {
    chat.events.add({'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': <String>[], 'messages': messages});
    await tester.pumpAndSettle();
  }
  return requests;
}

Future<void> _closeChat(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main(){
 for(final serverOn in [true,false]){
  testWidgets('Call controls follow the server capability, not a build define (server ${serverOn?'on':'off'})',(tester)async{
   final paths=<String>[];
   final api=ChatTestApi(FakeChatConnection(),MockClient((request)async{
    paths.add(request.url.path);
    if(request.url.path=='/capabilities'){return http.Response(jsonEncode({'communityReels':false,'chatCalls':serverOn}),200);}
    if(request.url.path.endsWith('/call')){return http.Response('{"call":null}',200);}
    return http.Response('[]',200);
   }))..caps=null;
   api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub':'viewer'})))}.signature');addTearDown(api.dispose);
   await tester.pumpWidget(MaterialApp(home:ChatConversationScreen(api:api,conversation:const {'id':conversation,'title':'Fictional family','type':'DIRECT','isParticipant':true},userId:'viewer')));
   await tester.pump();await tester.pump();
   expect(paths,contains('/capabilities'));
   expect(find.byTooltip('Start voice call'),serverOn?findsOneWidget:findsNothing);
   expect(find.byTooltip('Start video call'),serverOn?findsOneWidget:findsNothing);
   expect(paths.any((p)=>p.endsWith('/call')),serverOn);
   await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
  });
 }
 testWidgets('Mocked chat transport preserves retry identity and renders server receipts without spoofing sender',(tester)async{
  final token='header.${base64Url.encode(utf8.encode(jsonEncode({'sub':'viewer'})))}.signature';
  final connection=FakeChatConnection();final requests=<Map<String,dynamic>>[];
  final api=ChatTestApi(connection,MockClient((request)async{
   expect(request.headers['Authorization'],'Bearer $token');
   requests.add(jsonDecode(request.body) as Map<String,dynamic>);
   return requests.length==1?http.Response('{"message":"Temporary failure"}',503):http.Response('{"id":"m1"}',201);
  }));api.setAuthToken(token);addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:ChatConversationScreen(api:api,conversation:const {'id':conversation,'title':'Fictional family','type':'DIRECT'},userId:'viewer')));
  await tester.pump();connection.events.add({'type':'authenticated'});await tester.pump();
  expect(connection.sent,contains(equals({'type':'subscribe','conversationId':conversation})));
  await tester.enterText(find.byType(TextField),'A fictional message');await tester.pump();await tester.tap(find.byTooltip('Send message'));await tester.pumpAndSettle();
  expect(find.textContaining('Not sent yet. Trying again.'),findsOneWidget);
  expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,isEmpty);
  await tester.tap(find.byTooltip('Retry queued message'));await tester.pumpAndSettle();
  expect(requests.length,2);expect(requests[0]['clientMessageId'],requests[1]['clientMessageId']);expect(requests[0].keys,unorderedEquals(['content','clientMessageId']));
  connection.events.add({'type':'snapshot','conversationId':conversation,'typingUserIds':[],'messages':[{'id':'m1','senderUserId':'viewer','sequence':1,'content':'A fictional message','isDeleted':false,'readByUserIds':['viewer'],'deliveredToUserIds':['other']}]});await tester.pumpAndSettle();
  expect(find.text('Delivered'),findsOneWidget);
  expect(connection.sent,contains(equals({'type':'delivered','messageIds':['m1']})));
  connection.events.add({'type':'snapshot','conversationId':conversation,'typingUserIds':[],'messages':[{'id':'m1','senderUserId':'viewer','sequence':1,'content':'A fictional message','isDeleted':false,'readByUserIds':['viewer','other'],'deliveredToUserIds':['other']}]});await tester.pumpAndSettle();
  expect(find.text('A fictional message'),findsOneWidget);expect(find.text('Read'),findsOneWidget);expect(connection.sent,contains(equals({'type':'read','sequence':1})));
  await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
 });
 testWidgets('Reporting shares only the selected message and entered reason',(tester)async{
  final connection=FakeChatConnection();final requests=<http.Request>[];
  final api=ChatTestApi(connection,MockClient((request)async{requests.add(request);return http.Response('{"alreadyReported":false}',201);}));
  api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub':'viewer'})))}.signature');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:ChatConversationScreen(api:api,conversation:const {'id':conversation,'title':'Fictional family','type':'DIRECT'},userId:'viewer')));await tester.pump();
  connection.events.add({'type':'snapshot','conversationId':conversation,'typingUserIds':[],'messages':[{'id':'reported','senderUserId':'other','sequence':1,'content':'Selected message','isDeleted':false,'readByUserIds':[],'deliveredToUserIds':[]}]});await tester.pumpAndSettle();
  await tester.longPress(find.text('Selected message'));await tester.pumpAndSettle();
  await tester.tap(find.text('Report message'));await tester.pumpAndSettle();
  await tester.enterText(find.descendant(of:find.byType(AlertDialog),matching:find.byType(TextField)),'Fictional spam');await tester.pump();
  await tester.tap(find.text('Submit report'));await tester.pumpAndSettle();
  expect(requests.single.url.path,'/chat/conversations/$conversation/messages/reported/report');
  expect(jsonDecode(requests.single.body),{'reason':'Fictional spam'});
  expect(find.text('Report submitted'),findsOneWidget);
  await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
 });

 testWidgets('Native file selection queues immutable bytes before attachment sending',(tester)async{
  const channel=MethodChannel('kashyap/chat_attachments');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,(call)async{expect(call.method,'pick');return {'mimeType':'application/pdf','dataBase64':'JVBERi0xLjc='};});
  addTearDown(()=>tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,null));
  final connection=FakeChatConnection();final requests=<http.Request>[];
  final api=ChatTestApi(connection,MockClient((request)async{requests.add(request);return http.Response('{"id":"attachment-message"}',201);}));
  api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({'sub':'viewer'})))}.signature');addTearDown(api.dispose);
  await tester.pumpWidget(MaterialApp(home:ChatConversationScreen(api:api,conversation:const {'id':conversation,'title':'Fictional family','type':'DIRECT'},userId:'viewer')));await tester.pump();
  await tester.tap(find.byTooltip('Attach file'));await tester.pumpAndSettle();await tester.tap(find.byKey(const ValueKey('chat-attach-file')));await tester.pumpAndSettle();expect(find.textContaining('Attachment selected'),findsOneWidget);
  await tester.tap(find.byTooltip('Send message'));await tester.pumpAndSettle();
  expect(requests.single.url.path,'/chat/conversations/$conversation/attachments');final body=jsonDecode(requests.single.body) as Map;
  expect(body['mimeType'],'application/pdf');expect(body['dataBase64'],'JVBERi0xLjc=');expect(body['clientMessageId'],isNotEmpty);expect(body.containsKey('senderId'),isFalse);
  await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
 });

  testWidgets('Group names each run once and shows one avatar per run', (tester) async {
    await _openChat(tester, type: 'GROUP', messages: [
      _message('a1', 'asha', 1, 'First from Asha', name: 'Asha Test'),
      _message('a2', 'asha', 2, 'Second from Asha', name: 'Asha Test'),
      _message('b1', 'bina', 3, 'From a hidden member'),
      _message('v1', 'viewer', 4, 'My own words', name: 'Viewer Test'),
    ]);
    expect(find.text('Asha Test'), findsOneWidget);
    expect(find.text('Member'), findsOneWidget);
    expect(find.text('Viewer Test'), findsNothing);
    expect(find.textContaining('You'), findsNothing);
    expect(find.byType(HeritageAvatar), findsNWidgets(2));
    await _closeChat(tester);
  });

  testWidgets('One-to-one chat shows the face once, in the header only', (tester) async {
    await _openChat(tester, type: 'DIRECT', messages: [
      _message('a1', 'asha', 1, 'Hello from Asha', name: 'Asha Test'),
      _message('v1', 'viewer', 2, 'Hello back'),
    ]);
    expect(find.text('Asha Test'), findsNothing);
    expect(find.text('Member'), findsNothing);
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.byType(HeritageAvatar)),
        findsOneWidget);
    expect(find.byType(HeritageAvatar), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
    await _closeChat(tester);
  });

  testWidgets('Day separators and times follow this phone, not Nepal', (tester) async {
    final now = DateTime.now().toUtc();
    await _openChat(tester, type: 'DIRECT', messages: [
      _message('m1', 'asha', 1, 'Old words',
          at: DateTime(2020, 1, 5, 20).toUtc().toIso8601String()),
      _message('m2', 'asha', 2, 'Yesterday words', at: now.subtract(const Duration(days: 1)).toIso8601String()),
      _message('m3', 'asha', 3, 'Today words', at: now.toIso8601String()),
    ]);
    expect(find.text('5 Jan 2020'), findsOneWidget);
    expect(find.text('8:00\u00A0PM'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    await _closeChat(tester);
  });

  testWidgets('Long press on an own message copies the text and confirms before removing', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final requests = await _openChat(tester, type: 'DIRECT', messages: [
      _message('v1', 'viewer', 1, 'My own words'),
    ]);
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.bin), findsNothing);

    await tester.longPress(find.text('My own words'));
    await tester.pumpAndSettle();
    expect(calls.map((c) => c.method), contains('HapticFeedback.vibrate'));
    expect(find.text('Report message'), findsNothing);
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    final copied = calls.singleWhere((c) => c.method == 'Clipboard.setData');
    expect((copied.arguments as Map)['text'], 'My own words');

    await tester.longPress(find.text('My own words'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);

    await tester.longPress(find.text('My own words'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove message'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(requests.single.method, 'DELETE');
    expect(requests.single.url.path, '/chat/conversations/$conversation/messages/v1');
    await _closeChat(tester);
  });

  testWidgets('Other messages offer copy and report, removed ones offer nothing', (tester) async {
    final semantics = tester.ensureSemantics();
    await _openChat(tester, type: 'GROUP', messages: [
      _message('a1', 'asha', 1, 'Words from Asha', name: 'Asha Test'),
      _message('a2', 'asha', 2, '', deleted: true, name: 'Asha Test'),
    ]);
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.flag), findsNothing);

    // Screen readers get the same actions without a long press.
    final labels = tester
        .getSemantics(find.byKey(const ValueKey('chat-message-a1')))
        .getSemanticsData()
        .customSemanticsActionIds!
        .map((id) => CustomSemanticsAction.getAction(id)!.label);
    expect(labels, unorderedEquals(['Reply', 'Copy', 'Report message']));

    await tester.longPress(find.text('Words from Asha'));
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Report message'), findsOneWidget);
    expect(find.text('Remove message'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Message removed'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
    await _closeChat(tester);
  });

  testWidgets('Connecting line shows only until the conversation is live', (tester) async {
    final connection = FakeChatConnection();
    await _openChat(tester, type: 'DIRECT', connection: connection);
    expect(find.text('Connecting…'), findsOneWidget);
    connection.events.add({'type': 'snapshot', 'conversationId': conversation, 'typingUserIds': [], 'messages': []});
    await tester.pumpAndSettle();
    expect(find.text('Connecting…'), findsNothing);
    expect(find.text('Live'), findsNothing);
    await _closeChat(tester);
  });

  for (final locale in const [Locale('en'), Locale('ne')]) {
    testWidgets(
        'Chat conversation renders cleanly at 360px with 1.5x text scale in ${locale.languageCode}',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final connection = FakeChatConnection();
      final api = ChatTestApi(
        connection,
        MockClient((_) async => http.Response('[]', 200)),
      );
      api.setAuthToken(
          'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.signature');
      addTearDown(api.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: ChatConversationScreen(
            api: api,
            conversation: const {
              'id': conversation,
              'title': 'Bhaktapur Family Gathering Long Conversation Name',
              'type': 'GROUP',
              'memberCount': 12,
              'isParticipant': true,
            },
            userId: 'viewer',
          ),
        ),
      );
      await tester.pump();
      connection.events.add({
        'type': 'snapshot',
        'conversationId': conversation,
        'typingUserIds': ['other'],
        'messages': [
          {
            'id': 'm1',
            'senderUserId': 'other',
            'senderName': 'Bhagawati Kumari Adhikari Fictional Long Family Name of Kaskikot',
            'senderNameNepali': 'भगवती कुमारी अधिकारी काल्पनिक धेरै लामो पारिवारिक नाम कास्कीकोट',
            'createdAt': '2026-05-01T04:15:00Z',
            'sequence': 1,
            'content':
                'A long fictional message asking who can bring everyone from Pokhara on Friday morning.',
            'isDeleted': false,
            'readByUserIds': [],
            'deliveredToUserIds': [],
          },
          {
            'id': 'm2',
            'senderUserId': 'viewer',
            'sequence': 2,
            'content': 'Nisha and I will come with you!',
            'isDeleted': false,
            'readByUserIds': ['viewer'],
            'deliveredToUserIds': ['other'],
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
          find.textContaining(locale.languageCode == 'ne' ? 'भगवती' : 'Bhagawati'),
          findsOneWidget);
      await tester.longPress(find.byKey(const ValueKey('chat-message-m1')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }
}
