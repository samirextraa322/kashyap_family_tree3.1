import 'package:flutter/foundation.dart';

import 'friendly_error.dart';
import 'genealogy_api_service.dart';

/// Who may see a post. The server decides who the relatives are.
enum PostAudience {
  relatives('RELATIVES'),
  everyone('EVERYONE');

  const PostAudience(this.code);
  final String code;

  static PostAudience? of(Object? code) =>
      values.where((audience) => audience.code == code).firstOrNull;
}

/// The audience of the next new post, shared by Home, the news page and the
/// writing page. "My relatives" is chosen until the person picks "Everyone"
/// or the server says it cannot be used.
class PostAudienceChoice extends ChangeNotifier {
  PostAudienceChoice._(this._api) {
    _api.sessionChanges.addListener(_forget);
  }

  static final _choices = Expando<PostAudienceChoice>();

  static PostAudienceChoice of(GenealogyApiService api) =>
      _choices[api] ??= PostAudienceChoice._(api);

  final GenealogyApiService _api;
  PostAudience? _picked;
  bool _known = false;
  bool _supported = true;
  bool _relatives = true;
  String? _reason;
  int _epoch = 0;

  /// True once the server has said what this person may choose.
  bool get known => _known;

  /// False on a server from before audiences: every post is for everyone.
  bool get supported => _supported;
  bool get canChooseRelatives => _supported && _relatives;

  /// Why "My relatives" cannot be chosen: NOT_IN_TREE or PAGE_HIDDEN.
  String? get reason => _reason;

  PostAudience get selected => canChooseRelatives
      ? _picked ?? PostAudience.relatives
      : PostAudience.everyone;

  void pick(PostAudience audience) {
    _picked = audience;
    notifyListeners();
  }

  /// The next post starts with "My relatives" again.
  void posted() {
    if (_picked == null) return;
    _picked = null;
    notifyListeners();
  }

  /// Asks the server. When that fails, what was known stays as it was.
  Future<void> load() async {
    final account = _api.chatAccountId;
    if (_api.authToken == null) return;
    final epoch = ++_epoch;
    Object? answer;
    try {
      answer = await _api.requestJson('/community/audience',
          boundAccountId: account);
    } catch (error) {
      // An older server does not know the question. Anything else: ask later.
      if (failureStatus(error) != 404) return;
    }
    if (epoch != _epoch || _api.chatAccountId != account) return;
    final known = answer is Map && answer['canChooseRelatives'] is bool;
    _known = true;
    _supported = known;
    _relatives = known && answer['canChooseRelatives'] == true;
    _reason = known ? answer['reason'] as String? : null;
    notifyListeners();
  }

  void _forget() {
    _epoch++;
    _picked = null;
    _known = false;
    _supported = true;
    _relatives = true;
    _reason = null;
    notifyListeners();
  }
}
