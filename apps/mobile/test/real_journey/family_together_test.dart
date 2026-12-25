// Journeys 2, 3 and 8: the close family in one sending, a tree with two
// marriages and one known parent, and what outsiders see of them.
// Skipped unless scripts/real-journey.sh starts it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';

import 'family.dart' show uuid;
import 'support.dart';
import 'together_support.dart';

final world = World('tf');
Phone person(String key, String en, String born, {String gender = 'MALE'}) =>
    Phone('tf-$key', en, en, born, gender: gender);

final manoj = person('manoj', 'Manoj Familyline', '1990-02-02');
final stranger = person('stranger', 'Sagar Elsewhere', '1991-01-01');
final newcomer = person('newcomer', 'Nisha Elsewhere', '1998-01-01',
    gender: 'FEMALE');
late String oldDil;

/// The second tree: a man with two wives.
final prem = person('prem', 'Prem Twohouses', '1965-01-01');
final maya = person('maya', 'Maya Twohouses', '1970-01-01', gender: 'FEMALE');
final kiran = person('kiran', 'Kiran Twohouses', '1992-01-01');
late String kamalaId, asha, bibek, chhabi;

/// Who hangs from whom, as the tree screen draws it: names, not ids.
List<String> drawn(Device phone, Map<String, String> names) {
  final canvas =
      phone.tester.renderObject<RenderTreeCanvas>(find.byType(TreeCanvas));
  // The drawing calls people by their place; the card says who stands there.
  final places = <String, String>{};
  for (final slot in phone.tester.widgetList<TreeSlot>(find.byType(TreeSlot))) {
    if (slot.part != TreePart.card) continue;
    final written = [
      for (final t in phone.tester.widgetList<Text>(find.descendant(
          of: find.byWidget(slot), matching: find.byType(Text))))
        t.data ?? ''
    ];
    for (final name in names.values) {
      if (written.any((w) => w.startsWith('$name '))) places[slot.id] = name;
    }
  }
  String n(String id) => places[id] ?? id;
  return [
    for (final line in canvas.plan.lines)
      '${(line.from.map(n).toList()..sort()).join('+')}'
          '${line.kind == TreeLineKind.couple ? '=' : '>'}${n(line.to)}'
          '${line.waiting ? '?' : ''}',
  ]..sort();
}

/// Nothing of [ids] or [names] reaches [who] by any door these journeys use.
Future<void> seesNothing(
    String label, Phone who, List<String> ids, String word) async {
  for (final id in ids) {
    for (final path in [
      '/genealogy/people/$id',
      '/genealogy/people/$id/tree',
      '/genealogy/people/$id/path',
      '/elder-answers/person/$id',
    ]) {
      try {
        final got = await who.api.requestJson(path);
        check('$label gets nothing from $path', !dump(got).contains(word),
            dump(got));
      } catch (_) {}
    }
  }
  for (final path in [
    '/notifications',
    '/calendar/events',
    '/elder-answers/home',
    '/change-requests/my-waiting',
    '/life/birthdays/upcoming',
    '/genealogy/search?query=$word',
  ]) {
    try {
      final got = await who.api.requestJson(path);
      check('$label sees no "$word" in $path', !dump(got).contains(word),
          dump(got));
    } catch (_) {}
  }
}

