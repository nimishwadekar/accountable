import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:accountable/data/data.dart';

void main() {
  test('updates before clearing stale trailing rows', () async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.method);
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'range': 'Transactions!A1:K3',
            'majorDimension': 'ROWS',
            'values': [
              ['header'],
              ['old-row-1'],
              ['old-row-2'],
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = GoogleSheetsApi(
      spreadsheetId: 'spreadsheet-id',
      accessTokenProvider: ({forceRefresh = false}) async => 'token',
      client: client,
    );

    await api.replaceRange('Transactions!A:K', [
      ['header'],
      ['new-row'],
    ]);

    expect(requests, ['GET', 'PUT', 'POST']);
  });

  test('writes numeric sheet values as numbers, not text', () async {
    Object? requestBody;
    Uri? requestUri;
    final client = MockClient((request) async {
      requestUri = request.url;
      requestBody = jsonDecode(request.body);
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = GoogleSheetsApi(
      spreadsheetId: 'spreadsheet-id',
      accessTokenProvider: ({forceRefresh = false}) async => 'token',
      client: client,
    );

    await api.appendRow('DailyManualValuations!A:D', [
      '2026-10-16-hdfc_credila_loan',
      '2026-10-16',
      'hdfc_credila_loan',
      '-2862922.00',
    ]);

    final request = requestBody as Map<String, dynamic>;
    expect(requestUri?.queryParameters['valueInputOption'], 'USER_ENTERED');
    final values = request['values'] as List;
    expect(values.first[3], -2862922.00);
    expect(values.first[3], isA<num>());
  });

  test('row spans coalesce contiguous rows and delete bottom-up', () {
    expect(GoogleSheetsApi.rowSpansForDeletion([5]), [(start: 4, end: 5)]);
    // [5, 6, 7] becomes one span covering all three rows.
    expect(GoogleSheetsApi.rowSpansForDeletion([7, 5, 6]), [
      (start: 4, end: 7),
    ]);
    // Scattered rows stay separate and are ordered bottom-up so deleting a
    // span does not shift the rows still to delete.
    expect(GoogleSheetsApi.rowSpansForDeletion([3, 5, 7, 8]), [
      (start: 6, end: 8),
      (start: 4, end: 5),
      (start: 2, end: 3),
    ]);
  });

  test(
    'deleting rows resolves the sheet ID and issues bottom-up requests',
    () async {
      Object? requestBody;
      var getUri = '';
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          getUri = request.url.toString();
          return http.Response(
            jsonEncode({
              'sheets': [
                {
                  'properties': {'sheetId': 100, 'title': 'Transactions'},
                },
                {
                  'properties': {'sheetId': 200, 'title': 'Tags'},
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        requestBody = jsonDecode(request.body);
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = GoogleSheetsApi(
        spreadsheetId: 'spreadsheet-id',
        accessTokenProvider: ({forceRefresh = false}) async => 'token',
        client: client,
      );

      await api.deleteRows(sheetName: 'Transactions', rowIndexes: [8, 5, 6, 3]);

      expect(getUri, contains('spreadsheets/spreadsheet-id'));
      final request = requestBody as Map<String, dynamic>;
      final requests = request['requests'] as List;
      // Bottom-up: rows 8 alone first (7–8 run is not contiguous with 6),
      // then the contiguous 5–6 run, then row 3 — so earlier deletions never
      // shift the indexes of rows still to delete.
      expect(requests, hasLength(3));
      final first =
          requests[0]['deleteDimension']['range'] as Map<String, dynamic>;
      final second =
          requests[1]['deleteDimension']['range'] as Map<String, dynamic>;
      final third =
          requests[2]['deleteDimension']['range'] as Map<String, dynamic>;
      expect(first['sheetId'], 100);
      expect(first['startIndex'], 7);
      expect(first['endIndex'], 8);
      expect(second['startIndex'], 4);
      expect(second['endIndex'], 6);
      expect(third['startIndex'], 2);
      expect(third['endIndex'], 3);
    },
  );

  test('deleting rows refuses the header row', () async {
    final api = GoogleSheetsApi(
      spreadsheetId: 'spreadsheet-id',
      accessTokenProvider: ({forceRefresh = false}) async => 'token',
      client: MockClient((request) async => http.Response('{}', 200)),
    );

    await expectLater(
      api.deleteRows(sheetName: 'Transactions', rowIndexes: [1, 4]),
      throwsArgumentError,
    );
  });

  test(
    'inserts rows and copies migration values in one spreadsheet batch',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'sheets': [
                {
                  'properties': {'sheetId': 11, 'title': 'Transactions'},
                },
                {
                  'properties': {
                    'sheetId': 22,
                    'title': 'TransactionsToMigrate',
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          '{}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = GoogleSheetsApi(
        spreadsheetId: 'spreadsheet-id',
        accessTokenProvider: ({forceRefresh = false}) async => 'token',
        client: client,
      );

      await api.insertRowsAndCopyValues(
        sourceSheetName: 'TransactionsToMigrate',
        destinationSheetName: 'Transactions',
        rowCount: 2,
        columnCount: 11,
      );

      expect(requests.map((request) => request.method), ['GET', 'POST']);
      final body = jsonDecode(requests.last.body) as Map<String, dynamic>;
      final batchRequests = body['requests'] as List;
      expect(batchRequests, hasLength(2));
      expect(batchRequests[0]['insertDimension']['range'], {
        'dimension': 'ROWS',
        'endIndex': 3,
        'sheetId': 11,
        'startIndex': 1,
      });
      expect(batchRequests[1]['copyPaste']['pasteType'], 'PASTE_VALUES');
      expect(batchRequests[1]['copyPaste']['source']['sheetId'], 22);
      expect(batchRequests[1]['copyPaste']['destination']['sheetId'], 11);
    },
  );

  test('writes template favorite state as a Sheets boolean', () async {
    Object? requestBody;
    final client = MockClient((request) async {
      requestBody = jsonDecode(request.body);
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = GoogleSheetsApi(
      spreadsheetId: 'spreadsheet-id',
      accessTokenProvider: ({forceRefresh = false}) async => 'token',
      client: client,
    );

    await api.appendRow('TransactionTemplates!A:N', [
      'template-id',
      'Coffee',
      'expense',
      '',
      'Coffee at {Merchant}',
      'food_drink',
      'boston',
      'checking',
      '4.50',
      '',
      '',
      '2026-10-20T00:00:00Z',
      '2026-10-20T00:00:00Z',
      'TRUE',
    ]);

    final values = (requestBody as Map<String, dynamic>)['values'] as List;
    expect(values.single[13], isTrue);
    expect(values.single[13], isA<bool>());
  });

  test('writes acknowledged achievement values as a Sheets boolean', () async {
    Object? updateBody;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'values': [
              ['achievement_id', 'name', 'target_usd', 'earned'],
              ['ACH001', 'A fresh start', -12000, false],
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      updateBody = jsonDecode(request.body);
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = GoogleSheetsApi(
      spreadsheetId: 'spreadsheet-id',
      accessTokenProvider: ({forceRefresh = false}) async => 'token',
      client: client,
    );

    await api.replaceRange('Achievements!A:D', [
      RuntimeTableSchemas.achievements.headers,
      ['ACH001', 'A fresh start', '-12000', 'TRUE'],
    ]);

    final values = (updateBody as Map<String, dynamic>)['values'] as List;
    expect(values[1][2], -12000);
    expect(values[1][3], isTrue);
  });
}
