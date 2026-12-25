import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'gallery_api.dart';

/// Which "Our roots" page the made-up server answers with.
enum RootsScene { full, empty, unlinked, waiting, failing }

/// The made-up family's answers for "Our roots". Nothing here is a real
/// family's gotra, kuldevta or village.
class OurRootsApi extends GalleryApi {
  OurRootsApi({required super.fixture, this.scene = RootsScene.full});

  RootsScene scene;

  /// What the app sent, in order.
  final List<(String, Map<String, dynamic>?)> sent = [];

  /// The server says this person may write articles.
  bool writesArticles = false;
  List<Map<String, dynamic>> myArticles = [];

  /// Thrown by the next article or photo that is sent.
  Object? articleFailure;

  Map<String, dynamic> myArticle(String id, {String? note, String? picture}) => {
        'id': id,
        'version': 3,
        'state': note == null ? 'WAITING' : 'SENT_BACK',
        'note': note,
        'title_nepali': 'पुरानो घरको कथा',
        'title_english': 'The story of an old house',
        'content_nepali': 'नमुना लेख।',
        'content_english': null,
        'category': 'STORY',
        'keywords': ['नमुना'],
        'provenance': 'नमुना स्रोत',
        'told_by': 'Test Storyteller',
        'picture_asset_id': picture,
        'picture_description': picture == null ? null : 'नमुना फोटो',
        'picture_credit': picture == null ? null : 'Test Photographer',
      };

  /// Recorded but never confirmed, for the scenes that have no gotra.
  String? recordedGotra;
  String branchEnglish = 'Upper house';

  /// The next write is refused with this status.
  int? refuse;

  String _pick(String en, String ne) => fixture.nepali ? ne : en;

  Map<String, dynamic> get _vansha => switch (scene) {
        RootsScene.full || RootsScene.waiting => {
            'personId': GalleryFixture.mePersonId,
            'gotra': _pick('Example gotra', 'नमुना गोत्र'),
            'gotraConfirmed': true,
            'gotraAsked': false,
            'branchNepali': 'माथिल्लो घर',
            'branchEnglish': 'Upper house',
            'forefather': {
              'personId': GalleryFixture.hariPersonId,
              'nameNepali': 'हरि अधिकारी',
              'nameEnglish': 'Hari Adhikari',
              'generationsBack': 3,
            },
            'recordedGeneration': 12,
            'people': 46,
            'generations': 5,
          },
        _ => {
            'personId': GalleryFixture.mePersonId,
            'gotra': recordedGotra,
            'gotraConfirmed': false,
            'gotraAsked': false,
            'branchNepali': 'माथिल्लो घर',
            'branchEnglish': branchEnglish,
            'forefather': null,
            'recordedGeneration': null,
            'people': 1,
            'generations': 1,
          },
      };

  Map<String, dynamic> _text(String id, String text,
          {String? toldBy, String scope = 'BRANCH', bool mine = false}) =>
      {
        'id': id,
        'scope': scope,
        'text': text,
        'toldBy': toldBy,
        'writerNepali': mine ? null : 'सीता अधिकारी',
        'writerEnglish': mine ? null : 'Sita Adhikari',
        'writtenAt': '2026-12-20T04:00:00.000Z',
        'mine': mine,
      };

  List<Map<String, dynamic>> get _topics => [
        for (final topic in [
          'KULDEVTA',
          'VILLAGE',
          'PRAVAR',
          'CUSTOMS',
          'SURNAME'
        ])
          {
            'topic': topic,
            'texts': [
              if (scene == RootsScene.full && topic == 'VILLAGE')
                _text(
                    'text-village',
                    _pick(
                        'Our old house stood by a spring above the river. The family came down to the valley when my grandfather was a boy.',
                        'हाम्रो पुरानो घर खोलामाथिको मुहान छेउमा थियो। हजुरबुबा सानो हुँदा परिवार उपत्यका झर्‍यो।'),
                    toldBy: _pick('Hari Adhikari', 'हरि अधिकारी')),
              if (scene == RootsScene.full && topic == 'CUSTOMS')
                _text(
                    'text-customs',
                    _pick(
                        'On the first day of the festival the youngest child lights the lamp.',
                        'चाडको पहिलो दिन सबैभन्दा सानो बच्चाले दियो बाल्छ।'),
                    scope: 'GOTRA',
                    mine: true),
            ],
            'waiting': [
              if (scene == RootsScene.waiting && topic == 'KULDEVTA')
                {
                  ..._text('wait-1',
                      _pick('We go to a small shrine near the old house.',
                          'हामी पुरानो घर नजिकको सानो थानमा जान्छौँ।'),
                      mine: true),
                  'state': 'WAITING',
                  'note': null,
                },
              if (scene == RootsScene.waiting && topic == 'VILLAGE')
                {
                  ..._text('back-1',
                      _pick('We came from the hills.', 'हामी पहाडबाट आयौँ।'),
                      mine: true),
                  'state': 'SENT_BACK',
                  'note': _pick('Which village? Please write its name.',
                      'कुन गाउँ? नाम पनि लेख्नुहोस्।'),
                },
            ],
          }
      ];

