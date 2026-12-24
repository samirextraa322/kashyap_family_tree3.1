// Bringing the relatives into the tree, and what each of them then sees.
import 'family.dart';
import 'support.dart';

Future<void> treeSteps() async {
  await step('family code, then a child asks to link and both confirm', () async {
    final made = await ram.post('/genealogy/family-codes') as Map;
    final code = made['code'] as String;
    for (final child in [hari, gita]) {
      await child.post('/genealogy/family-codes/redeem', {'code': code});
    }
    await dorje.post('/genealogy/family-codes/redeem', {'code': code});
    final found = await hari.api.searchPersons(query: 'Ramprasad');
    check('hari finds ram by English name after the code',
        found.any((p) => p.id == ram.personId), found.map(describe).toList());
    final foundNe = await hari.api.searchPersons(query: 'रामप्रसाद');
    check('hari finds ram by Nepali name',
        foundNe.any((p) => p.id == ram.personId),
        foundNe.map(describe).toList());

    final sent = await hari.api.postIdempotent('/genealogy/link-requests',
        idempotencyKey: uuid(),
        data: {
          'targetPersonId': ram.personId,
          'relation': 'PARENT_OF_ME',
          'parentRole': 'BIOLOGICAL',
        }) as Map;
    await hari.post('/genealogy/link-requests/${sent['id']}/accept');
    final waiting = await ram.get('/genealogy/link-requests') as Map;
    check('ram sees the request with the child\'s name', '$waiting'.contains(hari.nameEn),
        waiting);
    final done =
        await ram.post('/genealogy/link-requests/${sent['id']}/accept') as Map;
    check('the link is made', done['status'] == 'committed', done);
    hari.personId = (await hari.api.getMyProfile())['personId'] as String? ?? '';
    check('hari is in the tree', hari.personId.isNotEmpty);
  });

  await step('refusing, withdrawing and asking twice', () async {
    Future<Map> propose(Phone who, String key) async => await who.api
        .postIdempotent('/genealogy/link-requests', idempotencyKey: key, data: {
      'targetPersonId': ram.personId,
      'relation': 'PARENT_OF_ME',
      'parentRole': 'BIOLOGICAL',
    }) as Map;

    final strange = await propose(dorje, uuid());
    await dorje.post('/genealogy/link-requests/${strange['id']}/accept');
    final declined = await ram
        .post('/genealogy/link-requests/${strange['id']}/decline') as Map;
    check('ram can refuse', declined['status'] == 'declined', declined);
    check('a refused person is still outside the tree',
        (await dorje.api.getMyProfile())['personId'] == null);
    final late = await statusOf(
        () => ram.post('/genealogy/link-requests/${strange['id']}/accept'));
    check('a refused request cannot be accepted', late == 409, late);

    final key = uuid();
    final first = await propose(gita, key);
    final again = await propose(gita, key);
    check('sending the same request twice makes one', first['id'] == again['id']);
    final withdrawn = await gita
        .post('/genealogy/link-requests/${first['id']}/withdraw') as Map;
    check('gita can take it back', withdrawn['status'] == 'withdrawn', withdrawn);
    final seen = await ram.get('/genealogy/link-requests') as Map;
    check('ram no longer has it to answer',
        !'$seen'.contains('proposed') && !'$seen'.contains('half_accepted'), seen);

    final second = await propose(gita, uuid());
    var other = 200;
    String? otherId;
    other = await statusOf(() async {
      otherId = (await propose(gita, uuid()))['id'] as String;
      return null;
    });
    check('asking again while one waits makes no second request',
        other == 409 || otherId == second['id'], '$other $otherId');
    await gita.post('/genealogy/link-requests/${second['id']}/accept');
    await ram.post('/genealogy/link-requests/${second['id']}/accept');
    gita.personId = (await gita.api.getMyProfile())['personId'] as String? ?? '';
    check('gita is in the tree', gita.personId.isNotEmpty);
  });

  await step('adding a spouse: the children just brought in cannot confirm',
      () async {
    Future<Map> add() => ram.api.submitChangeRequest(
        targetPersonId: ram.personId,
        type: 'ADD_SPOUSE',
        proposedChanges: {
          'primaryNameNepali': sita.nameNe,
          'primaryNameEnglish': sita.nameEn,
          'gender': 'FEMALE',
          'livingStatus': 'LIVING',
        },
        reason: 'No note was given.');
    final sent = await add();
    check('it goes to an admin', sent['confirmation'] == 'ADMIN', sent['confirmation']);
    final twice = await statusOf(add);
    check('the same person cannot be sent twice', twice == 409, twice);
    final ask = await hari.get('/change-requests/to-confirm') as List;
    check('hari, brought in by ram just now, is not asked', ask.isEmpty, ask);
    final strange = await statusOf(
        () => dorje.post('/change-requests/${sent['id']}/confirm'));
    check('a stranger gets 404', strange == 404, strange);
    await admin.post('/change-requests/${sent['id']}/review',
        {'status': 'APPROVED', 'reviewNotes': 'Made-up approval'});
    final detail = await ram.api.getPerson(ram.personId);
    check(
        'ram\'s page shows his wife in both languages',
        detail.spouses.length == 1 &&
            detail.spouses.single.person?.primaryNameNepali == sita.nameNe &&
            detail.spouses.single.person?.primaryNameEnglish == sita.nameEn,
        detail.spouses.map((s) => s.person == null ? s : describe(s.person!)));
    sita.personId = detail.spouses.single.spousePersonId;
    await inviteAndRedeem(sita);
  });

  await step('adding a parent and a brother', () async {
    Future<Map> add(Phone by, String target, String type, String ne, String en,
        {String living = 'LIVING'}) async {
      return by.api.submitChangeRequest(
          targetPersonId: target,
          type: type,
          proposedChanges: {
            'primaryNameNepali': ne,
            'primaryNameEnglish': en,
            'gender': 'MALE',
            'livingStatus': living,
          },
          reason: 'No note was given.');
    }

    final parent = await add(
        ram, ram.personId, 'ADD_PARENT', bishnu.nameNe, bishnu.nameEn);
    check('it goes to a relative', parent['confirmation'] == 'RELATIVE',
        parent['confirmation']);
    final own = await ram.get('/change-requests/to-confirm') as List;
    check('the sender cannot confirm it', own.isEmpty, own);
    final ask = await sita.get('/change-requests/to-confirm') as List;
    check(
        'sita is asked, with both names',
        ask.length == 1 &&
            (ask.single['personName'] as Map)['en'] == bishnu.nameEn &&
            (ask.single['personName'] as Map)['ne'] == bishnu.nameNe,
        ask);
    final answer =
        await sita.post('/change-requests/${parent['id']}/confirm') as Map;
    check('confirmed', answer['status'] == 'CONFIRMED', answer);
    final tree = people(await ram.api.getTree(ram.personId));
    final found = tree.values.where((n) => n.nameEnglish == bishnu.nameEn);
    check('ram\'s father is in his tree', found.length == 1,
        tree.values.map((n) => n.nameEnglish).toList());
    bishnu.personId = found.single.id;
    await inviteAndRedeem(bishnu);

    final brother = await add(bishnu, bishnu.personId, 'ADD_CHILD',
        'श्याम नमुना', 'Shyam Namuna');
    await ram.post('/change-requests/${brother['id']}/confirm');
    final father = await ram.api.getPerson(bishnu.personId);
    final shyam = father.children
        .where((c) => c.person?.primaryNameEnglish == 'Shyam Namuna');
    check('ram sees his brother on their father\'s page', shyam.length == 1,
        father.children.map((c) => describe(c.person!)).toList());
    shyamId = shyam.single.personId;

    final cousin = await add(bishnu, shyamId, 'ADD_CHILD', prakash.nameNe,
        prakash.nameEn);
    await ram.post('/change-requests/${cousin['id']}/confirm');
    final detail = await bishnu.api.getPerson(shyamId);
    check('shyam has a child', detail.children.length == 1,
        detail.children.map((c) => c.personId).toList());
    prakash.personId = detail.children.single.personId;
    await inviteAndRedeem(prakash);
  });

  await step('refusing and withdrawing an added relative', () async {
    Future<Map> addChild(String ne, String en) => ram.api.submitChangeRequest(
        targetPersonId: ram.personId,
        type: 'ADD_CHILD',
        proposedChanges: {
          'primaryNameNepali': ne,
          'primaryNameEnglish': en,
          'gender': 'MALE',
          'livingStatus': 'LIVING',
        },
        reason: 'No note was given.');
    final wrong = await addChild('गलत नमुना', 'Wrong Namuna');
    await sita.post('/change-requests/${wrong['id']}/object');
    final again = await statusOf(
        () => bishnu.post('/change-requests/${wrong['id']}/confirm'));
    check('after "not right" nobody else confirms it', again == 404, again);
    await admin.post('/change-requests/${wrong['id']}/review',
        {'status': 'REJECTED', 'reviewNotes': 'Made-up refusal'});
    final taken = await addChild('फिर्ता नमुना', 'Withdrawn Namuna');
    await ram.post('/change-requests/${taken['id']}/withdraw');
    final ask = await sita.get('/change-requests/to-confirm') as List;
    check('nothing is left to confirm', ask.isEmpty, ask);
    final mine = await ram.get('/change-requests') as List;
    final states = {
      for (final row in mine)
        (row as Map)['id']: row['status'],
    };
    check(
        'ram sees one refused and one withdrawn',
        states[wrong['id']] == 'REJECTED' && states[taken['id']] == 'WITHDRAWN',
        states);
    final tree = people(await ram.api.getTree(ram.personId));
    check(
        'neither is in the tree',
        !tree.values.any((n) => '${n.nameEnglish}'.startsWith('W')),
        tree.values.map((n) => n.nameEnglish).toList());
  });

  await step('a distant relative, added by the admin', () async {
    harkaId = await adminAdds('हर्क नमुना', 'Harka Namuna', '1925-01-01',
        living: 'DECEASED');
    await admin.post('/genealogy/people/${bishnu.personId}/parents',
        {'parentId': harkaId, 'parentType': 'BIOLOGICAL', 'justificationReason': 'Made-up link'});
    maniId = await adminAdds('मणि नमुना', 'Mani Namuna', '1952-01-01',
        parents: [harkaId]);
    final nani = await adminAdds('नानी नमुना', 'Nani Namuna', '1972-01-01',
        gender: 'FEMALE', parents: [maniId]);
    // One generation further out than a cousin, on both sides.
    kamal.personId = await adminAdds(kamal.nameNe, kamal.nameEn, kamal.born,
        parents: [nani]);
    await inviteAndRedeem(kamal);
  });
}
