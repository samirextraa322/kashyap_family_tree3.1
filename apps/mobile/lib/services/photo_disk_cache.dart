import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Low-level byte store for small thumbnails. Kept per account and wiped on
/// sign-out, account switch, account removal and 403/404 refusals.
abstract class PhotoDiskStore {
  Future<Uint8List?> read(String fileName);
  Future<void> write(String fileName, Uint8List bytes);
  Future<void> delete(String fileName);
  Future<void> clear();
}

/// In-memory store used in tests and when callers inject a custom transport.
class MemoryPhotoDiskStore implements PhotoDiskStore {
  final Map<String, Uint8List> _files = {};

  @override
  Future<Uint8List?> read(String fileName) async {
    final bytes = _files[fileName];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<void> write(String fileName, Uint8List bytes) async {
    _files[fileName] = Uint8List.fromList(bytes);
  }

  @override
  Future<void> delete(String fileName) async {
    _files.remove(fileName);
  }

  @override
  Future<void> clear() async {
    _files.clear();
  }

  int get fileCount => _files.length;
  int get totalBytes => _files.values.fold(0, (sum, b) => sum + b.length);
}

/// Stores small thumbnails inside the app-private temporary cache directory.
/// On Android this is `Context.getCacheDir()`, private to the app UID.
class FilePhotoDiskStore implements PhotoDiskStore {
  FilePhotoDiskStore({Directory? directory})
      : _dir = directory ??
            Directory('${Directory.systemTemp.path}/kashyap_photos_v1');

  final Directory _dir;

  File _file(String fileName) => File('${_dir.path}/$fileName');

