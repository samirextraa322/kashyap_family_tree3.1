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
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';

import 'support/fake_voice_audio.dart';
import 'support/gallery_api.dart';

const _outDir = String.fromEnvironment('UI_SNAPSHOT_DIR');
const _captureKey = Key('elder-walk-capture');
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

Widget _shell(Widget child, {double scale = 1.6, bool dark = false}) =>
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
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
          child: inner!,
        ),
        home: AppearanceScope(
          mode: ThemeMode.system,
          onSelected: (_) {},
          child: child,
        ),
      ),
    );

class _PhoneGalleryApi extends GalleryApi {
  _PhoneGalleryApi({
    required super.fixture,
    super.signedIn = true,
    this.unansweredRsvp = false,
    this.voiceEnabled = false,
  });

  final bool unansweredRsvp;
  final bool voiceEnabled;

  @override
  Future<Capabilities> capabilities() async {
    final c = await super.capabilities();
    if (!voiceEnabled) return c;
    return const Capabilities(chatVoiceMessages: true);
  }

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
    if (res is Map<String, dynamic>) {
      if (method == 'GET' &&
          path == '/genealogy/people/${GalleryFixture.hariPersonId}') {
        return {...res, 'contactPhone': '+9779800000002'};
      }
      if (unansweredRsvp &&
          method == 'GET' &&
          path == '/calendar/events/${GalleryFixture.gatheringEventId}') {
        return {...res, 'myRsvp': null};
      }
    }
    return res;
  }
}

