import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/new_message_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

Map<String, dynamic> _person(String id, String name, String status) => {
      'id': id,
      'primaryNameNepali': name,
      'primaryNameEnglish': name,
      'generation': 2,
      'gender': 'MALE',
      'livingStatus': status,
    };

void main() {
  testWidgets('living close family is offered at once, no typing needed',
      (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      final path = request.url.path;
      final body = path.endsWith('/profile/me')
          ? {'id': 'u1', 'personId': 'me'}
          : path.endsWith('/people/me')
              ? {
                  ..._person('me', 'Fictional Me', 'LIVING'),
                  'names': [],
                  'spouses': [],
                  'parents': [
                    {
                      'id': 'r1',
                      'person': _person('p1', 'Fictional Parent', 'LIVING')
                    },
                    {
                      'id': 'r2',
                      'person': _person('p2', 'Fictional Ancestor', 'DECEASED')
                    },
                  ],
                  'children': [],
                }
              : {};
      return http.Response(jsonEncode(body), 200);
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    PersonSummary? chosen;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () async => chosen = await Navigator.push(
                    context,
                    MaterialPageRoute<PersonSummary>(
                        builder: (_) => NewMessageScreen(api: api))),
                child: const Text('Open')))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Fictional Ancestor'), findsNothing);
    await tester.tap(find.text('Fictional Parent'));
    await tester.pumpAndSettle();
    expect(chosen?.id, 'p1');
  });
}
