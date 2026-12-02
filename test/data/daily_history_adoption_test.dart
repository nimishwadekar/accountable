// Verifies the launch-time daily-maintenance contract: catch-up is free in
// steady state, appends only the missing tail when the checkpoint is behind,
// and its result can be adopted into the snapshot without re-reading the
// spreadsheet — matching what a reload would have parsed.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:accountable/data/data.dart';

final day1 = DateTime.utc(2026, 10, 10);
final day2 = DateTime.utc(2026, 10, 11);

void main() {
  test('steady-state catch-up reads, writes, and computes nothing', () async {
    final fixture = await _fixture(yesterday: day2);
    fixture.httpRequests.clear();
    final readsBefore = fixture.client.readCount;
    final writesBefore = fixture.client.writeCount;

    final result = await DailyMaintenanceService(
      client: fixture.client,
      data: fixture.data,
      httpClient: _frankfurter(),
    ).catchUp(yesterday: day2);

    expect(result.changed, isFalse);
    expect(result.dailyProcessedThrough, day2);
    expect(fixture.client.readCount, readsBefore);
    expect(fixture.client.writeCount, writesBefore);
    expect(fixture.httpRequests, isEmpty);
  });

  test(
    'a day-behind catch-up appends the missing tail and adopts exactly',
    () async {
      final fixture = await _fixture(yesterday: day2);
      // Roll the checkpoint back a day, as if this launch is the first of a
      // new day, and forget the final day's derived rows.
      _setProcessedThrough(fixture.client, day1);
      _stripDate(fixture.client, day2);
      final repository = fixture.repository;
      final data = await repository.reload();
      expect(data.dailyProcessedThrough, day1);
      fixture.httpRequests.clear();

      final readsBefore = fixture.client.readCount;
      final service = DailyMaintenanceService(
        client: fixture.client,
        data: data,
        httpClient: _frankfurter(fixture.httpRequests),
      );
      final result = await service.catchUp(yesterday: day2);
      service.close();
      final readsAfterCatchUp = fixture.client.readCount;
      expect(readsAfterCatchUp, greaterThan(readsBefore));

      expect(result.changed, isTrue);
      expect(result.adoptable, isTrue);
      expect(result.dailyProcessedThrough, day2);
      // One provider range request covers the whole gap.
      expect(fixture.httpRequests, hasLength(1));
      expect(fixture.httpRequests.single.contains('..'), isTrue);
      // The appended tail covers the final day for every open ledger account.
      expect(
        result.dailyAccountBalances
            .where((balance) => balance.date == day2)
            .map((balance) => balance.accountId)
            .toSet(),
        {'checking', 'savings'},
      );

      final adopted = await repository.adoptDailyTables(result);
      expect(
        fixture.client.readCount,
        readsAfterCatchUp,
        reason: 'Adopting must not re-read the spreadsheet.',
      );
      expect(adopted.dailyProcessedThrough, day2);

      // A fresh repository reading the post-append spreadsheet must parse
      // exactly what the adopted snapshot describes.
      final fresh = await GoogleSheetsAppDataRepository(fixture.client).load();
      _expectSameDerivedTables(adopted, fresh);
    },
  );

  test(
    'a stored tail the snapshot never saw is reported as not adoptable',
    () async {
      final fixture = await _fixture(yesterday: day2);
      // Roll back to a day-behind launch and load the snapshot first: the
      // partial tail is injected afterwards, so the sheet holds a row the
      // loaded snapshot does not know about.
      _setProcessedThrough(fixture.client, day1);
      _stripDate(fixture.client, day2);
      final data = await fixture.repository.reload();
      fixture.client.tables[GoogleSheetsRanges.dailyAccountBalances]!.add([
        '${_date(day2)}-checking',
        _date(day2),
        'checking',
        '80.00',
        day2.toIso8601String(),
      ]);

      final service = DailyMaintenanceService(
        client: fixture.client,
        data: data,
        httpClient: _frankfurter(),
      );
      final result = await service.catchUp(yesterday: day2);
      service.close();

      expect(result.changed, isTrue);
      expect(result.adoptable, isFalse);
      // No row ID may be appended twice, even though the snapshot did not know
      // the stored tail.
      final appendedIds = fixture.client.appendedRows
          .where((row) => row.length > 1 && row[1] == _date(day2))
          .map((row) => row.first)
          .toList();
      expect(appendedIds.toSet().length, appendedIds.length);
      expect(appendedIds, isNot(contains('${_date(day2)}-checking')));
    },
  );

  test(
    'an externally deleted tail row is restored once and adopted exactly',
    () async {
      final fixture = await _fixture(yesterday: day2);
      // The loaded snapshot knows the steady-state day-2 rows. Roll its
      // in-memory checkpoint back a day — as if this launch is the first of
      // a new day — while the spreadsheet separately loses one stored tail
      // row, as another device deleting it after this snapshot loaded would
      // cause.
      final data = fixture.data.withDailyHistory(
        metadata: {
          ...fixture.data.metadata,
          dailyProcessedThroughMetadataKey: _date(day1),
        },
        dailyProcessedThrough: day1,
      );
      fixture.client.tables[GoogleSheetsRanges.dailyAccountBalances]!
          .removeWhere((row) => row.first == '${_date(day2)}-checking');
      fixture.httpRequests.clear();

      final service = DailyMaintenanceService(
        client: fixture.client,
        data: data,
        httpClient: _frankfurter(fixture.httpRequests),
      );
      final result = await service.catchUp(yesterday: day2);
      service.close();

      expect(result.changed, isTrue);
      // The sheet holds a subset of the snapshot's rows, so adoption is
      // still safe: the deleted row is recomputed and re-appended.
      expect(result.adoptable, isTrue);
      expect(
        fixture.client.appendedRows
            .map((row) => row.first)
            .where((id) => id == '${_date(day2)}-checking'),
        hasLength(1),
      );
      // No row ID may appear twice in the adopted lists: the snapshot's
      // stale copy of the deleted row must be filtered out, not merged in
      // next to the re-appended row.
      for (final ids in [
        result.exchangeRates.map((rate) => rate.id),
        result.dailyAccountBalances.map((balance) => balance.id),
        result.dailyNetWorth.map((value) => value.id),
      ]) {
        final listed = ids.toList();
        expect(ids.toSet().length, listed.length);
      }

      final adopted = await fixture.repository.adoptDailyTables(result);
      // A fresh repository reading the post-append spreadsheet must parse
      // exactly what the adopted snapshot describes.
      final fresh = await GoogleSheetsAppDataRepository(fixture.client).load();
      _expectSameDerivedTables(adopted, fresh);
    },
  );
}

