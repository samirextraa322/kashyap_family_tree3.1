// Signing up, signing in and out, a forgotten password, and the first person.
import 'family.dart';
import 'support.dart';

Future<void> accountSteps() async {
  branchId = (await control('/branch'))['id'] as String;

  await step('everyone signs up with email and password', () async {
    for (final phone in [...family, kamal, dorje, nabin, admin, checker]) {
      await phone.signUp();
    }
    await control('/role?email=${admin.email}&role=SUPER_ADMIN');
    await control('/role?email=${checker.email}&role=BRANCH_ADMIN');
    await admin.signIn();
    await checker.signIn();
  });

  await step('wrong password, sign out and in', () async {
    final session = ram.api.authToken;
    await ram.api.logout();
    check('signed out', ram.api.authToken == null);
    check('the saved session is gone', await ram.session.read() == null);
    final wrong = await statusOf(() => ram.api
        .signInWithPassword(ram.email, 'not-the-password', platform: 'android'));
    check('a wrong password is refused with 401', wrong == 401, wrong);
    final unknown = await statusOf(() => ram.api.signInWithPassword(
        'nobody.journey@example.test', 'not-the-password',
        platform: 'android'));
    check('an unknown email looks the same', unknown == 401, unknown);
    await ram.signIn();
    check('signed in again', ram.api.chatAccountId == ram.userId,
        '${session != null} ${ram.api.chatAccountId}');
    check('the session is restored on a restart', await ram.api.restoreSession());
  });

  await step('forgotten password', () async {
    await sita.api.logout();
    await control('/waited');
    final sent = await sita.api.requestEmailOtp(sita.email);
    await sita.api.verifyOtp(
        sent['otpSessionId'] as String, await mailedCode(sita.email),
        email: true, platform: 'android');
    final old = sita.password;
    sita.password = 'journey-password-2';
    await sita.api.setEmailPassword(sita.password);
    await sita.api.logout();
    final refused = await statusOf(() =>
        sita.api.signInWithPassword(sita.email, old, platform: 'android'));
    check('the old password no longer works', refused == 401, refused);
    await sita.signIn();
    check('the new password works', sita.api.chatAccountId == sita.userId);
  });

  await step('everyone fills in their own profile', () async {
    // Gita types a Nepali name, the others an English one. Hari and Gita join
    // by asking to link, so that typed name is all the tree has for them.
    gita.typed = 'ne';
    hari.ownNameOnly = gita.ownNameOnly = true;
    for (final phone in [...family, kamal, dorje, nabin]) {
      await phone.onboard();
      final me = await phone.api.getMyProfile();
      check(
          '${phone.key}: profile done and not yet in the tree',
          (me['onboarding'] as Map)['completed'] == true &&
              me['personId'] == null,
          me['onboarding']);
    }
  });

  await step('the first person asks and two admins approve', () async {
    ram.personId = await adminAdds(ram.nameNe, ram.nameEn, ram.born);
    final claim = await ram.api.createProfileClaim({
      'targetPersonId': ram.personId,
      'relationshipDescription': 'This is me, a made-up person',
      'statementOfTruth': true,
      'evidenceAttachments': <Map<String, dynamic>>[],
    });
    await checker.post('/claims/${claim['id']}/tier1-review',
        {'decision': 'VOUCHED', 'notes': 'Made-up check'});
    await admin.post('/claims/${claim['id']}/tier2-review',
        {'decision': 'APPROVED', 'notes': 'Made-up approval'});
    final me = await ram.api.getMyProfile();
    check('ram is in the tree', me['personId'] == ram.personId, me['personId']);
    final mine = await ram.get('/claims/mine?paged=true') as Map;
    check('his claim shows as approved',
        (mine['items'] as List).single['status'] == 'APPROVED', mine);
    // Approving the claim links him but gives no member role, unlike a code or
    // a confirmed link (reported to the owner). The admin website's "Give role".
    final code =
        await statusOf(() => ram.post('/genealogy/family-codes'));
    // ignore: avoid_print
    print('NOTE family code straight after claim approval: $code');
    await admin.post('/auth/roles/assign',
        {'userId': ram.userId, 'role': 'VERIFIED_MEMBER', 'branchId': branchId});
  });
}
