import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/tree_picture_sheet.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

const _channel = MethodChannel('test/tree-picture');

Future<ui.Image> _image(WidgetTester tester) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 40, 30), Paint()..color = Colors.teal);
  final picture = recorder.endRecording();
  return (await tester.runAsync(() => picture.toImage(40, 30)))!;
}

void main() {
  Future<List<MethodCall>> open(WidgetTester tester,
      {Object? Function(MethodCall)? answer,
      Uint8List? bytes}) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel,
        (call) async {
      calls.add(call);
      return answer?.call(call);
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null));
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final image = await _image(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.theme,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showTreePicture(context,
                tree: image,
                treeSize: const Size(900, 700),
                name: 'Fictional Maya',
                shareChannel: _channel,
                renderer: (_, __) async => bytes),
            child: const Text('Open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return calls;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Lets the picture be released.
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('nothing is sent before Share, then the picture goes out',
      (tester) async {
    final calls = await open(tester, bytes: Uint8List.fromList([1, 2, 3]));
    expect(tester.takeException(), isNull);
    expect(find.text('Family of Fictional Maya'), findsOneWidget);
    expect(find.textContaining('can see these names'), findsOneWidget);
    expect(calls, isEmpty);
    final share = find.byKey(const ValueKey('tree-picture-share'));
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'shareImage');
    expect((calls.single.arguments as Map)['text'], 'Family of Fictional Maya');
    expect(share, findsNothing);
    await close(tester);
  });

  testWidgets('a failed picture says so and can be tried again',
      (tester) async {
    final calls = await open(tester);
    final share = find.byKey(const ValueKey('tree-picture-share'));
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.byKey(const ValueKey('tree-picture-failed')), findsOneWidget);
    expect(tester.widget<FilledButton>(share).onPressed, isNotNull);
    await close(tester);
  });
}