void _expectSameDerivedTables(AppDataSnapshot adopted, AppDataSnapshot fresh) {
  String describeRates(Iterable<ExchangeRate> rates) => [
    for (final rate in rates) '${rate.id}:${rate.currencyId}:${rate.rateToUsd}',
  ].join('|');
  String describeBalances(Iterable<DailyAccountBalance> balances) => [
    for (final balance in balances)
      '${balance.id}:${balance.balance.currencyId}:'
          '${balance.balance.minorUnits}',
  ].join('|');
  String describeNetWorth(Iterable<DailyNetWorth> values) => [
    for (final value in values)
      '${value.id}:${value.amount.currencyId}:${value.amount.minorUnits}',
  ].join('|');

  expect(
    describeRates(adopted.exchangeRates),
    describeRates(fresh.exchangeRates),
  );
  expect(
    describeBalances(adopted.dailyAccountBalances),
    describeBalances(fresh.dailyAccountBalances),
  );
  expect(
    describeNetWorth(adopted.dailyNetWorth),
    describeNetWorth(fresh.dailyNetWorth),
  );
  expect(adopted.metadata, fresh.metadata);
  expect(adopted.dailyProcessedThrough, fresh.dailyProcessedThrough);
}

Future<
  ({
    GoogleSheetsAppDataRepository repository,
    AppDataSnapshot data,
    _ApplyingSheetsClient client,
    List<String> httpRequests,
  })
