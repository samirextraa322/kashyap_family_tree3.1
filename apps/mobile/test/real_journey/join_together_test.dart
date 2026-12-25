// Journey 1: a new person signs up on the real screens, either finds their name
// or asks to be added, an admin approves, and Home shows the family.
// Skipped unless scripts/real-journey.sh starts it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';
import 'together_support.dart';

final world = World('tj');
final sunita = Phone(
    'tj-sunita', 'सुनिता उदाहरण', 'Sunita Udaharan', '1996-03-03',
    gender: 'FEMALE');
final rohan =
    Phone('tj-rohan', 'रोहन उदाहरण', 'Rohan Udaharan', '1997-04-04');
late String baje, buwa, sunitaId, dajuId;
final father =
    Phone('tj-buwa', 'टेकबहादुर उदाहरण', 'Tekbahadur Udaharan', '1968-01-01');

/// The sign-up pages, up to the offer to connect the family.
Future<void> signUpOnScreen(Device phone, Phone who) async {
  await phone.tester.runAsync(() => control('/limits-over'));
  await phone.openApp();
  await phone.tap('sign-in-create');
  await phone.write('sign-in-email', who.email);
  await phone.tap('sign-in-submit');
  final code = await phone.tester.runAsync(() => mailedCode(who.email));
  await phone.write('sign-in-code', code!);
  // Six digits send themselves.
  if (find.byKey(const Key('new-password')).evaluate().isEmpty) {
    await phone.tap('sign-in-submit');
  }
  await phone.write('new-password', who.password);
  await phone.tap('new-password-save');

  await phone.write('onboarding-name', who.nameEn);
  final gender = find.byKey(Key('gender-${who.gender}'));
  var asked = false;
  Future<void> answer() async {
    if (asked || gender.evaluate().isEmpty) return;
    asked = true;
    await phone.tap(gender);
  }

  await answer();
  await phone.tap('onboarding-next');
  await phone.write('onboarding-birth', who.born);
  await answer();
  await phone.tap('onboarding-save');
  final saved = await phone.tester.runAsync(() async {
    await who.signIn();
    return who.api.getMyProfile();
  });
  who.userId = phone.api.chatAccountId!;
  check('${who.key}: asked man or woman', asked, phone.texts);
  check(
      '${who.key}: the answer is saved',
      (saved!['personalProfile'] as Map)['gender'] == who.gender,
      saved['personalProfile']);
}

