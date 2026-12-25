import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/event_photo_viewer.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/content_report_dialog.dart';
import 'package:kashyap_mobile/widgets/voice_message.dart';
import 'dart:convert';

Widget _app(Widget home, {String locale = 'en', double textScale = 1.0}) {
  return MaterialApp(
    locale: Locale(locale),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );
}

void _smallPhone(WidgetTester tester, {double scale = 2.0}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

http.Response _json(Object value, [int status = 200]) =>
    http.Response(jsonEncode(value), status, headers: {'content-type': 'application/json'});

void main() {
  testWidgets('Settings shows a plain Delete my account row that opens AccountDeletionScreen', (tester) async {
    _smallPhone(tester);
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.url.path.endsWith('/capabilities')) return _json({'publicHelpEmail': 'help@example.test'});
      return _json({});
    }))..setAuthToken('fictional');
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(SettingsScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings-delete-account')),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('settings-delete-account')));
    await tester.pumpAndSettle();
    expect(find.text('Delete my account'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-delete-account')));
    await tester.pumpAndSettle();
    expect(find.byType(AccountDeletionScreen), findsOneWidget);
    expect(find.textContaining('Write to: help@example.test'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Account deletion screen renders accurately in Nepali on 320px at 2x text', (tester) async {
    _smallPhone(tester);
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.url.path.endsWith('/capabilities')) return _json({'publicHelpEmail': null});
      return _json({});
    }))..setAuthToken('fictional');
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(AccountDeletionScreen(api: api), locale: 'ne'));
    await tester.pumpAndSettle();
    expect(find.text('खाता हटाउने'), findsOneWidget);
    expect(find.textContaining('३० दिन'), findsWidgets);
    expect(find.textContaining('सहायता इमेल अहिले सेट गरिएको छैन।'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirmMicrophoneOnce shows one plain sentence once and respects Cancel', (tester) async {
    var asked = false;
    var remembered = false;
    bool? lastResult;

    await tester.pumpWidget(_app(Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            lastResult = await confirmMicrophoneOnce(
              context,
              alreadyAsked: () async => asked,
              rememberAsked: () async {
                asked = true;
                remembered = true;
              },
            );
          },
          child: const Text('mic'),
        ),
      ),
    )));

    await tester.tap(find.text('mic'));
    await tester.pumpAndSettle();
    expect(find.text('This app uses the microphone only to record your voice message.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mic-notice-cancel')));
    await tester.pumpAndSettle();
    expect(lastResult, isFalse);
    expect(remembered, isFalse);

    await tester.tap(find.text('mic'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mic-notice-continue')));
    await tester.pumpAndSettle();
    expect(lastResult, isTrue);
    expect(remembered, isTrue);

    lastResult = null;
    await tester.tap(find.text('mic'));
    await tester.pumpAndSettle();
    expect(lastResult, isTrue);
    expect(find.byKey(const Key('mic-notice-continue')), findsNothing);
  });

  testWidgets('askContentReportReason enforces minimum 5 characters', (tester) async {
    String? reason;
    await tester.pumpWidget(_app(Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            reason = await askContentReportReason(
              context,
              titleNe: 'रिपोर्ट',
              titleEn: 'Report event',
              hintNe: 'कारण लेख्नुहोस्',
              hintEn: 'Write the reason',
            );
          },
          child: const Text('open'),
        ),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('content-report-submit'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    expect(find.text('Choose a reason.'), findsOneWidget);
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('content-report-reason')), 'bad');
    await tester.pump();
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    expect(find.text('Write at least 5 letters.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('content-report-reason')), 'Wrong date listed');
    await tester.pump();
    await tester.tap(find.byKey(const Key('content-report-submit')));
    await tester.pumpAndSettle();
    expect(reason, 'Wrong date listed');
  });

  testWidgets('Non-manager can report a calendar event from its menu', (tester) async {
    final sent = <String>[];
    final token = 'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.s';
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.url.path.endsWith('/report')) {
        sent.add('${r.method} ${r.url.path} ${r.body}');
        return _json({'id': 'rep-1', 'status': 'OPEN'}, 201);
      }
      if (r.url.path.endsWith('/photos')) return _json({'items': [], 'nextBefore': null});
      return _json({
        'id': 'ev-1',
        'title': 'Fictional Gathering',
        'eventType': 'FESTIVAL',
        'dateBs': '2083-10-01',
        'audienceScope': 'FAMILY',
        'lifecycleState': 'ACTIVE',
        'canManage': false,
        'canMessageOrganizer': false,
        'version': 1,
      });
    }))..setAuthToken(token);
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(CalendarEventDetailScreen(api: api, eventId: 'ev-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Report event'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('content-report-reason')), 'Spam content in event');
    await tester.pump();
    await tester.tap(find.byKey(const Key('content-report-submit')));
    await tester.pumpAndSettle();
    expect(sent, ['POST /calendar/events/ev-1/report {"reason":"Spam content in event"}']);
    expect(find.text('Report sent.'), findsOneWidget);
  });

  testWidgets('EventPhotoViewer shows report button and sends photo report', (tester) async {
    final sent = <String>[];
    final token = 'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'viewer'})))}.s';
    final api = GenealogyApiService(client: MockClient((r) async {
      if (r.url.path.endsWith('/report')) {
        sent.add('${r.method} ${r.url.path} ${r.body}');
        return _json({'id': 'rep-2', 'status': 'OPEN'}, 201);
      }
      return http.Response('not found', 404);
    }))..setAuthToken(token);
    addTearDown(api.dispose);

    await tester.pumpWidget(_app(EventPhotoViewer(
      api: api,
      eventId: 'ev-1',
      photos: const [
        {'id': 'ph-1', 'status': 'PROCESSING', 'canRemove': false, 'createdAt': '2026-12-20T00:00:00Z'},
      ],
      initialIndex: 0,
      onRemoved: (_) {},
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-photo-report')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('content-report-reason')), 'Private photo posted');
    await tester.pump();
    await tester.tap(find.byKey(const Key('content-report-submit')));
    await tester.pumpAndSettle();
    expect(sent, ['POST /calendar/events/ev-1/photos/ph-1/report {"reason":"Private photo posted"}']);
    expect(find.text('Report sent.'), findsOneWidget);
  });
}