  @override
  Future<Map<String, dynamic>> submitChangeRequest({
    required String targetPersonId,
    String? waitsForRequestId,
    required String type,
    required Map<String, dynamic> proposedChanges,
    required String reason,
    List<String> evidenceAssetIds = const [],
    String? clientRequestId,
  }) async {
    sent.add((
      'change-request',
      {'person': targetPersonId, 'type': type, ...proposedChanges}
    ));
    return const {};
  }

  @override
  Future<dynamic> requestJson(String path,
      {String method = 'GET',
      Map<String, dynamic>? data,
      String? boundAccountId}) async {
    if (path == '/our-roots') {
      if (fixture.offline) throw http.ClientException('Offline');
      if (scene == RootsScene.failing) {
        throw const ApiRequestException(500, 'made-up failure');
      }
      return scene == RootsScene.unlinked
          ? {
              'linked': false,
              'canWrite': false,
              'canWriteArticles': writesArticles,
              'vansha': null,
              'topics': <Object>[]
            }
          : {
              'linked': true,
              'canWrite': true,
              'canWriteArticles': writesArticles,
              'vansha': _vansha,
              'topics': _topics
            };
    }
    if (path.startsWith('/our-roots/')) {
      final status = refuse;
      if (status != null) throw ApiRequestException(status, 'made-up refusal');
      sent.add((path, data));
      return const {'id': 'new', 'state': 'WAITING'};
    }
    if (path == '/elder-answers/topics') {
      return {
        'items': [
          if (scene == RootsScene.full)
            {
              'id': 'answer-1',
              'questionId': 'question-1',
              'questionNepali': 'सानोमा कुलपूजा कस्तो हुन्थ्यो?',
              'questionEnglish': 'What was the family worship like long ago?',
              'elderPersonId': GalleryFixture.hariPersonId,
              'elderName': 'Hari Adhikari',
              'elderNameNepali': 'हरि अधिकारी',
              'elderNameEnglish': 'Hari Adhikari',
              'kind': 'TEXT',
              'text': _pick('We all walked there together before sunrise.',
                  'घाम नझुल्कँदै हामी सबै सँगै हिँडेर जान्थ्यौँ।'),
              'audioDurationSeconds': null,
              'audience': 'RELATIVES',
              'keptAt': '2026-12-18T04:00:00.000Z',
              'isMine': false,
              'canManage': false,
              'topic': 'KULDEVTA',
            },
        ]
      };
    }
    if (path == '/cultural/content/mine') return {'items': myArticles};
    if (path == '/cultural/content/pictures' ||
        path.startsWith('/cultural/content/documents')) {
      sent.add((path, data));
      final failure = articleFailure;
      articleFailure = null;
      if (failure != null) throw failure;
      return {'id': 'new', 'assetId': 'asset-1'};
    }
    if (path == '/cultural/content/published') {
      return [
        if (scene == RootsScene.full || scene == RootsScene.unlinked) ...[
          _article('poem', 'STORY', 'An old poem', 'पुरानो कविता',
              day: '2026-12-22', photo: true),
          _article('learn-dashain', 'FESTIVAL', 'Dashain', 'दशैँ',
              day: '2026-12-21'),
          _article(
              'learn-gotra', 'HERITAGE', 'What is a gotra?', 'गोत्र भनेको के हो?',
              day: '2026-12-20', photo: true),
        ]
      ];
    }
    return super.requestJson(path,
        method: method, data: data, boundAccountId: boundAccountId);
  }

  Map<String, dynamic> _article(
          String id, String category, String english, String nepali,
          {required String day, bool photo = false}) =>
      {
        'id': id,
        'slug': id,
        'category': category,
        'title_nepali': nepali,
        'title_english': english,
        'content_nepali': 'नमुना लेख।',
        'content_english': 'A sample article.',
        'provenance': 'Sample',
        'published_at': '${day}T04:00:00.000Z',
        'version': 1,
        'has_picture': photo,
        'picture_description':
            photo ? _pick('A temple on a hill', 'डाँडाको मन्दिर') : null,
        'picture_credit': photo ? _pick('Test Photographer', 'नमुना फोटोग्राफर') : null,
      };

  /// The made-up picture of every article that has one; null fails to load.
  Uint8List? picture;

  /// Which pictures were asked for: "article variant".
  final List<String> picturesAsked = [];

  @override
  Future<http.Response> downloadArticlePicture(
      String articleId, String version, String owner,
      {required String variant}) async {
    picturesAsked.add('$articleId $variant');
    final bytes = picture;
    if (bytes == null || fixture.offline) {
      throw http.ClientException('Offline');
    }
    return http.Response.bytes(bytes, 200);
  }
}
