import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/family_book/book_files.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'support/book_families.dart';

const _channel = MethodChannel('test/family-book');

Widget _app(Widget home, {String language = 'en', double scale = 1}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: home,
    );

void main() {
  late Directory dir;
  late List<String> calls;
  late List<int> written;
  Object? Function(MethodCall)? answer;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('book-test');
    calls = [];
    written = [];
    answer = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      final path = '${dir.path}/book.pdf';
      final given = answer?.call(call);
      if (given != null) return given;
      if (call.method == 'newFile') return path;
      if (call.method == 'save' || call.method == 'share') {
        written = File(path).readAsBytesSync();
      }
      return call.method == 'save' ? true : null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    dir.deleteSync(recursive: true);
  });

  Widget screen(BookApi api, {String focus = 'm'}) => FamilyBookScreen(
      apiService: api,
      focusId: focus,
      files: const BookFiles(_channel),
      loaderPause: Duration.zero,
      renderPage: (_) async => (Uint8List(4 * 4 * 4), 4, 4),
      now: DateTime.utc(2026, 12, 24, 12));

  Future<void> open(WidgetTester tester, BookApi api,
      {String focus = 'm', String language = 'en', double scale = 1}) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
        _app(screen(api, focus: focus), language: language, scale: scale));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final button = find.byKey(ValueKey(key));
    await tester.scrollUntilVisible(button, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(button);
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump(const Duration(milliseconds: 25));
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('in Nepali the save button says it saves the book',
      (tester) async {
    await open(tester, BookApi(smallFamily()), language: 'ne');
    await tester.scrollUntilVisible(
        find.text('किताब सुरक्षित गर्नुहोस् (PDF)'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('किताब सुरक्षित गर्नुहोस् (PDF)'), findsOneWidget);
  });

  testWidgets('starts at the top, warns, and sends nothing until asked',
      (tester) async {
    await open(tester, BookApi(smallFamily()));
    expect(tester.takeException(), isNull);
    expect(find.text('Starts from: Bishnu Prasad Adhikari'), findsOneWidget);
    expect(find.byKey(const ValueKey('book-preview')), findsOneWidget);
    expect(calls, isEmpty);
    await tester.scrollUntilVisible(
        find.textContaining('Share it only with family'), 200,
        scrollable: find.byType(Scrollable).first);
    await tap(tester, 'book-save');
    expect(calls, ['newFile', 'save', 'discard']);
    expect(String.fromCharCodes(written.take(5)), '%PDF-');
    expect(String.fromCharCodes(written), contains('/Count 4'));
    expect(find.text('Your book is saved.'), findsOneWidget);
  });

  testWidgets('sharing keeps the file for the other app', (tester) async {
    await open(tester, BookApi(smallFamily()));
    await tap(tester, 'book-share');
    expect(calls, ['newFile', 'share']);
  });

  testWidgets('a failed save says so and can be tried again', (tester) async {
    answer = (call) => call.method == 'save'
        ? throw PlatformException(code: 'BOOK')
        : null;
    await open(tester, BookApi(smallFamily()));
    await tap(tester, 'book-save');
    expect(find.byKey(const ValueKey('book-failed')), findsOneWidget);
    expect(calls.last, 'discard');
    expect(find.byKey(const ValueKey('book-save')), findsOneWidget);
  });

  testWidgets('another person can be chosen to start from', (tester) async {
    await open(tester, BookApi(smallFamily()));
    await tester.tap(find.byKey(const ValueKey('book-change-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('book-start-f')));
    await tester.pumpAndSettle();
    expect(find.text('Starts from: Hari Bahadur Adhikari'), findsOneWidget);
  });

  testWidgets('a failure offers to try again, in Nepali, at large text',
      (tester) async {
    final api = BookApi(smallFamily())..failWith = 500;
    await open(tester, api, language: 'ne', scale: 2);
    expect(find.textContaining('परिवार पढ्न सकिएन'), findsOneWidget);
    api.failWith = null;
    await tester.tap(find.text('फेरि प्रयास गर्नुहोस्'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('सुरुवात:'), findsOneWidget);
  });

  testWidgets('one person alone is not a book', (tester) async {
    final family = BookFamily()..person('a', 'क', 'Only One');
    await open(tester, BookApi(family), focus: 'a');
    expect(find.textContaining('Add family members'), findsOneWidget);
    expect(find.byKey(const ValueKey('book-save')), findsNothing);
  });

  testWidgets('the tree offers the book, on Android only', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = BookApi(smallFamily());
    await tester.pumpWidget(
        _app(ReadOnlyTreeScreen(rootPersonId: 'f', apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tree-book')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no book entry on iOS', (tester) async {
    final api = BookApi(smallFamily());
    await tester.pumpWidget(
        _app(ReadOnlyTreeScreen(rootPersonId: 'f', apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tree-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tree-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('tree-book')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
