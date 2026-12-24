// What each relative, and a stranger, sees of the family.
import 'dart:convert';

import 'package:kashyap_mobile/screens/kinship_path_sheet.dart';

import 'family.dart';
import 'support.dart';

/// The names a person page or tree should carry, for everyone who joined.
Map<String, Phone> get byPerson => {for (final p in family) p.personId: p};

Future<List<String>> pathSteps(Phone from, String to) async => KinshipPathModel
        .parse(await from.get('/genealogy/people/$to/path'))
    .steps;

Future<void> viewSteps() async {
  await step('a child added without a birth date is kept to close family',
      () async {
    // Added under Shyam by Bishnu and confirmed by Ram, so marked as a child
    // until an admin says otherwise, even after joining with an adult's date
    // of birth (a privacy rule: reported to the owner, not changed).
    final status = await statusOf(
        () => hari.get('/genealogy/people/${prakash.personId}'));
    // ignore: avoid_print
    print('NOTE cousin who joined by invitation, before the admin edit: $status');
    await adminClearsMinorMark(prakash.personId);
    await adminClearsMinorMark(shyamId);
  });

  await step('everyone sees the family, in both languages', () async {
    for (final viewer in family) {
      for (final other in family) {
        final status = await statusOf(
            () => viewer.get('/genealogy/people/${other.personId}'));
        check('${viewer.key} may open ${other.key}', status == 200, status);
        if (status != 200) continue;
        final page = await viewer.api.getPerson(other.personId);
        check(
            '${viewer.key} opens ${other.key}',
            page.primaryNameNepali == other.shownNe &&
                page.primaryNameEnglish == other.shownEn,
            describe(page));
        check('${viewer.key}: the branch of ${other.key} has both names',
            page.branchName != null && page.branchNameEnglish != null,
            '${page.branchName}/${page.branchNameEnglish}');
        for (final name in {other.shownNe, other.shownEn}) {
          final found = await viewer.api
              .searchPersons(query: name.split(' ').first, limit: 50);
          check('${viewer.key} finds ${other.key} by "${name.split(' ').first}"',
              found.any((p) => p.id == other.personId),
              found.map(describe).toList());
        }
      }
      final tree = people(await viewer.api.getTree(viewer.personId));
      for (final node in tree.values) {
        final who = byPerson[node.id];
        if (who == null) {
          check('${viewer.key}: a tree name is never empty',
              node.nameNepali.isNotEmpty, node.id);
          continue;
        }
        check(
            '${viewer.key} tree: ${who.key} in both languages',
            node.nameNepali == who.shownNe && node.nameEnglish == who.shownEn,
            '${node.nameNepali}/${node.nameEnglish}');
      }
      check('${viewer.key} is in their own tree',
          tree.containsKey(viewer.personId));
    }
  });

  await step('how are we related', () async {
    check('hari to sita', (await pathSteps(hari, sita.personId)).isNotEmpty);
    final steps = await pathSteps(hari, bishnu.personId);
    check('hari to bishnu is two parents', steps.join(',') == 'parent,parent',
        steps);
    final cousin = await pathSteps(hari, prakash.personId);
    check('hari to prakash', cousin.join(',') == 'parent,parent,child,child',
        cousin);
    final back = await pathSteps(prakash, hari.personId);
    check('and back', back.join(',') == 'parent,parent,child,child', back);
    final strange = await statusOf(() => pathSteps(nabin, hari.personId));
    check('a stranger gets no path', strange == 403 || strange == 404, strange);
  });

  await step('a stranger sees nothing of the family', () async {
    for (final other in family) {
      final page = await statusOf(
          () => nabin.get('/genealogy/people/${other.personId}'));
      check('nabin cannot open ${other.key}', page == 404, page);
      final tree = await statusOf(() => nabin.api.getTree(other.personId));
      check('nabin cannot open ${other.key}\'s tree', tree == 404, tree);
      for (final name in [other.nameNe, other.nameEn]) {
        final found = await nabin.api
            .searchPersons(query: name.split(' ').first, limit: 50);
        check('nabin cannot find ${other.key}',
            !found.any((p) => p.id == other.personId),
            found.map(describe).toList());
      }
    }
  });

  await step('a distant relative, before and after the family line', () async {
    final before = await statusOf(() => kamal.get('/genealogy/people/${hari.personId}'));
    check('kamal cannot open hari before hari chooses', before == 404, before);
    var tree = people(await kamal.api.getTree(kamal.personId,
        ancestors: 5, descendants: 3));
    check('hari is not named in kamal\'s tree',
        !tree.values.any((n) => n.nameEnglish == hari.shownEn),
        tree.values.map((n) => n.nameEnglish).toList());

    await hari.api.updateProfileDetails(privacy: {'showInFamilyLine': true});
    final page = await kamal.api.getPerson(hari.personId);
    check('then only the name and generation',
        page.nameOnly &&
            page.primaryNameNepali == hari.shownNe &&
            page.primaryNameEnglish == hari.shownEn &&
            page.parents.isEmpty &&
            page.birthDateAd == null &&
            page.birthYearAd == null &&
            page.currentAddress == null,
        '${describe(page)} ${page.nameOnly} ${page.birthDateAd}');
    final found = await kamal.api.searchPersons(query: 'Haribahadur');
    check('kamal can find hari by name',
        found.any((p) => p.id == hari.personId), found.map(describe).toList());
    final stranger = await statusOf(() => nabin.get('/genealogy/people/${hari.personId}'));
    check('a stranger still cannot', stranger == 404, stranger);

    await hari.api.updateProfileDetails(privacy: {'showInFamilyLine': false});
    final after = await statusOf(() => kamal.get('/genealogy/people/${hari.personId}'));
    check('switching it off hides hari again', after == 404, after);
  });

  await step('a photo, and who may see it', () async {
    final picture = png(400, 90);
    final sent = await hari.api.profilePhotoRequest('/photo', hari.userId,
        method: 'POST',
        data: {
          'mimeType': 'image/png',
          'dataBase64': base64Encode(picture),
          'crop': {'left': 0, 'top': 0, 'width': 10000, 'height': 10000},
        });
    final asset = sent['assetId'] as String;
    var state = sent;
    for (var i = 0; i < 60 && state['status'] != 'READY'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      state = await hari.api
          .profilePhotoRequest('/media/$asset/processing', hari.userId);
    }
    check('the photo is ready', state['status'] == 'READY', state);
    final own = await hari.api.downloadProfilePhoto(asset, hari.userId);
    check('hari gets the thumbnail back', own.bodyBytes.isNotEmpty);
    for (final viewer in [ram, gita, prakash]) {
      final got =
          await viewer.api.downloadPersonPhoto(hari.personId, viewer.userId);
      check('${viewer.key} sees hari\'s photo', got.statusCode == 200,
          got.statusCode);
      final page = await viewer.api.getPerson(hari.personId);
      check('${viewer.key}\'s page of hari says there is a photo',
          page.photoVersion != null);
    }
    for (final viewer in [nabin, kamal]) {
      final got =
          await viewer.api.downloadPersonPhoto(hari.personId, viewer.userId);
      check('${viewer.key} does not see hari\'s photo', got.statusCode == 404,
          got.statusCode);
    }
  });
}
