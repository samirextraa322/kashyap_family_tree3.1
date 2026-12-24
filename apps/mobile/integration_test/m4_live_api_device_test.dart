import 'dart:convert';
import 'package:kashyap_mobile/localization/claim_labels.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/my_requests_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/member_disputes_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/claim_profile_screen.dart';
import 'package:kashyap_mobile/screens/claim_status_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/session_store.dart';
import 'package:kashyap_mobile/services/chat_outbox.dart';

const base = String.fromEnvironment('API_BASE_URL');
const phone = String.fromEnvironment('M4_PHONE');
const search = String.fromEnvironment('M4_SEARCH');
const rootId = String.fromEnvironment('M4_ROOT');
const parentId = String.fromEnvironment('M4_PARENT');
const childId = String.fromEnvironment('M4_CHILD');
const eventId = String.fromEnvironment('M4_EVENT');

// The real API commits the first send, but this device transport deliberately
// loses its response. Recovery must reuse the persisted intent, never resend new IDs.
class LoseFirstChatResponseClient extends http.BaseClient {
  final http.Client _inner=http.Client();
  bool _lost=false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response=await _inner.send(request);
    if(!_lost&&request.method=='POST'&&(request.url.path.endsWith('/messages')||request.url.path.endsWith('/attachments'))){
      _lost=true;await response.stream.drain<void>();throw http.ClientException('Fictional lost chat response');
    }
    return response;
  }
  @override
  void close()=>_inner.close();
}

// Real server commits the first member dispute; only its transport acknowledgement is lost.
class LoseFirstDisputeResponseClient extends http.BaseClient {
  final http.Client _inner=http.Client();
  bool _lost=false;
  Map<String,dynamic>? lastSubmission;
  int? submissionStatus, resolutionStatus;
  bool? resolutionMatchesIntent;
  String? lastSubmissionTarget;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request)async{
    final isSubmission=request.method=='POST'&&request.url.path.startsWith('/claims/people/')&&request.url.path.endsWith('/dispute');
    if(isSubmission&&request is http.Request){lastSubmission=jsonDecode(request.body) as Map<String,dynamic>;lastSubmissionTarget=request.url.pathSegments[2];resolutionStatus=null;resolutionMatchesIntent=null;}
    final response=await _inner.send(request);
    if(isSubmission){submissionStatus=response.statusCode;}
    if(request.method=='POST'&&request.url.path.endsWith('/dispute-resolution')){
      final bytes=await response.stream.toBytes();
      resolutionStatus=response.statusCode;
      try{
        final result=jsonDecode(utf8.decode(bytes));
        final saved=result is Map?result['dispute']:null;
        resolutionMatchesIntent=result is Map&&(
          (result.length==1&&result['outcome']=='ABANDONED')||
          (result.length==2&&result['outcome']=='CREATED'&&saved is Map&&
            saved['targetPersonId']==lastSubmissionTarget&&saved['id'] is String&&
            RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$',caseSensitive:false).hasMatch(saved['id'])&&
            {'OPEN','UNDER_REVIEW','DISMISSED','RESOLVED'}.contains(saved['status'])));
      }catch(_){resolutionMatchesIntent=false;}
      return http.StreamedResponse(Stream.value(bytes),response.statusCode,headers:response.headers,
        request:response.request,reasonPhrase:response.reasonPhrase,isRedirect:response.isRedirect,
        persistentConnection:response.persistentConnection);
    }
    if(isSubmission&&!_lost&&response.statusCode>=200&&response.statusCode<300){_lost=true;await response.stream.drain<void>();throw http.ClientException('Fictional lost dispute acknowledgement');}
    return response;
  }
  @override
  void close()=>_inner.close();
}

// Observe the explicit test-mode OTP from an unchanged REAL server response.
// This transport never fabricates status, headers, body or authentication.
class CaptureDeletionChallengeClient extends http.BaseClient {
  final http.Client _inner = http.Client();
  String? deletionOtp;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (request.url.path == '/me/delete-challenge') {
      final bytes = await response.stream.toBytes();
      final body = jsonDecode(utf8.decode(bytes));
      if (body is Map && body['otp'] is String) deletionOtp = body['otp'] as String;
      return http.StreamedResponse(Stream.value(bytes), response.statusCode,
        headers: response.headers, request: response.request, reasonPhrase: response.reasonPhrase,
        isRedirect: response.isRedirect, persistentConnection: response.persistentConnection);
    }
    return response;
  }
  @override
  void close() => _inner.close();
}

Future<dynamic> api(String path, {String? token, Map<String, dynamic>? data}) async {
  final headers = {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};
  final uri = Uri.parse('$base$path');
  final response = await (data == null ? http.get(uri, headers: headers)
    : http.post(uri, headers: headers, body: jsonEncode(data))).timeout(const Duration(seconds: 20));
  expect(response.statusCode, inInclusiveRange(200, 299), reason: '$path HTTP ${response.statusCode}');
  return jsonDecode(response.body);
}

Future<String> reviewerLogin(String number) async {
  await api('/auth/test-clear-cooldown', data: {'phoneNumber': number});
  final challenge = await api('/auth/otp/request', data: {'phoneNumber': number});
  final code = await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(number)}');
  final session = await api('/auth/native/verify', data: {
    'otpSessionId': challenge['otpSessionId'], 'code': code['otp'],
    'deviceInfo': {'deviceId': 'android-review-$number', 'platform': 'android', 'appVersion': 'acceptance'},
  });
  return session['accessToken'] as String;
}

