import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/event_card_preview_sheet.dart';
import 'package:kashyap_mobile/screens/events/event_text.dart';
import 'package:kashyap_mobile/services/event_card_image.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/event_share_card.dart';

/// Minimal valid 1x1 transparent PNG with authentic 8-byte PNG signature.
final Uint8List _samplePngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, //
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, //
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, //
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, //
  0x42, 0x60, 0x82,
]);

Map<String, dynamic> _fictionalEvent([
  Map<String, dynamic> extra = const <String, dynamic>{},
]) =>
    <String, dynamic>{
      'id': 'ev-fictional',
      'title': 'Fictional Family Gathering',
      'description': 'Private note must never appear on card',
      'location': 'Adhikari house, Bhaktapur',
      'audienceScope': 'COMMUNITY',
      'lifecycleState': 'ACTIVE',
      'startsAt': '2027-01-02T04:15:00Z',
      'myRsvp': 'GOING',
      'rsvpCounts': <String, int>{'going': 12, 'maybe': 3, 'declined': 1},
      'organizerPhone': '+977-9800000000',
      ...extra,
    };

Widget _app(
  Widget home, {
  String locale = 'en',
  double textScale = 1.0,
  bool disableAnimations = false,
}) =>
    MaterialApp(
      locale: Locale(locale),
      supportedLocales: const <Locale>[Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.theme,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: home,
    );

void _phone(WidgetTester tester, {double height = 800}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(360, height);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _openPreview(
  WidgetTester tester, {
  required Map<String, dynamic> event,
  String locale = 'en',
  double textScale = 1.0,
  bool disableAnimations = false,
  String? link,
  EventCardImageRenderer? imageRenderer,
}) async {
  late BuildContext hostContext;
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: Builder(
          builder: (context) {
            hostContext = context;
            return Center(
              child: FilledButton(
                key: const ValueKey('open-preview'),
                onPressed: () {
                  showEventCardPreview(
                    context,
                    event: event,
                    link: link,
                    imageRenderer: imageRenderer,
                  );
                },
                child: const Text('Open'),
              ),
            );
          },
        ),
      ),
      locale: locale,
      textScale: textScale,
      disableAnimations: disableAnimations,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('open-preview')));
  await tester.pumpAndSettle();
  expect(hostContext.mounted, isTrue);
}

