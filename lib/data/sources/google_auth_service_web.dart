import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:google_identity_services_web/google_identity_services_web.dart'
    as gis_loader;
import 'package:google_identity_services_web/id.dart' as gis;
import 'package:google_identity_services_web/oauth2.dart' as oauth2;

import '../../config/accountable_config.dart';
import 'accountable_google_account.dart';
import 'auth_session_store.dart';
import 'gis_logging.dart';
import 'google_auth_errors.dart';

class GoogleAuthService {
  GoogleAuthService({required this.config, AuthSessionStore? sessionStore})
    : sessionStore = sessionStore ?? SharedPreferencesAuthSessionStore();

  final AccountableConfig config;
  final AuthSessionStore sessionStore;
  Future<void>? _initialization;
  static Future<void>? _webSdkInitialization;
  final StreamController<AccountableGoogleAccount> _events =
      StreamController.broadcast();
  oauth2.TokenClient? _tokenClient;
  AccountableGoogleAccount? _sheetsAccount;
  String? _sheetsAccessToken;
  DateTime? _sheetsTokenExpiresAt;
  Completer<String>? _pendingToken;
  String? _pendingTokenEmail;

  Stream<AccountableGoogleAccount> get authenticationEvents => _events.stream;

  Future<void> initialize() async {
    final existing = _initialization;
    if (existing != null) return existing;
    final initialization = _initializeOnce();
    _initialization = initialization;
    try {
      await initialization;
    } catch (_) {
      if (identical(_initialization, initialization)) {
        _initialization = null;
      }
      rethrow;
    }
  }

  Future<void> _loadWebSdk() async {
    final existing = _webSdkInitialization;
    if (existing != null) return existing;
    final loading = _awaitGisSdk();
    _webSdkInitialization = loading;
    try {
      await loading;
    } catch (_) {
      if (identical(_webSdkInitialization, loading)) {
        _webSdkInitialization = null;
      }
      rethrow;
    }
  }

