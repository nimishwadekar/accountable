/// Translation between the document URL shown in the browser's address bar
/// and the app routes the Flutter web engine exchanges with the app.
///
/// The engine's path URL strategy owns the deployment's base path — the path
/// portion of `<base href>`, `/accountable/` for the GitHub Pages
/// deployment. It prepends the base to every URL it pushes to the browser
/// history (`prepareExternalUrl`) and strips it when reporting the current
/// route (`getPath`). App routes (`/transactions`) and document paths
/// (`/accountable/transactions`) therefore differ by exactly that base.
///
/// Handing a document path back to the engine doubles the base: the engine
/// prepends `/accountable` again, and the address bar grows by one
/// `/accountable` segment per navigation. These helpers keep the two spaces
/// separate; only [appRouteFromDocumentPath] may cross from document paths
/// to app routes, and nothing crosses back except the engine itself.
library;

/// The path portion of a document base URI, without a trailing slash:
/// `https://host/accountable/` becomes `/accountable`.
///
/// Root deployments (`https://host/`) and absent base URIs produce an empty
/// base, matching the engine's own
/// `stripTrailingSlash(extractPathname(baseHref))` derivation.
String documentBasePath(String? baseUri) {
  if (baseUri == null || baseUri.isEmpty) return '';
  final path = Uri.tryParse(baseUri)?.path ?? '';
  if (path.isEmpty || path == '/') return '';
  return path.endsWith('/') ? path.substring(0, path.length - 1) : path;
}

/// Converts a document pathname into an app route by removing [basePath]:
/// `/accountable/transactions` becomes `/transactions`.
///
/// A pathname that does not begin with the base is returned unchanged, so
/// root deployments keep their paths as-is. [search], including its leading
/// `?`, is preserved.
String appRouteFromDocumentPath(
  String pathname,
  String search,
  String basePath,
) {
  var path = pathname;
  if (basePath.isNotEmpty &&
      path.startsWith(basePath) &&
      (path.length == basePath.length || path[basePath.length] == '/')) {
    path = path.substring(basePath.length);
  }
  if (!path.startsWith('/')) path = '/$path';
  return '$path$search';
}

/// Drops the legacy `app=1` query marker from a route, so a bookmark saved
/// while that marker was still part of the URL settles on the clean route
/// once the app replaces its initial history entry.
String appRouteWithoutLegacyMarker(String route) {
  final uri = Uri.parse(route);
  if (!uri.queryParameters.containsKey('app')) return route;
  final parameters = Map<String, String>.of(uri.queryParameters)..remove('app');
  return parameters.isEmpty
      ? uri.path
      : uri.replace(queryParameters: parameters).toString();
}
