// LARGE-113: an elder with very large letters on the phone. Dialogs keep their
// words off the edge, tree cards show whole names and never break inside a
// Nepali word, small words grow with the rest, and page titles and hints are
// not cut. Everyone and the server are made up.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/family_code_tree_view.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_look_helpers.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/person_finder.dart';
import 'package:kashyap_mobile/widgets/throw_away_question.dart';

import 'support/pictures.dart';
import 'tree_cards_test.dart' show Family;

const _sizes = [
  (width: 360.0, height: 740.0),
  (width: 412.0, height: 915.0),
];

Family _family() {
  final f = Family('maya')
    ..add('maya', 'माया अधिकारी', 'Maya Adhikari', gender: 'FEMALE')
    ..add('anil', 'अनिल अधिकारी', 'Anil Adhikari', gender: 'MALE')
    ..add('dad', 'हरि प्रसाद अधिकारी', 'Govinda Adhikari', gender: 'MALE')
    ..add('mum', 'सरस्वती अधिकारी', 'Saraswati Adhikari', gender: 'FEMALE')
    ..add('gran', 'लक्ष्मी अधिकारी', 'Laxmi Adhikari',
        gender: 'FEMALE', memory: true)
    ..add('nisha', 'निशा अधिकारी', 'Nisha Adhikari')
    ..add('deep', 'दीपक अधिकारी', 'Deepak Adhikari')
    ..add('kid', 'रोहन अधिकारी', 'Rohan Adhikari')
    ..marry('maya', 'anil')
    ..child('maya', ['dad', 'mum'])
    ..child('dad', ['gran'])
    ..child('nisha', ['maya', 'anil']);
  return f
    ..child('deep', ['nisha'])
    ..child('kid', ['deep']);
}

Future<void> _show(WidgetTester tester, Widget page,
    {required String language,
    double width = 360,
    double height = 740,
    required double scale}) async {
  debugDisableShadows = false;
  await pumpSmall(tester, page,
      language: language,
      dark: false,
      width: width,
      height: height,
      scale: scale);
  await tester.pumpAndSettle();
}

Future<void> _tree(WidgetTester tester,
    {required String language,
    required double width,
    required double height,
    required double scale}) async {
  final family = _family();
  final api = GenealogyApiService(client: MockClient(family.answer))
    ..setAuthToken(
        'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');
  addTearDown(api.dispose);
  await _show(
      tester,
      ReadOnlyTreeScreen(
          asTab: true,
          rootPersonId: 'maya',
          myPersonId: 'maya',
          apiService: api),
      language: language,
      width: width,
      height: height,
      scale: scale);
}

Future<void> _done(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  await picture(tester, name);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 6));
  debugDisableShadows = true;
}

Iterable<RenderParagraph> _paragraphs(WidgetTester tester, Finder within) =>
    find
        .descendant(of: within, matching: find.byType(RichText))
        .evaluate()
        .map((e) => e.renderObject! as RenderParagraph);

/// The lines that end inside a word, as the phone would break them.
List<String> _broken(RenderParagraph o) {
  final text = o.text.toPlainText();
  if (text.contains('\uFFFC')) return const [];
  final painter = TextPainter(
      text: o.text,
      textDirection: o.textDirection,
      textScaler: o.textScaler,
      textAlign: o.textAlign,
      maxLines: o.maxLines,
      strutStyle: o.strutStyle,
      textWidthBasis: o.textWidthBasis)
    ..layout(
        minWidth: o.constraints.minWidth,
        maxWidth: o.softWrap ? o.constraints.maxWidth : double.infinity);
  final found = <String>[];
  var offset = 0;
  while (offset < text.length) {
    final end = painter.getLineBoundary(TextPosition(offset: offset)).end;
    if (end <= offset) break;
    if (end < text.length &&
        !RegExp(r'[\s\-/\u200B(·,.:।]').hasMatch(text[end - 1]) &&
        !RegExp(r'[\s\u200B]').hasMatch(text[end])) {
      found.add('${text.substring(0, end)}¦${text.substring(end)}');
    }
    offset = end;
  }
  painter.dispose();
  return found;
}

