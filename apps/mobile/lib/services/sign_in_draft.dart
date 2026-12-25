import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where signing in was left, so closing the app to read the email does not
/// start it over. Holds the address and the code request, never the code or a
/// password, and is removed on signing in.
abstract class SignInDraftStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureSignInDraftStore implements SignInDraftStore {
  static const _key = 'kashyap_sign_in_draft';
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemorySignInDraftStore implements SignInDraftStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> clear() async => value = null;
}

class SignInDraft {
  const SignInDraft(
      {required this.destination,
      required this.email,
      required this.forgot,
      this.sessionId,
      this.sentAt});

  final String destination;
  final bool email, forgot;
  final String? sessionId;
  final DateTime? sentAt;

  /// A code lives this long on the server.
  static const codeLife = Duration(minutes: 5);

  static SignInDraft? parse(String? text) {
    try {
      final row = jsonDecode(text ?? '');
      return SignInDraft(
          destination: row['destination'] as String,
          email: row['email'] == true,
          forgot: row['forgot'] == true,
          sessionId: row['sessionId'] as String?,
          sentAt: DateTime.tryParse('${row['sentAt']}'));
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode({
        'destination': destination,
        'email': email,
        'forgot': forgot,
        if (sessionId != null) 'sessionId': sessionId,
        if (sentAt != null) 'sentAt': sentAt!.toIso8601String(),
      });
}
