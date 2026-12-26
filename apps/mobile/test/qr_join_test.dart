import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/qr_show_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/qr_scan_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/qr_join.dart';
import 'package:kashyap_mobile/widgets/invite_relative.dart';
import 'package:kashyap_mobile/widgets/qr_camera.dart';
import 'package:kashyap_mobile/widgets/qr_picture.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

final secret = 'Ab_-${'x' * 39}';
final link = 'kashyapfamily://qr#$secret';
const sita = {'nameNe': 'सीता काल्पनिक', 'nameEn': 'Sita Fictional'};
const hari = {'nameNe': 'हरि काल्पनिक', 'nameEn': 'Hari Fictional'};

/// A made-up server: Hari may show a code for Sita.
class Server {
  Server({this.on = true, this.signedIn = false, this.needsEmail = false});

  bool on, needsEmail;
  final bool signedIn;
  String status = 'OPEN';
  int? minimumAge;
  http.Response? Function(http.Request request)? override;
  final requests = <http.Request>[];
  final store = MemorySessionStore();

  List<http.Request> to(String path) =>
      requests.where((r) => r.url.path == path).toList();

  late final GenealogyApiService api = () {
    final api = GenealogyApiService(
        sessionStore: store,
        client: MockClient((request) async {
          requests.add(request);
          final special = override?.call(request);
          if (special != null) return special;
          switch (request.url.path) {
            case '/capabilities':
              return jsonResponse({'relativeInvites': true, 'qrJoin': on});
            case '/qr-join':
              return on
                  ? jsonResponse({'on': true})
                  : jsonResponse({'message': 'Not found'}, 404);
            case '/qr-join/me':
              return jsonResponse({'needsEmail': needsEmail});
            case '/qr-join/codes':
              return jsonResponse(
                  {'id': 'code', 'link': link, 'expiresInSeconds': 300}, 201);
            case '/qr-join/codes/code':
              return jsonResponse({
                'status': status,
                if (status == 'JOINED')
                  'joined': {'account': null, 'undoSecondsLeft': 600},
              });
            case '/qr-join/codes/code/cancel':
              return jsonResponse({'status': 'CLOSED'});
            case '/qr-join/codes/code/undo':
              return jsonResponse({'status': 'UNDONE'});
            case '/qr-join/open' || '/qr-join/member/open':
              return jsonResponse({
                'person': sita,
                'inviter': hari,
                'minimumAge': minimumAge
              });
            case '/qr-join/accept':
              return jsonResponse(
                  {'accessToken': 'access-qr', 'refreshToken': 'refresh-qr'},
                  201);
            case '/qr-join/member/accept':
              return jsonResponse({'status': 'JOINED'}, 201);
          }
          return jsonResponse({'message': 'Raw server text'}, 404);
        }));
    final claims = base64Url.encode(utf8.encode(jsonEncode({'sub': 'hari-account'})));
    if (signedIn) api.setAuthToken('x.$claims.y');
    addTearDown(api.dispose);
    return api;
  }();
}

Future<void> show(WidgetTester tester, Widget home,
    {String language = 'en',
    bool dark = false,
    double width = 390,
    double height = 844,
    double scale = 1.3}) async {
  await pumpSmall(tester, home,
      language: language,
      dark: dark,
      width: width,
      height: height,
      scale: scale);
  await settle(tester);
}

/// Some pages keep a clock running, so this pumps rather than settles.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> press(WidgetTester tester, String key) async {
  final button = find.byKey(Key(key));
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await settle(tester);
}

/// A camera that reads [text] at once, or says [problem].
QrCameraBuilder camera({String? text, QrCameraProblem? problem}) =>
    (onText, onProblem) => Builder(builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (problem != null) onProblem(problem);
            if (text != null) onText(text);
          });
          return const ColoredBox(color: Colors.black);
        });

Widget scan(Server server,
        {String? text, QrCameraProblem? problem, VoidCallback? onJoined}) =>
    QrScanScreen(
        api: server.api,
        onJoined: onJoined ?? () {},
        camera: camera(text: text, problem: problem));

class SheetOpener extends StatelessWidget {
  const SheetOpener(this.server, {super.key});
  final Server server;

  @override
  Widget build(BuildContext context) => Scaffold(
      body: Center(
          child: TextButton(
              key: const Key('open-sheet'),
              onPressed: () => showInviteRelative(context,
                  api: server.api,
                  personId: 'sita',
                  name: Localizations.localeOf(context).languageCode == 'ne'
                      ? sita['nameNe']!
                      : sita['nameEn']!),
              child: const Text('Invite'))));
}

