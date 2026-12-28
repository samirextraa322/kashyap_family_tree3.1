import '../models/person.dart';
import '../models/tree_node.dart';
import '../services/bs_calendar.dart';
import '../services/relation_to_me.dart' show parentWord;

/// The relative label drawn at the top right of each generation band.
///
/// [delta] is relative to the person the tree is centred on:
/// -3 great-grandparents, -2 grandparents, -1 parents, 0 same generation,
/// +1 children, +2 grandchildren, +3 great-grandchildren.
String generationBandLabel(
  int delta, {
  required bool nepali,
  required bool isSelf,
  required String focusName,
}) {
  if (delta == 0) {
    if (isSelf) {
      return nepali ? 'तपाईंको पुस्ता' : 'Your generation';
    }
    final first = focusName.trim().split(RegExp(r'\s+')).first;
    final who = first.isEmpty ? (nepali ? 'उहाँ' : 'Their') : first;
    if (nepali) return '$whoको पुस्ता';
    return first.isEmpty ? "Their generation" : "$first's generation";
  }
  if (nepali) {
    return switch (delta) {
      -1 => 'आमाबुबा',
      -2 => 'हजुरबुबा-हजुरआमा',
      -3 => 'बराजु-बज्यै',
      1 => 'छोराछोरी',
      2 => 'नातिनातिना',
      3 => 'पनातिपनातिना',
      < -3 => '${toNepaliDigits('${-delta}')} पुस्ता माथि',
      _ => '${toNepaliDigits('$delta')} पुस्ता तल',
    };
  }
  return switch (delta) {
    -1 => 'Parents',
    -2 => 'Grandparents',
    -3 => 'Great-grandparents',
    1 => 'Children',
    2 => 'Grandchildren',
    3 => 'Great-grandchildren',
    < -3 => '${-delta} generations up',
    _ => '$delta generations down',
  };
}

/// Neutral numbered label for trees where nobody is placed yet.
/// Counted from the top row starting at 1 ("Generation 1" / "पुस्ता १").
String neutralGenerationBandLabel(int number, {required bool nepali}) =>
    nepali ? 'पुस्ता ${toNepaliDigits('$number')}' : 'Generation $number';

/// Converts ASCII digits to Devanagari digits without needing a BuildContext.
String toNepaliDigits(String input) {
  const digits = ['०', '१', '२', '३', '४', '५', '६', '७', '८', '९'];
  return input.replaceAllMapped(
    RegExp(r'[0-9]'),
    (m) => digits[int.parse(m.group(0)!)],
  );
}

/// Soft face diameter in logical pixels for the round-face tree look.
/// Always >= 48 so every person is easy to tap.
double treeFaceSize({
  required bool isMe,
  required bool isFocus,
  required int? level,
  required bool isSpouse,
  required bool isSibling,
}) {
  if (isMe || isFocus) return 76;
  if (level == 1) return 68;
  if (isSpouse || isSibling) return 62;
  if (level == -1) return 60;
  return 56;
}

/// Returns true only when [detail] proves the person is under 18 as of [now].
/// Unknown age returns false (never guesses).
bool isKnownUnder18(PersonDetail? detail, DateTime now) {
  if (detail == null) return false;
  if (detail.isMinorProtected) return true;
  final dobAd = detail.birthDateAd;
  if (dobAd != null && dobAd.trim().length >= 10) {
    final parsed = DateTime.tryParse(dobAd.trim().substring(0, 10));
    if (parsed != null) {
      var age = now.year - parsed.year;
      if (now.month < parsed.month ||
          (now.month == parsed.month && now.day < parsed.day)) {
        age--;
      }
      return age < 18;
    }
  }
  final yearAd = detail.birthYearAd;
  if (yearAd != null) {
    return (now.year - yearAd) < 18;
  }
  final yearBs = detail.birthYearBs;
  if (yearBs != null) {
    final bsToday = BsDay.today(now);
    if (bsToday != null) {
      return (bsToday.year - yearBs) < 18;
    }
  }
  return false;
}

/// Wording for a missing-parent dotted place.
/// Uses "Add mother" / "Add father" ONLY when the single known parent's
/// recorded gender makes the app's own [parentWord] say so.
String missingParentLabel(
  List<Gender> knownParentGenders, {
  required bool nepali,
}) {
  if (knownParentGenders.length == 1) {
    final known = knownParentGenders.single;
    if (known == Gender.male) {
      final mother = parentWord(Gender.female, nepali: nepali);
      if (mother != null) return nepali ? '$mother थप्नुहोस्' : 'Add ${mother.toLowerCase()}';
    } else if (known == Gender.female) {
      final father = parentWord(Gender.male, nepali: nepali);
      if (father != null) return nepali ? '$father थप्नुहोस्' : 'Add ${father.toLowerCase()}';
    }
  }
  return nepali ? 'आमाबुबा थप्नुहोस्' : 'Add parent';
}

/// The gender [missingParentLabel] already says, or null for a plain "parent".
String? missingParentGender(List<Gender> knownParentGenders) =>
    switch (knownParentGenders) {
      [Gender.male] => 'FEMALE',
      [Gender.female] => 'MALE',
      _ => null,
    };

enum MissingPlaceKind { parent, spouse, sibling, child }