  /// Waits for the GIS SDK to be ready.
  ///
  /// web/index.html preloads the SDK script alongside the Flutter engine,
  /// so it has usually executed before the app boots; its globals appear
  /// at that moment, well before the window load event that the SDK's own
  /// load callback waits for. Poll for the globals and fall back to
  /// injecting the script ourselves when the preload never lands (a
  /// blocked or failed request, or an unusual host page).
  Future<void> _awaitGisSdk() async {
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline)) {
      if (_gisSdkLoaded()) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await gis_loader.loadWebSdk();
  }

  bool _gisSdkLoaded() {
    try {
      final google = globalContext.getProperty<JSAny?>('google'.toJS);
      if (google == null) return false;
      final accounts = (google as JSObject).getProperty<JSAny?>(
        'accounts'.toJS,
      );
      if (accounts == null) return false;
      return (accounts as JSObject).getProperty<JSAny?>('id'.toJS) != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> _initializeOnce() async {
    await _loadWebSdk();
    final currentOrigin = Uri.base.origin;
    if (!config.oauthOrigins.contains(currentOrigin)) {
      throw GoogleAuthException(
        'OAuth origin $currentOrigin is not configured. Expected one of: '
        '${config.oauthOrigins.join(', ')}.',
      );
    }
    gis.id.initialize(
      gis.IdConfiguration(
        client_id: config.googleClientId,
        auto_select: true,
        use_fedcm_for_prompt: true,
        ux_mode: gis.UxMode.popup,
        callback: _handleCredential,
      ),
    );
    suppressGisDebugLogs();
  }

  Future<Future<AccountableGoogleAccount?>?>
  attemptSilentAuthentication() async {
    await initialize();
    gis.id.prompt();
    // One Tap delivers credentials through the event stream, if it runs.
    return null;
  }

  /// Restores the previous sign-in from the persisted auth session.
  ///
  /// A still-valid access token is reused directly — no Google round trips
  /// at all — and an expired one is renewed with a silent token request
  /// (no UI when the user has already consented) pinned to the remembered
  /// account. Returns the signed-in account, or null when the session
  /// cannot be restored without interaction; the caller then falls back to
  /// the One Tap flow.
  Future<AccountableGoogleAccount?> restorePersistedSession() async {
    // The origin allowlist normally lives in initialize(); the fast path
    // never calls it, so enforce it here too. An unauthorized origin has
    // no valid stored session anyway — return null so the One Tap path
    // surfaces the proper origin error.
    if (!config.oauthOrigins.contains(Uri.base.origin)) {
      return null;
    }
    final session = await sessionStore.read();
    if (session == null) {
      _debugLog('no persisted auth session');
      return null;
    }
    if (session.email.toLowerCase() != config.allowedEmail.toLowerCase()) {
      // The configuration no longer allows the remembered account.
      _debugLog('persisted session email is not the allowed account');
      await sessionStore.clear();
      return null;
    }
    final account = AccountableGoogleAccount(email: session.email);
    if (session.scope == config.sheetsScope && session.hasUsableToken()) {
      _sheetsAccount = account;
      _sheetsAccessToken = session.accessToken;
      _sheetsTokenExpiresAt = session.expiresAt;
      return account;
    }
    try {
      await initialize();
      final token = await _requestSheetsToken(account, interactive: false);
      _sheetsAccount = account;
      _sheetsAccessToken = token;
      await _persistSession();
      return account;
    } catch (error) {
      // The Google session is gone or consent was revoked. Keep the stored
      // email so a later launch can try renewing again after a normal
      // sign-in.
      _debugLog('silent renewal of the persisted session failed: $error');
      return null;
    }
  }

  void _debugLog(String message) {
    if (kDebugMode) {
      debugPrint('[Accountable auth] $message');
    }
  }

  Future<AccountableGoogleAccount> authenticate() async =>
      throw UnsupportedError('Use the Google-rendered sign-in button on web.');

  void _handleCredential(gis.CredentialResponse response) {
    final credential = response.credential;
    if (credential == null || credential.isEmpty) return;
    try {
      _events.add(_accountFromIdToken(credential));
    } catch (error, stackTrace) {
      _events.addError(error, stackTrace);
    }
  }

  AccountableGoogleAccount _accountFromIdToken(String token) {
    final parts = token.split('.');
    if (parts.length != 3) {
      throw const GoogleAuthException('Invalid Google ID token.');
    }
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    ) as Map<String, dynamic>;
    final email = payload['email']?.toString();
    if (email == null || email.isEmpty) {
      throw const GoogleAuthException('Google ID token has no email.');
    }
    return AccountableGoogleAccount(email: email);
  }

  Future<String> authorizeSheets(
    AccountableGoogleAccount account, {
    bool forceRefresh = false,
  }) async {
    if (_sheetsAccount?.email != account.email) {
      _sheetsAccount = account;
      _sheetsAccessToken = null;
      _sheetsTokenExpiresAt = null;
    }
    if (!forceRefresh && _sheetsAccessToken != null) {
      // Never hand out a token that is at or past its validity margin: the
      // Sheets API would 401 and — worse — Google's file picker would open
      // its own sign-in flow with it.
      final expiresAt = _sheetsTokenExpiresAt;
      final usable =
          expiresAt == null ||
          expiresAt.isAfter(
            DateTime.now().add(AuthSession.tokenValidityMargin),
          );
      if (usable) return _sheetsAccessToken!;
    }
    if (forceRefresh) {
      // The token was rejected (HTTP 401); do not keep returning it.
      _sheetsAccessToken = null;
      _sheetsTokenExpiresAt = null;
    }
    _sheetsAccessToken = await _requestSheetsToken(account, interactive: false);
    await _persistSession();
    return _sheetsAccessToken!;
  }

  Future<String> authorizeSheetsInteractively(
    AccountableGoogleAccount account,
  ) async {
    _sheetsAccessToken = await _requestSheetsToken(account, interactive: true);
    _sheetsAccount = account;
    await _persistSession();
    return _sheetsAccessToken!;
  }

  /// Records the current sign-in so the next launch can skip One Tap.
  /// Persisting is an optimization: a storage failure must never break
  /// authorization.
  Future<void> _persistSession() async {
    final account = _sheetsAccount;
    final token = _sheetsAccessToken;
    if (account == null || token == null) return;
    try {
      await sessionStore.write(
        AuthSession(
          email: account.email,
          scope: config.sheetsScope,
          accessToken: token,
          expiresAt: _sheetsTokenExpiresAt,
        ),
      );
    } catch (_) {
      // Ignore: the next launch simply falls back to the One Tap flow.
    }
  }

  Future<String> _requestSheetsToken(
    AccountableGoogleAccount account, {
    required bool interactive,
  }) async {
    // A silent request already in flight for the same account also
    // satisfies this call; replacing its completer would strand the
    // earlier awaiter forever.
    final inFlight = _pendingToken;
    if (!interactive &&
        inFlight != null &&
        !inFlight.isCompleted &&
        _pendingTokenEmail == account.email) {
      return inFlight.future;
    }
    final pending = Completer<String>();
    // Fail, rather than strand, any request this one replaces (an
    // interactive request, or one for a different account).
    final replaced = _pendingToken;
    if (replaced != null && !replaced.isCompleted) {
      replaced.completeError(const SheetsAuthorizationRequiredException());
    }
    _pendingToken = pending;
    _pendingTokenEmail = account.email;
    _tokenClient ??= oauth2.oauth2.initTokenClient(
      oauth2.TokenClientConfig(
        client_id: config.googleClientId,
        scope: [config.sheetsScope],
        prompt: '',
        login_hint: account.email,
        callback: _handleToken,
        error_callback: _handleTokenError,
      ),
    );
    _tokenClient!.requestAccessToken(
      oauth2.OverridableTokenClientConfig(
        scope: [config.sheetsScope],
        // Interactive requests force the consent screen. Non-interactive
        // requests use the empty prompt: no UI is shown when the user has
        // already consented (the value this app ran in production with);
        // otherwise the request fails so startup can offer consent.
        prompt: interactive ? 'consent' : '',
        login_hint: account.email,
      ),
    );
    // GIS can fail to invoke either callback in some browser states
    // (blocked popups, FedCM mediation limits); never let that wedge
    // startup forever — time out into the "needs interaction" path.
    final timeout = Timer(
      interactive ? const Duration(minutes: 5) : const Duration(seconds: 20),
      () {
        if (!pending.isCompleted) {
          pending.completeError(const SheetsAuthorizationRequiredException());
        }
      },
    );
    try {
      return await pending.future;
    } finally {
      timeout.cancel();
      if (identical(_pendingToken, pending)) {
        _pendingToken = null;
        _pendingTokenEmail = null;
      }
    }
  }

  void _handleToken(oauth2.TokenResponse response) {
    final pending = _pendingToken;
    if (pending == null || pending.isCompleted) return;
    final token = response.access_token;
    if (response.error != null || token == null || token.isEmpty) {
      pending.completeError(const SheetsAuthorizationRequiredException());
    } else {
      final expiresIn = response.expires_in;
      _sheetsTokenExpiresAt = expiresIn == null
          ? null
          : DateTime.now().add(Duration(seconds: expiresIn));
      pending.complete(token);
    }
  }

  void _handleTokenError(oauth2.GoogleIdentityServicesError? error) {
    final pending = _pendingToken;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(const SheetsAuthorizationRequiredException());
    }
  }

  void validateAllowedAccount(AccountableGoogleAccount account) {
    if (account.email.toLowerCase() != config.allowedEmail.toLowerCase()) {
      throw UnauthorizedGoogleAccountException(account.email);
    }
  }

  Future<void> signOut() async {
    _sheetsAccessToken = null;
    _sheetsAccount = null;
    _sheetsTokenExpiresAt = null;
    await sessionStore.clear();
    try {
      gis.id.disableAutoSelect();
    } catch (_) {
      // The GIS SDK may not be initialized when sign-out is requested.
    }
  }
}
