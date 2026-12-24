import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/widgets/pull_to_refresh.dart';

void main() {
  testWidgets('pulling reloads, and a screen reader has a named action',
      (tester) async {
    final semantics = tester.ensureSemantics();
    var loads = 0;
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PullToRefresh(
          onRefresh: () async => loads++,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              ListTile(title: const Text('Row'), onTap: () => taps++),
            ],
          ),
        ),
      ),
    ));
    expect(
        tester.getSemantics(find.byKey(const ValueKey('refresh-action'))),
        matchesSemantics(label: 'Refresh', isButton: true, hasTapAction: true));
    // The unseen action takes no touches from the list under it.
    await tester.tapAt(const Offset(20, 20));
    expect(taps, 1);
    expect(loads, 0);
    await tester.fling(find.text('Row'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(loads, 1);
    semantics.dispose();
  });
}
