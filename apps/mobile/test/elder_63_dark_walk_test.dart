import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';

import 'support/gallery_api.dart';

const _outDir = String.fromEnvironment('UI_SNAPSHOT_DIR');
const _captureKey = Key('elder63-capture');
const _size = Size(360, 640);

Future<void> _loadFonts() async {
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
  await (FontLoader('Mukta')
        ..addFont(rootBundle.load('assets/fonts/Mukta-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Medium.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-SemiBold.ttf'))
        ..addFont(rootBundle.load('assets/fonts/Mukta-Bold.ttf')))
      .load();
  await (FontLoader('NotoSansDevanagari')
        ..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari.ttf')))
      .load();
}

Widget _shell(Widget child, {double scale = 2.0, bool dark = true}) =>
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: const Locale('ne'),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: ReadingScope(child: inner!),
        ),
        home: AppearanceScope(
          mode: ThemeMode.dark,
          onSelected: (_) {},
          child: child,
        ),
      ),
    );

class _PhoneGalleryApi extends GalleryApi {
  _PhoneGalleryApi({
    required super.fixture,
    super.signedIn = true,
  });

  @override
  Future<PersonDetail> getPerson(String personId) async {
    final data = await requestJson('/genealogy/people/$personId');
    if (data is Map<String, dynamic> &&
        personId == GalleryFixture.hariPersonId) {
      return PersonDetail.fromJson({...data, 'contactPhone': '+9779800000002'});
    }
    return super.getPerson(personId);
  }

  @override
  Future<dynamic> requestJson(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    String? boundAccountId,
  }) async {
    final res = await super.requestJson(
      path,
      method: method,
      data: data,
      boundAccountId: boundAccountId,
    );
    if (res is Map<String, dynamic> &&
        method == 'GET' &&
        path == '/genealogy/people/${GalleryFixture.hariPersonId}') {
      return {...res, 'contactPhone': '+9779800000002'};
    }
    return res;
  }
}

Future<void> _savePng(WidgetTester tester, String name) async {
  if (_outDir.isEmpty) return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_captureKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_outDir).create(recursive: true);
    await File('$_outDir/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _captureStep(
  WidgetTester tester,
  String stepName,
  StringBuffer report,
  Future<void> Function() build,
) async {
  final errors = <String>[];
  final prevOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details.exceptionAsString().split('\n').first);
  };
  try {
    await build();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester
        .pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 2),
        )
        .catchError((_) => 0);
    await _savePng(tester, stepName);
    if (errors.isNotEmpty) {
      report.writeln('=== $stepName LAYOUT ERRORS (${errors.length}) ===');
      for (final e in errors.take(8)) {
        report.writeln('  ! $e');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  } finally {
    FlutterError.onError = prevOnError;
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('ELDER-63 dark 2.0x Nepali screenshots at 360x640',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final report = StringBuffer();

    await _captureStep(tester, '01a-sign-in_dark_ne_20', report, () async {
      final api = _PhoneGalleryApi(
        fixture: GalleryFixture(nepali: true),
        signedIn: false,
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(_shell(
        SignInScreen(
          apiService: api,
          onSignedIn: () {},
          onLanguageSelected: (_) {},
        ),
      ));
    });

    await _captureStep(tester, '01b-sign-in-password_dark_ne_20', report,
        () async {
      final api = _PhoneGalleryApi(
        fixture: GalleryFixture(nepali: true),
        signedIn: false,
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(_shell(
        SignInScreen(
          apiService: api,
          passwordSignIn: true,
          onSignedIn: () {},
          onLanguageSelected: (_) {},
        ),
      ));
    });

    await _captureStep(tester, '02-family-code_dark_ne_20', report, () async {
      final api = GenealogyApiService(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('{}', 200)),
      )..setAuthToken(galleryToken(GalleryFixture.meUserId));
      addTearDown(api.dispose);
      await tester.pumpWidget(_shell(EnterFamilyCodeScreen(api: api)));
    });

    await _captureStep(tester, '03-home_dark_ne_20', report, () async {
      final api = _PhoneGalleryApi(
        fixture: GalleryFixture(
          nepali: true,
          homeScenario: GalleryHomeScenario.birthdayTomorrow,
        ),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(_shell(
        PersonSearchScreen(
          apiService: api,
          onLanguageSelected: (_) {},
        ),
      ));
    });

    await _captureStep(tester, '05b-person-call_dark_ne_20', report, () async {
      final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
      addTearDown(api.dispose);
      await tester.pumpWidget(_shell(
        PersonDetailScreen(
          personId: GalleryFixture.hariPersonId,
          apiService: api,
          viewerPersonId: GalleryFixture.mePersonId,
        ),
      ));
    });

    if (_outDir.isNotEmpty) {
      await tester.runAsync(() async {
        await Directory(_outDir).create(recursive: true);
        await File('$_outDir/errors.txt').writeAsString(report.toString());
      });
    }
  });
}
