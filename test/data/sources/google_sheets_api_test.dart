import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:accountable/data/sources/google_sheets_api.dart';

void main() {
  http.Response jsonResponse(Map<String, dynamic> body, int status) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  http.Response errorResponse(int status, String reason) => jsonResponse({
    'error': {
      'code': status,
      'message': 'The caller does not have permission.',
      'errors': [
        {'message': 'The caller does not have permission.', 'reason': reason},
      ],
      'status': reason,
    },
  }, status);

  GoogleSheetsApi apiFor(http.Client client) => GoogleSheetsApi(
    spreadsheetId: 'spreadsheet-id',
    accessTokenProvider: ({forceRefresh = false}) async => 'token-123',
    client: client,
  );

  test('translates a 403 into SpreadsheetAccessDeniedException', () async {
    final api = apiFor(
      MockClient((request) async => errorResponse(403, 'PERMISSION_DENIED')),
    );

    expect(
      api.readRange('Accounts!A1:I'),
      throwsA(
        isA<SpreadsheetAccessDeniedException>().having(
          (error) => error.status,
          'status',
          403,
        ),
      ),
    );
  });

  test('translates a 404 into SpreadsheetAccessDeniedException', () async {
    final api = apiFor(
      MockClient((request) async => errorResponse(404, 'NOT_FOUND')),
    );

    expect(
      api.readRange('Accounts!A1:I'),
      throwsA(
        isA<SpreadsheetAccessDeniedException>().having(
          (error) => error.status,
          'status',
          404,
        ),
      ),
    );
  });

  test('classifies a 403 from write paths too', () async {
    final api = apiFor(
      MockClient((request) async => errorResponse(403, 'PERMISSION_DENIED')),
    );

    expect(
      api.appendRows('Transactions!A1:G', [
        ['t1', '2026-01-01'],
      ]),
      throwsA(isA<SpreadsheetAccessDeniedException>()),
    );
  });

  test('does not classify other API errors', () async {
    final api = apiFor(
      MockClient((request) async => errorResponse(400, 'INVALID_ARGUMENT')),
    );

    expect(
      api.readRange('Accounts!A1:I'),
      throwsA(
        isA<sheets.DetailedApiRequestError>().having(
          (error) => error.status,
          'status',
          400,
        ),
      ),
    );
  });

  test('reads ranges and attaches the bearer token', () async {
    String? authorizationHeader;
    final api = apiFor(
      MockClient((request) async {
        authorizationHeader = request.headers['Authorization'];
        return jsonResponse({
          'range': 'Accounts!A1:I',
          'majorDimension': 'ROWS',
          'values': [
            ['id', 'name'],
            ['a1', 'Cash'],
          ],
        }, 200);
      }),
    );

    final rows = await api.readRange('Accounts!A1:I');

    expect(rows, [
      ['id', 'name'],
      ['a1', 'Cash'],
    ]);
    expect(authorizationHeader, 'Bearer token-123');
  });
}
