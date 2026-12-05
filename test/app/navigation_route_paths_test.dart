import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/navigation_route_paths.dart';

void main() {
  group('documentBasePath', () {
    test('extracts the deployment subpath without a trailing slash', () {
      expect(
        documentBasePath('https://nimishwadekar.github.io/accountable/'),
        '/accountable',
      );
    });

    test('is empty for root deployments', () {
      expect(documentBasePath('http://localhost:8123/'), '');
      expect(documentBasePath('https://example.com/'), '');
    });

    test('is empty when the base URI is missing', () {
      expect(documentBasePath(null), '');
      expect(documentBasePath(''), '');
    });
  });

  group('appRouteFromDocumentPath', () {
    test('strips the deployment base from the initial page load', () {
      expect(
        appRouteFromDocumentPath('/accountable/', '', '/accountable'),
        '/',
      );
      expect(appRouteFromDocumentPath('/accountable', '', '/accountable'), '/');
    });

    test('strips the base and preserves the query string', () {
      expect(
        appRouteFromDocumentPath(
          '/accountable/analysis',
          '?app=1',
          '/accountable',
        ),
        '/analysis?app=1',
      );
    });

    test('removes only one base, healing URLs polluted by the old bug', () {
      // A URL left over from the doubled-base bug still resolves to a route
      // whose last segment names the section, and the next section push
      // produces a clean single-base URL again.
      expect(
        appRouteFromDocumentPath(
          '/accountable/accountable/accountable/analysis',
          '?app=1',
          '/accountable',
        ),
        '/accountable/accountable/analysis?app=1',
      );
    });

    test('keeps paths unchanged for root deployments', () {
      expect(
        appRouteFromDocumentPath('/analysis', '?app=1', ''),
        '/analysis?app=1',
      );
      expect(appRouteFromDocumentPath('/', '', ''), '/');
    });

    test('does not strip a path that merely starts with the base text', () {
      expect(
        appRouteFromDocumentPath('/accountable-notes', '', '/accountable'),
        '/accountable-notes',
      );
    });
  });

  group('appRouteWithoutLegacyMarker', () {
    test('drops the marker from routes saved by older versions', () {
      expect(
        appRouteWithoutLegacyMarker('/transactions?app=1'),
        '/transactions',
      );
      expect(appRouteWithoutLegacyMarker('/?app=1'), '/');
    });

    test('keeps other query parameters', () {
      expect(
        appRouteWithoutLegacyMarker('/transactions?app=1&other=2'),
        '/transactions?other=2',
      );
    });

    test('returns marker-free routes unchanged', () {
      expect(appRouteWithoutLegacyMarker('/analysis'), '/analysis');
      expect(
        appRouteWithoutLegacyMarker('/transactions?x=1'),
        '/transactions?x=1',
      );
    });
  });
}
