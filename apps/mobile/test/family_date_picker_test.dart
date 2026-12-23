import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/localization/bs_calendar_labels.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/memorial/memorial_form.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/family_date_picker.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

String _adIso(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

Widget _wrap(
  Widget home, {
  String locale = 'en',
  double textScale = 1.0,
}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: home,
    );

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openPicker(
  WidgetTester tester, {
  required void Function(PickedDay?) onResult,
  DateTime? initial,
  required DateTime first,
  required DateTime last,
  bool? startInBs,
  bool startWithYear = false,
  String? title,
  DateTime Function()? now,
  String locale = 'en',
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(_wrap(
    Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            key: const Key('open-picker'),
            onPressed: () async {
              final picked = await showFamilyDatePicker(
                context,
                initial: initial,
                first: first,
                last: last,
                startInBs: startInBs,
                startWithYear: startWithYear,
                title: title,
                now: now,
              );
              onResult(picked);
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
    locale: locale,
    textScale: textScale,
  ));
  await _tapVisible(tester, find.byKey(const Key('open-picker')));
}

void main() {
  testWidgets(
      'choosing a BS day returns the exact AD day of BsDay.ad and sets bs',
      (tester) async {
    PickedDay? result;
    final initial = const BsDay(2083, 5, 1).ad!;
    const targetBs = BsDay(2083, 5, 4);
    final targetAd = targetBs.ad!;

    await _openPicker(
      tester,
      onResult: (picked) => result = picked,
      initial: initial,
      first: DateTime.utc(2000, 1, 1),
      last: DateTime.utc(2026, 12, 31),
      startInBs: true,
      now: () => DateTime.utc(2026, 8, 17, 6),
    );

    final dayFinder = find.byKey(ValueKey('family-date-day-${_adIso(targetAd)}'));
    expect(
      tester.widget<Semantics>(dayFinder).properties.selected,
      isFalse,
    );
    await _tapVisible(tester, dayFinder);
    expect(
      tester.widget<Semantics>(dayFinder).properties.selected,
      isTrue,
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(result, isNotNull);
    expect(result!.ad, targetAd);
    expect(result!.bs?.iso, targetBs.iso);
  });

  testWidgets('choosing an AD day returns that day and bs == null',
      (tester) async {
    PickedDay? result;
    final targetAd = DateTime.utc(2026, 8, 25);

    await _openPicker(
      tester,
      onResult: (picked) => result = picked,
      initial: DateTime.utc(2026, 8, 17),
      first: DateTime.utc(2000, 1, 1),
      last: DateTime.utc(2026, 12, 31),
      startInBs: false,
      now: () => DateTime.utc(2026, 8, 17, 6),
    );

    await _tapVisible(
      tester,
      find.byKey(ValueKey('family-date-day-${_adIso(targetAd)}')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(result, isNotNull);
    expect(result!.ad, targetAd);
    expect(result!.bs, isNull);
  });

  testWidgets('switching between BS and AD keeps the chosen day',
      (tester) async {
    PickedDay? result;
    final initial = const BsDay(2083, 5, 1).ad!;
    final pickedAd = const BsDay(2083, 5, 4).ad!;
    final dayKey = ValueKey('family-date-day-${_adIso(pickedAd)}');

    await _openPicker(
      tester,
      onResult: (picked) => result = picked,
      initial: initial,
      first: DateTime.utc(2000, 1, 1),
      last: DateTime.utc(2026, 12, 31),
      startInBs: true,
      now: () => DateTime.utc(2026, 8, 17, 6),
    );

    await _tapVisible(tester, find.byKey(dayKey));
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-ad')));
    expect(
      tester.widget<Semantics>(find.byKey(dayKey)).properties.selected,
      isTrue,
    );
    expect(find.text('Aug 2026'), findsOneWidget);

    await _tapVisible(tester, find.byKey(const ValueKey('family-date-bs')));
    expect(
      tester.widget<Semantics>(find.byKey(dayKey)).properties.selected,
      isTrue,
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(result, isNotNull);
    expect(result!.ad, pickedAd);
    expect(result!.bs?.iso, '2083-05-04');
  });

  testWidgets('first and last boundaries are enforced', (tester) async {
    PickedDay? result;
    final first = DateTime.utc(2026, 8, 10);
    final last = DateTime.utc(2026, 8, 20);

    await _openPicker(
      tester,
      onResult: (picked) => result = picked,
      initial: DateTime.utc(2026, 8, 15),
      first: first,
      last: last,
      startInBs: false,
      now: () => DateTime.utc(2026, 8, 15, 6),
    );

    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('family-date-prev')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('family-date-next')))
          .onPressed,
      isNull,
    );

    final beforeFirst = find.byKey(const ValueKey('family-date-day-2026-08-05'));
    final afterLast = find.byKey(const ValueKey('family-date-day-2026-08-25'));
    expect(tester.widget<Semantics>(beforeFirst).properties.enabled, isFalse);
    expect(tester.widget<Semantics>(beforeFirst).properties.onTap, isNull);
    expect(tester.widget<Semantics>(afterLast).properties.enabled, isFalse);
    expect(tester.widget<Semantics>(afterLast).properties.onTap, isNull);

    await tester.tap(beforeFirst);
    await tester.pumpAndSettle();
    await tester.tap(afterLast);
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));
    expect(result?.ad, DateTime.utc(2026, 8, 15));

    await _tapVisible(tester, find.byKey(const Key('open-picker')));
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-day-2026-08-10')));
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));
    expect(result?.ad, first);
  });

  testWidgets('date outside BS table shows only AD and disables BS segment',
      (tester) async {
    PickedDay? result;
    await _openPicker(
      tester,
      onResult: (picked) => result = picked,
      initial: DateTime.utc(1940, 6, 15),
      first: DateTime.utc(1935, 1, 1),
      last: DateTime.utc(1942, 12, 31),
      startInBs: true,
      now: () => DateTime.utc(1940, 6, 15, 6),
    );

    final switcher = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    expect(switcher.selected, {false});
    expect(
      switcher.segments.firstWhere((segment) => segment.value).enabled,
      isFalse,
    );

    await tester.tap(find.byKey(const ValueKey('family-date-bs')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .selected,
      {false},
    );

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-day-1940-06-20')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));
    expect(result?.ad, DateTime.utc(1940, 6, 20));
    expect(result?.bs, isNull);
  });

  testWidgets('year list jumps to chosen year and month', (tester) async {
    PickedDay? result;
    const targetBs = BsDay(2058, 11, 23);
    final targetAd = targetBs.ad!;

    await _openPicker(
      tester,
      onResult: (picked) => result = picked,
      initial: const BsDay(2083, 5, 1).ad,
      first: DateTime.utc(1990, 1, 1),
      last: DateTime.utc(2026, 12, 31),
      startInBs: true,
      now: () => DateTime.utc(2026, 8, 17, 6),
    );

    await _tapVisible(tester, find.byKey(const ValueKey('family-date-month')));
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-year-2058')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-month-11')),
    );
    await _tapVisible(
      tester,
      find.byKey(ValueKey('family-date-day-${_adIso(targetAd)}')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(result?.ad, targetAd);
    expect(result?.bs?.iso, targetBs.iso);
  });

  testWidgets('cancel returns null', (tester) async {
    var called = false;
    PickedDay? result = PickedDay(DateTime.utc(2026, 1, 1));

    await _openPicker(
      tester,
      onResult: (picked) {
        called = true;
        result = picked;
      },
      initial: DateTime.utc(2026, 8, 17),
      first: DateTime.utc(2000, 1, 1),
      last: DateTime.utc(2026, 12, 31),
      now: () => DateTime.utc(2026, 8, 17, 6),
    );

    await _tapVisible(tester, find.byKey(const ValueKey('family-date-cancel')));
    expect(called, isTrue);
    expect(result, isNull);
  });

  testWidgets('startWithYear opens on the year list', (tester) async {
    await _openPicker(
      tester,
      onResult: (_) {},
      initial: const BsDay(2083, 5, 1).ad,
      first: DateTime.utc(1990, 1, 1),
      last: DateTime.utc(2026, 12, 31),
      startInBs: true,
      startWithYear: true,
      now: () => DateTime.utc(2026, 8, 17, 6),
    );

    expect(find.byKey(const ValueKey('family-date-year-2083')), findsOneWidget);
    expect(find.byKey(const ValueKey('family-date-day-2026-08-17')), findsNothing);
  });

  group('no overflow at 360x740 across locales and text scales', () {
    for (final locale in ['en', 'ne']) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('$locale at text scale $scale', (tester) async {
          await tester.binding.setSurfaceSize(const Size(360, 740));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await _openPicker(
            tester,
            onResult: (_) {},
            initial: const BsDay(2083, 5, 1).ad,
            first: DateTime.utc(1950, 1, 1),
            last: DateTime.utc(2026, 12, 31),
            startInBs: true,
            now: () => DateTime.utc(2026, 8, 17, 6),
            locale: locale,
            textScale: scale,
          );
          expect(tester.takeException(), isNull);

          await _tapVisible(
            tester,
            find.byKey(const ValueKey('family-date-ad')),
          );
          expect(tester.takeException(), isNull);

          await _tapVisible(
            tester,
            find.byKey(const ValueKey('family-date-month')),
          );
          expect(tester.takeException(), isNull);

          await _tapVisible(
            tester,
            find.byKey(const ValueKey('family-date-year-2026')),
          );
          expect(tester.takeException(), isNull);

          await _tapVisible(
            tester,
            find.byKey(const ValueKey('family-date-month-8')),
          );
          expect(tester.takeException(), isNull);

          await _tapVisible(
            tester,
            find.byKey(const ValueKey('family-date-cancel')),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  testWidgets('MemorialForm filled through the picker sends BS keys',
      (tester) async {
    Map<String, dynamic>? sentBody;
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        sentBody = jsonDecode(request.body) as Map<String, dynamic>;
        return jsonResponse(<String, dynamic>{'id': 'req-1'}, 201);
      }),
    )..setAuthToken('fictional-session');
    addTearDown(api.dispose);

    const birthBs = BsDay(2050, 1, 1);
    const deathBs = BsDay(2080, 5, 10);

    await tester.pumpWidget(_wrap(
      MemorialForm(
        api: api,
        personId: '11111111-1111-4111-8111-111111111111',
        personName: 'Hari Adhikari (Test)',
        today: '2026-12-24',
      ),
    ));
    await tester.pumpAndSettle();

    await _tapVisible(
      tester,
      find.byKey(const Key('memorial-birth-date-pick')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-year-2050')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-month-1')),
    );
    await _tapVisible(
      tester,
      find.byKey(ValueKey('family-date-day-${_adIso(birthBs.ad!)}')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    await _tapVisible(
      tester,
      find.byKey(const Key('memorial-death-date-pick')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-year-2080')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-month-5')),
    );
    await _tapVisible(
      tester,
      find.byKey(ValueKey('family-date-day-${_adIso(deathBs.ad!)}')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('memorial-birth-date-ad')))
          .controller!
          .text,
      birthBs.iso,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('memorial-death-date-ad')))
          .controller!
          .text,
      deathBs.iso,
    );

    await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
    await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
    await _tapVisible(tester, find.byKey(const Key('memorial-form-next')));
    await tester.enterText(
      find.byKey(const Key('memorial-reason-input')),
      'Picked with calendar',
    );
    await _tapVisible(tester, find.byKey(const Key('memorial-form-submit')));

    expect(sentBody, isNotNull);
    final proposed = sentBody!['proposedChanges'] as Map<String, dynamic>;
    expect(proposed['birthDateBs'], birthBs.iso);
    expect(proposed['deathDateBs'], deathBs.iso);
    expect(proposed.containsKey('birthDateAd'), isFalse);
    expect(proposed.containsKey('deathDateAd'), isFalse);
  });

  testWidgets('onboarding picker fills AD date and shows matching BS date',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse(<String, dynamic>{})),
    )..setAuthToken('fictional-session');
    addTearDown(api.dispose);

    late String expectedBsLabel;
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (context) {
          expectedBsLabel = context.bsDate(
            BsDay.fromAd(DateTime.utc(2000, 2, 29))!,
          );
          return PersonalProfileOnboarding(
            api: api,
            profile: const <String, dynamic>{
              'id': 'fictional-member',
              'personalProfile': <String, dynamic>{
                'fullName': 'Fictional Member',
                'nameLanguage': 'en',
              },
            },
            onCompleted: (_) {},
            onSignOut: () async {},
          );
        },
      ),
    ));
    await tester.pumpAndSettle();

    await _tapVisible(tester, find.byKey(const Key('onboarding-next')));
    await _tapVisible(
      tester,
      find.byKey(const Key('onboarding-birth-date-pick')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-year-2000')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-month-2')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-day-2000-02-29')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('onboarding-birth')))
          .controller!
          .text,
      '2000-02-29',
    );
    expect(find.byKey(const Key('onboarding-birth-bs-match')), findsOneWidget);
    expect(find.text(expectedBsLabel), findsOneWidget);
  });

  testWidgets('change request death date BS picker fills the BS date',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse(<String, dynamic>{})),
    )..setAuthToken('fictional-session');
    addTearDown(api.dispose);

    const targetBs = BsDay(2075, 4, 15);
    await tester.pumpWidget(_wrap(
      ChangeRequestScreen(
        personId: 'person',
        personName: 'Synthetic person',
        apiService: api,
      ),
    ));
    await tester.pumpAndSettle();

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('proposal-request-type')),
    );
    await _tapVisible(tester, find.text('Record a passing').last);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('death-date-bs-pick')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-year-2075')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey('family-date-month-4')),
    );
    await _tapVisible(
      tester,
      find.byKey(ValueKey('family-date-day-${_adIso(targetBs.ad!)}')),
    );
    await _tapVisible(tester, find.byKey(const ValueKey('family-date-choose')));

    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('death-date-bs')))
          .controller!
          .text,
      targetBs.iso,
    );
  });
}
