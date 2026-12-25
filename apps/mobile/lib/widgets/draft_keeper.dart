import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/genealogy_api_service.dart';

/// Keeps what is being typed in [place] a moment after each change, when the
/// app is put away and when the page closes.
class DraftKeeper {
  DraftKeeper(this.api, this.place, this.words) {
    _lifecycle = AppLifecycleListener(onInactive: flush);
  }

  final GenealogyApiService api;
  final String place;

  /// Null when there is nothing worth keeping.
  final Map<String, dynamic>? Function() words;
  late final AppLifecycleListener _lifecycle;
  Timer? _later;

  Future<Map<String, dynamic>?> read() => api.unsentWords.read(place);

  void changed() {
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), flush);
  }

  /// Writes what is waiting to be written, if anything.
  void flush() {
    if (_later == null) return;
    _later!.cancel();
    _later = null;
    unawaited(api.unsentWords.write(place, words()));
  }

  /// Sent or thrown away.
  void drop() {
    _later?.cancel();
    _later = null;
    unawaited(api.unsentWords.write(place, null));
  }

  /// Call before the text boxes are disposed.
  void dispose() {
    flush();
    _lifecycle.dispose();
  }
}