void main() {
  test('the accounts', () async {
    HttpOverrides.global = null;
    await step('journey 2 setup', () async {
      await world.start();
      final id = await world.adds(
          'मनोज Familyline', 'Manoj Familyline', '1990-02-02');
      await world.account(manoj);
      await world.joins(manoj, id);
      // Somebody already in the tree with the name the grandfather will have.
      oldDil = await world.adds('दिल Familyline', 'Dilbahadur Familyline',
          '1935-01-01', living: 'DECEASED');
      final page = await world.adminGet('/genealogy/people/$oldDil') as Map;
      await world.admin.api.requestJson('/genealogy/people/$oldDil',
          method: 'PATCH',
          data: {
            'version': page['version'],
            'profileVisibility': 'PUBLIC',
            'justificationReason': 'Made-up person for the journey test',
          });
      await world.account(stranger);
      await world.account(newcomer);
      await newcomer.post('/newcomers/ask',
          {'fatherName': 'Unknown Elsewhere', 'motherName': 'Unknown Two'});
    });
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, skip: apiUrl.isEmpty);

  journey('the close family in one sending, with a possible duplicate',
      (tester) async {
    final phone = Device(tester);
    await phone.signIn(manoj);
    await phone.open(AddCloseFamilyScreen(api: phone.api));

    Future<void> row(String slot, String name,
        {String living = 'LIVING'}) async {
      await phone.write('family-name-$slot', name);
      await phone.tap('family-living-$slot-$living');
    }

    await row('f', 'Bishnu Familyline');
    await row('m', 'Laxmi Familyline');
    await phone.tap('family-above-f');
    await row('ff', 'Dilbahadur Familyline', living: 'DECEASED');
    await row('fm', 'Devi Familyline', living: 'DECEASED');
    await phone.tap('family-above-m');
    await row('mf', 'Gopal Familyline', living: 'DECEASED');
    await row('mm', 'Radha Familyline');
    await row('s', 'Sarita Familyline');
    await phone.tap('family-add-child');
    await row('c1', 'Aarav Familyline');
    await phone.tap('family-check');
    await phone.tap('family-send');
    final held = find.byKey(const Key('family-duplicate-ff'));
    check('the server holds back the grandfather as a possible duplicate',
        await phone.reveal(held),
        phone.texts);
    if (held.evaluate().isNotEmpty) {
      // With the father himself still waiting, "yes" can only leave the row
      // out; the two are not joined.
      await phone.tap('family-same-ff-$oldDil');
    }
    check('nothing left unsent',
        find.byKey(const Key('family-send-rest')).evaluate().isEmpty,
        phone.texts);
    // ignore: avoid_print
    print('NOTE after sending: ${phone.texts}');

    await tester.runAsync(() async {
      final rows = (await world.waiting())
          .where((r) => r['requesterUserId'] == manoj.userId)
          .toList();
      // ignore: avoid_print
      print('NOTE admin list: ${[for (final r in rows) '${r['requestType']} ${(r['proposedChanges'] as Map)['primaryNameEnglish'] ?? (r['proposedChanges'] as Map).keys.first} ${r['status']}']}');
      await world.approveFamily(manoj.userId);
      final left = (await world.adminGet('/change-requests') as dynamic);
      final all = (left is List ? left : left['items'] as List).cast<Map>();
      final open = all
          .where((r) =>
              r['requesterUserId'] == manoj.userId && r['status'] != 'APPROVED')
          .map((r) => '${r['status']} ${dump(r['proposedChanges'])}')
          .toList();
      check('every request of the family is approved', open.isEmpty, open);

      final me = await manoj.api.getPerson(manoj.personId);
      String names(Iterable<dynamic> list) => (list
              .map((r) => r.person?.primaryNameEnglish as String? ?? '?')
              .toList()
            ..sort())
          .join(', ');
      check('parents', names(me.parents) == 'Bishnu Familyline, Laxmi Familyline',
          names(me.parents));
      check('spouse', names(me.spouses) == 'Sarita Familyline', names(me.spouses));
      check('child', names(me.children) == 'Aarav Familyline', names(me.children));
      for (final parent in me.parents) {
        final p = await manoj.api.getPerson(parent.targetPersonId);
        final father = p.primaryNameEnglish == 'Bishnu Familyline';
        check(
            '${p.primaryNameEnglish} has the right parents',
            names(p.parents) ==
                (father
                    ? 'Devi Familyline'
                    : 'Gopal Familyline, Radha Familyline'),
            names(p.parents));
        // ignore: avoid_print
        print('NOTE ${p.primaryNameEnglish} spouses: ${names(p.spouses)}');
      }
      final found = await manoj.api.searchPersons(query: 'Dilbahadur');
      final admins = await world.admin.api.searchPersons(query: 'Dilbahadur');
      check('no second grandfather was made', admins.length == 1,
          [found.map(describe).toList(), admins.map(describe).toList()]);
    });

    // The tree screen, three generations.
    final tree = await tester.runAsync(
        () => manoj.api.getTree(manoj.personId, ancestors: 3, descendants: 3));
    final names = {
      for (final n in people(tree!).values)
        n.id: (n.nameEnglish ?? n.nameNepali).split(' ').first,
    };
    await phone.open(ReadOnlyTreeScreen(
        rootPersonId: manoj.personId,
        apiService: phone.api,
        myPersonId: manoj.personId));
    if (find.byType(TreeCanvas).evaluate().isEmpty) {
      check('the tree is drawn', false, phone.texts);
    } else {
      // ignore: avoid_print
      print('NOTE tree lines: ${drawn(phone, names)}');
      // ignore: avoid_print
      print('NOTE tree words: ${phone.texts}');
      final lines = drawn(phone, names);
      for (final wanted in [
        // Father and mother were not written as married: each has a line.
        'Bishnu>Manoj',
        'Laxmi>Manoj',
        'Manoj=Sarita',
      ]) {
        check('line $wanted', lines.contains(wanted), lines);
      }
      check('the child hangs from Manoj',
          lines.any((l) => l.endsWith('>Aarav') && l.contains('Manoj')), lines);
      for (final word in ['Father', 'Mother', 'Spouse']) {
        check('the tree says $word', phone.says(word), phone.texts);
      }
    }
    await phone.close();
  });

  test('the same sending arrives twice at once', () async {
    HttpOverrides.global = null;
    final before = problems.length;
    await step('sent twice', () async {
      final id = uuid();
      final rows = [
        {
          'key': 'c9',
          'relation': 'CHILD',
          'primaryNameEnglish': 'Twice Familyline',
          'livingStatus': 'LIVING',
          'gender': 'UNKNOWN'
        },
        {
          'key': 'c10',
          'relation': 'CHILD',
          'primaryNameNepali': 'दोस्रो Familyline',
          'livingStatus': 'LIVING',
          'gender': 'UNKNOWN'
        },
      ];
      final body = {'sendingId': id, 'people': rows};
      final both = await Future.wait([
        manoj.post('/change-requests/family-sending', body),
        manoj.post('/change-requests/family-sending', body),
      ]);
      check('the two answers name the same requests',
          dump(both[0]) == dump(both[1]), '${dump(both[0])} ${dump(both[1])}');
      final mine = (await world.waiting())
          .where((r) => r['requesterUserId'] == manoj.userId)
          .toList();
      check('two requests, not four', mine.length == 2, mine.length);
      await world.approveFamily(manoj.userId);
      final me = await manoj.api.getPerson(manoj.personId);
      check('three children, each once', me.children.length == 3,
          me.children.map((c) => c.person?.primaryNameEnglish).toList());
    });
    expect(problems.sublist(before), isEmpty,
        reason: problems.sublist(before).join('\n'));
  }, skip: apiUrl.isEmpty);

  test('the two marriages', () async {
    HttpOverrides.global = null;
    final before = problems.length;
    await step('journey 3 setup', () async {
      prem.personId = await world.adds(
          prem.nameNe, prem.nameEn, prem.born);
      await world.account(prem);
      await world.joins(prem, prem.personId);
      for (final (name, born) in [
        ('Kamala Twohouses', '1968-01-01'),
        ('Maya Twohouses', '1970-01-01')
      ]) {
        final sent = await prem.post('/change-requests', {
          'type': 'ADD_SPOUSE',
          'targetPersonId': prem.personId,
          'proposedChanges': {
            'primaryNameEnglish': name,
            'gender': 'FEMALE',
            'livingStatus': 'LIVING',
            'birthDateAd': born
          },
          'reason': 'Made-up marriage',
        }) as Map;
        await world.adminPost('/change-requests/${sent['id']}/review',
            {'status': 'APPROVED', 'reviewNotes': 'Made-up approval'});
      }
      final wives = {
        for (final s in (await prem.api.getPerson(prem.personId)).spouses)
          s.person!.primaryNameEnglish!.split(' ').first: s.targetPersonId
      };
      kamalaId = wives['Kamala']!;
      maya.personId = wives['Maya']!;
      asha = await world.adds('Asha Twohouses', 'Asha Twohouses', '1990-01-01',
          gender: 'FEMALE', parents: [prem.personId, kamalaId]);
      kiran.personId = await world.adds(kiran.nameNe, kiran.nameEn, kiran.born,
          parents: [prem.personId, maya.personId]);
      bibek = kiran.personId;
      chhabi = await world.adds(
          'Chhabi Twohouses', 'Chhabi Twohouses', '1994-01-01',
          parents: [prem.personId]);
      await world.account(maya);
      await world.joins(maya, maya.personId);
      await world.account(kiran);
      await world.joins(kiran, kiran.personId);
    });
    expect(problems.sublist(before), isEmpty,
        reason: problems.sublist(before).join('\n'));
  }, skip: apiUrl.isEmpty);

  journey('two marriages, one known parent, and a hidden relative',
      (tester) async {
    var phone = Device(tester);
    Map<String, String> names() => {
          prem.personId: 'Prem',
          kamalaId: 'Kamala',
          maya.personId: 'Maya',
          asha: 'Asha',
          bibek: 'Kiran',
          chhabi: 'Chhabi',
        };
    Future<List<String>> treeOf(Phone viewer, String root) async {
      await phone.close();
      phone = Device(tester);
      await phone.signIn(viewer);
      await phone.open(ReadOnlyTreeScreen(
          rootPersonId: root,
          apiService: phone.api,
          myPersonId: viewer.personId));
      if (find.byType(TreeCanvas).evaluate().isEmpty) return phone.texts;
      return drawn(phone, names());
    }

    void expectLines(String where, List<String> lines, List<String> wanted,
        [List<String> never = const []]) {
      // ignore: avoid_print
      print('NOTE $where: $lines');
      for (final line in wanted) {
        check('$where has $line', lines.contains(line), lines);
      }
      for (final part in never) {
        check('$where has no $part', !lines.any((l) => l.contains(part)), lines);
      }
    }

    const all = [
      'Kamala+Prem>Asha',
      'Maya+Prem>Kiran',
      'Prem>Chhabi',
      'Prem=Kamala',
      'Prem=Maya',
    ];
    expectLines('seen from the father', await treeOf(prem, prem.personId), all);
    expectLines('the father, seen by the son of the second wife',
        await treeOf(kiran, prem.personId), all);
    expectLines('seen from the son', await treeOf(kiran, kiran.personId),
        // From a child, each parent has a line of their own, as the app's tree
        // tests also expect.
        ['Maya>Kiran', 'Prem>Kiran'], ['Kamala>Kiran', 'Kamala+Maya']);
    expectLines('seen from the second wife',
        await treeOf(prem, maya.personId), ['Maya+Prem>Kiran'],
        ['Maya+Prem>Asha', 'Maya>Asha', 'Maya>Chhabi', 'Maya+Prem>Chhabi']);

    // The second wife chooses "Only me".
    await tester.runAsync(() async {
      await maya.api.updateProfileDetails(
          privacy: {'profileVisibility': 'PRIVATE'});
    });
    final hiddenFor = await treeOf(prem, prem.personId);
    expectLines('after she chose Only me, her husband sees', hiddenFor,
        ['Kamala+Prem>Asha', 'Prem>Chhabi', 'Prem=Kamala']);
    check(
        'her son still hangs from his father and from nobody wrong',
        hiddenFor.any((l) => l.endsWith('>Kiran') && l.contains('Prem')) &&
            !hiddenFor.contains('Kamala+Prem>Kiran'),
        hiddenFor);
    final sonSees = await treeOf(kiran, kiran.personId);
    // ignore: avoid_print
    print('NOTE her son sees after Only me: $sonSees');

    await tester.runAsync(() async {
      await seesNothing('a stranger', stranger,
          [prem.personId, maya.personId, asha, manoj.personId], 'Twohouses');
      await seesNothing('a stranger', stranger, [manoj.personId], 'Manoj');
      await seesNothing('an unconfirmed newcomer', newcomer,
          [prem.personId, maya.personId, asha], 'Twohouses');
      await seesNothing(
          'an unconfirmed newcomer', newcomer, [manoj.personId], 'Manoj');
      await seesNothing('a member of another family', manoj,
          [maya.personId], 'Maya');
    });
    await phone.close();
  });
}
