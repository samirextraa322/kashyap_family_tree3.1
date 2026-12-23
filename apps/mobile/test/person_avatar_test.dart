import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';

const png =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
String token(String owner) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': owner
        })))}.signature';
http.Response photo() => http.Response.bytes(base64Decode(png), 200,
    headers: {'content-type': 'image/webp'});

GenealogyApiService apiWith(
    Future<http.Response> Function(http.Request request) handler) {
  final api = GenealogyApiService(client: MockClient(handler))
    ..setAuthToken(token('viewer'));
  addTearDown(api.dispose);
  return api;
}

PersonAvatar avatar(GenealogyApiService api, String id,
        {String? version = 'v1'}) =>
    PersonAvatar(
        api: api,
        personId: id,
        name: 'Sita Sharma',
        photoVersion: version);

Widget host(List<Widget> children) =>
    MaterialApp(home: Scaffold(body: Column(children: children)));

void main() {
  testWidgets('shows the photo, fetched with the session header',
      (tester) async {
    final api = apiWith((request) async {
      expect(request.url.path, '/genealogy/people/p1/photo');
      expect(request.headers['Authorization'], 'Bearer ${token('viewer')}');
      return photo();
    });
    await tester.pumpWidget(host([avatar(api, 'p1')]));
    expect(find.text('SS'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('a 404 keeps the initials', (tester) async {
    var requests = 0;
    final api = apiWith((request) async {
      requests++;
      return http.Response('{}', 404);
    });
    await tester.pumpWidget(host([avatar(api, 'p1')]));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.byType(Image), findsNothing);
    expect(find.text('SS'), findsOneWidget);
  });

  testWidgets('a member shows a photo only when the server row has one',
      (tester) async {
    final paths = <String>[];
    final api = apiWith((request) async {
      paths.add(request.url.path);
      return photo();
    });
    await tester.pumpWidget(host([
      MemberAvatar(
          api: api,
          photo: const {'personId': 'p1', 'version': 'v1'},
          name: 'Sita Sharma'),
      MemberAvatar(api: api, photo: null, name: 'Hari Rai'),
      MemberAvatar(
          api: api, photo: const {'personId': 'p2'}, name: 'Gita Karki'),
    ]));
    await tester.pumpAndSettle();
    expect(paths, ['/genealogy/people/p1/photo']);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('HR'), findsOneWidget);
    expect(find.text('GK'), findsOneWidget);
  });

  testWidgets('asks nothing without a photo version', (tester) async {
    var requests = 0;
    final api = apiWith((request) async {
      requests++;
      return photo();
    });
    await tester.pumpWidget(host([avatar(api, 'p1', version: null)]));
    await tester.pumpAndSettle();
    expect(requests, 0);
  });

  testWidgets('an account change clears the photo and the cache',
      (tester) async {
    var requests = 0;
    final api = apiWith((request) async {
      requests++;
      return requests == 1 ? photo() : http.Response('{}', 404);
    });
    await tester.pumpWidget(host([avatar(api, 'p1')]));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);

    api.setAuthToken(token('someone-else'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);

    await tester.pumpWidget(host([]));
    await tester.pumpWidget(host([avatar(api, 'p1')]));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('two avatars of the same person make one request',
      (tester) async {
    var requests = 0;
    final api = apiWith((request) async {
      requests++;
      return photo();
    });
    await tester.pumpWidget(host([avatar(api, 'p1'), avatar(api, 'p1')]));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.byType(Image), findsNWidgets(2));
  });

  testWidgets('downloads at most four at once', (tester) async {
    final waiting = <Completer<http.Response>>[];
    final api = apiWith((request) {
      waiting.add(Completer<http.Response>());
      return waiting.last.future;
    });
    await tester
        .pumpWidget(host([for (var i = 0; i < 6; i++) avatar(api, 'p$i')]));
    await tester.pump();
    expect(waiting, hasLength(4));
    for (var i = 0; i < 6; i++) {
      waiting[i].complete(photo());
      await tester.pumpAndSettle();
    }
    expect(waiting, hasLength(6));
    expect(find.byType(Image), findsNWidgets(6));
  });
}