class MissingPlace {
  const MissingPlace({
    required this.kind,
    required this.addType,
    required this.label,
    required this.semanticsLabel,
    this.isDashedLink = true,
  });

  final MissingPlaceKind kind;

  /// Passed to `showAddRelative(..., type: addType)`.
  final String addType;
  final String label;
  final String semanticsLabel;
  final bool isDashedLink;
}

/// Small-family threshold above which only a missing parent empty place is shown.
const missingPlacesSmallLimit = 12;

/// Decides which dotted empty places to show for the signed-in person's own
/// closest family. Pure so every privacy and display rule is directly testable.
List<MissingPlace> computeMissingPlaces({
  required TreeNode root,
  required String? myPersonId,
  required bool canAdd,
  required bool forPicture,
  required bool nepali,
  required int realPeopleShown,
  required String direction,
  required bool knownUnder18,
  required int drawnSiblingsCount,
  required bool anyParentHasHiddenSiblings,
  required Set<String> waitingTypesOnRoot,
}) {
  if (forPicture || !canAdd || myPersonId == null || root.id != myPersonId) {
    return const [];
  }
  final small = realPeopleShown <= missingPlacesSmallLimit;
  final out = <MissingPlace>[];

  // 1. Missing parent: shown whenever allowed, even for larger families,
  // unless the server says parents are hidden/not shown or one is waiting.
  final noHiddenParents =
      (root.hiddenAncestors ?? 0) == 0 && !root.hasMoreAncestors;
  if (direction != 'Descendants' &&
      root.ancestors.length < 2 &&
      noHiddenParents &&
      !waitingTypesOnRoot.contains('ADD_PARENT')) {
    final label = missingParentLabel(
      [for (final p in root.ancestors) p.gender],
      nepali: nepali,
    );
    out.add(MissingPlace(
      kind: MissingPlaceKind.parent,
      addType: 'ADD_PARENT',
      label: label,
      semanticsLabel: label,
    ));
  }

  if (!small) return out;

  // 2. Missing brother or sister: only when no sibling is drawn, the server
  // does not report hidden children on a parent, and parents themselves are
  // not hidden when none are loaded.
  final parentUnknownHidden =
      root.ancestors.isEmpty && ((root.hiddenAncestors ?? 0) > 0 || root.hasMoreAncestors);
  if (drawnSiblingsCount == 0 &&
      !anyParentHasHiddenSiblings &&
      !parentUnknownHidden) {
    final label = nepali ? 'दाजुभाइ वा\nदिदीबहिनी थप्नुहोस्' : 'Add brother\nor sister';
    final spoken = nepali ? 'दाजुभाइ वा दिदीबहिनी थप्नुहोस्' : 'Add brother or sister';
    out.add(MissingPlace(
      kind: MissingPlaceKind.sibling,
      addType: 'ADD_SIBLING',
      label: label,
      semanticsLabel: spoken,
    ));
  }

  // 3. Missing spouse: never when known under 18, spouse already shown, or waiting.
  if (!knownUnder18 &&
      root.spouses.isEmpty &&
      !waitingTypesOnRoot.contains('ADD_SPOUSE')) {
    final label = nepali ? 'जीवनसाथी थप्नुहोस्' : 'Add spouse';
    out.add(MissingPlace(
      kind: MissingPlaceKind.spouse,
      addType: 'ADD_SPOUSE',
      label: label,
      semanticsLabel: label,
    ));
  }

  // 4. Missing child: never when known under 18, child shown, server hides
  // children, or waiting.
  final noHiddenChildren =
      (root.hiddenChildren ?? 0) == 0 && !root.hasMoreDescendants;
  if (direction != 'Ancestors' &&
      !knownUnder18 &&
      root.children.isEmpty &&
      noHiddenChildren &&
      !waitingTypesOnRoot.contains('ADD_CHILD')) {
    final label = nepali ? 'सन्तान थप्नुहोस्' : 'Add child';
    out.add(MissingPlace(
      kind: MissingPlaceKind.child,
      addType: 'ADD_CHILD',
      label: label,
      semanticsLabel: label,
    ));
  }

  return out;
}

/// Checks [bsLabel] helper usage? Keeps unused import clean.
String treePeopleCountText(int count, {required bool nepali}) =>
    nepali
        ? '${toNepaliDigits('$count')} जना'
        : '$count ${count == 1 ? 'person' : 'people'}';

/// Band tone cycle matching the approved pictures (light and dark).
({int bg, int label}) generationBandColors(int delta, {required bool dark}) {
  const lightTones = [0xFFF6EBDD, 0xFFF9F1E6, 0xFFFBE9E6, 0xFFF3EFE4];
  const darkTones = [0xFF221A15, 0xFF1E1715, 0xFF2A1A1B, 0xFF1D1A14];
  final idx = ((delta + 2) % 4 + 4) % 4;
  return (
    bg: (dark ? darkTones : lightTones)[idx],
    label: dark ? 0xFFD9B56B : 0xFF8A6A2C,
  );
}

/// Format count with localized digits using existing helper when available.
String formatTreeNumber(int n, {required bool nepali}) =>
    nepali ? toNepaliDigits('$n') : '$n';

/// Space reserved at the top of each generation band for its gold label
/// plus clear breathing room above cards and chips.
const treeBandLabelHeight = 34.0;
