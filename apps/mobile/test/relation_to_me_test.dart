import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/services/relation_to_me.dart';

PersonDetail _person(String id,
        {List<String> parents = const [],
        List<String> children = const [],
        List<String> spouses = const []}) =>
    PersonDetail.fromJson({
      'id': id,
      'primaryNameNepali': 'नमुना',
      'primaryNameEnglish': 'Fictional',
      'gender': 'OTHER',
      'livingStatus': 'LIVING',
      for (final (key, ids) in [
        ('parents', parents),
        ('children', children),
        ('spouses', spouses)
      ])
        key: [
          for (final other in ids)
            {'id': '$id-$other', 'relationshipKey': key, key == 'spouses' ? 'spousePersonId' : 'personId': other}
        ],
    });

void main() {
  test('says only what verified links prove', () {
    final mine = _person('me', parents: ['p'], children: ['c'], spouses: ['s']);
    RelationToMe? to(PersonDetail person) =>
        relationToMe(person, 'me', mine: mine);
    expect(to(mine), RelationToMe.self);
    expect(to(_person('p', children: ['me'])), RelationToMe.parent);
    expect(to(_person('c', parents: ['me'])), RelationToMe.child);
    expect(to(_person('s', spouses: ['me'])), RelationToMe.spouse);
    expect(to(_person('gp', children: ['p'])), RelationToMe.parentsParent);
    expect(to(_person('gc', parents: ['c'])), RelationToMe.childsChild);
    expect(to(_person('b', parents: ['p'])), RelationToMe.parentsChild);
    expect(to(_person('far', parents: ['other'])), isNull);
    expect(relationToMe(_person('p', children: ['me']), null), isNull);
  });

  test('uses plain words, never a kinship term', () {
    for (final relation in RelationToMe.values) {
      expect(relationToMeLabel(relation, nepali: false),
          matches(RegExp(r'^(You|Your (parent|child|spouse)(’s (parent|child))?)$')));
    }
  });
}
