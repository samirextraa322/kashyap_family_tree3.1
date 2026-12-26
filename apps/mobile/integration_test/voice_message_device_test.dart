import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/session_store.dart';

import 'm4_live_api_device_test.dart'
    show api, completeFirstProfile, phone, press, reviewerLogin, until;

/// Fictional data only: records with the phone's real microphone, sends through
/// the real API and plays the stored message back. The runner grants the
/// microphone permission beforehand.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Records, sends and plays a voice message', (tester) async {
    await SecureSessionStore().clear();
    final service = GenealogyApiService();
    addTearDown(service.dispose);
    await tester.pumpWidget(KashyapApp(apiService: service));
    await until(tester, find.byKey(const Key('sign-in-phone')));
    await tester.enterText(find.byKey(const Key('sign-in-phone')), phone);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byKey(const Key('sign-in-code')));
    final otp =
        await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(phone)}');
    await tester.enterText(
        find.byKey(const Key('sign-in-code')), otp['otp'] as String);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await completeFirstProfile(tester, service, 'Fictional speaker');

    final reviewer = await reviewerLogin('+9779800000002');
    final branch = (await api('/genealogy/branches', token: reviewer) as List)
        .cast<Map>()
        .firstWhere((row) => row['code'] == 'KASKI');
    final group = await api('/chat/conversations',
        token: reviewer,
        data: {
          'type': 'FAMILY_BRANCH',
          'branchId': branch['id'],
          'title': 'Fictional voice group',
        }) as Map;
    final path = '/chat/conversations/${group['id']}';
    await api('$path/join', token: service.authToken, data: {});

    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
            builder: (_) => ChatConversationScreen(
                api: service,
                conversation: {...group, 'isParticipant': true},
                userId: service.chatAccountId!)));
    final microphone = find.byKey(const Key('voice-record'));
    await until(tester, microphone);

    // Deleting leaves nothing behind.
    await press(tester, microphone);
    await until(tester, find.byKey(const Key('voice-delete')));
    await press(tester, find.byKey(const Key('voice-delete')));
    await until(tester, microphone);

    await press(tester, microphone);
    await until(tester, find.byKey(const Key('voice-send')));
    final speakUntil = DateTime.now().add(const Duration(seconds: 4));
    while (DateTime.now().isBefore(speakUntil)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    debugPrint('[TOUR] voice-recording');
    await Future<void>.delayed(const Duration(seconds: 2));
    await press(tester, find.byKey(const Key('voice-send')));

    Map? sent;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (sent == null && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 300));
      final messages =
          await api('$path/messages', token: service.authToken) as List;
      sent = messages
          .cast<Map>()
          .where((row) => row['attachment'] != null)
          .firstOrNull;
    }
    expect(sent, isNotNull, reason: 'The voice message never reached the API');
    expect(sent!['attachment']['mimeType'], 'audio/mp4');
    expect(sent['attachment']['durationSeconds'], inInclusiveRange(4, 9));

    final play = find.byKey(ValueKey('voice-play-${sent['id']}'));
    await until(tester, play);
    await press(tester, play);
    // The real player accepts the file: the button turns into Pause.
    await until(tester,
        find.descendant(of: play, matching: find.byIcon(Icons.pause_rounded)));
    debugPrint('[TOUR] voice-playing');
    await Future<void>.delayed(const Duration(seconds: 1));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
