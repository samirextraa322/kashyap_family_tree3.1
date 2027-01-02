import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/event_photo_viewer.dart';
import 'package:kashyap_mobile/services/event_photo_cache.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/event_photos_section.dart';
import 'native_session_test.dart' show jsonResponse;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

const _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

final _pngBytes = base64Decode(_pngBase64);

String _token(String user) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': user})))}.signature';

Widget _app(
  Widget child, {
  String locale = 'en',
  double textScale = 1.0,
}) =>
    MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(360, 740),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [child],
          ),
        ),
      ),
    );

Map<String, dynamic> _photo({
  required String id,
  String status = 'READY',
  bool canRemove = false,
  String nameEn = 'Fictional member',
  String nameNe = 'काल्पनिक सदस्य',
  String createdAt = '2026-12-20T04:15:00Z',
}) =>
    {
      'id': id,
      'createdAt': createdAt,
      'uploaderName': nameEn,
      'uploaderNameEnglish': nameEn,
      'uploaderNameNepali': nameNe,
      'status': status,
      'canRemove': canRemove,
    };

void main() {
  testWidgets('shows 3-column grid and loads thumbnails with session header',
      (tester) async {
    final headers = <String>[];
    final api = GenealogyApiService(
      client: MockClient((request) async {
        headers.add(request.headers['authorization'] ?? '');
        if (request.url.path == '/calendar/events/evt-1/photos') {
          return jsonResponse({
            'items': [
              _photo(id: 'p1', canRemove: true),
              _photo(id: 'p2'),
              _photo(id: 'p3'),
              _photo(id: 'p4', status: 'PROCESSING'),
            ],
            'nextBefore': null,
          });
        }
        expect(request.url.queryParameters['variant'], 'thumbnail');
        return http.Response.bytes(
          _pngBytes,
          200,
          headers: {'content-type': 'image/webp'},
        );
      }),
    )..setAuthToken(_token('member-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _app(EventPhotosSection(api: api, eventId: 'evt-1', canAdd: true)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('Add photos'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.byKey(const ValueKey('event-photo-tile-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('event-photo-tile-p4')), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.waiting), findsOneWidget);
    expect(headers.every((h) => h.startsWith('Bearer ')), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('empty state shows quiet prompt only when canAdd is true',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse({
            'items': <Map<String, dynamic>>[],
            'nextBefore': null,
          })),
    )..setAuthToken(_token('member-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _app(EventPhotosSection(api: api, eventId: 'evt-1', canAdd: true)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add the first photo of this day.'), findsOneWidget);

    await tester.pumpWidget(
      _app(EventPhotosSection(api: api, eventId: 'evt-2', canAdd: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Photos'), findsNothing);
    expect(find.text('Add the first photo of this day.'), findsNothing);
  });

  testWidgets('hides the whole section quietly when first load fails',
      (tester) async {
    final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse({'message': 'Not found'}, 404)),
    )..setAuthToken(_token('member-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _app(EventPhotosSection(api: api, eventId: 'evt-hidden', canAdd: true)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Photos'), findsNothing);
    expect(find.byKey(const ValueKey('event-photos-add')), findsNothing);
  });

  testWidgets('adding a photo shows uploading tile then processing hourglass',
      (tester) async {
    const channel = MethodChannel('kashyap/event_photos_test_picker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        if (call.method == 'pickPhotos') return ['photo-1'];
        expect(call.method, 'readPhoto');
        expect(call.arguments, 'photo-1');
        return {'mimeType': 'image/png', 'dataBase64': _pngBase64};
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final uploadCompleter = Completer<http.Response>();
    var uploaded = false;
    final api = GenealogyApiService(
      client: MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path == '/calendar/events/evt-1/photos') {
          return uploadCompleter.future;
        }
        return jsonResponse({
          'items': [
            if (uploaded) _photo(id: 'new-photo', status: 'PROCESSING'),
          ],
          'nextBefore': null,
        });
      }),
    )..setAuthToken(_token('member-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(
      _app(
        EventPhotosSection(
          api: api,
          eventId: 'evt-1',
          canAdd: true,
          pickerChannel: channel,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('event-photos-add')));
    await tester.pump();
    expect(find.byKey(const ValueKey('event-photo-uploading-0')), findsOneWidget);

    uploaded = true;
    uploadCompleter.complete(jsonResponse({'id': 'new-photo'}, 201));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('event-photo-uploading-0')), findsNothing);
    expect(find.byKey(const ValueKey('event-photo-tile-new-photo')), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.waiting), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  Future<List<String>> addBatch(
    WidgetTester tester,
    List<String> chosen, {
    int? failFrom,
    Set<String> unreadable = const {},
  }) async {
    const channel = MethodChannel('kashyap/event_photos_batch_picker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'pickPhotos') return chosen;
      if (unreadable.contains(call.arguments)) {
        throw PlatformException(code: 'FILE');
      }
      return {'mimeType': 'image/png', 'dataBase64': _pngBase64};
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final uploads = <String>[];
    final api = GenealogyApiService(
      client: MockClient((request) async {
        if (request.method == 'POST') {
          if (failFrom != null && uploads.length >= failFrom) {
            uploads.add('refused');
            return jsonResponse({'message': 'Too many'}, 429);
          }
          final body = jsonDecode(request.body) as Map;
          uploads.add(body['clientUploadId'] as String);
          return jsonResponse({'id': 'photo-${uploads.length}'}, 201);
        }
        return jsonResponse({'items': <Object>[], 'nextBefore': null});
      }),
    )..setAuthToken(_token('member-1'));
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(EventPhotosSection(
        api: api, eventId: 'evt-1', canAdd: true, pickerChannel: channel)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('event-photos-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-photo-uploading-0')), findsNothing);
    return uploads;
  }

  testWidgets('several chosen photos are all uploaded once each',
      (tester) async {
    final uploads = await addBatch(tester, ['a', 'b', 'c']);
    expect(uploads.toSet(), hasLength(3));
    expect(find.textContaining('photos added'), findsNothing);
  });

  testWidgets('one unreadable photo does not stop the others', (tester) async {
    final uploads =
        await addBatch(tester, ['a', 'b', 'c'], unreadable: {'b'});
    expect(uploads, hasLength(2));
    expect(find.textContaining('2 of 3 photos added.'), findsOneWidget);
  });

  testWidgets('a refused upload stops the batch and says how many were added',
      (tester) async {
    final uploads =
        await addBatch(tester, ['a', 'b', 'c', 'd'], failFrom: 1);
    expect(uploads, hasLength(2));
    expect(uploads.last, 'refused');
    expect(find.textContaining('1 of 4 photos added.'), findsOneWidget);
  });

  testWidgets('a very large choice is limited and explained', (tester) async {
    final uploads =
        await addBatch(tester, [for (var i = 0; i < 23; i++) 'photo $i']);
    expect(uploads, hasLength(20));
    expect(find.textContaining('20 photos at a time'), findsOneWidget);
  });

  testWidgets('viewer shows delete only when canRemove and asks before removing',
      (tester) async {
    var deleted = false;
    final api = GenealogyApiService(
      client: MockClient((request) async {
        if (request.method == 'DELETE') {
          deleted = true;
          return jsonResponse({'success': true});
        }
        return http.Response.bytes(
          _pngBytes,
          200,
          headers: {'content-type': 'image/webp'},
        );
      }),
    )..setAuthToken(_token('member-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: EventPhotoViewer(
          key: const ValueKey('viewer-ro'),
          api: api,
          eventId: 'evt-1',
          photos: [_photo(id: 'p-ro', canRemove: false)],
          initialIndex: 0,
          onRemoved: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-photo-delete')), findsNothing);

    final removedIds = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EventPhotoViewer(
          key: const ValueKey('viewer-rm'),
          api: api,
          eventId: 'evt-1',
          photos: [_photo(id: 'p-rm', canRemove: true)],
          initialIndex: 0,
          onRemoved: removedIds.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('event-photo-delete')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('event-photo-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Remove this photo?'), findsOneWidget);
    expect(deleted, isFalse);

    await tester.tap(find.byKey(const ValueKey('event-photo-confirm-remove')));
    await tester.pumpAndSettle();
    expect(deleted, isTrue);
    expect(removedIds, ['p-rm']);
    expect(EventPhotoCache.of(api).peek('evt-1', 'p-rm', 'display'), isNull);
  });

  testWidgets('cache drops bytes when session account changes', (tester) async {
    var downloads = 0;
    final api = GenealogyApiService(
      client: MockClient((_) async {
        downloads++;
        return http.Response.bytes(
          _pngBytes,
          200,
          headers: {'content-type': 'image/webp'},
        );
      }),
    )..setAuthToken(_token('account-a'));
    addTearDown(api.dispose);

    final cache = EventPhotoCache.of(api);
    await cache.load('evt-1', 'p1', 'thumbnail');
    expect(downloads, 1);
    expect(cache.peek('evt-1', 'p1', 'thumbnail'), isNotNull);

    api.setAuthToken(_token('account-b'));
    expect(cache.peek('evt-1', 'p1', 'thumbnail'), isNull);
  });

  for (final locale in ['en', 'ne']) {
    testWidgets('fits 360x740 at text scale 2.0 without overflow ($locale)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final api = GenealogyApiService(
        client: MockClient((_) async => jsonResponse({
              'items': <Map<String, dynamic>>[],
              'nextBefore': null,
            })),
      )..setAuthToken(_token('member-1'));
      addTearDown(api.dispose);

      await tester.pumpWidget(
        _app(
          EventPhotosSection(api: api, eventId: 'evt-1', canAdd: true),
          locale: locale,
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text(locale == 'ne' ? 'फोटो' : 'Photos'),
        findsOneWidget,
      );
      expect(
        find.text(locale == 'ne' ? 'फोटो थप्नुहोस्' : 'Add photos'),
        findsOneWidget,
      );
      expect(
        find.text(
          locale == 'ne'
              ? 'यस दिनको पहिलो फोटो थप्नुहोस्।'
              : 'Add the first photo of this day.',
        ),
        findsOneWidget,
      );
    });
  }
}
