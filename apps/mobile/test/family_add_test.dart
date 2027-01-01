import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/add_relative.dart';
import 'native_session_test.dart' show jsonResponse;

// Fictional people only.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

GenealogyApiService service(
    WidgetTester tester, Future<http.Response> Function(http.Request) handle) {
  final api = GenealogyApiService(client: MockClient(handle))
    ..setAuthToken('mock');
  addTearDown(api.dispose);
  return api;
}

Map<String, dynamic> person(String id) => {
      'id': id,
      'primaryNameNepali': 'पुरानो नाम',
      'primaryNameEnglish': 'Old Name',
      'gender': 'MALE',
      'livingStatus': 'LIVING',
      'generation': 3,
    };

void main() {
  testWidgets('a name, gender and birth date can be proposed, shown as now → new',
      (tester) async {
    Map<String, dynamic>? sent;
    final api = service(tester, (request) async {
      if (request.method == 'GET') return jsonResponse(person('p1'), 200);
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return jsonResponse({'id': 'r1', 'confirmation': 'ADMIN'}, 201);
    });
    await tester.pumpWidget(MaterialApp(
        home: ChangeRequestScreen(
            personId: 'p1', personName: 'Old Name', apiService: api)));
    await tester.pumpAndSettle();
    final name = find.byKey(const ValueKey('edit-english-name'));
    await tester.ensureVisible(name);
    await tester.enterText(name, 'New Name');
    final date = find.byKey(const ValueKey('edit-birth-date'));
    await tester.ensureVisible(date);
    await tester.enterText(date, '20400514');
    await tester.pumpAndSettle();
    expect(find.text('English name: Old Name → New Name'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));
    expect(sent?['proposedChanges'],
        {'primaryNameEnglish': 'New Name', 'birthDateBs': '2040-05-14'});
  });

  testWidgets('after adding a relative it says who will confirm it',
      (tester) async {
    final api = service(tester,
        (_) async => jsonResponse({'id': 'r1', 'confirmation': 'RELATIVE'}, 201));
    await tester.pumpWidget(MaterialApp(
        home: ChangeRequestScreen(
            personId: 'p1',
            personName: 'Old Name',
            initialType: 'ADD_CHILD',
            apiService: api)));
    await tester.enterText(
        find.byKey(const ValueKey('child-nepali-name')), 'बच्चा');
    await tapVisible(tester, find.text('Female'));
    await tapVisible(tester, find.text('Living'));
    await tapVisible(tester, find.byKey(const ValueKey('new-proposal-submit')));
    expect(find.text('Waiting for a relative'), findsOneWidget);
  });

  testWidgets('Family connections: confirm a relative’s addition or say it is not right',
      (tester) async {
    final posted = <String>[];
    var open = true;
    final api = service(tester, (request) async {
      final path = request.url.path;
      if (request.method == 'POST') {
        posted.add(path);
        open = false;
        return jsonResponse({'status': 'CONFIRMED'}, 201);
      }
      if (path == '/change-requests/to-confirm') {
        return jsonResponse([
          if (open)
            {
              'id': 'r1',
              'type': 'ADD_CHILD',
              'requesterName': {'en': 'Sita Test'},
              'personName': {'en': 'Ram Test'},
              'targetName': {'en': 'Hari Test'},
              'birthYearBs': 2070,
              'livingStatus': 'LIVING',
            }
        ], 200);
      }
      if (path == '/genealogy/link-requests') {
        return jsonResponse({'incoming': [], 'outgoing': []}, 200);
      }
      return jsonResponse({'personId': 'p1'}, 200);
    });
    await tester.pumpWidget(MaterialApp(home: LinkRequestsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for you to confirm'), findsOneWidget);
    expect(find.text('Sita Test wants to add Ram Test as the child of Hari Test.'),
        findsOneWidget);
    expect(find.text('Born 2070 BS · Living'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('add-confirm-r1')));
    await tapVisible(tester, find.byKey(const Key('add-dialog-yes')));
    expect(posted, ['/change-requests/r1/confirm']);
    expect(find.text('Added to the family tree.'), findsOneWidget);
    expect(find.byKey(const Key('add-confirm-r1')), findsNothing);
  });

  testWidgets('My requests: withdraw after confirming', (tester) async {
    var withdrawn = 0;
    final api = service(tester, (request) async {
      if (request.method == 'POST') {
        withdrawn++;
        return jsonResponse({'status': 'WITHDRAWN'}, 201);
      }
      return jsonResponse({
        'id': 'r1',
        'requesterUserId': 'me',
        'type': 'ADD_CHILD',
        'status': withdrawn == 0 ? 'PENDING' : 'WITHDRAWN',
        'confirmation': 'RELATIVE',
        'proposedChanges': {'primaryNameEnglish': 'Ram Test'},
        'reason': 'Fictional',
      }, 200);
    });
    api.setAuthToken(
        'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');
    await tester.pumpWidget(
        MaterialApp(home: MyChangeRequestsScreen(api: api, initialId: 'r1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting for a relative or an admin'),
        findsOneWidget);
    // Who was asked for is always shown, not only the kind of request.
    expect(find.text('Ram Test'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('proposal-withdraw')));
    await tapVisible(tester, find.byKey(const ValueKey('proposal-withdraw-yes')));
    expect(withdrawn, 1);
    expect(find.textContaining('Withdrawn'), findsOneWidget);
    expect(find.byKey(const ValueKey('proposal-withdraw')), findsNothing);
  });

  testWidgets('the tree has an Add relative button that fits 320px at 2x text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = service(tester, (request) async {
      if (request.url.path.contains('/tree/')) {
        return jsonResponse({
          'id': 'me',
          'primaryNameEnglish': 'Sita Test',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'generation': 3,
          'children': [],
          'spouses': [],
        }, 200);
      }
      return jsonResponse({'personId': 'me'}, 200);
    });
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: ReadOnlyTreeScreen(rootPersonId: 'me', apiService: api)));
    await tester.pumpAndSettle();
    expect(find.text('Tap anyone for profile and tree options.'), findsNothing);
    await tapVisible(tester, find.byKey(const ValueKey('tree-add')));
    expect(find.textContaining('relative'), findsWidgets);
    expect(find.byKey(const ValueKey('add-child')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add relative asks who, then whether they use the app, at 320px 2x',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = service(tester, (_) async => jsonResponse({'personId': 'me'}, 200));
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showAddRelative(context,
                        api: api, personId: 'p1', personName: 'Hari Test'),
                    child: const Text('go'))))));
    await tapVisible(tester, find.text('go'));
    await tapVisible(tester, find.byKey(const ValueKey('add-parent')));
    expect(find.text('They use the app (ask them)'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('add-no-app')));
    expect(tester.widget<ChangeRequestScreen>(find.byType(ChangeRequestScreen))
        .initialType, 'ADD_PARENT');
    expect(tester.takeException(), isNull);
  });
}
