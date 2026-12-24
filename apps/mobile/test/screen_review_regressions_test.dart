import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_group_management_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/family_date_tile.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';

Widget _shell(Widget child, {Locale locale = const Locale('en'), double scale = 1.0}) =>
    MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, body) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: body!,
      ),
      home: child,
    );

http.Response _json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  setUpAll(() async {
    await (FontLoader('Mukta')
          ..addFont(rootBundle.load('assets/fonts/Mukta-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Mukta-Medium.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Mukta-SemiBold.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Mukta-Bold.ttf')))
        .load();
    await (FontLoader('NotoSansDevanagari')
          ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf')))
        .load();
  });

  testWidgets('group info never shows raw OWNER code or western count in Nepali',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((req) async {
        if (req.url.path == '/chat/conversations/c1') {
          return _json({
            'id': 'c1',
            'title': 'पारिवारिक भेटघाट',
            'description': 'शनिबारको खाना',
            'myRole': 'OWNER',
            'isOwner': true,
            'canManage': true,
            'memberCount': 3,
            'version': 1,
            'members': const [
              {'userId': 'u1', 'name': 'माया अधिकारी', 'role': 'OWNER'},
            ],
          });
        }
        return _json({});
      }),
    )..setAuthToken('header.eyJzdWIiOiJ1MSJ9.signature');
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _shell(ChatGroupManagementScreen(api: api, conversationId: 'c1'),
          locale: const Locale('ne')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('OWNER'), findsNothing);
    expect(find.textContaining('३ जना'), findsOneWidget);
    expect(find.textContaining('समूह बनाउने'), findsWidgets);
    expect(find.text('सेभ गर्नुहोस्'), findsNothing);
    expect(find.text('सुरक्षित गर्नुहोस्'), findsOneWidget);
  });

  testWidgets('profile actions stack vertically at 1.3x Nepali text on 360px screen',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final api = GenealogyApiService(
      client: MockClient((req) async {
        if (req.url.path == '/profile/me') {
          return _json({
            'id': 'u1',
            'personId': 'p1',
            'phoneNumber': '+9779800000001',
            'person': {
              'id': 'p1',
              'primaryNameNepali': 'माया अधिकारी',
              'primaryNameEnglish': 'Maya Adhikari',
              'generation': 4,
            },
          });
        }
        return _json({});
      }),
    )..setAuthToken('header.eyJzdWIiOiJ1MSJ9.signature');
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _shell(MemberAccountScreen(api: api),
          locale: const Locale('ne'), scale: 1.3),
    );
    await tester.pumpAndSettle();

    final edit = tester.getTopLeft(find.text('प्रोफाइल सम्पादन'));
    final invite = tester.getTopLeft(find.text('परिवार निम्त्याउनुहोस्'));
    expect(invite.dy, greaterThan(edit.dy));
  });

  testWidgets('birthday action stacks beneath details at 2x text on 320px screen',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    const item = FamilyDateItem(
      kind: FamilyDateKind.birthday,
      id: 'p-hari',
      title: 'हरि अधिकारी',
      nepalDateYmd: '2026-12-25',
      daysAway: 0,
      isPrivate: false,
      isAllDay: true,
    );
    final api = GenealogyApiService(client: MockClient((_) async => http.Response('{}', 404)));
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _shell(
        Scaffold(
          body: FamilyDateTile(
            api: api,
            item: item,
            isCurrent: () => true,
          ),
        ),
        locale: const Locale('ne'),
        scale: 2.0,
      ),
    );
    await tester.pumpAndSettle();

    final nameRect = tester.getRect(find.text('हरि अधिकारी'));
    final buttonRect = tester.getRect(find.byKey(const ValueKey('send-wishes-p-hari')));
    expect(buttonRect.top, greaterThanOrEqualTo(nameRect.bottom));
  });

  testWidgets('DateTile fits long Nepali month name without overflow at 2x text',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _shell(
        const Scaffold(
          body: Center(child: DateTile(day: '२५', month: 'डिसेम्बर')),
        ),
        locale: const Locale('ne'),
        scale: 2.0,
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final box = tester.renderObject<RenderBox>(find.byType(DateTile));
    expect(box.size.width, greaterThanOrEqualTo(62));
  });
}