void main() {
  test('the family that is already in the tree', () async {
    HttpOverrides.global = null;
    await step('journey 1 setup', () async {
      await world.start();
      baje = await world.adds('हर्कबहादुर उदाहरण', 'Harkabahadur Udaharan',
          '1940-01-01', living: 'DECEASED');
      buwa = await world.adds('टेकबहादुर उदाहरण', 'Tekbahadur Udaharan',
          '1968-01-01', parents: [baje]);
      dajuId = await world.adds(
          'दिनेश उदाहरण', 'Dinesh Udaharan', '1992-01-01',
          parents: [buwa]);
      await world.account(father);
      await world.joins(father, buwa);
      sunitaId = await world.adds(
          'सुनिता उदाहरण', 'Sunita Udaharan', '1996-03-03',
          gender: 'FEMALE', parents: [buwa]);
    });
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, skip: apiUrl.isEmpty);

  journey('sign up, "My name may already be there", "This is me"',
      (tester) async {
    final phone = Device(tester);
    await signUpOnScreen(phone, sunita);
    check('the family step offers the search',
        find.byKey(const Key('family-step-find')).evaluate().isNotEmpty,
        phone.texts);
    // Without a relative's code a newcomer is shown nobody.
    final code = await tester.runAsync(() async {
      await father.signIn();
      return (await father.post('/genealogy/family-codes') as Map)['code']
          as String;
    });
    await phone.write('family-code-input', code!);
    await phone.tap('family-code-use');
    check('the code is taken',
        phone.net.log.any((l) => RegExp(r'redeem 20\d').hasMatch(l)),
        phone.net.log.where((l) => l.contains('family-codes')).toList());
    // The page to ask a relative opened; the newcomer goes back to the offer.
    await tester.pageBack();
    await phone.settle();
    await phone.tap('family-step-find');
    await phone.write('family-search-query', 'Sunita');
    final mine = find.text('This is my record');
    check('her own record is found and can be claimed',
        await phone.reveal(mine), phone.texts);
    await phone.tap(mine);
    check('the claim page names her', phone.says('Sunita Udaharan'),
        phone.texts);
    await phone.write(find.byKey(const ValueKey('claim-description')),
        'This is me. Tekbahadur is my father.');
    await phone.tap(find.byType(Checkbox));
    await phone.tap(find.byType(ElevatedButton));
    check('the claim is sent',
        phone.net.log.any((l) => RegExp(r'POST .*/claims 20\d').hasMatch(l)),
        phone.net.log.where((l) => l.contains('claims')).toList());

    // The newcomer is not yet family: nothing of it may show.
    await tester.runAsync(() async {
      final other = await statusOf(
          () => sunita.api.requestJson('/genealogy/people/$dajuId'));
      check('before approval the brother cannot be opened', other == 404, other);
      final home = await statusOf(
          () => sunita.api.requestJson('/elder-answers/home'));
      check('before approval no family story', home == 403, home);
    });

    await tester.runAsync(() async {
      final claims = await world.adminGet('/claims');
      final rows = claims is List ? claims : (claims as Map)['items'] as List;
      final claim = rows
          .cast<Map>()
          .firstWhere((c) => c['targetPersonId'] == sunitaId);
      await world.checker.post('/claims/${claim['id']}/tier1-review',
          {'decision': 'VOUCHED', 'notes': 'Made-up check'});
      await world.adminPost('/claims/${claim['id']}/tier2-review',
          {'decision': 'APPROVED', 'notes': 'Made-up approval'});
    });

    await phone.openApp();
    check('Home names her father',
        await phone.reveal(find.textContaining('Tekbahadur')), phone.texts);
    await tester.runAsync(() async {
      final me = await sunita.api.getMyProfile();
      check('she is in the tree', me['personId'] == sunitaId, me);
      final code = await statusOf(() => phone.api
          .requestJson('/genealogy/family-codes', method: 'POST', data: {}));
      // ignore: avoid_print
      print('NOTE family code after claim approval: $code');
    });
    await phone.close();
  });

  journey('nobody found: "I am not listed, add me"', (tester) async {
    final phone = Device(tester);
    await signUpOnScreen(phone, rohan);
    await phone.tap('family-step-not-listed');
    // No code: the search shows nobody, and the names are enough.
    await phone.write('ask-search', 'Tekbahadur');
    check('nobody of the family is shown without a code',
        find.byKey(Key('ask-person-$buwa')).evaluate().isEmpty, phone.texts);
    await phone.write('ask-father', 'Tekbahadur Udaharan');
    await phone.tap('ask-send');
    check('the request is sent',
        phone.net.log.any((l) => l.endsWith('/newcomers/ask 200')),
        phone.net.log.where((l) => l.contains('newcomers')).toList());

    await phone.openApp();
    // A second start: the family step is not offered again and Home says what waits.
    check('Home says a request waits',
        await phone.reveal(find.byKey(const Key('newcomer-asked'))),
        phone.texts);
    check('no relative is shown to an unconfirmed newcomer',
        !phone.says('Dinesh') && !phone.says('Harkabahadur'), phone.texts);
    await tester.runAsync(() async {
      for (final id in [dajuId, sunitaId, baje]) {
        final got = await statusOf(
            () => rohan.api.requestJson('/genealogy/people/$id'));
        check('the newcomer cannot open a relative', got == 404, got);
      }
    });

    await tester.runAsync(() async {
      final ask = (await world.waiting()).firstWhere((r) =>
          (r['requestType'] ?? r['type']) == 'ADD_ME' &&
          r['requesterUserId'] == rohan.userId);
      final changes = ask['proposedChanges'] as Map;
      check('the admin sees man or woman', changes['gender'] == 'MALE', changes);
      check('the admin sees the written father',
          changes['fatherName'] == 'Tekbahadur Udaharan', changes);
      final added = await world.adminPost('/newcomers/${ask['id']}/add',
          {'relativePersonId': buwa, 'relation': 'CHILD'}) as Map;
      rohan.personId = added['personId'] as String;
    });

    await phone.openApp();
    check('after approval Home names the father',
        await phone.reveal(find.textContaining('Tekbahadur')), phone.texts);
    check('and no request is said to wait',
        find.byKey(const Key('newcomer-asked')).evaluate().isEmpty, phone.texts);
    await tester.runAsync(() async {
      final me = await rohan.api.getPerson(rohan.personId);
      check('his father is recorded',
          me.parents.any((p) => p.targetPersonId == buwa), me.parents.length);
      for (final id in [dajuId, sunitaId, baje]) {
        final got = await statusOf(
            () => rohan.api.requestJson('/genealogy/people/$id'));
        check('the new member can open a close relative', got == 200, got);
      }
    });
    await phone.close();
  });
}
