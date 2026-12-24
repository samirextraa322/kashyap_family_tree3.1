import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/keyboard_guard.dart';
import 'native_session_test.dart' show MemorySessionStore;

Future<void> _leaveAndReturn(WidgetTester tester) async {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('A keyboard height left over from before leaving is ignored', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => KeyboardInsetGuard(child: child!),
      home: const Scaffold(
        body: Column(children: [Expanded(child: SizedBox()), TextField()]),
      ),
    ));
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 350);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byType(TextField)).dy, 450);

    // The phone keeps reporting the old height after the return.
    await _leaveAndReturn(tester);
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    expect(field.widget.focusNode.hasFocus, isFalse);
    expect(tester.getBottomLeft(find.byType(TextField)).dy, 800);

    // Using a text box again makes the keyboard count again.
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byType(TextField)).dy, 450);
  });

  testWidgets('The app puts the keyboard guard around every page', (tester) async {
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((_) async => http.Response('{}', 404)));
    addTearDown(api.dispose);
    await tester.pumpWidget(KashyapApp(
        apiService: api,
        initialThemeMode: ThemeMode.light,
        loadSavedLanguage: () async => 'en'));
    await tester.pump();
    expect(find.byType(KeyboardInsetGuard), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
