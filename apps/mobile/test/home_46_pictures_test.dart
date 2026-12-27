import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

const _outDir = String.fromEnvironment(
  'HOME46_DIR',
  defaultValue: '',
);

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

class _NoSocketApi extends GenealogyApiService {
  _NoSocketApi({super.sessionStore, super.chatOutboxStore, super.client});

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat socket in tests');
}

GenealogyApiService _picApi({
  required bool nepali,
  required bool newUser,
}) {
  final svc = _NoSocketApi(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient((req) async {
      final path = req.url.path;
      if (path == '/profile/me') {
        return jsonResponse({
          'id': 'u-me',
          'personId': 'p-me',
          'avatarAssetId': newUser ? null : 'asset-me',
          'person': {
            'primaryNameEnglish': newUser ? 'Rina Rai' : 'Bina Gurung',
            'primaryNameNepali': newUser ? 'रिना राई' : 'बिना गुरुङ',
          },
          'personalProfile': {
            'fullName': newUser ? 'Rina Rai' : 'Bina Gurung',
          },
        });
      }
      if (path == '/genealogy/people/p-me') {
        if (newUser) {
          return jsonResponse({
            'id': 'p-me',
            'primaryNameEnglish': 'Rina Rai',
            'primaryNameNepali': 'रिना राई',
            'gender': 'FEMALE',
            'livingStatus': 'LIVING',
            'parents': [
              {
                'id': 'rel-mohan',
                'targetPersonId': 'p-mohan',
                'person': {
                  'id': 'p-mohan',
                  'primaryNameEnglish': 'Mohan Rai',
                  'primaryNameNepali': 'मोहन राई',
                  'gender': 'MALE',
                  'livingStatus': 'LIVING',
                },
              },
              {
                'id': 'rel-tara',
                'targetPersonId': 'p-tara',
                'person': {
                  'id': 'p-tara',
                  'primaryNameEnglish': 'Tara Rai',
                  'primaryNameNepali': 'तारा राई',
                  'gender': 'FEMALE',
                  'livingStatus': 'LIVING',
                },
              },
            ],
            'spouses': [],
            'siblings': [],
            'children': [],
          });
        }
        return jsonResponse({
          'id': 'p-me',
          'primaryNameEnglish': 'Bina Gurung',
          'primaryNameNepali': 'बिना गुरुङ',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'parents': [
            {
              'id': 'rel-mom',
              'targetPersonId': 'p-mom',
              'person': {
                'id': 'p-mom',
                'primaryNameEnglish': 'Kamala Gurung',
                'primaryNameNepali': 'कमला गुरुङ',
                'gender': 'FEMALE',
                'livingStatus': 'LIVING',
              },
            },
            {
              'id': 'rel-dad',
              'targetPersonId': 'p-dad',
              'person': {
                'id': 'p-dad',
                'primaryNameEnglish': 'Hari Gurung',
                'primaryNameNepali': 'हरि गुरुङ',
                'gender': 'MALE',
                'livingStatus': 'LIVING',
              },
            },
          ],
          'spouses': [
            {
              'id': 'rel-spouse',
              'targetPersonId': 'p-spouse',
              'person': {
                'id': 'p-spouse',
                'primaryNameEnglish': 'Suresh Thapa',
                'primaryNameNepali': 'सुरेश थापा',
                'gender': 'MALE',
                'livingStatus': 'LIVING',
              },
            },
          ],
          'siblings': [
            {
              'id': 'rel-sib',
              'targetPersonId': 'p-sib',
              'person': {
                'id': 'p-sib',
                'primaryNameEnglish': 'Prakash Gurung',
                'primaryNameNepali': 'प्रकाश गुरुङ',
                'gender': 'MALE',
                'livingStatus': 'LIVING',
              },
            },
          ],
          'children': [],
        });
      }
      if (path == '/genealogy/people/p-me/tree') {
        return jsonResponse({
          'id': 'p-me',
          'nameEnglish': newUser ? 'Rina Rai' : 'Bina Gurung',
          'nameNepali': newUser ? 'रिना राई' : 'बिना गुरुङ',
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
          'spouses': [],
          'ancestors': [],
          'children': [],
        });
      }
      if (path == '/families/mine') {
        return jsonResponse({
          'canStartFamily': false,
          'families': [
            {
              'familyId': 'fam-1',
              'nameEnglish': 'Gurung Family',
              'nameNepali': 'गुरुङ परिवार',
              'role': newUser ? 'MEMBER' : 'OWNER',
              'isActive': true,
              'reviewsRequests': !newUser,
              'peopleCount': newUser ? 3 : 14,
              'memberCount': newUser ? 1 : 6,
              'canManageAdmins': !newUser,
              'canEdit': !newUser,
            }
          ],
        });
      }
      if (path == '/claims/to-decide') {
        return jsonResponse(newUser
            ? []
            : [
                {
                  'id': 'cl-1',
                  'status': 'PENDING_TIER1',
                  'claimantName': {'en': 'Maya Rai', 'ne': 'माया राई'},
                  'personName': {'en': 'Maya Rai', 'ne': 'माया राई'},
                }
              ]);
      }
      if (path == '/change-requests/to-decide') {
        return jsonResponse(newUser
            ? []
            : [
                {
                  'id': 'ch-1',
                  'type': 'ADD_CHILD',
                  'status': 'PENDING',
                  'requesterName': {'en': 'Hari Gurung', 'ne': 'हरि गुरुङ'},
                  'personName': {'en': 'Rina Gurung', 'ne': 'रिना गुरुङ'},
                }
              ]);
      }
      if (path == '/change-requests/to-confirm') {
        return jsonResponse([]);
      }
      if (path == '/chat/conversations') {
        return jsonResponse([
          {'id': 'c-1', 'type': 'DIRECT', 'unreadCount': newUser ? 0 : 2},
        ]);
      }
      if (path == '/chat/newly-joined') {
        return jsonResponse({'items': []});
      }
      if (path == '/invitations/relatives' ||
          path == '/genealogy/invitations/relatives') {
        return jsonResponse({
          'enabled': true,
          'relatives': newUser
              ? [
                  {
                    'personId': 'p-mohan',
                    'nameEnglish': 'Mohan Rai',
                    'nameNepali': 'मोहन राई',
                  }
                ]
              : [
                  {
                    'personId': 'p-sib',
                    'nameEnglish': 'Prakash Gurung',
                    'nameNepali': 'प्रकाश गुरुङ',
                  }
                ],
          'replies': [],
        });
      }
      if (path == '/life/birthdays/upcoming') {
        final today = DateTime.now();
        final ymd =
            '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
        return jsonResponse({
          'enabled': true,
          'items': newUser
              ? []
              : [
                  {
                    'personId': 'p-mom',
                    'displayName': 'Kamala Gurung',
                    'displayNameNepali': 'कमला गुरुङ',
                    'date': ymd,
                    'daysAway': 0,
                    'canMessage': true,
                  }
                ],
        });
      }
      if (path == '/calendar/events') {
        final future = DateTime.now().add(const Duration(days: 6));
        return jsonResponse(newUser
            ? []
            : [
                {
                  'id': 'ev-puja',
                  'title': 'Family puja',
                  'titleNepali': 'पारिवारिक पूजा',
                  'startsAt': future.toUtc().toIso8601String(),
                  'isAllDay': false,
                  'audienceScope': 'COMMUNITY',
                  'lifecycleState': 'ACTIVE',
                  'location': 'Family home',
                  'myRsvp': 'INVITED',
                  'version': 1,
                }
              ]);
      }
      if (path == '/community/posts') {
        final now = DateTime.now().toUtc();
        return jsonResponse({
          'items': newUser
              ? []
              : [
                  {
                    'id': 'post-1',
                    'moderationStatus': 'PUBLISHED',
                    'content': nepali
                        ? 'बिहानको घाममा गाउँतिरको हिँडाइ — यताको जाडो अझै उस्तै मीठो छ।'
                        : 'Clear winter morning walk above the village — thought everyone abroad would like this view.',
                    'authorNameEnglish': 'Hari Gurung',
                    'authorNameNepali': 'हरि गुरुङ',
                    'createdAt':
                        now.subtract(const Duration(hours: 2)).toIso8601String(),
                    'likesCount': 4,
                    'commentsCount': 1,
                    'isLiked': false,
                  },
                  {
                    'id': 'post-2',
                    'moderationStatus': 'PUBLISHED',
                    'content': nepali
                        ? 'पुसको जाडोमा तातो चिया र घाम — सबैलाई सम्झना!'
                        : 'Warm tea in the morning sun — thinking of everyone far from home!',
                    'authorNameEnglish': 'Kamala Gurung',
                    'authorNameNepali': 'कमला गुरुङ',
                    'createdAt':
                        now.subtract(const Duration(days: 1)).toIso8601String(),
                    'likesCount': 3,
                    'commentsCount': 0,
                    'isLiked': false,
                  },
                ],
          'nextCursor': null,
        });
      }
      if (path == '/cultural/content/published') {
        return jsonResponse([
          {
            'id': 'art-1',
            'slug': 'carved-windows',
            'title_nepali': 'काष्ठकलाका झ्यालहरू',
            'title_english': 'Carved wooden windows',
            'content_nepali': 'नेपाली घरका झ्यालहरू काष्ठकलाका सुन्दर नमुना हुन्।',
            'content_english':
                'Traditional carved wooden windows are a signature heritage craft.',
            'provenance': 'Community archive',
            'version': 1,
          }
        ]);
      }
      if (path == '/cultural/content/questions/this-week') {
        return jsonResponse({
          'question': {
            'id': 'q-1',
            'textNepali': 'त्यसबेला एक ठाउँबाट अर्को ठाउँ कसरी जानुहुन्थ्यो?',
            'textEnglish':
                'How did you travel from place to place in those days?',
          },
        });
      }
      if (path == '/elder-answers/elders') {
        return jsonResponse({
          'eldest': false,
          'answeredQuestionIds': [],
          'elders': [
            {
              'personId': 'p-dad',
              'nameEnglish': 'Hari',
              'nameNepali': 'हरि',
            }
          ],
          'others': [],
        });
      }
      if (path == '/genealogy/link-requests') {
        return jsonResponse({'incoming': [], 'outgoing': []});
      }
      if (path == '/notifications/broadcasts' || path == '/notifications') {
        return jsonResponse([]);
      }
      if (path == '/notifications/unread-count') {
        return jsonResponse({'count': newUser ? 0 : 1});
      }
      if (path == '/shraddha/upcoming') {
        return jsonResponse({'enabled': false, 'items': []});
      }
      if (path == '/genealogy/search') {
        return jsonResponse([]);
      }
      if (path == '/chat/reach/p-mom') {
        return jsonResponse({'action': 'MESSAGE'});
      }
      if (path.startsWith('/community/audience')) {
        return jsonResponse({'audience': 'COMMUNITY', 'canChoose': false});
      }
      return jsonResponse({});
    }),
  );
  svc.setAuthToken(_jwt('u-me'));
  return svc;
}

Future<void> _savePic(WidgetTester tester, String name) async {
  if (_outDir.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(_outDir).create(recursive: true);
    await File('$_outDir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _decodeImages(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate().toList()) {
      await precacheImage((element.widget as Image).image, element,
          onError: (_, __) {});
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  for (final (name, lang, dark, newUser, height) in [
    ('light', 'en', false, false, 844.0),
    ('dark', 'en', true, false, 844.0),
    ('nepali', 'ne', false, false, 844.0),
    ('new-user', 'en', false, true, 844.0),
    ('whole-page', 'en', false, false, 1820.0),
  ]) {
    testWidgets('HOME-46 picture: $name', (tester) async {
      debugDisableShadows = false;
      try {
        tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
        tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        final api = _picApi(nepali: lang == 'ne', newUser: newUser);
        addTearDown(api.dispose);
        await pumpSmall(
          tester,
          PersonSearchScreen(apiService: api),
          language: lang,
          dark: dark,
          width: 390,
          height: height,
          scale: 1,
        );
        await tester.pumpAndSettle();
        await _decodeImages(tester);
        await _savePic(tester, name);
        expect(tester.takeException(), isNull);
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}