>
_fixture({required DateTime yesterday}) async {
  final httpRequests = <String>[];
  final client = _ApplyingSheetsClient({
    for (final schema in RuntimeTableSchemas.all)
      schema.range: <List<String>>[schema.headers],
  });
  final tables = client.tables;
  tables[GoogleSheetsRanges.currencies]!.addAll([
    ['USD', r'$', '2'],
    ['INR', '₹', '2'],
  ]);
  tables[GoogleSheetsRanges.accounts]!.addAll([
    [
      'checking',
      'Checking',
      'cash',
      'USD',
      '10000',
      _date(day1),
      '',
      'FALSE',
      '',
    ],
    [
      'savings',
      'Savings',
      'cash',
      'INR',
      '20000',
      _date(day1),
      '',
      'FALSE',
      '',
    ],
  ]);
  tables[GoogleSheetsRanges.displayPreferences]!.addAll([
    ['account', 'checking', '1001', 'TRUE', 'TRUE'],
    ['account', 'savings', '1002', 'TRUE', 'TRUE'],
  ]);
  tables[GoogleSheetsRanges.categories]!.add([
    'general',
    'General',
    'expense,income,reimbursement,transfer',
  ]);
  tables[GoogleSheetsRanges.tags]!.add(['general', 'General']);
  tables[GoogleSheetsRanges.displayPreferences]!.addAll([
    ['category', 'general', '2000', 'TRUE', 'TRUE'],
    ['tag', 'general', '3000', 'TRUE', 'TRUE'],
  ]);
  tables[GoogleSheetsRanges.metadata]!.addAll([
    [achievementTrackingStartDateMetadataKey, _date(day1)],
    [dailyProcessedThroughMetadataKey, _date(day1)],
  ]);
  tables[GoogleSheetsRanges.transactions]!.addAll([
    [
      't1',
      _date(day1),
      'Groceries',
      'general',
      'expense',
      '2000',
      'checking',
      '',
      '',
      'general',
      day1.toIso8601String(),
    ],
    [
      't2',
      _date(day2),
      'Salary',
      'general',
      'income',
      '',
      '',
      '5000',
      'checking',
      'general',
      day2.toIso8601String(),
    ],
    [
      't3',
      _date(day2),
      'Move',
      'general',
      'transfer',
      '1000',
      'savings',
      '1000',
      'checking',
      'general',
      day2.toIso8601String(),
    ],
  ]);

  final repository = GoogleSheetsAppDataRepository(client);
  final frankfurter = _frankfurter(httpRequests);
  final bootstrap = DailyMaintenanceService(
    client: client,
    data: await repository.load(),
    httpClient: frankfurter,
  );
  try {
    await bootstrap.rebuild(yesterday: yesterday);
  } finally {
    bootstrap.close();
  }
  frankfurter.close();
  return (
    repository: repository,
    data: await repository.reload(),
    client: client,
    httpRequests: httpRequests,
  );
}

http.Client _frankfurter([List<String>? requests]) =>
    MockClient((request) async {
      requests?.add(request.url.path);
      final bounds = request.url.path.split('/v1/').last.split('..');
      if (bounds.length == 1) {
        return http.Response(
          jsonEncode({
            'base': 'USD',
            'rates': const {'INR': '83.0'},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'base': 'USD',
          'rates': {
            for (
              var date = DateTime.parse(bounds.first);
              !date.isAfter(DateTime.parse(bounds.last));
              date = date.add(const Duration(days: 1))
            )
              _date(date): const {'INR': '83.0'},
          },
        }),
        200,
      );
    });

void _setProcessedThrough(_ApplyingSheetsClient client, DateTime date) {
  final rows = client.tables[GoogleSheetsRanges.metadata]!;
  final index = rows.indexWhere(
    (row) => row.first == dailyProcessedThroughMetadataKey,
  );
  rows[index] = [dailyProcessedThroughMetadataKey, _date(date)];
}

void _stripDate(_ApplyingSheetsClient client, DateTime date) {
  final value = _date(date);
  for (final schema in [
    RuntimeTableSchemas.dailyExchangeRates,
    RuntimeTableSchemas.dailyAccountBalances,
    RuntimeTableSchemas.dailyNetWorth,
  ]) {
    final rows = client.tables[schema.range]!;
    client.tables[schema.range] = [
      for (final row in rows)
        if (row.length < 2 || row[1] != value) row,
    ];
  }
}

String _date(DateTime date) => date.toIso8601String().substring(0, 10);

class _ApplyingSheetsClient extends SheetsTableClient {
  _ApplyingSheetsClient(this.tables);

  final Map<String, List<List<String>>> tables;
  int readCount = 0;
  int writeCount = 0;
  final List<List<String>> appendedRows = [];

  /// Resolves a requested range the way the Sheets API would: exact table
  /// keys win, and a single-column read like 'DailyAccountBalances!A:A'
  /// returns the first column of that sheet's stored table.
  List<List<String>> _resolve(String range) {
    final exact = tables[range];
    if (exact != null) return exact;
    if (range.endsWith('!A:A')) {
      final sheet = range.split('!').first;
      for (final key in tables.keys) {
        if (key.startsWith('$sheet!')) {
          return [
            for (final row in tables[key]!) [row.isEmpty ? '' : row.first],
          ];
        }
      }
    }
    return const [];
  }

  @override
  Future<Map<String, List<List<String>>>> batchReadRanges(
    List<String> ranges,
  ) async {
    readCount += ranges.length;
    return {for (final range in ranges) range: _resolve(range)};
  }

  @override
  Future<List<List<String>>> readRange(String range) async {
    readCount++;
    return _resolve(range);
  }

  @override
  Future<void> appendRow(String range, List<String> values) async {
    writeCount++;
    appendedRows.add(values);
    tables.putIfAbsent(range, () => []).add(values);
  }

  @override
  Future<void> replaceRange(String range, List<List<String>> values) async {
    writeCount++;
    tables[range] = values;
  }
}
