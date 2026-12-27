import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/new_family/distant_join_flows.dart';
import 'package:kashyap_mobile/screens/new_family/family_pages_models.dart';
import 'package:kashyap_mobile/screens/new_family/find_their_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/place_not_known_screen.dart';
import 'package:kashyap_mobile/services/distant_join.dart';
import 'package:kashyap_mobile/services/friendly_error.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);

  for (final look in looks) {
    final ne = look.language == 'ne';

    testWidgets('picture: place_not_known_threads ${look.name}', (tester) async {
      await pumpSmall(
        tester,
        PlaceNotKnownScreen(
          info: PlaceNotKnownInfo(
            viewerName: ne ? 'सलमा अन्सारी' : 'Salma Ansari',
            familyName: ne ? 'अन्सारी परिवार' : 'Ansari Family',
            inviterName: ne ? 'इमरान अन्सारी' : 'Imran Ansari',
          ),
          chatThreads: [
            PlaceNotKnownChatThread(
              otherUserId: 'inv-1',
              role: UnplacedChatRole.inviter,
              displayName: ne ? 'इमरान अन्सारी' : 'Imran Ansari',
              lastMessageText: ne ? 'नमस्ते, परिवारमा स्वागत छ।' : 'Welcome to our family chat.',
            ),
            PlaceNotKnownChatThread(
              otherUserId: 'adm-1',
              role: UnplacedChatRole.familyAdmin,
              displayName: ne ? 'किरण राई' : 'Kiran Rai',
              lastMessageText: ne ? 'हजुरबाको नाम भन्न सक्नुहुन्छ?' : 'Could you share your grandfather’s name?',
            ),
          ],
          onOpenChatThread: (_) async {},
          onViewInvites: () async {},
        ),
        language: look.language,
        dark: look.dark,
        height: 1180,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'place_not_known_threads_${look.name}');
    });

    testWidgets('picture: unplaced_chat ${look.name}', (tester) async {
      final api = GenealogyApiService(baseUrl: 'http://127.0.0.1:0');
      await pumpSmall(
        tester,
        UnplacedChatScreen(
          api: api,
          title: ne ? 'किरण राई' : 'Kiran Rai',
          role: UnplacedChatRole.familyAdmin,
          initialDetail: UnplacedChatDetail(
            conversationId: 'conv-1',
            otherUserId: 'adm-1',
            otherRole: UnplacedChatRole.familyAdmin,
            otherNameNe: 'किरण राई',
            otherNameEn: 'Kiran Rai',
            messages: [
              UnplacedChatMessage(
                id: 'm1',
                senderId: 'adm-1',
                isMine: false,
                text: ne ? 'नमस्ते, स्थान खोज्न मद्दत गर्दैछु।' : 'Hello, helping find your place.',
                createdAt: '2026-12-27T00:00:00.000Z',
              ),
              UnplacedChatMessage(
                id: 'm2',
                senderId: 'me-1',
                isMine: true,
                text: ne ? 'धन्यवाद!' : 'Thank you!',
                createdAt: '2026-12-27T00:01:00.000Z',
              ),
            ],
          ),
        ),
        language: look.language,
        dark: look.dark,
        height: 640,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'unplaced_chat_${look.name}');
    });

    testWidgets('picture: unplaced_chat_blocked_neutral ${look.name}', (tester) async {
      final api = GenealogyApiService(baseUrl: 'http://127.0.0.1:0');
      await pumpSmall(
        tester,
        UnplacedChatScreen(
          api: api,
          title: ne ? 'इमरान अन्सारी' : 'Imran Ansari',
          role: UnplacedChatRole.inviter,
          initialDetail: const UnplacedChatDetail(
            conversationId: 'conv-1',
            otherUserId: 'inv-1',
            otherRole: UnplacedChatRole.inviter,
            blocked: true,
            blockedByMe: false,
            canWrite: false,
          ),
        ),
        language: look.language,
        dark: look.dark,
        height: 640,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'unplaced_chat_blocked_neutral_${look.name}');
    });

    testWidgets('picture: unplaced_chat_blocked_mine ${look.name}', (tester) async {
      final api = GenealogyApiService(baseUrl: 'http://127.0.0.1:0');
      await pumpSmall(
        tester,
        UnplacedChatScreen(
          api: api,
          title: ne ? 'इमरान अन्सारी' : 'Imran Ansari',
          role: UnplacedChatRole.inviter,
          initialDetail: const UnplacedChatDetail(
            conversationId: 'conv-1',
            otherUserId: 'inv-1',
            otherRole: UnplacedChatRole.inviter,
            blocked: true,
            blockedByMe: true,
            canWrite: false,
          ),
        ),
        language: look.language,
        dark: look.dark,
        height: 640,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'unplaced_chat_blocked_mine_${look.name}');
    });

    testWidgets('picture: find_their_place_single_admin ${look.name}', (tester) async {
      final soloError = friendlyError(
        const ApiRequestException(409, 'raw', errorCode: 'NO_SECOND_CONFIRMATION_PERSON'),
        nepali: ne,
      );
      await pumpSmall(
        tester,
        FindTheirPlaceScreen(
          familyName: ne ? 'मगर परिवार' : 'Magar Family',
          members: [
            WaitingMemberInfo(
              id: 'm1',
              name: ne ? 'रेशम मगर' : 'Resham Magar',
              invitedByName: ne ? 'कमला मगर' : 'Kamala Magar',
              daysAgo: 2,
            ),
          ],
          onPlaceInTree: (_) async => throw const ApiRequestException(
            409,
            'raw',
            errorCode: 'NO_SECOND_CONFIRMATION_PERSON',
          ),
          onChat: (_) async {},
        ),
        language: look.language,
        dark: look.dark,
        height: 820,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('find-place-place-m1')));
      await tester.pumpAndSettle();
      expect(find.text(soloError), findsOneWidget);
      expect(tester.takeException(), isNull);
      await picture(tester, 'find_their_place_single_admin_${look.name}');
    });
  }
}
