import 'dart:async';

import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

import 'navigation_route_paths.dart';

/// A browser history change reported to the app: the app route the browser
/// moved to, and whether that history entry was created by the app.
typedef NavigationChange = ({String path, bool isAppEntry});

class NavigationHistory {
  static String? _capturedInitialPath;

  static void captureInitialPath() {
    _capturedInitialPath = _appRouteFromLocation();
  }

  /// The current document URL translated into an app route.
  ///
  /// Everything this class exposes — and every URI it hands to
  /// [SystemNavigator.routeInformationUpdated] — is an app route
  /// (`/transactions`), never a document path (`/accountable/transactions`):
  /// the engine prepends the deployment's base path itself when it pushes to
  /// the browser history, so a document path would double the base and the
  /// address bar would grow by one base segment per navigation.
  static String _appRouteFromLocation() => appRouteFromDocumentPath(
    web.window.location.pathname,
    web.window.location.search,
    documentBasePath(web.document.baseURI),
  );

  /// The marker stored in the state of every history entry the app pushes.
  ///
  /// Entry state is invisible in the address bar — unlike the query-string
  /// marker it replaces — and arrives with every popstate, so entries the
  /// app created can be told apart from entries it did not.
  static const _appEntryMarker = 'accountable.app-entry';

  NavigationHistory()
    : _initialPath = appRouteWithoutLegacyMarker(
        _capturedInitialPath ?? _appRouteFromLocation(),
      ) {
    _capturedInitialPath = null;
    _historyReady = _initializeHistory();
  }

  final String _initialPath;
  late final Future<void> _historyReady;
  bool _readyForPop = false;

  String get currentPath =>
      _readyForPop ? _appRouteFromLocation() : _initialPath;

  Stream<NavigationChange> get changes => web.window.onPopState
      .map((event) => (path: currentPath, isAppEntry: _isAppEntry(event.state)))
      .where((change) => _readyForPop);

  /// Whether [state] — the raw state of the entry the browser moved to —
  /// carries the app's marker. The engine wraps app-provided state as
  /// `{'serialCount': n, 'state': <app state>}`.
  static bool _isAppEntry(JSAny? state) {
    final value = state?.dartify();
    return value is Map &&
        value['state'] is Map &&
        (value['state'] as Map)[_appEntryMarker] == true;
  }

  Future<void> _initializeHistory() async {
    // Navigator defaults to Flutter's single-entry browser history. The app
    // shell has stable sections rather than pushed routes, so use Flutter's
    // multi-entry history API for its existing section URLs. Restore the
    // initial deep link after switching modes, which tears down the temporary
    // single-entry wrapper — and mark the entry as the app's own.
    await SystemNavigator.selectMultiEntryHistory();
    await SystemNavigator.routeInformationUpdated(
      uri: Uri.parse(_initialPath),
      state: const {_appEntryMarker: true},
      replace: true,
    );
    _readyForPop = true;
  }

  void push(String path) => unawaited(_update(path, replace: false));

  void replace(String path) => unawaited(_update(path, replace: true));

  Future<void> _update(String path, {required bool replace}) async {
    await _historyReady;
    await SystemNavigator.routeInformationUpdated(
      uri: Uri.parse(path),
      state: const {_appEntryMarker: true},
      replace: replace,
    );
  }

  void dispose() {}
}
