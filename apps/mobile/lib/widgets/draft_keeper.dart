import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/genealogy_api_service.dart';
import '../services/unsent_words.dart';

/// Keeps what is being typed in [place] a moment after each change, when the
/// app is put away and when the page closes.
class DraftKeeper {
  DraftKeeper(this.api, this.place, this.words, {FamilyOperation? family})
      : family = family ?? api.captureFamily() {
    _store = this.family.unsentWords;
    _lifecycle = AppLifecycleListener(onInactive: flush);
  }

  final GenealogyApiService api;
  final String place;
  final FamilyOperation family;
  late final UnsentWords _store;

  /// Null when there is nothing worth keeping.
  final Map<String, dynamic>? Function() words;
  late final AppLifecycleListener _lifecycle;
  Timer? _later;

  Future<Map<String, dynamic>?> read() => _store.read(place);

  void changed() {
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), flush);
  }

  /// Writes what is waiting to be written, if anything.
  void flush() {
    if (_later == null) return;
    _later!.cancel();
    _later = null;
    unawaited(_store.write(place, words()));
  }

  /// Cancels any pending write without changing what is saved.
  void cancel() {
    _later?.cancel();
    _later = null;
  }

  /// Sent or thrown away.
  void drop() {
    _later?.cancel();
    _later = null;
    unawaited(_store.write(place, null));
  }

  /// Call before the text boxes are disposed.
  void dispose() {
    flush();
    _lifecycle.dispose();
  }
}