Future<void> until(WidgetTester tester, Finder finder, {bool Function()? ready}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while ((finder.evaluate().isEmpty || (ready != null && !ready())) && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (finder.evaluate().isEmpty) {
    // This suite only ever holds fictional data; one-time codes are masked.
    final shown = find.byType(Text).evaluate()
        .map((element) => (element.widget as Text).data ?? '')
        .where((text) => text.isNotEmpty).take(30).join(' | ')
        .replaceAll(RegExp(r'[0-9]{6,}'), '[digits]');
    debugPrint('[DEVICE STALL] waiting for $finder; screen shows: $shown');
  }
  expect(finder, findsWidgets);
  if (ready != null) { expect(ready(), isTrue, reason: 'The action must be enabled before interaction'); }
  await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
}

// The emulator can close, reopen and close the keyboard again after focus is
// lost, which moves the target under the tap. Wait until it stays closed.
Future<void> _keyboardGone(WidgetTester tester) async {
  var closedFrames = 0;
  for (var frame = 0; frame < 50 && closedFrames < 4; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (tester.view.viewInsets.bottom == 0) {
      closedFrames++;
      continue;
    }
    closedFrames = 0;
    if (frame % 10 == 9) {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
  }
}

Future<void> press(WidgetTester tester, Finder finder) async {
  // Native IME inset changes can arrive after focus loss on the Android emulator.
  // Recalculate the scroll after each rendered frame until the actual hit test succeeds.
  FocusManager.instance.primaryFocus?.unfocus();
  await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  await _keyboardGone(tester);
  for (var attempt = 0; attempt < 30; attempt++) {
    await tester.pump(const Duration(milliseconds: 150));
    // A pending refresh can temporarily replace the form with its loading view.
    // Re-resolve after every frame; never retain an element across the rebuild.
    if (finder.evaluate().isEmpty) continue;
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pump(const Duration(milliseconds: 150));
    if (finder.hitTestable().evaluate().isNotEmpty) break;
  }
  expect(finder.hitTestable(), findsWidgets, reason: 'The action must be visible and tappable');
  await tester.tap(finder.hitTestable());
  await tester.pump();
}

// The keyboard can still be closing when the box is tapped, so confirm the tick
// registered instead of assuming it. A box that never ticks fails right here.
Future<void> tickDisputeConfirmation(WidgetTester tester) async {
  final box = find.byKey(const ValueKey('dispute-confirm'));
  bool ticked() => tester.widget<CheckboxListTile>(box).value == true;
  for (var attempt = 0; attempt < 3; attempt++) {
    await press(tester, box);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
    if (box.evaluate().isNotEmpty && ticked()) return;
    debugPrint('[MEMBER DISPUTE BOUNDARY] confirmation tap ${attempt + 1} did not register');
  }
  fail('The dispute confirmation box could not be ticked');
}

Future<void> back(WidgetTester tester) async {
  await press(tester, find.byTooltip('Back'));
  await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
  // Settings and My requests sit between the menu and their destinations.
  if (find.byType(SettingsScreen).evaluate().isNotEmpty ||
      find.byType(MyRequestsScreen).evaluate().isNotEmpty) {
    await press(tester, find.byTooltip('Back'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
  }
}

Future<void> completeFirstProfile(WidgetTester tester,
    GenealogyApiService service, String fullName) async {
  final name = find.byKey(const Key('onboarding-name'));
  final birth = find.byKey(const Key('onboarding-birth'));
  final save = find.byKey(const Key('onboarding-save'));
  await until(tester, name);
  expect(find.byType(PersonSearchScreen), findsNothing);
  final next = find.byKey(const Key('onboarding-next'));
  await tester.enterText(name, fullName);
  await press(tester, next);
  await until(tester, birth);
  await tester.enterText(birth, '2000-02-29');
  FocusManager.instance.primaryFocus?.unfocus();
  await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  await tester.pumpAndSettle();
  await press(tester, next);
  await until(tester, save);
  await press(tester, save);
  final skip = find.byKey(const Key('family-step-skip'));
  await until(tester, skip);
  await press(tester, skip);
  await until(tester, find.textContaining('Find my family'));
  final profile = await service.getMyProfile();
  expect(profile['onboarding']['completed'], isTrue);
  expect(profile['personalProfile']['birthDate']['value'], '2000-02-29');
  expect(profile['personId'], isNull);
  await press(tester, find.descendant(
    of: find.byType(NavigationBar), matching: find.text('Home')));
}

const _settle = Duration(milliseconds: 100);
Future<void> _wait(WidgetTester tester) => tester.pumpAndSettle(
    _settle, EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));

Future<void> drawer(WidgetTester tester, String label) async {
  await press(tester, find.byTooltip('Open navigation menu'));
  await _wait(tester);
  // Drawer rows are built lazily. Adding a destination can put an existing
  // action outside the viewport before it has an Element to ensureVisible.
  final menu = find.byType(Drawer);
  final item = find.descendant(of: menu, matching: find.text(label));
  await tester.scrollUntilVisible(item, 200,
    scrollable: find.descendant(of: menu, matching: find.byType(Scrollable)));
  await _wait(tester);
  await press(tester, item);
  await _wait(tester);
}

/// A destination one level below a menu entry (Settings or My requests).
Future<void> menuPage(WidgetTester tester, String entry, String label) async {
  await drawer(tester, entry);
  await press(tester, find.text(label));
  await _wait(tester);
}

Future<void> logOut(WidgetTester tester) async {
  await drawer(tester, 'Log out');
  await press(tester, find.byKey(const ValueKey('menu-logout-confirm')));
}

// Test-only RFC 6238 computation; keys/codes are never printed or persisted.
String authenticatorCode(String secret, int counter) {
  var bits = 0, number = 0;
  final bytes = <int>[];
  for (final char in secret.split('')) {
    number = (number << 5) | 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(char);
    bits += 5;
    if (bits >= 8) { bits -= 8; bytes.add((number >> bits) & 255); }
  }
  final message = ByteData(8)..setUint64(0, counter);
  final hash = Hmac(sha1, bytes).convert(message.buffer.asUint8List()).bytes;
  final offset = hash.last & 15;
  final binary = ((hash[offset] & 127) << 24) | (hash[offset + 1] << 16) |
    (hash[offset + 2] << 8) | hash[offset + 3];
  return (binary % 1000000).toString().padLeft(6, '0');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets('Authenticated M4 workflows on Android with live API and PostgreSQL', (tester) async {
    expect([base, phone, search, rootId, parentId, childId, eventId].every((v) => v.isNotEmpty), isTrue,
      reason: 'Run the guarded fixture script and supply --dart-define-from-file');
    await SecureSessionStore().clear();
    final service = GenealogyApiService();
    addTearDown(service.dispose);
    debugPrint('[M4 DEVICE] Live API=$base root=$rootId parent=$parentId child=$childId');
    await tester.pumpWidget(KashyapApp(apiService: service));
    await until(tester, find.byKey(const Key('sign-in-phone')));
    await tester.enterText(find.byKey(const Key('sign-in-phone')), phone);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byKey(const Key('sign-in-code')));
    // CI uses the explicit test SMS provider. OTP verification, sessions and all
    // business requests still use the real NestJS service and PostgreSQL.
    final otp = await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(phone)}');
    await tester.enterText(find.byKey(const Key('sign-in-code')), otp['otp'] as String);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await completeFirstProfile(tester, service, 'Fictional Android member');
    await until(tester, find.byType(PersonSearchScreen));
    expect(service.authToken, isNotNull);
    expect(await SecureSessionStore().read(), isNotNull);
    debugPrint('[M4 DEVICE] Native OTP, required profile and encrypted session persistence passed');

    await menuPage(tester, 'Settings', 'Profile privacy');
    await until(tester, find.byType(TextField));
    const address = 'Fictional Android address';
    await tester.enterText(find.byType(TextField).at(0), address);
    await press(tester, find.byKey(const Key('profile-privacy-save')));
    await until(tester, find.byKey(const Key('profile-privacy-saved')));
    final unlinked = await service.getMyProfile();
    expect(unlinked['personId'], isNull);
    expect(unlinked['person']['currentAddress'], address);
    await back(tester);

    final results = await service.searchPersons(query: search);
    expect(results.indexWhere((p) => p.id == rootId), greaterThan(0));
    await tester.enterText(find.byType(TextField), search);
    await until(tester, find.text('$search जनक Adhikari'));
    await press(tester, find.text('$search जनक Adhikari'));
    await until(tester, find.text('Parents'));
    expect(tester.widget<PersonDetailScreen>(find.byType(PersonDetailScreen)).personId, rootId);
    final person = await service.getPerson(rootId);
    final child = person.children.singleWhere((c) => c.targetPersonId == childId);
    expect(child.id, isNot(childId));
    expect(person.parents.any((p) => p.targetPersonId == parentId), isTrue);
    await press(tester, find.text('$search नन्दन Adhikari'));
    await until(tester, find.text('Parents'));
    expect(tester.widget<PersonDetailScreen>(find.byType(PersonDetailScreen)).personId, childId);
    await back(tester);
    expect(tester.widget<PersonDetailScreen>(find.byType(PersonDetailScreen)).personId, rootId);
    await press(tester, find.byKey(const Key('person-action-tree')));
    await until(tester, find.text('$search पितामह Adhikari'));
    expect(find.text('$search जनक Adhikari'), findsWidgets);
    expect(find.text('$search नन्दन Adhikari'), findsWidgets);
    final tree = await service.getTree(rootId);
    expect(tree.ancestors.any((p) => p.id == parentId), isTrue);
    expect(tree.children.any((p) => p.id == childId), isTrue);
    await back(tester);
    await back(tester);
    debugPrint('[M4 DEVICE] Non-first search selection, relative IDs and rendered three-generation tree passed');

    await menuPage(tester, 'My requests', 'This is me');
    expect(tester.widget<ClaimProfileScreen>(find.byType(ClaimProfileScreen)).personId, rootId);
    await tester.enterText(find.byType(TextField), 'Fictional Android claimant with independently reviewed lineage.');
    await press(tester, find.widgetWithText(CheckboxListTile, claimLabels()['truth']!));
    await press(tester, find.text(claimLabels()['submit']!));
    await until(tester, find.widgetWithText(OutlinedButton, claimLabels()['check']!));
    final claims = await api('/claims', token: service.authToken) as List;
    final claim = claims.singleWhere((c) => c['targetPersonId'] == rootId);
    expect(claim['status'], 'PENDING_TIER1');
    final tier1 = await reviewerLogin('+9779800000002');
    final tier2 = await reviewerLogin('+9779800000001');
    const correctionNotes = 'Clarify the fictional relationship before independent review.';
    final correction = await api('/claims/${claim['id']}/correction-request', token: tier1,
      data: {'notes': correctionNotes});
    expect(correction['status'], 'CORRECTION_REQUESTED');
    final authoritativeCorrection = await api('/claims/${claim['id']}', token: service.authToken);
    expect(authoritativeCorrection['status'], 'CORRECTION_REQUESTED');
    expect(authoritativeCorrection['correctionRequestNotes'], correctionNotes);
    final checkStatus = find.widgetWithText(OutlinedButton, claimLabels()['check']!);
    expect(checkStatus, findsOneWidget);
    expect(tester.widget<OutlinedButton>(checkStatus).onPressed, isNotNull);
    await press(tester, checkStatus);
    await until(tester, find.text(correctionNotes));
    expect(find.byType(ClaimStatusScreen), findsOneWidget);
    expect(tester.widget<ClaimStatusScreen>(find.byType(ClaimStatusScreen)).claimId, claim['id']);
    await tester.enterText(find.byKey(const ValueKey('claim-correction-description')),
      'Corrected fictional Android relationship for independent review.');
    await press(tester, find.byKey(const ValueKey('claim-correction-truth')));
    await press(tester, find.text(claimLabels()['resubmit']!));
    await until(tester, find.text(claimStatusLabels()['PENDING_TIER1']!));
    final resubmitted = await api('/claims/${claim['id']}', token: service.authToken);
    expect(resubmitted['status'], 'PENDING_TIER1');
    expect(resubmitted['version'], correction['version'] + 1);
    expect(resubmitted['resubmissionCount'], 1);
    expect(resubmitted['relationshipDescription'], 'Corrected fictional Android relationship for independent review.');
    expect((await service.getMyProfile())['personId'], isNull);
    await back(tester);
    debugPrint('[CLAIM CORRECTION DEVICE] Real reviewer feedback, version-bound mobile resubmission and unlinked pending account verified');
    await api('/claims/${claim['id']}/tier1-review', token: tier1,
      data: {'decision': 'VOUCHED', 'notes': 'Independent fictional device fixture review.'});
    await api('/claims/${claim['id']}/tier2-review', token: tier2,
      data: {'decision': 'APPROVED', 'notes': 'Separate final reviewer, fictional acceptance only.'});
    final approved = await api('/claims/${claim['id']}', token: service.authToken);
    expect(approved['status'], 'APPROVED');
    expect(approved['tier1ReviewedBy'], isNot(approved['tier2ReviewedBy']));
    expect((await service.getMyProfile())['personId'], rootId);
    await back(tester);
    debugPrint('[M4 DEVICE] Mobile claim submitted and two distinct API reviewers approved persisted ownership');

    await menuPage(tester, 'My requests', 'Correct a detail');
    await tester.enterText(find.byType(TextField).at(0), 'Fictional Android birthplace');
    await tester.enterText(find.byType(TextField).at(1), 'Fictional Android occupation');
    await tester.enterText(find.byType(TextField).at(2), 'Independent review required for this fictional correction.');
    await press(tester, find.byKey(const ValueKey('new-proposal-submit')));
    await until(tester, find.text('Sent'));
    final requests = await api('/change-requests', token: service.authToken) as List;
    final change = requests.singleWhere((r) => r['targetPersonId'] == rootId);
    expect(change['status'], 'PENDING');
    await api('/change-requests/${change['id']}/review', token: tier2,
      data: {'status': 'APPROVED', 'reviewNotes': 'Reviewed fictional device correction.'});
    final corrected = await api('/genealogy/people/$rootId', token: service.authToken);
    expect(corrected['occupation'], 'Fictional Android occupation');
    expect(corrected['birthPlace'], 'Fictional Android birthplace');
    await back(tester);

    await menuPage(tester, 'Settings', 'Profile privacy');
    await until(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField).at(0), address);
    await press(tester, find.byKey(const Key('profile-privacy-save')));
    await until(tester, find.byKey(const Key('profile-privacy-saved')));
    await back(tester);
    await menuPage(tester, 'Settings', 'Profile privacy');
    await until(tester, find.byType(TextField));
    expect(tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text, address);
    expect((await service.getMyProfile())['person']['currentAddress'], address);
    await back(tester);
    debugPrint('[M4 DEVICE] Governed change and linked/unlinked profile save/reload passed');

    final photoOwner=service.chatAccountId!;
    const photoPng='iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
    final uploadedPhoto=await service.profilePhotoRequest('/photo',photoOwner,method:'POST',data:{'mimeType':'image/png','dataBase64':photoPng,'crop':{'left':0,'top':0,'width':5000,'height':10000}});
    var photoReady=false;
    for(var attempt=0;attempt<25;attempt++){
      final processing=await service.profilePhotoRequest('/media/${uploadedPhoto['assetId']}/processing',photoOwner);
      if(processing['status']=='READY'){photoReady=true;break;}
      await Future<void>.delayed(const Duration(seconds:1));
    }
    expect(photoReady,isTrue);
    final processedPhoto=await service.downloadProfilePhoto(uploadedPhoto['assetId'] as String,photoOwner);
    expect(processedPhoto.headers['content-type'],contains('image/webp'));expect(utf8.decode(processedPhoto.bodyBytes.take(4).toList()),'RIFF');
    final originalPhoto=await http.get(Uri.parse('$base/profile/media/${uploadedPhoto['assetId']}'),headers:{'Authorization':'Bearer ${service.authToken}'});
    expect(originalPhoto.statusCode,200);expect(originalPhoto.bodyBytes,base64Decode(photoPng));
    await menuPage(tester, 'Settings', 'Profile privacy');
    await until(tester,find.text('Photo ready'));
    await press(tester,find.text('Remove photo'));
    final removalDeadline=DateTime.now().add(const Duration(seconds:30));
    while(find.text('Remove photo').evaluate().isNotEmpty && DateTime.now().isBefore(removalDeadline)){await tester.pump(const Duration(milliseconds:100));}
    expect(find.text('Remove photo'),findsNothing);
    final photoRemoved=await service.getMyProfile();expect(photoRemoved['avatarAssetId'],isNull);
    await back(tester);
    debugPrint('[M4 DEVICE] Live image worker produced private cropped WebP, preserved original bytes and native photo removal cleared the display reference');

    await drawer(tester, 'Calendar');
    final going = find.byKey(const ValueKey('rsvp-$eventId-GOING'));
    await until(tester, going);
    await press(tester, going);
    final rsvpDeadline = DateTime.now().add(const Duration(seconds: 20));
    // A successful RSVP reload temporarily removes the list/chip. Poll the
    // authoritative replacement without reading an absent widget.
    while (DateTime.now().isBefore(rsvpDeadline)) {
      if (going.evaluate().length == 1 && tester.widget<ChoiceChip>(going).selected) break;
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(going, findsOneWidget);
    expect(tester.widget<ChoiceChip>(going).selected, isTrue);
    expect((await api('/calendar/events/$eventId', token: service.authToken))['myRsvp'], 'GOING');
    await back(tester);
    // Android Keystore-backed queue survives service recreation and reconciles a
    // real committed PostgreSQL message whose first HTTP response was lost.
    final group=await api('/chat/conversations',token:tier2,data:{'type':'FAMILY_BRANCH','branchId':corrected['branchId'],'title':'Fictional Android outbox'});
    await api('/chat/conversations/${group['id']}/join',token:service.authToken,data:{});
    await SecureChatOutboxStore().clear();
    final firstQueueApi=GenealogyApiService(baseUrl:base,client:LoseFirstChatResponseClient())..setAuthToken(service.authToken);
    final queued=await firstQueueApi.chatOutbox.enqueue(group['id'] as String,'Fictional Android durable outbox ${DateTime.now().microsecondsSinceEpoch}');
    await firstQueueApi.chatOutbox.pump();expect((await firstQueueApi.chatOutbox.list()).single.id,queued.id);firstQueueApi.dispose();
    final secondQueueApi=GenealogyApiService(baseUrl:base)..setAuthToken(service.authToken);
    expect((await secondQueueApi.chatOutbox.list()).single.id,queued.id);
    await secondQueueApi.chatOutbox.retry(queued.id);await secondQueueApi.chatOutbox.pump();expect(await secondQueueApi.chatOutbox.list(),isEmpty);
    final messages=await api('/chat/conversations/${group['id']}/messages',token:service.authToken) as List;
    expect(messages.where((m)=>m['content']==queued.content).length,1);secondQueueApi.dispose();
    debugPrint('[M4 DEVICE] Encrypted durable outbox restored after lost real response; exactly one PostgreSQL message');
    const png='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6SAAAAABJRU5ErkJggg==';
    final firstFileApi=GenealogyApiService(baseUrl:base,client:LoseFirstChatResponseClient())..setAuthToken(service.authToken);
    final queuedFile=await firstFileApi.chatOutbox.enqueue(group['id'] as String,'Fictional Android file ${DateTime.now().microsecondsSinceEpoch}',attachment:{'mimeType':'image/png','dataBase64':png});
    await firstFileApi.chatOutbox.pump();expect((await firstFileApi.chatOutbox.list()).single.id,queuedFile.id);firstFileApi.dispose();
    final secondFileApi=GenealogyApiService(baseUrl:base)..setAuthToken(service.authToken);
    expect((await secondFileApi.chatOutbox.list()).single.attachment!['dataBase64'],png);
    await secondFileApi.chatOutbox.retry(queuedFile.id);await secondFileApi.chatOutbox.pump();expect(await secondFileApi.chatOutbox.list(),isEmpty);
    final fileMessages=await api('/chat/conversations/${group['id']}/messages',token:service.authToken) as List;
    final fileMessage=fileMessages.singleWhere((m)=>m['content']==queuedFile.content);
    expect(fileMessage['attachment']['mimeType'],'image/png');
    final downloaded=await secondFileApi.downloadChatAttachment(group['id'] as String,fileMessage['id'] as String,service.chatAccountId!);
    expect(base64Encode(downloaded.bodyBytes),png);secondFileApi.dispose();
    debugPrint('[M4 DEVICE] Encrypted attachment outbox restored after lost committed response; one message and authorized original file bytes');
    final restored = GenealogyApiService();
    addTearDown(restored.dispose);
    expect(await restored.restoreSession(), isTrue);
    expect((await restored.getMyProfile())['personId'], rootId);
    await restored.logout();
    expect(await SecureSessionStore().read(), isNull);
    expect(await SecureChatOutboxStore().read(), isNull);
    debugPrint('[M4 DEVICE] Persisted RSVP, native refresh and logout passed. Live acceptance complete.');
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 8)));
  testWidgets('Native authenticator enrollment, fresh-login verification and one-use recovery on Android', (tester) async {
    const authorityPhone = '+9779847100088';
    await SecureSessionStore().clear();
    final bootstrapToken = await reviewerLogin(authorityPhone);
    final account = await api('/auth/me', token: bootstrapToken);
    final admin = await reviewerLogin('+9779800000001');
    await api('/auth/roles/assign', token: admin,
      data: {'userId': account['id'], 'role': 'SUPER_ADMIN'});
    final service = GenealogyApiService();
    addTearDown(service.dispose);
    Future<void> phoneLogin() async {
      await api('/auth/test-clear-cooldown', data: {'phoneNumber': authorityPhone});
      await until(tester, find.byKey(const Key('sign-in-phone')));
      await tester.enterText(find.byKey(const Key('sign-in-phone')), authorityPhone);
      await press(tester, find.byKey(const Key('sign-in-submit')));
      await until(tester, find.byKey(const Key('sign-in-code')));
      final challenge = await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(authorityPhone)}');
      await tester.enterText(find.byKey(const Key('sign-in-code')), challenge['otp'] as String);
      await press(tester, find.byKey(const Key('sign-in-submit')));
    }
    Future<void> protectedStatus(int expected) async {
      final response = await http.get(Uri.parse('$base/audit/dashboard'),
        headers: {'Authorization': 'Bearer ${service.authToken}'});
      expect(response.statusCode, expected);
    }
    await tester.pumpWidget(KashyapApp(apiService: service));
    await phoneLogin();
    await completeFirstProfile(tester, service, 'Fictional Android reviewer');
    await until(tester, find.byType(PersonSearchScreen));
    await menuPage(tester, 'Settings', 'Extra sign-in check');
    await until(tester, find.text('Set up authenticator'));
    await press(tester, find.text('Set up authenticator'));
    await until(tester, find.text('Restart expired setup'));
    final texts = tester.widgetList<Text>(find.byType(Text));
    final secret = texts.map((t) => t.data ?? '').singleWhere((s) => RegExp(r'^[A-Z2-7]{32}$').hasMatch(s));
    final counter = DateTime.now().millisecondsSinceEpoch ~/ 30000;
    await tester.enterText(find.byType(TextField), authenticatorCode(secret, counter));
    await press(tester, find.text('Verify'));
    await until(tester, find.text('I saved the codes — continue'));
    // Scrolling constructs lazily rendered recovery rows on the actual device.
    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    final codes = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '')
      .where((s) => RegExp(r'^[a-f0-9]{32}$').hasMatch(s)).toList();
    expect(codes.length, greaterThanOrEqualTo(2));
    final saved = (await SecureSessionStore().read())!;
    expect(saved.contains(secret), isFalse);
    expect(codes.any(saved.contains), isFalse);
    await press(tester, find.text('I saved the codes — continue'));
    await until(tester, find.text('Manage authenticator'));
    await back(tester);
    await protectedStatus(200);
    debugPrint('[MFA DEVICE] Real native setup, confirmation and transient recovery-code display passed');

    await logOut(tester);
    await phoneLogin();
    await until(tester, find.text('Use recovery code'));
    await protectedStatus(403);
    final nextCounter = DateTime.now().millisecondsSinceEpoch ~/ 30000;
    final acceptedCounter = nextCounter > counter ? nextCounter : counter + 1;
    final acceptedCode = authenticatorCode(secret, acceptedCounter);
    await tester.enterText(find.byType(TextField), acceptedCode);
    await press(tester, find.text('Verify'));
    await until(tester, find.byType(PersonSearchScreen));
    await protectedStatus(200);
    await logOut(tester);
    await phoneLogin();
    await until(tester, find.text('Use recovery code'));
    await tester.enterText(find.byType(TextField), acceptedCode);
    await press(tester, find.text('Verify'));
    await until(tester, find.text('Verification failed. Check the code or retry later.'));
    await protectedStatus(403);
    await press(tester, find.text('Use recovery code'));
    await tester.enterText(find.byType(TextField), codes[0]);
    await press(tester, find.text('Verify'));
    await until(tester, find.byType(PersonSearchScreen));
    await protectedStatus(200);
    debugPrint('[MFA DEVICE] Fresh phone login denied before verification; authenticator replay rejected and recovery granted access');

    await logOut(tester);
    await phoneLogin();
    await until(tester, find.text('Use recovery code'));
    await press(tester, find.text('Use recovery code'));
    await tester.enterText(find.byType(TextField), codes[0]);
    await press(tester, find.text('Verify'));
    await until(tester, find.text('Verification failed. Check the code or retry later.'));
    await protectedStatus(403);
    await tester.enterText(find.byType(TextField), codes[1]);
    await press(tester, find.text('Verify'));
    await until(tester, find.byType(PersonSearchScreen));
    final restored = GenealogyApiService();
    addTearDown(restored.dispose);
    expect(await restored.restoreSession(), isTrue);
    final proof = await restored.requestJson('/auth/mfa/status');
    expect(proof['verified'], isTrue);
    await restored.logout();
    expect(await SecureSessionStore().read(), isNull);
    debugPrint('[MFA DEVICE] Used recovery code rejected; separate code and encrypted-session refresh proof passed');
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('Member deletes account through real UI, revokes all sessions and preserves genealogy', (tester) async {
    // A failed preceding claim journey must not invalidate deletion's preconditions.
    // Provision only synthetic genealogy through the same real authorized APIs.
    const deletionPhone = '+9779847100096';
    final adminFixture = await reviewerLogin('+9779800000001');
    final verifierFixture = await reviewerLogin('+9779800000002');
    final branchId = (await api('/genealogy/people/$rootId', token: adminFixture))['branchId'];
    Future<String> fictionalPerson(String label, int generation) async {
      final person = await api('/genealogy/people', token: adminFixture, data: {
        'names': [{'language': 'en', 'firstName': label, 'lastName': 'Adhikari',
          'fullName': '$label Adhikari', 'isPrimary': true}],
        'gender': 'OTHER', 'livingStatus': 'LIVING', 'generation': generation,
        'branchId': branchId, 'allowDuplicateOverride': true,
        'justificationReason': 'Isolated synthetic account-deletion acceptance fixture',
      });
      return person['id'] as String;
    }
    final deletionParent = await fictionalPerson('Fictional deletion parent', 2);
    final deletionRoot = await fictionalPerson('Fictional deletion member', 3);
    final deletionChild = await fictionalPerson('Fictional deletion child', 4);
    await api('/genealogy/people/$deletionRoot/parents', token: adminFixture,
      data: {'parentId': deletionParent, 'parentType': 'BIOLOGICAL'});
    await api('/genealogy/people/$deletionChild/parents', token: adminFixture,
      data: {'parentId': deletionRoot, 'parentType': 'BIOLOGICAL'});
    final fixtureOwner = await reviewerLogin(deletionPhone);
    final claim = await api('/claims', token: fixtureOwner, data: {
      'targetPersonId': deletionRoot, 'relationshipDescription': 'Fictional independently reviewed deletion identity',
      'statementOfTruth': true,
    });
    await api('/claims/${claim['id']}/tier1-review', token: verifierFixture,
      data: {'decision': 'VOUCHED', 'notes': 'Independent synthetic deletion review'});
    final approval = await api('/claims/${claim['id']}/tier2-review', token: adminFixture,
      data: {'decision': 'APPROVED', 'notes': 'Separate synthetic final deletion review'});
    expect(approval['claim']['status'], 'APPROVED');
    final approved = await api('/claims/${claim['id']}', token: fixtureOwner);
    expect(approved['status'], 'APPROVED');
    expect(approved['tier1ReviewedBy'], isNot(approved['tier2ReviewedBy']));
    expect((await api('/profile/me', token: fixtureOwner))['personId'], deletionRoot);
    await SecureSessionStore().clear();
    final observer = CaptureDeletionChallengeClient();
    final service = GenealogyApiService(client: observer);
    addTearDown(service.dispose);
    final independentToken = await reviewerLogin(deletionPhone);
    await tester.pumpWidget(KashyapApp(apiService: service));
    await until(tester, find.byKey(const Key('sign-in-phone')));
    await api('/auth/test-clear-cooldown', data: {'phoneNumber':deletionPhone});
    await tester.enterText(find.byKey(const Key('sign-in-phone')), deletionPhone);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byKey(const Key('sign-in-code')));
    final otp = await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(deletionPhone)}');
    await tester.enterText(find.byKey(const Key('sign-in-code')), otp['otp'] as String);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byType(PersonSearchScreen));
    expect((await service.getMyProfile())['personId'], deletionRoot);
    final oldToken = service.authToken!;
    expect((await api('/profile/me',token:independentToken))['personId'],deletionRoot);
    await menuPage(tester, 'Settings', 'Profile privacy');
    await press(tester, find.byKey(const Key('account-deletion-open')));
    await until(tester, find.byType(AccountDeletionScreen));
    await press(tester, find.byKey(const Key('deletion-request')));
    await until(tester, find.byKey(const Key('deletion-code')));
    expect(observer.deletionOtp, matches(RegExp(r'^\d{6}$')));
    await tester.enterText(find.byKey(const Key('deletion-code')), observer.deletionOtp!);
    expect(tester.widget<ElevatedButton>(find.byKey(const Key('deletion-submit'))).onPressed,isNull);
    await press(tester, find.byKey(const Key('deletion-confirm')));
    await press(tester, find.byKey(const Key('deletion-submit')));
    await until(tester, find.textContaining('Your account is deleted. The family tree is safe.'));
    expect(service.authToken,isNull);
    expect(await SecureSessionStore().read(),isNull);
    expect(await SecureChatOutboxStore().read(),isNull);
    for(final token in [fixtureOwner,oldToken,independentToken]) {
      final response = await http.get(Uri.parse('$base/profile/me'),headers:{'Authorization':'Bearer $token'});
      expect(response.statusCode,401);
    }
    final admin = await reviewerLogin('9800000001');
    final retained = await api('/genealogy/people/$deletionRoot',token:admin);
    // The account can still be recovered for 30 days (ACCOUNT_DELETION_GRACE_DAYS), so the link stays until
    // the deletion worker runs. API integration tests cover the unlink after the grace period.
    expect(retained['id'],deletionRoot);expect(retained['isClaimed'],isTrue);
    final reader = GenealogyApiService(baseUrl:base)..setAuthToken(admin);
    addTearDown(reader.dispose);
    final preservedTree = await reader.getTree(deletionRoot);
    expect(preservedTree.ancestors.any((p) => p.id == deletionParent),isTrue);
    expect(preservedTree.children.any((p) => p.id == deletionChild),isTrue);
    await until(tester,find.byKey(const Key('sign-in-phone')));
    debugPrint('[ACCOUNT DELETE DEVICE] Real OTP confirmation, two revoked sessions, cleared secure stores and retained genealogy verified');
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes:3)));

  testWidgets('Member initiates private dispute by Person, sees both terminal decisions and retained genealogy', (tester) async {
    final tier1 = await reviewerLogin('+9779800000002');
    final admin = await reviewerLogin('+9779800000001');
    final owner = await reviewerLogin('+9779847100087');
    final branch = (await api('/genealogy/people/$rootId',token:admin))['branchId'];
    final target = await api('/genealogy/people',token:admin,data:{
      'names':[{'language':'ne','firstName':'काल्पनिक विवाद','lastName':'अधिकारी','fullName':'काल्पनिक विवाद अधिकारी','isPrimary':true},
        {'language':'en','firstName':'Fictional device dispute','lastName':'Adhikari','fullName':'Fictional device dispute Adhikari','isPrimary':true}],
      'gender':'MALE','livingStatus':'LIVING','generation':3,'birthYearBs':2040,'branchId':branch,
      'justificationReason':'Synthetic device dispute acceptance only','allowDuplicateOverride':true,
    });
    final claim = await api('/claims',token:owner,data:{'targetPersonId':target['id'],'relationshipDescription':'Fictional independently reviewed identity','statementOfTruth':true});
    await api('/claims/${claim['id']}/tier1-review',token:tier1,data:{'decision':'VOUCHED','notes':'Independent synthetic review'});
    await api('/claims/${claim['id']}/tier2-review',token:admin,data:{'decision':'APPROVED','notes':'Separate synthetic final review'});
    // The earlier MFA journey promotes/enrolls ...0088. A fresh ordinary
    // challenger must not inherit that authority account or its MFA requirement.
    const challengerPhone='+9779847100086';
    await api('/auth/test-clear-cooldown',data:{'phoneNumber':challengerPhone});
    final challenge=await api('/auth/otp/request',data:{'phoneNumber':challengerPhone});
    final code=await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(challengerPhone)}');
    final transport=LoseFirstDisputeResponseClient();
    final service=GenealogyApiService(client:transport);
    await service.verifyOtp(challenge['otpSessionId'] as String,code['otp'] as String);
    final challengerAccount=await service.requestJson('/auth/me');
    expect((challengerAccount['roles'] as List).map((item)=>item['role']).toList(),['REGISTERED_USER']);
    final challengerMfa=await service.requestJson('/auth/mfa/status');
    expect(challengerMfa['required'],isFalse);expect(challengerMfa['eligible'],isFalse);expect(challengerMfa['enrolled'],isFalse);
    // Default VERIFIED_COMMUNITY correctly denies an unverified outsider. Only
    // this synthetic owner explicitly publishes its own fixture for the positive path.
    final hidden=await http.get(Uri.parse('$base/genealogy/people/${target['id']}'),headers:{'Authorization':'Bearer ${service.authToken}'});
    expect(hidden.statusCode,403);
    final consent=await http.put(Uri.parse('$base/profile/privacy'),headers:{'Content-Type':'application/json','Authorization':'Bearer $owner'},
      body:jsonEncode({'profileVisibility':'PUBLIC','contactVisibility':'PRIVATE','addressVisibility':'PRIVATE','dobVisibility':'PRIVATE'}));
    expect(consent.statusCode,200);
    final visible=await service.getPerson(target['id'] as String);expect(visible.isClaimed,isTrue);expect(visible.claimedByUserId,isNull);

    addTearDown(()async{try{await service.logout();}finally{service.dispose();}});
    await tester.pumpWidget(MaterialApp(home:PersonDetailScreen(personId:target['id'] as String,apiService:service)));
    await until(tester,find.byTooltip('Wrong person linked'));
    await press(tester,find.byTooltip('Wrong person linked'));
    await until(tester,find.byKey(const ValueKey('dispute-reason')));
    for(final decision in ['DISMISSED','RESOLVED']){
      final scroll=find.descendant(of:find.byType(MemberDisputesScreen),matching:find.byType(Scrollable)).first;
      tester.state<ScrollableState>(scroll).position.jumpTo(0);await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('dispute-reason')),'Fictional device dispute $decision');
      await tickDisputeConfirmation(tester);
      final submit=find.text(disputeLabels()['submit']!);
      await tester.scrollUntilVisible(submit,200,scrollable:scroll);
      final send=find.ancestor(of:submit,matching:find.byType(ElevatedButton));
      await until(tester,send,ready:()=>tester.widget<ElevatedButton>(send).onPressed!=null);
      await press(tester,submit);
      if(decision=='DISMISSED'){
        await until(tester,find.text(disputeLabels()['resolve']!));
        expect(service.hasPendingDispute,isTrue);
        final confirmation=find.byKey(const ValueKey('dispute-close-confirm'));
        await until(tester,confirmation,ready:()=>tester.widget<CheckboxListTile>(confirmation).onChanged!=null);
        await press(tester,confirmation);
        expect(tester.widget<CheckboxListTile>(confirmation).value,isTrue);
        final recovery=find.widgetWithText(OutlinedButton,disputeLabels()['resolve']!);
        await until(tester,recovery,ready:()=>tester.widget<OutlinedButton>(recovery).onPressed!=null);
        await press(tester,recovery);
      }

      // The native HTTP/storage acknowledgement and subsequent history GET
      // outlive a single pump. Do not drag a lazy list for an absent row while
      // that transition is still running; require the immutable intent to be
      // confirmed, then settle the visible loading indicator at the list top.
      final acknowledgementDeadline=DateTime.now().add(const Duration(seconds:30));
      while(service.hasPendingDispute&&DateTime.now().isBefore(acknowledgementDeadline)){
        await tester.pump(const Duration(milliseconds:100));
      }
      debugPrint('[MEMBER DISPUTE BOUNDARY] submissionStatus=${transport.submissionStatus} resolutionStatus=${transport.resolutionStatus} responseMatchesIntent=${transport.resolutionMatchesIntent} pending=${service.hasPendingDispute}');
      expect(service.hasPendingDispute,isFalse,reason:'The original dispute must have an authoritative acknowledgement');
      tester.state<ScrollableState>(scroll).position.jumpTo(0);await tester.pump();
      await until(tester,find.byKey(const ValueKey('dispute-reason')));
      expect(find.text(disputeLabels()['unavailable']!),findsNothing);
      final status=find.text(disputeStatuses()['OPEN']!);
      await tester.scrollUntilVisible(status,200,scrollable:scroll);
      await until(tester,status);
      expect(service.hasPendingDispute,isFalse);
      final owned=await api('/claims/disputes/mine',token:service.authToken);
      final open=(owned['items'] as List).singleWhere((item)=>item['status']=='OPEN');
      expect(open.containsKey('claimId'),isFalse);expect(open.containsKey('disputantUserId'),isFalse);
      final notes='Independent fictional $decision decision';
      await api('/claims/disputes/${open['id']}/resolve',token:admin,data:{'decision':decision,'notes':notes});
      final refresh=find.text(disputeLabels()['refresh']!);
      await tester.scrollUntilVisible(refresh,-200,scrollable:scroll);await press(tester,refresh);
      await tester.scrollUntilVisible(find.text(notes),200,scrollable:scroll);
      await until(tester,find.text(notes));expect(find.text(disputeStatuses()[decision]!),findsOneWidget);
      final ownerProfile=await api('/profile/me',token:owner);
      expect(ownerProfile['personId'],decision=='DISMISSED'?target['id']:isNull);
      expect((await api('/genealogy/people/${target['id']}',token:admin))['id'],target['id']);
    }
    final scroll=find.descendant(of:find.byType(MemberDisputesScreen),matching:find.byType(Scrollable)).first;
    tester.state<ScrollableState>(scroll).position.jumpTo(0);await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('dispute-reason')),'Fictional unavailable claim closure');
    await tickDisputeConfirmation(tester);
    final submit=find.text(disputeLabels()['submit']!);await tester.scrollUntilVisible(submit,200,scrollable:scroll);
      final send=find.ancestor(of:submit,matching:find.byType(ElevatedButton));
      await until(tester,send,ready:()=>tester.widget<ElevatedButton>(send).onPressed!=null);await press(tester,submit);
    await until(tester,find.text(disputeLabels()['resolve']!));expect(service.hasPendingDispute,isTrue);
    final lateBody=Map<String,dynamic>.from(transport.lastSubmission!);
    final confirmation=find.byKey(const ValueKey('dispute-close-confirm'));
    await until(tester,confirmation,ready:()=>tester.widget<CheckboxListTile>(confirmation).onChanged!=null);
    await press(tester,confirmation);
    expect(tester.widget<CheckboxListTile>(confirmation).value,isTrue);
    final recovery=find.widgetWithText(OutlinedButton,disputeLabels()['resolve']!);
    await until(tester,recovery,ready:()=>tester.widget<OutlinedButton>(recovery).onPressed!=null);
    await press(tester,recovery);
    await until(tester,find.textContaining('The message was removed'));expect(service.hasPendingDispute,isFalse);
    final late=await http.post(Uri.parse('$base/claims/people/${target['id']}/dispute'),headers:{'Content-Type':'application/json','Authorization':'Bearer ${service.authToken}'},body:jsonEncode(lateBody));
    expect(late.statusCode,409);expect(((await api('/claims/disputes/mine',token:service.authToken))['items'] as List).length,2);
    debugPrint('[MEMBER DISPUTE DEVICE] Real Person initiation, lost-response recovery, independent decisions, permanent closure and retained genealogy verified');
    await tester.pumpWidget(const SizedBox.shrink());
  },timeout:const Timeout(Duration(minutes:3)));

}
