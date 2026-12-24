// Shared by the real journey: the app's own API client against a running server.
// Every person here is made up. Run it with scripts/real-journey.sh.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';

import '../support/gallery_api.dart';

const apiUrl = String.fromEnvironment('REAL_JOURNEY_API');
const controlUrl = String.fromEnvironment('REAL_JOURNEY_CONTROL');

/// Everything that was not as expected. The journey goes on, so one run shows all.
final problems = <String>[];
String _step = 'start';

void check(String what, bool ok, [Object? got]) {
  if (ok) return;
  final line = '[$_step] $what${got == null ? '' : ' — got: $got'}';
  problems.add(line);
  // ignore: avoid_print
  print('PROBLEM $line');
}

Future<void> step(String name, Future<void> Function() body) async {
  _step = name;
  // ignore: avoid_print
  print('STEP $name');
  try {
    await body();
  } catch (error, stack) {
    check('step stopped', false,
        '$error\n${stack.toString().split('\n').take(6).join('\n')}');
  }
}

/// The server's status for a call that should be refused, or 200.
Future<int> statusOf(Future<Object?> Function() call) async {
  try {
    await call();
    return 200;
  } on ApiRequestException catch (error) {
    return error.statusCode;
  } on TreeLoadFailed catch (error) {
    return error.status;
  }
}

Future<Map<String, dynamic>> control(String path) async {
  final response = await http.get(Uri.parse('$controlUrl$path'));
  if (response.statusCode != 200) {
    throw StateError('control $path ${response.statusCode}');
  }
  return jsonDecode(response.body) as Map<String, dynamic>;
}

/// The code the server "mailed", which arrives after the answer to the request.
Future<String> mailedCode(String email) async {
  for (var i = 0; i < 100; i++) {
    final response = await http.get(
        Uri.parse('$controlUrl/code?email=${Uri.encodeQueryComponent(email)}'));
    if (response.statusCode == 200) {
      // The server marks the code ready just after handing it to the mail service.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return (jsonDecode(response.body) as Map)['code'] as String;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('no code was mailed');
}

/// One relative and their phone.
class Phone {
  Phone(this.key, this.nameNe, this.nameEn, this.born, {this.gender = 'MALE'})
      : email = '$key.journey@example.test';

  final String key, nameNe, nameEn, born, gender, email;
  String password = 'journey-password-1';
  String userId = '';
  String personId = '';

  final session = GallerySessionStore();
  final outbox = GalleryChatOutboxStore();
  late final GenealogyApiService api = GenealogyApiService(
      baseUrl: apiUrl,
      client: http.Client(),
      sessionStore: session,
      chatOutboxStore: outbox,
      lastSeenStore: MemoryLastSeenStore());

  Future<dynamic> get(String path) => api.requestJson(path);
  Future<dynamic> post(String path, [Map<String, dynamic> data = const {}]) =>
      api.requestJson(path, method: 'POST', data: data);

  Future<void> signUp() async {
    final sent = await api.requestEmailOtp(email);
    await api.verifyOtp(sent['otpSessionId'] as String, await mailedCode(email),
        email: true, platform: 'android');
    final status = await api.emailPasswordStatus();
    check('$key: a new account has no password yet',
        status.available && !status.set, status);
    await api.setEmailPassword(password);
    userId = api.chatAccountId!;
  }

  Future<void> signIn() =>
      api.signInWithPassword(email, password, platform: 'android');

  /// The language of the one name typed in the first-time profile.
  String typed = 'en';

  /// Set for those whose only recorded name is the one they typed themselves:
  /// the other language then has nothing but that name to show.
  bool ownNameOnly = false;

  String get shownNe => ownNameOnly && typed == 'en' ? nameEn : nameNe;
  String get shownEn => ownNameOnly && typed == 'ne' ? nameNe : nameEn;

  Future<void> onboard() => api.completePersonalProfile(
      fullName: typed == 'ne' ? nameNe : nameEn,
      nameLanguage: typed,
      calendar: 'AD',
      birthDate: born);
}

/// All the people in a tree answer, keyed by person id.
Map<String, TreeNode> people(TreeNode root) {
  final found = <String, TreeNode>{};
  void walk(TreeNode node) {
    final old = found[node.id];
    if (old == null) found[node.id] = node;
    for (final next in [...node.spouses, ...node.children, ...node.ancestors]) {
      walk(next);
    }
  }

  walk(root);
  return found;
}

String describe(PersonSummary p) =>
    '${p.primaryNameNepali}/${p.primaryNameEnglish}';

/// A plain single-colour PNG.
Uint8List png(int size, int shade) {
  final crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xedb88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  Uint8List u32(int v) =>
      (ByteData(4)..setUint32(0, v)).buffer.asUint8List();
  void chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    var c = 0xffffffff;
    for (final b in body) {
      c = crcTable[(c ^ b) & 0xff] ^ (c >> 8);
    }
    out
      ..add(u32(data.length))
      ..add(body)
      ..add(u32(c ^ 0xffffffff));
  }

  chunk('IHDR', [...u32(size), ...u32(size), 8, 2, 0, 0, 0]);
  chunk('IDAT', zlib.encode([
    for (var y = 0; y < size; y++) ...[
      0,
      for (var x = 0; x < size; x++) ...[shade, x % 256, y % 256],
    ],
  ]));
  chunk('IEND', const []);
  return out.toBytes();
}
