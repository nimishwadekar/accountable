import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:accountable/data/sources/auth_session_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  AuthSession sessionWithExpiry(Duration fromNow) => AuthSession(
    email: 'user@example.com',
    scope: 'https://www.googleapis.com/auth/drive.file',
    accessToken: 'token-123',
    expiresAt: DateTime.now().add(fromNow),
  );

  test('round-trips email, scope, token, and expiry through storage', () async {
    final store = SharedPreferencesAuthSessionStore();
    final expiresAt = DateTime.now().add(const Duration(minutes: 30));
    await store.write(
      AuthSession(
        email: 'user@example.com',
        scope: 'https://www.googleapis.com/auth/drive.file',
        accessToken: 'token-123',
        expiresAt: expiresAt,
      ),
    );

    final restored = await SharedPreferencesAuthSessionStore().read();
    expect(restored?.email, 'user@example.com');
    expect(restored?.scope, 'https://www.googleapis.com/auth/drive.file');
    expect(restored?.accessToken, 'token-123');
    expect(restored?.expiresAt, expiresAt);
  });

  test('reads nothing when no session is stored', () async {
    expect(await SharedPreferencesAuthSessionStore().read(), isNull);
  });

  test('reads nothing for corrupt JSON', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesAuthSessionStore.storageKey,
      '{not json',
    );

    expect(await SharedPreferencesAuthSessionStore().read(), isNull);
  });

  test('reads nothing for a mismatched schema version', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesAuthSessionStore.storageKey,
      '{"schema_version":99,"email":"user@example.com",'
      '"scope":"https://www.googleapis.com/auth/drive.file"}',
    );

    expect(await SharedPreferencesAuthSessionStore().read(), isNull);
  });

  test('reads nothing for a session without an email', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesAuthSessionStore.storageKey,
      '{"schema_version":2,"scope":"https://www.googleapis.com/auth/drive.file",'
      '"access_token":"token-123"}',
    );

    expect(await SharedPreferencesAuthSessionStore().read(), isNull);
  });

  test('reads nothing for a session without a scope', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesAuthSessionStore.storageKey,
      '{"schema_version":2,"email":"user@example.com",'
      '"access_token":"token-123"}',
    );

    expect(await SharedPreferencesAuthSessionStore().read(), isNull);
  });

  test('clear removes the stored session', () async {
    final store = SharedPreferencesAuthSessionStore();
    await store.write(sessionWithExpiry(const Duration(minutes: 30)));

    await store.clear();

    expect(await store.read(), isNull);
  });

  test('a session without a token has no usable token', () {
    expect(
      AuthSession(
        email: 'user@example.com',
        scope: 'https://www.googleapis.com/auth/drive.file',
      ).hasUsableToken(),
      isFalse,
    );
    expect(
      AuthSession(
        email: 'user@example.com',
        scope: 'https://www.googleapis.com/auth/drive.file',
        accessToken: 'token-123',
      ).hasUsableToken(),
      isFalse,
    );
  });

  test('a token well inside its validity is usable', () {
    expect(
      sessionWithExpiry(const Duration(minutes: 30)).hasUsableToken(),
      isTrue,
    );
  });

  test('a token inside the validity margin is not usable', () {
    expect(
      sessionWithExpiry(const Duration(seconds: 30)).hasUsableToken(),
      isFalse,
    );
    expect(
      sessionWithExpiry(AuthSession.tokenValidityMargin).hasUsableToken(),
      isFalse,
    );
  });

  test('an expired token is not usable', () {
    expect(
      sessionWithExpiry(const Duration(minutes: -5)).hasUsableToken(),
      isFalse,
    );
  });

  test('token usability is evaluated against the supplied time', () {
    final now = DateTime(2026, 10, 1);
    final session = AuthSession(
      email: 'user@example.com',
      scope: 'https://www.googleapis.com/auth/drive.file',
      accessToken: 'token-123',
      expiresAt: now.add(const Duration(minutes: 5)),
    );

    expect(session.hasUsableToken(now: now), isTrue);
    expect(
      session.hasUsableToken(
        now: now.add(const Duration(hours: 1, minutes: 6)),
      ),
      isFalse,
    );
  });
}
