import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The remembered Google sign-in state for fast app startup.
///
/// The email was verified by a Google ID token when the session was
/// established, the access token is short-lived (about an hour), and the
/// token can only be reused or silently renewed for that same account —
/// nothing here can outlive the token's expiry or mint new tokens. The
/// session is cleared on sign-out.
class AuthSession {
  AuthSession({
    required this.email,
    required this.scope,
    this.accessToken,
    this.expiresAt,
  });

  /// A cached token counts as usable only while this much validity
  /// remains, so a restored session never starts with a token that expires
  /// mid-flight.
  static const tokenValidityMargin = Duration(seconds: 60);

  final String email;

  /// The OAuth scope the access token was issued for. A stored token can
  /// only be reused while the configuration still requests this scope.
  final String scope;
  final String? accessToken;
  final DateTime? expiresAt;

  /// Whether the cached access token can still be used without renewal.
  bool hasUsableToken({DateTime? now}) {
    final token = accessToken;
    final expiry = expiresAt;
    if (token == null || token.isEmpty || expiry == null) return false;
    return expiry.isAfter((now ?? DateTime.now()).add(tokenValidityMargin));
  }

  Map<String, dynamic> toJson() => {
    'schema_version': SharedPreferencesAuthSessionStore.currentSchemaVersion,
    'email': email,
    'scope': scope,
    if (accessToken != null) 'access_token': accessToken,
    if (expiresAt != null) 'expires_at': expiresAt!.toIso8601String(),
  };

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    final email = json['email'];
    if (email is! String || email.isEmpty) {
      throw const FormatException('The auth session has no email.');
    }
    final scope = json['scope'];
    if (scope is! String || scope.isEmpty) {
      throw const FormatException('The auth session has no scope.');
    }
    final accessToken = json['access_token'];
    if (accessToken != null && accessToken is! String) {
      throw const FormatException('The auth session token is not a string.');
    }
    final expiresAt = json['expires_at'];
    if (expiresAt != null && expiresAt is! String) {
      throw const FormatException('The auth session expiry is not a string.');
    }
    return AuthSession(
      email: email,
      scope: scope,
      accessToken: accessToken as String?,
      expiresAt: expiresAt == null ? null : DateTime.tryParse(expiresAt),
    );
  }
}

abstract interface class AuthSessionStore {
  Future<AuthSession?> read();

  Future<void> write(AuthSession session);

  Future<void> clear();
}

class SharedPreferencesAuthSessionStore implements AuthSessionStore {
  SharedPreferencesAuthSessionStore({this.preferences});

  static const storageKey = 'accountable.auth_session.v1';
  static const currentSchemaVersion = 2;
  final SharedPreferencesAsync? preferences;

  SharedPreferencesAsync get _preferences =>
      preferences ?? SharedPreferencesAsync();

  @override
  Future<AuthSession?> read() async {
    try {
      final encoded = await _preferences.getString(storageKey);
      if (encoded == null) return null;
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) return null;
      final map = decoded.cast<String, dynamic>();
      if (map['schema_version'] != currentSchemaVersion) return null;
      return AuthSession.fromJson(map);
    } on StateError {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(AuthSession session) async {
    try {
      await _preferences.setString(storageKey, jsonEncode(session.toJson()));
    } on StateError {
      // Browser storage is unavailable in Flutter's non-browser test VM.
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _preferences.remove(storageKey);
    } on StateError {
      // Browser storage is unavailable in Flutter's non-browser test VM.
    }
  }
}