void main() {
  setUpAll(loadFonts);

  test('the drawn code is read back by the reader, and only our links count',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const size = 240;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
    QrPainter(link).paint(canvas, const Size(240, 240));
    final image = await recorder.endRecording().toImage(size, size);
    final rgba = (await image.toByteData())!;
    final grey = Uint8List.fromList(
        [for (var i = 0; i < size * size; i++) rgba.getUint8(i * 4)]);
    final text =
        readQr((bytes: grey, width: size, height: size, stride: size));
    expect(text, link);
    expect(qrTokenIn(text), secret);
    for (final other in [
      'https://join.example.test/qr#$secret',
      'kashyapfamily://qr?t=$secret',
      'kashyapfamily://qr#${secret}x',
      'kashyapfamily://qr#short',
      null,
    ]) {
      expect(qrTokenIn(other), isNull, reason: '$other');
    }
    expect(
        readQr((
          bytes: Uint8List(100),
          width: 10,
          height: 10,
          stride: 10,
        )),
        isNull);
  });

  for (final look in looks) {
    for (final width in [320.0, 390.0]) {
      final tag = '${look.name}-${width.toInt()}';
      final ne = look.language == 'ne';
      final person = ne ? sita['nameNe']! : sita['nameEn']!;

      testWidgets('inviter: sheet, code, who joined, undo ($tag)',
          (tester) async {
        final server = Server(signedIn: true);
        await show(tester, SheetOpener(server),
            language: look.language, dark: look.dark, width: width);
        await press(tester, 'open-sheet');
        expect(find.byKey(const Key('invite-qr')), findsOneWidget);
        expect(find.textContaining(ne ? 'इमेलबाट' : 'Link with'), findsNothing);
        await picture(tester, '1-invite-$tag');
        await press(tester, 'invite-qr');
        expect(find.byKey(const Key('qr-picture')), findsOneWidget);
        expect(find.textContaining(person), findsWidgets);
        expect(find.textContaining(secret), findsNothing);
        expect(jsonDecode(server.to('/qr-join/codes').single.body),
            {'personId': 'sita'});
        await picture(tester, '2-show-$tag');
        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await settle(tester);
        await picture(tester, '2-show-end-$tag');

        server.status = 'JOINED';
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
        expect(find.byKey(const Key('qr-undo')), findsOneWidget);
        await picture(tester, '3-joined-$tag');
        await press(tester, 'qr-undo');
        await press(tester, 'qr-undo-yes');
        expect(server.to('/qr-join/codes/code/undo'), hasLength(1));
        await picture(tester, '4-undone-$tag');
        expect(tester.takeException(), isNull);
      });

      testWidgets('newcomer: from the first page to in ($tag)',
          (tester) async {
        final server = Server()..minimumAge = 18;
        var joined = 0;
        QrScanScreen.testCamera = camera(text: link);
        addTearDown(() => QrScanScreen.testCamera = null);
        await show(tester,
            SignInScreen(apiService: server.api, onSignedIn: () => joined++),
            language: look.language, dark: look.dark, width: width);
        await tester.ensureVisible(find.byKey(const Key('sign-in-scan-qr')));
        await settle(tester);
        await picture(tester, '5-first-page-$tag');
        await press(tester, 'sign-in-scan-qr');
        expect(server.to('/qr-join/open'), isEmpty);
        await picture(tester, '6-before-camera-$tag');
        await press(tester, 'qr-start');
        final open = server.to('/qr-join/open').single;
        expect(jsonDecode(open.body), {'token': secret});
        expect(open.url.toString(), isNot(contains(secret)));
        expect(find.text(person), findsOneWidget);
        await picture(tester, '7-question-$tag');
        // Not before they say they are old enough.
        await press(tester, 'qr-yes');
        expect(server.to('/qr-join/accept'), isEmpty);
        await press(tester, 'qr-age');
        await press(tester, 'qr-yes');
        final body = jsonDecode(server.to('/qr-join/accept').single.body);
        expect(body['token'], secret);
        expect(body['ofAge'], true);
        expect(server.api.authToken, 'access-qr');
        expect(server.store.value, contains('refresh-qr'));
        await picture(tester, '8-in-$tag');
        await press(tester, 'qr-enter');
        expect(joined, 1);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('refused camera and the other dead ends (${look.name})',
        (tester) async {
      Future<void> at(Server server, String name,
          {String? text, QrCameraProblem? problem}) async {
        await show(tester, scan(server, text: text, problem: problem),
            language: look.language, dark: look.dark, width: 320);
        await press(tester, 'qr-start');
        await picture(tester, '9-$name-${look.name}-320');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }

      await at(Server(), 'camera-refused', problem: QrCameraProblem.denied);
      await at(Server(), 'no-camera', problem: QrCameraProblem.unavailable);
      await at(Server(), 'other-code', text: 'https://example.test');
      await at(
          Server()
            ..override = (r) => r.url.path == '/qr-join/open'
                ? jsonResponse({'errorCode': 'QR_CODE_UNAVAILABLE'}, 404)
                : null,
          'code-gone',
          text: link);
      await at(
          Server(signedIn: true)
            ..override = (r) => r.url.path == '/qr-join/member/open'
                ? jsonResponse({'errorCode': 'ALREADY_IN_FAMILY'}, 409)
                : null,
          'already-in',
          text: link);
    });
  }

  testWidgets('a refused camera says why and offers the link instead',
      (tester) async {
    final server = Server();
    await show(tester, scan(server, problem: QrCameraProblem.denied));
    await press(tester, 'qr-start');
    expect(find.text('The camera is not allowed'), findsOneWidget);
    expect(find.textContaining('invitation link'), findsOneWidget);
    expect(find.byKey(const Key('qr-start')), findsOneWidget);
    expect(server.requests, isEmpty);
  });

  testWidgets('another code goes nowhere', (tester) async {
    final server = Server();
    await show(tester, scan(server, text: 'https://example.test/x'));
    await press(tester, 'qr-start');
    expect(find.text('This is not a family code'), findsOneWidget);
    expect(server.requests, isEmpty);
  });

  testWidgets('signed in without a place, the same account is joined',
      (tester) async {
    final server = Server(signedIn: true);
    await show(tester, scan(server, text: link));
    await press(tester, 'qr-start');
    await press(tester, 'qr-yes');
    expect(server.to('/qr-join/member/accept'), hasLength(1));
    expect(server.to('/qr-join/accept'), isEmpty);
    expect(server.api.authToken, startsWith('x.'));
    expect(server.api.joinedByCode.value, 1);
    expect(find.text('You are in the family'), findsOneWidget);
  });

  testWidgets('the code renews, then ends, and leaving takes it back',
      (tester) async {
    final server = Server(signedIn: true);
    var now = DateTime(2030);
    await show(
        tester,
        QrShowScreen(
            api: server.api,
            personId: 'sita',
            name: 'Sita Fictional',
            now: () => now));
    expect(find.text('5:00 left'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(seconds: 301));
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }
    expect(server.to('/qr-join/codes'), hasLength(3));
    expect(server.to('/qr-join/codes/code/cancel'), hasLength(3));
    expect(find.text('The time for the code is over'), findsOneWidget);
    expect(find.byKey(const Key('qr-picture')), findsNothing);
    await show(tester, const SizedBox());
    expect(server.to('/qr-join/codes/code/cancel'), hasLength(3));

    await show(
        tester,
        QrShowScreen(
            api: server.api, personId: 'sita', name: 'Sita Fictional'));
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(server.to('/qr-join/codes/code/cancel'), hasLength(4));
  });

  testWidgets('with no answer when the time ends, a join is still found',
      (tester) async {
    final server = Server(signedIn: true);
    var now = DateTime(2030);
    var offline = true;
    server.override = (r) => offline && r.url.path == '/qr-join/codes/code'
        ? jsonResponse({'message': 'Unreachable'}, 503)
        : null;
    await show(
        tester,
        QrShowScreen(
            api: server.api,
            personId: 'sita',
            name: 'Sita Fictional',
            now: () => now));
    now = now.add(const Duration(seconds: 301));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(server.to('/qr-join/codes'), hasLength(1));
    offline = false;
    server.status = 'JOINED';
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const Key('qr-undo')), findsOneWidget);
  });

  testWidgets('switched off, nothing of it is shown', (tester) async {
    final out = Server(on: false);
    await show(
        tester, SignInScreen(apiService: out.api, onSignedIn: () {}));
    expect(find.byKey(const Key('sign-in-scan-qr')), findsNothing);
    final member = Server(on: false, signedIn: true);
    await show(tester, SheetOpener(member));
    await press(tester, 'open-sheet');
    expect(find.byKey(const Key('invite-qr')), findsNothing);
    expect(find.byKey(const Key('invite-share')), findsOneWidget);
  });

  testWidgets('the link is still there beside the code', (tester) async {
    final server = Server(signedIn: true);
    await show(tester, SheetOpener(server));
    await press(tester, 'open-sheet');
    await press(tester, 'invite-link-only');
    expect(find.byKey(const Key('invite-share')), findsOneWidget);
    expect(server.to('/qr-join/codes'), isEmpty);
  });

  for (final look in looks) {
    testWidgets('settings asks for an email and warns at log out (${look.name})',
        (tester) async {
      final server = Server(signedIn: true, needsEmail: true);
      var out = 0;
      final ne = look.language == 'ne';
      await show(
          tester,
          SettingsScreen(api: server.api, onSignOut: () async => out++),
          language: look.language,
          dark: look.dark,
          width: 320);
      final row = find.byKey(const Key('settings-email'));
      await tester.scrollUntilVisible(row, 300,
          scrollable: find.byType(Scrollable).first);
      await settle(tester);
      expect(
          find.text(ne
              ? 'फेरि भित्र आउन इमेल जोड्नुहोस्'
              : 'Add an email so you can always get back in'),
          findsOneWidget);
      await picture(tester, '10-settings-${look.name}-320');
      final logout = find.byKey(const ValueKey('settings-logout'));
      await tester.scrollUntilVisible(logout, 300,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(logout);
      await settle(tester);
      expect(
          find.textContaining(ne ? 'फर्कन सकिँदैन' : 'cannot get back into it'),
          findsOneWidget);
      await picture(tester, '11-logout-warning-${look.name}-320');
      expect(out, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
