import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/services/family_code_photo.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/family_code.dart';
import 'package:kashyap_mobile/widgets/qr_picture.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);
  testWidgets('NEXT-54 QR is available before and after issuing a code',
      (tester) async {
    var issues = 0;
    Map<String, Object> issued({bool secret = false}) => {
          'id': 'fictional-code',
          'useCount': 0,
          'expiresAt': DateTime.now()
              .add(const Duration(days: 1))
              .toUtc()
              .toIso8601String(),
          if (secret) 'code': 'ABCD-2345',
        };
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((r) async {
          if (r.url.path == '/capabilities') {
            return jsonResponse({'familyCodes': true, 'familyCodeJoin': true});
          }
          if (r.url.path == '/profile/me') {
            return jsonResponse({'personId': 'fictional-person'});
          }
          if (r.url.path == '/families/mine') {
            return jsonResponse({
              'families': [
                {
                  'familyId': 'fictional-family',
                  'nameEnglish': 'Example family',
                  'isActive': true
                }
              ]
            });
          }
          if (r.url.path == '/genealogy/family-codes' && r.method == 'POST') {
            issues++;
            return jsonResponse(issued(secret: true));
          }
          if (r.url.path == '/genealogy/family-codes/mine') {
            return jsonResponse({
              'items': [if (issues > 0) issued()]
            });
          }
          return jsonResponse({}, 404);
        }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await pumpSmall(tester, AccessInviteScreen(api: api),
        language: 'en', dark: false, width: 390, scale: 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-code-share-qr')), findsOneWidget);
    await picture(tester, 'next-54-ready');
    final shareRect =
        tester.getRect(find.byKey(const Key('access-invite-share')));
    final qrRect =
        tester.getRect(find.byKey(const Key('family-code-share-qr')));
    expect(qrRect.top - shareRect.bottom, greaterThanOrEqualTo(12));
    final show = find.byKey(const Key('family-code-show'));
    await tester.ensureVisible(show);
    await tester.tap(show);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-code-share-qr')), findsOneWidget);
    expect(issues, 1);
    await tester.ensureVisible(find.byKey(const Key('family-code-share-qr')));
    await tester.tap(find.byKey(const Key('family-code-share-qr')));
    await tester.pumpAndSettle();
    expect(find.text('Example family'), findsOneWidget);
    expect(issues, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await pumpSmall(tester, AccessInviteScreen(api: api),
        language: 'en', dark: false, width: 390, scale: 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-code-share-qr')), findsOneWidget);
  });

  for (final look in looks) {
    testWidgets('NEXT-51 QR picture ${look.name} at 320px 2x', (tester) async {
      await pumpSmall(
          tester,
          const Scaffold(
              body: SingleChildScrollView(
                  child: FamilyCodePictureCard(
                      code: 'ABCD-2345', familyName: 'Example family'))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'next-51-family-qr-${look.name}');
    });
  }

  test(
      'NEXT-51 QR accepts only a complete family code, never an in-person link',
      () {
    expect(familyCodeQrPayload('ABCD-2345'), 'ABCD2345');
    expect(familyCodeQrPayload('abcd2345'), 'ABCD2345');
    expect(familyCodeQrPayload('https://example.test/ABCD2345'), isNull);
    expect(familyCodeQrPayload('kashyapfamily://qr#${'A' * 43}'), isNull);
    expect(familyCodeQrPayload('not a code'), isNull);
  });
  testWidgets(
      'NEXT-51 gallery in-person QR is refused before any server request',
      (tester) async {
    final requests = <String>[];
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((r) async {
          requests.add(r.url.path);
          return jsonResponse({}, 404);
        }));
    addTearDown(api.dispose);
    await pumpSmall(
        tester,
        EnterFamilyCodeScreen(
            api: api,
            pickQrPhoto: () async => 'kashyapfamily://qr#${'A' * 43}'),
        language: 'en',
        dark: true);
    await tester.ensureVisible(find.byKey(const Key('fcjoin-gallery')));
    await tester.tap(find.byKey(const Key('fcjoin-gallery')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'This is not a family code. Ask your relative for a family code.'),
        findsOneWidget);
    expect(requests, isEmpty);
  });
  testWidgets('NEXT-51 no QR gives the gallery retry instruction',
      (tester) async {
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async => jsonResponse({}, 404)));
    addTearDown(api.dispose);
    await pumpSmall(
        tester, EnterFamilyCodeScreen(api: api, pickQrPhoto: () async => ''),
        language: 'en', dark: false);
    await tester.ensureVisible(find.byKey(const Key('fcjoin-gallery')));
    await tester.tap(find.byKey(const Key('fcjoin-gallery')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'No QR code in this photo. Try another photo or type the code.'),
        findsOneWidget);
  });
  testWidgets(
      'NEXT-51 rotated QR photo decodes locally and oversized bytes are refused',
      (tester) async {
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(Colors.white, BlendMode.src);
      canvas.translate(400, 0);
      canvas.rotate(1.5707963267948966);
      QrPainter('ABCD-2345').paint(canvas, const Size(400, 400));
      final picture = recorder.endRecording();
      final image = await picture.toImage(400, 400);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      expect(
          await decodeFamilyCodePhoto(data!.buffer.asUint8List()), 'ABCD-2345');
      await expectLater(decodeFamilyCodePhoto(Uint8List(5 * 1024 * 1024 + 1)),
          throwsFormatException);
    });
  });
  for (final join in [true, false]) {
    testWidgets(
        'NEXT-51 picture warning follows familyCodeJoin=$join and shares PNG',
        (tester) async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('kashyap/share');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await pumpSmall(
          tester,
          Scaffold(
              body: FamilyCodePictureButton(
                  code: 'ABCD-2345',
                  familyName: 'Example family',
                  familyCodeJoin: join)),
          language: 'en',
          dark: true);
      await tester.tap(find.byKey(const Key('family-code-share-qr')));
      await tester.pumpAndSettle();
      expect(find.textContaining('People with this code can see the names'),
          join ? findsOneWidget : findsNothing);
      expect(
          tester.widget<QrPicture>(find.byType(QrPicture)).data, 'ABCD-2345');
      expect(find.text('Example family'), findsOneWidget);
      final button = find.byKey(const Key('family-code-picture-send'));
      await tester.ensureVisible(button);
      // Drawing the picture is real work, outside the test's own clock.
      await tester.runAsync(() async {
        await tester.tap(button);
        for (var i = 0; i < 100 && calls.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(calls.single.method, 'shareImage');
      expect((calls.single.arguments as Map)['memoryOnly'], isTrue);
      expect((calls.single.arguments as Map)['bytes'], isA<Uint8List>());
    });
  }
}