void main() {
  test('hasValidPngSignature checks 8-byte PNG header strictly', () {
    expect(hasValidPngSignature(_samplePngBytes), isTrue);
    expect(
      hasValidPngSignature(Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0])),
      isFalse,
    );
    expect(hasValidPngSignature(Uint8List(0)), isFalse);
  });

  testWidgets('EventShareCard hides venue and link when absent and stays clean',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Center(
            child: EventShareCard(
              title: 'Fictional Gathering',
              dateLine: 'Sat, 2 Jan 2027 · 10:00 AM',
              brandName: 'Nepali Bansawali',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('event-card-date-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('event-card-venue-row')), findsNothing);
    expect(find.byKey(const ValueKey('event-card-link')), findsNothing);
    expect(find.text('Nepali Bansawali'), findsOneWidget);
    expect(tester.getSize(find.byType(EventShareCard)), const Size(360, 450));
  });

  testWidgets('EventShareCard renders venue and optional link when provided',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Center(
            child: EventShareCard(
              title: 'Fictional Gathering',
              dateLine: 'Sat, 2 Jan 2027',
              timeLine: '10:00 AM',
              venue: 'Fictional Community Hall, Bhaktapur',
              brandName: 'Nepali Bansawali',
              link: 'https://example.test/app',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('event-card-venue-row')), findsOneWidget);
    expect(find.text('10:00 AM'), findsOneWidget);
    expect(find.byKey(const ValueKey('event-card-link')), findsOneWidget);
    expect(find.text('https://example.test/app'), findsOneWidget);
  });

  for (final locale in <String>['en', 'ne']) {
    testWidgets(
      'EventShareCard handles long names at 360 wide with 1.5x text ($locale)',
      (tester) async {
        _phone(tester);
        final isNe = locale == 'ne';
        final longTitle = isNe
            ? 'काल्पनिक ठुलो पारिवारिक भेटघाट तथा वार्षिक शुभकामना आदानप्रदान कार्यक्रम भक्तपुर'
            : 'Very Long Fictional Annual Family Gathering and Reunion Celebration at the Old House';
        final longDate = isNe
            ? '१८ पुस २०८३ वि.सं. · शनि, २ जनवरी २०२७ · बिहान १०:०० · नेपाल समय'
            : 'Sat, 2 Jan 2027 · 10:00 AM · Nepal time · 18 Poush 2083 BS';
        final longVenue = isNe
            ? 'काल्पनिक अधिकारी परिवारको पुरानो घर, दरबार स्क्वायर, भक्तपुर नगरपालिका वडा नं. ३'
            : 'Fictional Adhikari Old Family House, Durbar Square Area, Bhaktapur Municipality Ward 3';
        final brand = isNe ? 'नेपाली वंशावली' : 'Nepali Bansawali';

        await tester.pumpWidget(
          _app(
            Scaffold(
              body: Center(
                child: EventShareCard(
                  title: longTitle,
                  dateLine: longDate,
                  timeLine: isNe ? 'बिहान १०:०० बजे' : '10:00 AM Nepal time',
                  venue: longVenue,
                  brandName: brand,
                  link: 'https://example.test/family-event-invitation',
                ),
              ),
            ),
            locale: locale,
            textScale: 1.5,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(brand), findsOneWidget);
      },
    );

    testWidgets(
      'EventCardPreviewSheet fits 360 wide at 1.5x text ($locale)',
      (tester) async {
        _phone(tester);
        final isNe = locale == 'ne';
        final event = _fictionalEvent(<String, dynamic>{
          'title': isNe
              ? 'काल्पनिक ठुलो पारिवारिक भेटघाट तथा वार्षिक शुभकामना आदानप्रदान कार्यक्रम'
              : 'Very Long Fictional Annual Family Gathering and Celebration at the Old House',
          'location': isNe
              ? 'काल्पनिक अधिकारी परिवारको पुरानो घर, भक्तपुर नगरपालिका'
              : 'Fictional Adhikari Old Family House, Bhaktapur Municipality',
        });

        await _openPreview(
          tester,
          event: event,
          locale: locale,
          textScale: 1.5,
          disableAnimations: true,
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('event-card-share-button')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('event-card-share-text-only')),
            findsOneWidget);
        expect(
          find.text(isNe ? 'नेपाली वंशावली' : 'Nepali Bansawali'),
          findsOneWidget,
        );
        expect(find.textContaining('Private note'), findsNothing);
        expect(find.textContaining('9800000000'), findsNothing);
        expect(find.textContaining('12'), findsNothing);
        expect(find.textContaining('Going'), findsNothing);
      },
    );
  }

  testWidgets('captureBoundaryPng renders real 1080x1350 PNG after photo decode',
      (tester) async {
    _phone(tester);
    final cardKey = GlobalKey();
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: cardKey,
              child: const EventShareCard(
                title: 'Fictional Gathering',
                dateLine: 'Sat, 2 Jan 2027 · 10:00 AM',
                venue: 'Fictional hall',
                brandName: 'Nepali Bansawali',
              ),
            ),
          ),
        ),
      ),
    );

    final element = tester.element(find.byType(EventShareCard));
    bool? decoded;
    await tester.runAsync(() async {
      decoded = await waitForEventCardPhoto(element);
    });
    await tester.pumpAndSettle();
    expect(decoded, isTrue);

    Uint8List? png;
    await tester.runAsync(() async {
      png = await captureBoundaryPng(cardKey);
    });
    expect(png, isNotNull);
    expect(hasValidPngSignature(png!), isTrue);
    expect(png!.length, lessThanOrEqualTo(eventCardMaxPngBytes));

    ui.Image? decodedImage;
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png!);
      final frame = await codec.getNextFrame();
      decodedImage = frame.image;
      codec.dispose();
    });
    expect(decodedImage, isNotNull);
    expect(decodedImage!.width, 1080);
    expect(decodedImage!.height, 1350);
    decodedImage!.dispose();
  });

  testWidgets(
      'preview sends PNG bytes and exact text only after tapping Share',
      (tester) async {
    _phone(tester);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));

    final event = _fictionalEvent();
    late String expectedText;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            expectedText =
                buildEventShareText(context, event, downloadUrl: '');
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openPreview(
      tester,
      event: event,
      imageRenderer: (_, __) async => _samplePngBytes,
    );

    // Nothing is sent before the user taps Share.
    expect(calls, isEmpty);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('event-card-share-text')))
          .data,
      expectedText,
    );

    final shareButton = find.byKey(const ValueKey('event-card-share-button'));
    await tester.ensureVisible(shareButton);
    await tester.tap(shareButton);
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'shareImage');
    final args = calls.single.arguments as Map<Object?, Object?>;
    expect(args['bytes'], _samplePngBytes);
    expect(args['text'], expectedText);
    expect(args['chooserTitle'], 'Share event');
  });

  testWidgets('text-only button invokes shareText without shareImage',
      (tester) async {
    _phone(tester);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));

    final event = _fictionalEvent(<String, dynamic>{'location': ''});
    await _openPreview(
      tester,
      event: event,
      imageRenderer: (_, __) async => _samplePngBytes,
    );

    expect(find.byKey(const ValueKey('event-card-venue-row')), findsNothing);
    final expectedText = tester
        .widget<Text>(find.byKey(const ValueKey('event-card-share-text')))
        .data!;
    expect(expectedText, isNot(contains('Venue:')));
    expect(expectedText, isNot(contains('Download:')));

    final textOnlyButton =
        find.byKey(const ValueKey('event-card-share-text-only'));
    await tester.ensureVisible(textOnlyButton);
    await tester.tap(textOnlyButton);
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'shareText');
    final args = calls.single.arguments as Map<Object?, Object?>;
    expect(args['text'], expectedText);
  });

  testWidgets('falls back to shareText when image creation returns null',
      (tester) async {
    _phone(tester);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));

    await _openPreview(
      tester,
      event: _fictionalEvent(),
      imageRenderer: (_, __) async => null,
    );

    final shareButton = find.byKey(const ValueKey('event-card-share-button'));
    await tester.ensureVisible(shareButton);
    await tester.tap(shareButton);
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'shareText');
    expect(find.byKey(const ValueKey('event-card-status')), findsOneWidget);
    expect(
      find.text('Could not share the picture. Opened as text instead.'),
      findsOneWidget,
    );
  });

  testWidgets('falls back to shareText when native shareImage throws',
      (tester) async {
    _phone(tester);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, (call) async {
      calls.add(call);
      if (call.method == 'shareImage') {
        throw PlatformException(
          code: 'SHARE_FAILED',
          message: 'Could not open share sheet',
        );
      }
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(inviteShareChannel, null));

    await _openPreview(
      tester,
      event: _fictionalEvent(),
      imageRenderer: (_, __) async => _samplePngBytes,
    );

    final shareButton = find.byKey(const ValueKey('event-card-share-button'));
    await tester.ensureVisible(shareButton);
    await tester.tap(shareButton);
    await tester.pumpAndSettle();

    expect(calls.map((c) => c.method).toList(), <String>[
      'shareImage',
      'shareText',
    ]);
    expect(find.byKey(const ValueKey('event-card-status')), findsOneWidget);
    expect(
      find.text('Could not share the picture. Opened as text instead.'),
      findsOneWidget,
    );
  });
  testWidgets('shared words carry the sender\'s time when away from Nepal',
      (tester) async {
    addTearDown(resetPhoneOffset);
    late BuildContext context;
    await tester.pumpWidget(_app(Builder(builder: (c) {
      context = c;
      return const SizedBox();
    })));
    phoneOffsetAt = (_) => const Duration(hours: -5);
    final away = buildEventShareText(context, _fictionalEvent());
    expect(away, contains('Nepal\u00A0time'));
    expect(away, contains('My time (UTC-5): 17 Poush · Fri 1 Jan, 11:15\u00A0PM'));
    expect(away, isNot(contains('Your time')));
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
    expect(buildEventShareText(context, _fictionalEvent()),
        isNot(contains('time')));
  });

}