  @override
  Future<Uint8List?> read(String fileName) async {
    try {
      final file = _file(fileName);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String fileName, Uint8List bytes) async {
    try {
      if (!await _dir.exists()) await _dir.create(recursive: true);
      await _file(fileName).writeAsBytes(bytes, flush: false);
    } catch (_) {
      // Caching is best effort; network fallback still works.
    }
  }

  @override
  Future<void> delete(String fileName) async {
    try {
      final file = _file(fileName);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort.
    }
  }

  @override
  Future<void> clear() async {
    try {
      if (await _dir.exists()) await _dir.delete(recursive: true);
    } catch (_) {
      // Best effort.
    }
  }
}

/// Account-bound, server-bound, size-limited cache for small thumbnails only.
/// Full-size photos and voice audio are never stored here.
class PhotoDiskCache {
  PhotoDiskCache({
    required this.store,
    required this.server,
    required this.owner,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  static const int maxBytes = 4 * 1024 * 1024; // 4 MiB total cap.
  static const int maxEntries = 120;
  static const int maxSingleBytes = 256 * 1024; // Thumbnails only (<= 256 KiB).
  static const String _manifestName = 'manifest.json';

  final PhotoDiskStore store;
  final String server;
  final String? Function() owner;
  final DateTime Function() now;

  Map<String, _ManifestEntry>? _index;
  String? _loadedOwner;
  int _generation = 0;
  Future<void> _tail = Future<void>.value();

  String _fileNameFor(String key) {
    final hash = _fnv1a64('$server|$key');
    return 't_$hash.bin';
  }

  Future<T?> _locked<T>(Future<T?> Function(String account, int gen) work) {
    final account = owner();
    final gen = _generation;
    if (account == null || account.isEmpty) return Future<T?>.value(null);
    final pending = _tail.then((_) async {
      try {
        if (gen != _generation || owner() != account) return null;
        await _loadIndex(account);
        if (gen != _generation || owner() != account) return null;
        return await work(account, gen);
      } catch (_) {
        return null;
      }
    });
    _tail = pending.then<void>((_) {});
    return pending;
  }

  Future<void> _loadIndex(String account) async {
    if (_index != null && _loadedOwner == account) return;
    final next = <String, _ManifestEntry>{};
    final raw = await store.read(_manifestName);
    if (raw != null) {
      try {
        final decoded = jsonDecode(utf8.decode(raw));
        if (decoded is! Map ||
            decoded['version'] != 1 ||
            decoded['server'] != server ||
            decoded['owner'] != account ||
            decoded['entries'] is! Map) {
          throw const FormatException('Foreign or old photo cache');
        }
        final map = decoded['entries'] as Map;
        for (final entry in map.entries) {
          final row = entry.value;
          if (entry.key is! String || row is! Map) continue;
          final file = row['f'];
          final size = row['s'];
          final at = row['t'];
          final subject = row['u'];
          if (file is String &&
              size is int &&
              size >= 0 &&
              size <= maxSingleBytes &&
              at is int) {
            next[entry.key as String] = _ManifestEntry(
              file: file,
              size: size,
              at: at,
              subject: subject is String ? subject : null,
            );
          }
        }
      } catch (_) {
        next.clear();
        await store.clear();
      }
    }
    _index = next;
    _loadedOwner = account;
  }

  Future<void> _saveIndex(String account, int gen) async {
    if (gen != _generation || owner() != account) return;
    final index = _index!;
    final payload = jsonEncode({
      'version': 1,
      'server': server,
      'owner': account,
      'entries': {
        for (final e in index.entries)
          e.key: {
            'f': e.value.file,
            's': e.value.size,
            't': e.value.at,
            if (e.value.subject != null) 'u': e.value.subject,
          },
      },
    });
    await store.write(_manifestName, Uint8List.fromList(utf8.encode(payload)));
  }

  Future<Uint8List?> get(String key) => _locked((account, gen) async {
        final entry = _index![key];
        if (entry == null) return null;
        final bytes = await store.read(entry.file);
        if (bytes == null) {
          _index!.remove(key);
          await _saveIndex(account, gen);
          return null;
        }
        entry.at = now().millisecondsSinceEpoch;
        await _saveIndex(account, gen);
        return bytes;
      });

  Future<void> put(String key, Uint8List bytes, {String? subject}) =>
      _locked<void>((account, gen) async {
        if (bytes.isEmpty || bytes.length > maxSingleBytes) return;
        final index = _index!;
        final file = _fileNameFor(key);
        final prev = index.remove(key);
        if (prev != null && prev.file != file) {
          await store.delete(prev.file);
        }
        await store.write(file, bytes);
        index[key] = _ManifestEntry(
          file: file,
          size: bytes.length,
          at: now().millisecondsSinceEpoch,
          subject: subject,
        );
        await _evictIfNeeded(index);
        await _saveIndex(account, gen);
      });

  Future<void> _evictIfNeeded(Map<String, _ManifestEntry> index) async {
    var total = index.values.fold<int>(0, (sum, e) => sum + e.size);
    while ((total > maxBytes || index.length > maxEntries) && index.isNotEmpty) {
      final oldest = index.entries.reduce(
          (a, b) => a.value.at <= b.value.at ? a : b);
      index.remove(oldest.key);
      total -= oldest.value.size;
      await store.delete(oldest.value.file);
    }
  }

  Future<void> remove(String key) => _locked<void>((account, gen) async {
        final removed = _index!.remove(key);
        if (removed != null) {
          await store.delete(removed.file);
          await _saveIndex(account, gen);
        }
      });

  /// Removes every cached thumbnail tied to a person, event or post ID that
  /// the server just refused (403/404).
  Future<void> forget(String subjectId) => _locked<void>((account, gen) async {
        final index = _index!;
        final doomed = [
          for (final e in index.entries)
            if (e.value.subject == subjectId || e.key.contains(subjectId)) e.key,
        ];
        if (doomed.isEmpty) return;
        for (final key in doomed) {
          final entry = index.remove(key);
          if (entry != null) await store.delete(entry.file);
        }
        await _saveIndex(account, gen);
      });

  /// Erases all cached thumbnails on sign-out, account switch, or removal.
  Future<void> clear() {
    _generation++;
    _index = null;
    _loadedOwner = null;
    final pending = _tail.then((_) async {
      try {
        await store.clear();
      } catch (_) {
        // Next read refuses a foreign copy anyway.
      }
    });
    _tail = pending;
    return pending;
  }

  static String _fnv1a64(String input) {
    var hash = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = (BigInt.one << 64) - BigInt.one;
    for (final byte in utf8.encode(input)) {
      hash = ((hash ^ BigInt.from(byte)) * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }
}

class _ManifestEntry {
  _ManifestEntry({
    required this.file,
    required this.size,
    required this.at,
    this.subject,
  });

  final String file;
  final int size;
  int at;
  final String? subject;
}