/// How much smaller than its own size [words] are drawn.
double _drawnAt(WidgetTester tester, Finder words) =>
    tester.getRect(words).height / tester.getSize(words).height;

void main() {
  setUpAll(loadFonts);

  for (final language in ['ne', 'en']) {
    for (final scale in [1.6, 2.0]) {
      testWidgets('a dialog keeps its words off the edge, $language $scale',
          (tester) async {
        await _show(
            tester,
            Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () => askToThrowAway(context),
                        child: const Text('Ask')))),
            language: language,
            scale: scale);
        await tester.tap(find.text('Ask'));
        await tester.pumpAndSettle();
        final card = tester.getRect(find
            .descendant(
                of: find.byType(Dialog), matching: find.byType(Material))
            .first);
        final words = [
          language == 'ne' ? 'लेखेको कुरा हटाउने?' : 'Throw this away?',
          language == 'ne'
              ? 'तपाईंले लेखेको कुरा पठाइएको छैन।'
              : 'What you wrote has not been sent.',
        ];
        for (final line in words) {
          final box = tester.getRect(find.text(line));
          expect(box.left - card.left, greaterThanOrEqualTo(16), reason: line);
          expect(card.right - box.right, greaterThanOrEqualTo(16),
              reason: line);
        }
        expect(card.top, greaterThanOrEqualTo(0));
        expect(card.bottom, lessThanOrEqualTo(740));
        await _done(tester, '113-dialog-$language-$scale');
      });

      for (final size in _sizes) {
        final at = '$language ${size.width.toInt()} $scale';

        testWidgets('the tree shows whole names and words, $at',
            (tester) async {
          await _tree(tester,
              language: language,
              width: size.width,
              height: size.height,
              scale: scale);
          final screen = find.byType(ReadOnlyTreeScreen);
          final canvas = find.byType(TreeCanvas);
          expect(canvas, findsOneWidget);
          final cut = [
            for (final words in _paragraphs(tester, canvas))
              if (words.didExceedMaxLines) words.text.toPlainText()
          ];
          expect(cut, isEmpty, reason: 'cut in the tree');
          expect([
            for (final words in _paragraphs(tester, screen)) ..._broken(words)
          ], isEmpty, reason: 'broken inside a word');
          // The generation labels have grown, with room made for them.
          expect(tester.widget<TreeCanvas>(canvas).bandHead,
              greaterThan(treeBandLabelHeight));
          // "+2 people" is drawn no smaller than a name is.
          final more = find.byWidgetPredicate((w) =>
              w.key is ValueKey &&
              '${(w.key! as ValueKey).value}'.startsWith('tree-more-'));
          expect(more, findsWidgets);
          final pill = find
              .descendant(of: more.first, matching: find.byType(RichText))
              .first;
          final name = find
              .descendant(
                  of: find.byKey(const ValueKey('tree-node-maya')),
                  matching: find.byType(RichText))
              .at(0);
          expect(_drawnAt(tester, pill),
              greaterThanOrEqualTo(_drawnAt(tester, name) * .95));
          await _done(tester,
              '113-tree-$language-${size.width.toInt()}-$scale');
        });
      }

      testWidgets('the joining tree shows whole words, $language $scale',
          (tester) async {
        await _show(
            tester,
            Scaffold(
                body: FamilyCodeNamesTreeView(
                    onNodeTap: (_) {},
                    nodes: const [
                  FamilyCodeTreeNode(
                      id: 'a',
                      name: 'Krishnaprasad Test',
                      state: FamilyCodeTreeNodeState.joined,
                      generation: 1,
                      spouseIds: ['b']),
                  FamilyCodeTreeNode(
                      id: 'b',
                      name: 'सरस्वतीदेवी परीक्षण',
                      state: FamilyCodeTreeNodeState.waiting,
                      generation: 1,
                      spouseIds: ['a']),
                ])),
            language: language,
            scale: scale);
        final canvas = find.byType(TreeCanvas);
        expect([
          for (final words in _paragraphs(tester, canvas))
            if (words.didExceedMaxLines) words.text.toPlainText()
        ], isEmpty);
        expect([
          for (final words in _paragraphs(tester, canvas)) ..._broken(words)
        ], isEmpty);
        await _done(tester, '113-join-tree-$language-$scale');
      });

      testWidgets('a long page title is not cut, $language $scale',
          (tester) async {
        final api = GenealogyApiService(client: MockClient(_family().answer))
          ..setAuthToken(
              'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');
        addTearDown(api.dispose);
        // Opened over another page, so the back arrow takes its room too.
        await _show(
            tester,
            Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => ChangeRequestScreen(
                                personId: 'maya',
                                personName: 'Maya',
                                apiService: api))),
                    child: const Text('Open'))),
            language: language,
            scale: scale);
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final title = _paragraphs(tester, find.byType(AppBar)).firstWhere(
            (words) =>
                words.text.toPlainText() ==
                (language == 'ne' ? 'थप्नुहोस् वा सच्याउनुहोस्' : 'Add or fix'));
        // Nothing of it is behind the three dots.
        expect(title.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(title.size.width + .5));
        await _done(tester, '113-title-$language-$scale');
      });

      testWidgets('a long hint is whole and leaves no gap, $language $scale',
          (tester) async {
        final api = GenealogyApiService(client: MockClient(_family().answer))
          ..setAuthToken(
              'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');
        addTearDown(api.dispose);
        await _show(tester, PersonSearchScreen(apiService: api),
            language: language, scale: scale);
        await tester.tap(find.byKey(const ValueKey('home-search-button')));
        await tester.pumpAndSettle();
        final hint = language == 'ne'
            ? 'परिवारका सदस्य खोज्नुहोस्…'
            : 'Search family members…';
        expect(
            tester
                .renderObject<RenderParagraph>(find.descendant(
                    of: find.text(hint), matching: find.byType(RichText)))
                .didExceedMaxLines,
            isFalse);
        final field = find.byKey(const Key('family-search-query'));
        final empty = tester.getSize(field).height;
        await tester.enterText(field, 'a');
        await tester.pumpAndSettle();
        // One typed letter takes one line, not the room of the hidden hint.
        expect(tester.getSize(field).height, lessThanOrEqualTo(empty));
        expect(tester.getSize(field).height, lessThan(52 * scale));
        await _done(tester, '113-hint-$language-$scale');
      });

      testWidgets('the label of a name finder is whole, $language $scale',
          (tester) async {
        final api = GenealogyApiService(client: MockClient(_family().answer));
        addTearDown(api.dispose);
        final label = language == 'ne'
            ? 'आफन्तको नाम खोज्नुहोस्'
            : 'Find a relative by name';
        await _show(
            tester,
            Scaffold(
                body: Padding(
                    padding: const EdgeInsets.all(20),
                    child: PersonFinder(
                        api: api,
                        label: label,
                        onTap: (_) {},
                        trailing: (_) => const SizedBox.shrink()))),
            language: language,
            scale: scale);
        expect(
            tester
                .renderObject<RenderParagraph>(find.descendant(
                    of: find.text(label), matching: find.byType(RichText)))
                .didExceedMaxLines,
            isFalse);
        await _done(tester, '113-finder-$language-$scale');
      });
    }

    testWidgets('at normal letters the tree is as it was, $language',
        (tester) async {
      await _tree(tester,
          language: language, width: 360, height: 740, scale: 1);
      final canvas = tester.widget<TreeCanvas>(find.byType(TreeCanvas));
      expect(canvas.bandHead, treeBandLabelHeight);
      expect(
          tester
              .renderObject<RenderBox>(
                  find.byKey(const ValueKey('tree-node-maya')))
              .size
              .width,
          treeCardWidth);
      await _done(tester, '113-tree-normal-$language');
    });
  }
}