void _dumpSemantics(
  SemanticsNode node,
  StringBuffer out, {
  int depth = 0,
  required Matrix4 transform,
}) {
  final local = node.transform;
  final world = local == null ? transform : transform * local;
  final rect = MatrixUtils.transformRect(world, node.rect);
  final data = node.getSemanticsData();
  final hasTap = data.hasAction(SemanticsAction.tap);
  final hasLong = data.hasAction(SemanticsAction.longPress);
  final isButton = data.flagsCollection.isButton;
  final isTextField = data.flagsCollection.isTextField;
  final isHeader = data.flagsCollection.isHeader;
  final isImage = data.flagsCollection.isImage;
  final isToggled = data.flagsCollection.isToggled;
  final isSelected = data.flagsCollection.isSelected;
  final isEnabled = data.flagsCollection.isEnabled;
  final label = data.label.replaceAll('\n', ' / ');
  final value = data.value.replaceAll('\n', ' / ');
  final hint = data.hint.replaceAll('\n', ' / ');
  final tooltip = data.tooltip.replaceAll('\n', ' / ');
  final flags = <String>[
    if (isButton) 'btn',
    if (hasTap) 'tap',
    if (hasLong) 'long',
    if (isTextField) 'field',
    if (isHeader) 'hdr',
    if (isImage) 'img',
    if (isToggled == ui.Tristate.isTrue) 'on',
    if (isToggled == ui.Tristate.isFalse) 'off',
    if (isSelected == ui.Tristate.isTrue) 'sel',
    if (isEnabled == ui.Tristate.isFalse) 'dis',
  ].join(',');

  final interesting = label.isNotEmpty ||
      value.isNotEmpty ||
      hint.isNotEmpty ||
      tooltip.isNotEmpty ||
      flags.isNotEmpty;
  if (interesting) {
    final warnings = <String>[];
    if ((hasTap || isButton) &&
        (rect.width < 47.5 || rect.height < 47.5) &&
        rect.width > 0 &&
        rect.height > 0) {
      warnings.add('SMALL(${rect.width.toStringAsFixed(0)}x${rect.height.toStringAsFixed(0)})');
    }
    if ((hasTap || isButton) && label.isEmpty && value.isEmpty && tooltip.isEmpty) {
      warnings.add('NOLABEL');
    }
    final combined = '$label $hint $tooltip';
    final latinMatches = RegExp(r'[A-Za-z]{3,}').allMatches(combined);
    if (latinMatches.isNotEmpty) {
      final words = latinMatches.map((m) => m.group(0)!).toSet().join(',');
      warnings.add('EN($words)');
    }
    final indent = '  ' * depth.clamp(0, 6);
    out.writeln(
      '$indent[${flags.isEmpty ? '-' : flags}] '
      '(${rect.left.toStringAsFixed(0)},${rect.top.toStringAsFixed(0)} '
      '${rect.width.toStringAsFixed(0)}x${rect.height.toStringAsFixed(0)}) '
      'label="$label"'
      '${value.isNotEmpty ? ' val="$value"' : ''}'
      '${hint.isNotEmpty ? ' hint="$hint"' : ''}'
      '${tooltip.isNotEmpty ? ' tip="$tooltip"' : ''}'
      '${warnings.isNotEmpty ? '  << ${warnings.join(' ')}' : ''}',
    );
  }
  final children = <SemanticsNode>[];
  node.visitChildren((child) {
    children.add(child);
    return true;
  });
  for (final child in children) {
    _dumpSemantics(child, out, depth: depth + (interesting ? 1 : 0), transform: world);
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
  double scale,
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
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 2),
    ).catchError((_) => 0);
    final handle = tester.ensureSemantics();
    final scaleTag = scale == 1.6 ? '16' : '20';
    final fileName = '${stepName}_ne_$scaleTag';
    await _savePng(tester, fileName);
    report.writeln('\n=== $fileName (360x640, scale=$scale) ===');
    if (errors.isNotEmpty) {
      report.writeln('LAYOUT ERRORS (${errors.length}):');
      for (final e in errors.take(8)) {
        report.writeln('  ! $e');
      }
    }
    final root = tester.getSemantics(find.byType(MaterialApp));
    _dumpSemantics(root, report, transform: Matrix4.identity());
    handle.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  } finally {
    FlutterError.onError = prevOnError;
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('ELDER-62 walk all 10 steps in Nepali at 360x640 (1.6x and 2.0x)',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final report = StringBuffer();
    for (final scale in [1.6, 2.0]) {
      // 1a. Opening & Sign in
      await _captureStep(tester, '01a-sign-in', scale, report, () async {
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
          scale: scale,
        ));
      });

      // 1b. Sign in (password mode)
      await _captureStep(tester, '01b-sign-in-password', scale, report, () async {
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
          scale: scale,
        ));
      });

      // 2. Entering a family code
      await _captureStep(tester, '02-family-code', scale, report, () async {
        final api = GenealogyApiService(
          baseUrl: 'http://test',
          client: MockClient((_) async => http.Response('{}', 200)),
        )..setAuthToken(galleryToken(GalleryFixture.meUserId));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          EnterFamilyCodeScreen(api: api),
          scale: scale,
        ));
      });

      // 3. Home
      await _captureStep(tester, '03-home', scale, report, () async {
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
          scale: scale,
        ));
      });

      // 3b. Home with event invitation
      await _captureStep(tester, '03b-home-invite', scale, report, () async {
        final api = _PhoneGalleryApi(
          fixture: GalleryFixture(
            nepali: true,
            homeScenario: GalleryHomeScenario.quietEvent,
          ),
        );
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          PersonSearchScreen(
            apiService: api,
            onLanguageSelected: (_) {},
          ),
          scale: scale,
        ));
      });

      // 4. Answering an invitation (going / maybe / can't go)
      await _captureStep(tester, '04-invitation-rsvp', scale, report, () async {
        final api = _PhoneGalleryApi(
          fixture: GalleryFixture(nepali: true),
          unansweredRsvp: true,
        );
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          CalendarEventDetailScreen(
            api: api,
            eventId: GalleryFixture.gatheringEventId,
          ),
          scale: scale,
        ));
      });

      // 5a. Tree
      await _captureStep(tester, '05a-tree', scale, report, () async {
        final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          ReadOnlyTreeScreen(
            apiService: api,
            rootPersonId: GalleryFixture.mePersonId,
            myPersonId: GalleryFixture.mePersonId,
          ),
          scale: scale,
        ));
      });

      // 5b. One person (with phone number -> Call button)
      await _captureStep(tester, '05b-person-call', scale, report, () async {
        final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          PersonDetailScreen(
            personId: GalleryFixture.hariPersonId,
            apiService: api,
            viewerPersonId: GalleryFixture.mePersonId,
          ),
          scale: scale,
        ));
      });

      // 6a. Community post
      await _captureStep(tester, '06a-community', scale, report, () async {
        final api = _PhoneGalleryApi(
          fixture: GalleryFixture(
            nepali: true,
            homeScenario: GalleryHomeScenario.feedNormal,
          ),
        );
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          CommunityScreen(apiService: api),
          scale: scale,
        ));
      });

      // 6b. Writing a comment
      await _captureStep(tester, '06b-comments', scale, report, () async {
        final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          CommunityCommentsScreen(
            api: api,
            post: const {
              'id': 'post-1',
              'title': 'भक्तपुर घरका पुराना तस्बिर',
              'commentsEnabled': true,
              'moderationStatus': 'PUBLISHED',
            },
          ),
          scale: scale,
        ));
      });

      // 7a. Chat list
      await _captureStep(tester, '07a-chat-list', scale, report, () async {
        final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          ChatScreen(apiService: api),
          scale: scale,
        ));
      });

      // 7b. Chat conversation with voice button
      await _captureStep(tester, '07b-chat-voice', scale, report, () async {
        final fixture = GalleryFixture(nepali: true);
        final api = _PhoneGalleryApi(fixture: fixture, voiceEnabled: true);
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          ChatConversationScreen(
            api: api,
            conversation: fixture.groupConversation,
            userId: GalleryFixture.meUserId,
            voiceAudio: FakeVoiceAudio(),
          ),
          scale: scale,
        ));
      });

      // 7c. Chat voice recording state
      await _captureStep(tester, '07c-chat-voice-rec', scale, report, () async {
        final fixture = GalleryFixture(nepali: true);
        final api = _PhoneGalleryApi(fixture: fixture, voiceEnabled: true);
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          ChatConversationScreen(
            api: api,
            conversation: fixture.groupConversation,
            userId: GalleryFixture.meUserId,
            voiceAudio: FakeVoiceAudio(),
          ),
          scale: scale,
        ));
        await tester.pump();
        await tester.pump();
        final mic = find.byKey(const Key('voice-record'));
        if (mic.evaluate().isNotEmpty) {
          await tester.tap(mic);
          await tester.pumpAndSettle();
          final ok = find.byKey(const Key('mic-notice-continue'));
          if (ok.evaluate().isNotEmpty) {
            await tester.tap(ok);
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));
          }
        }
      });

      // 8. Notification inbox
      await _captureStep(tester, '08-notifications', scale, report, () async {
        final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          NotificationInboxScreen(apiService: api),
          scale: scale,
        ));
      });

      // 9. Changing text or language (Settings)
      await _captureStep(tester, '09-settings', scale, report, () async {
        final api = _PhoneGalleryApi(fixture: GalleryFixture(nepali: true));
        addTearDown(api.dispose);
        await tester.pumpWidget(_shell(
          SettingsScreen(
            api: api,
            onLanguageSelected: (_) {},
          ),
          scale: scale,
        ));
      });
    }

    if (_outDir.isNotEmpty) {
      await tester.runAsync(() async {
        await Directory(_outDir).create(recursive: true);
        await File('$_outDir/semantics.txt').writeAsString(report.toString());
      });
    }
  });
}
