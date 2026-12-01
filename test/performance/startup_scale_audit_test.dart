// Opt-in startup-scale diagnostics. Replicates the online launch pipeline
// with a user-shaped dataset: 35 accounts (20 cash, 4 liability, 6 vaults,
// 5 manual-valuation) across USD/EUR/INR, 7000 transactions over ~3 years,
// and steady-state daily tables.
//
// VM:     flutter test test/performance/startup_scale_audit_test.dart \
//           --dart-define=STARTUP_SCALE_AUDIT=true --reporter expanded
// Chrome: add --platform chrome   (closest runtime to the deployed web build)
//
// Stages measured, matching lib/app/google_sheets_gate.dart at launch:
//   1. repository.load()          — initial snapshot (read+parse+validate)
//   2. cached load + catchUp      — launch maintenance (steady state)
//   3. catchUp + adopt            — first launch of a new day
//   4. rebuild()                  — cold daily-table rebuild after changes
//   5. TransactionsPage first mount
// Stages labeled "reference" measure the pre-optimization flow (full
// reload + dense reconcile) for comparison.
// Network latency is zero (in-memory client), so every number below is pure
// compute; the real app adds Sheets + Frankfurter round trips on top.
import 'dart:async';
import 'dart:convert';

import 'package:accountable/app/pages/transactions_page.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Object? _sink;
const _enabled = bool.fromEnvironment('STARTUP_SCALE_AUDIT');
const _transactionCount = 7000;
const _days = 1095;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'launch pipeline at user scale (35 accounts, 7000 transactions)',
    () async {
      final fixture = await _userScaleFixture();
      final client = fixture.client;
      debugPrint('Runtime: ${kIsWeb ? 'Chrome test JS' : 'Flutter test VM'}');
      debugPrint(
        'Dataset: accounts=${fixture.data.accounts.length} '
        'transactions=${fixture.data.transactions.length} '
        'dailyBalances=${fixture.data.dailyAccountBalances.length} '
        'dailyNetWorth=${fixture.data.dailyNetWorth.length} '
        'exchangeRates=${fixture.data.exchangeRates.length}',
      );
      for (final entry in client.tables.entries) {
        debugPrint('  table ${entry.key}: ${entry.value.length - 1} rows');
      }

      // 1. Initial launch load: read + strict parse + validation + snapshot.
      // A fresh repository per sample so the cached snapshot never shortcuts.
      await _measure('1 initial repository load()', () async {
        _sink = await GoogleSheetsAppDataRepository(client).load();
      });

      // 2. Every-launch deferred reconcile: full reload, dense daily-table
      //    recompute, merge. Must be a no-op write in steady state.
      final writesBefore = client.writes;
      await _measure(
        '2 launch maintenance (new: cached load + catchUp)',
        () async {
          final maintenance = DailyMaintenanceService(
            client: client,
            data: fixture.data,
            httpClient: _frankfurterClient(),
          );
          try {
            final result = await maintenance.catchUp(yesterday: fixture.end);
            _sink = result.changed
                ? (result.adoptable
                      ? fixture.data.withDailyHistory(
                          exchangeRates: result.exchangeRates,
                          dailyAccountBalances: result.dailyAccountBalances,
                          dailyNetWorth: result.dailyNetWorth,
                          metadata: result.metadata,
                          dailyProcessedThrough: result.dailyProcessedThrough,
                        )
                      : fixture.data)
                : fixture.data;
          } finally {
            maintenance.close();
          }
        },
      );
      expect(
        client.writes,
        writesBefore,
        reason: 'Steady-state catch-up must not write.',
      );

      // 2b. Reference: the pre-optimization launch maintenance.
      await _measure('2b reference: reload() + full reconcile()', () async {
        final repository = GoogleSheetsAppDataRepository(client);
        final data = await repository.reload();
        final maintenance = DailyMaintenanceService(
          client: client,
          data: data,
          httpClient: _frankfurterClient(),
        );
        try {
          await maintenance.reconcile(yesterday: fixture.end);
        } finally {
          maintenance.close();
        }
      });
      expect(
        client.writes,
        writesBefore,
        reason: 'Steady-state reconciliation must not write.',
      );

      // 3. First launch of a new day (new flow): checkpoint a day behind and
      //    the final day's derived rows missing. Setup is untimed; the
      //    measurement covers catchUp plus the local adoption.
      final dayAfterSamples = <double>[];
      for (var sample = 0; sample < 5; sample++) {
        final dayAfterTables = deepCopy(client.tables);
        _setProcessedThrough(
          dayAfterTables,
          fixture.end.subtract(const Duration(days: 1)),
        );
        _stripDate(dayAfterTables, fixture.end);
        final dayAfterClient = _MemorySheets(dayAfterTables);
        final dayAfterRepository = GoogleSheetsAppDataRepository(
          dayAfterClient,
        );
        final dayAfterData = await dayAfterRepository.load();
        final maintenance = DailyMaintenanceService(
          client: dayAfterClient,
          data: dayAfterData,
          httpClient: _frankfurterClient(),
        );
        final watch = Stopwatch()..start();
        try {
          final result = await maintenance.catchUp(yesterday: fixture.end);
          if (result.changed) {
            await dayAfterRepository.adoptDailyTables(result);
          }
        } finally {
          maintenance.close();
          watch.stop();
        }
        dayAfterSamples.add(watch.elapsedMicroseconds / 1000);
        expect(dayAfterClient.writes, greaterThan(0));
      }
      dayAfterSamples.sort();
      debugPrint(
        '3 day-after launch maintenance (new): '
        'median=${dayAfterSamples[2].toStringAsFixed(1)}ms '
        'range=${dayAfterSamples.first.toStringAsFixed(1)}..'
        '${dayAfterSamples.last.toStringAsFixed(1)}ms',
      );

      // 3b. Reference: the pre-optimization day-after launch.
      final dayAfterTables = deepCopy(client.tables);
      _setProcessedThrough(
        dayAfterTables,
        fixture.end.subtract(const Duration(days: 1)),
      );
      _stripDate(dayAfterTables, fixture.end);
      final dayAfterClient = _MemorySheets(dayAfterTables);
      final dayAfterRepository = GoogleSheetsAppDataRepository(dayAfterClient);
      final dayAfterData = await dayAfterRepository.load();
      await _measure('3b reference: reload() + full reconcile()', () async {
        final maintenance = DailyMaintenanceService(
          client: dayAfterClient,
          data: dayAfterData,
          httpClient: _frankfurterClient(),
        );
        try {
          await maintenance.reconcile(yesterday: fixture.end);
        } finally {
          maintenance.close();
        }
      });
      expect(dayAfterClient.writes, greaterThan(0));

      // 4. Cold rebuild: daily tables cleared, like a structural change.
      final rebuildTables = deepCopy(client.tables);
      for (final schema in [
        RuntimeTableSchemas.dailyExchangeRates,
        RuntimeTableSchemas.dailyAccountBalances,
        RuntimeTableSchemas.dailyNetWorth,
      ]) {
        rebuildTables[schema.range] = [schema.headers];
      }
      _setProcessedThrough(rebuildTables, fixture.start);
      final rebuildClient = _MemorySheets(rebuildTables);
      final rebuildRepository = GoogleSheetsAppDataRepository(rebuildClient);
      final rebuildData = await rebuildRepository.load();
      await _measure('4 cold rebuild()', () async {
        final maintenance = DailyMaintenanceService(
          client: rebuildClient,
          data: rebuildData,
          httpClient: _frankfurterClient(),
        );
        try {
          await maintenance.rebuild(yesterday: fixture.end);
        } finally {
          maintenance.close();
        }
      });

      // 5. Attribution helpers for stage 1.
      await _measure('5 snapshot construction alone', () {
        _sink = _copy(fixture.data);
      });
      final transactionsCsv = client.tables[GoogleSheetsRanges.transactions]!
          .map((row) => row.join(','))
          .join('\n');
      await _measure('5 strict transaction parser alone', () {
        _sink = ModelParsers.parseTransactions(
          transactionsCsv,
          accounts: fixture.data.accountsById,
          currencies: fixture.data.currenciesById,
        );
      });
      expect(_sink, isNotNull);
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: !_enabled,
  );

  testWidgets('transactions page first mount at user scale', (tester) async {
    final fixture = await _userScaleFixture();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final watch = Stopwatch()..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: TransactionsPage(
          data: fixture.data,
          onTransactionAdded: (_) async {},
          onTransactionsAdded: (_) async {},
          onTemplateAdded: (_) async {},
          onTemplateUpdated: (_) async {},
        ),
      ),
    );
    watch.stop();
    debugPrint(
      'UI first mount+layout: ${watch.elapsedMicroseconds / 1000}ms '
      '(${fixture.data.transactions.length} transactions)',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }, skip: !_enabled);
}

Future<void> _measure(String label, FutureOr<void> Function() action) async {
  for (var warmup = 0; warmup < 2; warmup++) {
    await action();
  }
  final samples = <double>[];
  for (var sample = 0; sample < 5; sample++) {
    final watch = Stopwatch()..start();
    await action();
    watch.stop();
    samples.add(watch.elapsedMicroseconds / 1000);
  }
  samples.sort();
  debugPrint(
    '$label: median=${samples[2].toStringAsFixed(1)}ms '
    'range=${samples.first.toStringAsFixed(1)}..${samples.last.toStringAsFixed(1)}ms',
  );
}

AppDataSnapshot _copy(AppDataSnapshot data) => AppDataSnapshot(
  accounts: data.accounts,
  categories: data.categories,
  currencies: data.currencies,
  tags: data.tags,
  transactions: data.transactions,
  exchangeRates: data.exchangeRates,
  dailyAccountBalances: data.dailyAccountBalances,
  dailyNetWorth: data.dailyNetWorth,
  dailyManualValuations: data.dailyManualValuations,
  displayPreferences: data.displayPreferences,
  achievements: data.achievements,
  achievementStartDate: data.achievementStartDate,
  metadata: data.metadata,
  dailyProcessedThrough: data.dailyProcessedThrough,
);

void _setProcessedThrough(
  Map<String, List<List<String>>> tables,
  DateTime date,
) {
  final rows = tables[GoogleSheetsRanges.metadata]!;
  final index = rows.indexWhere(
    (row) => row.first == dailyProcessedThroughMetadataKey,
  );
  final value = _date(date);
  if (index == -1) {
    rows.add([dailyProcessedThroughMetadataKey, value]);
  } else {
    rows[index] = [dailyProcessedThroughMetadataKey, value];
  }
}

void _stripDate(Map<String, List<List<String>>> tables, DateTime date) {
  final value = _date(date);
  for (final schema in [
    RuntimeTableSchemas.dailyExchangeRates,
    RuntimeTableSchemas.dailyAccountBalances,
    RuntimeTableSchemas.dailyNetWorth,
  ]) {
    final rows = tables[schema.range]!;
    tables[schema.range] = [
      for (final row in rows)
        if (row.length < 2 || row[1] != value) row,
    ];
  }
}

http.Client _frankfurterClient() => MockClient((request) async {
  final bounds = request.url.path.split('/v1/').last.split('..');
  if (bounds.length == 1) {
    // Single-date responses map currency -> units per USD.
    return http.Response(
      jsonEncode({
        'base': 'USD',
        'rates': _weeklyRates(DateTime.parse(bounds.first)),
      }),
      200,
    );
  }
  // Range responses map date -> currency -> units per USD.
  final start = DateTime.parse(bounds.first);
  final end = DateTime.parse(bounds.last);
  return http.Response(
    jsonEncode({
      'base': 'USD',
      'rates': {
        for (
          var date = start;
          !date.isAfter(end);
          date = date.add(const Duration(days: 1))
        )
          _date(date): _weeklyRates(date),
      },
    }),
    200,
  );
});

// Rates drift weekly so stored change-point rows match a real sheet's density.
Map<String, String> _weeklyRates(DateTime date) {
  final week = date.difference(DateTime.utc(2023, 1, 1)).inDays ~/ 7;
  return {
    'EUR': (0.90 + week % 8 / 100).toStringAsFixed(4),
    'INR': (83.0 + week % 5 / 10).toStringAsFixed(4),
  };
}

Map<String, List<List<String>>> deepCopy(
  Map<String, List<List<String>>> tables,
) => {
  for (final entry in tables.entries)
    entry.key: [
      for (final row in entry.value) [...row],
    ],
};

Future<
  ({AppDataSnapshot data, _MemorySheets client, DateTime end, DateTime start})
>
_userScaleFixture() async {
  final end = DateTime.utc(2026, 11, 30);
  final start = end.subtract(Duration(days: _days - 1));
  final tables = {
    for (final schema in RuntimeTableSchemas.all)
      schema.range: <List<String>>[schema.headers],
  };
  tables[GoogleSheetsRanges.currencies]!.addAll([
    ['USD', r'$', '2'],
    ['EUR', '€', '2'],
    ['INR', '₹', '2'],
  ]);
  const currencies = ['USD', 'EUR', 'INR'];

  // 35 accounts: 20 cash + 4 liability + 6 vaults + 5 manual valuation.
  final accountRows = <List<String>>[];
  for (var index = 0; index < 20; index++) {
    accountRows.add([
      'cash-$index',
      'Cash $index',
      'cash',
      currencies[index % 3],
      '10000',
      _date(start),
      '',
      'FALSE',
      '',
    ]);
  }
  for (var index = 0; index < 4; index++) {
    accountRows.add([
      'liab-$index',
      'Liability $index',
      'liability',
      currencies[index % 3],
      '5000',
      _date(start),
      '',
      'FALSE',
      '',
    ]);
  }
  // Vault N lives under cash-(N ~/ 2) and matches its currency.
  for (var index = 0; index < 6; index++) {
    final parent = index ~/ 2;
    accountRows.add([
      'vault-$index',
      'Vault $index',
      'cash',
      currencies[parent],
      '0',
      _date(start),
      '',
      'FALSE',
      'cash-$parent',
    ]);
  }
  for (var index = 0; index < 5; index++) {
    accountRows.add([
      'val-$index',
      'Valuation $index',
      'asset',
      currencies[index % 3],
      '0',
      _date(start),
      '',
      'TRUE',
      '',
    ]);
  }
  tables[GoogleSheetsRanges.accounts]!.addAll(accountRows);
  for (final row in accountRows) {
    tables[GoogleSheetsRanges.displayPreferences]!.add([
      'account',
      row[0],
      '${1000 + tables[GoogleSheetsRanges.displayPreferences]!.length}',
      'TRUE',
      'TRUE',
    ]);
  }
  tables[GoogleSheetsRanges.categories]!.addAll([
    ['living', 'Living', 'expense,income,reimbursement,transfer'],
    ['fun', 'Fun', 'expense,income,reimbursement,transfer'],
    ['salary', 'Salary', 'income'],
  ]);
  tables[GoogleSheetsRanges.tags]!.add(['general', 'General']);
  tables[GoogleSheetsRanges.displayPreferences]!.addAll([
    ['category', 'living', '2000', 'TRUE', 'TRUE'],
    ['category', 'fun', '2001', 'TRUE', 'TRUE'],
    ['category', 'salary', '2002', 'TRUE', 'TRUE'],
    ['tag', 'general', '3000', 'TRUE', 'TRUE'],
  ]);
  tables[GoogleSheetsRanges.metadata]!.addAll([
    [achievementTrackingStartDateMetadataKey, _date(start)],
    [dailyProcessedThroughMetadataKey, _date(start)],
  ]);

  // 7000 transactions across the three years, mixing expenses, income,
  // same-currency cross-account transfers and same-family vault transfers.
  for (var index = 0; index < _transactionCount; index++) {
    final date = start.add(Duration(days: index * _days ~/ _transactionCount));
    final bucket = index % 25;
    final createdAt = date.add(Duration(seconds: index)).toIso8601String();
    final row = switch (bucket) {
      0 => [
        'synthetic-$index',
        _date(date),
        'Transfer $index',
        'living',
        'transfer',
        '${5000 + index % 900}',
        'cash-${index % 20}',
        '${5000 + index % 900}',
        'cash-${(index + 3) % 20}',
        'general',
        createdAt,
      ],
      12 => [
        'synthetic-$index',
        _date(date),
        'Vault funding $index',
        'living',
        'transfer',
        '${2000 + index % 500}',
        'cash-${(index % 6) ~/ 2}',
        '${2000 + index % 500}',
        'vault-${index % 6}',
        'general',
        createdAt,
      ],
      5 => [
        'synthetic-$index',
        _date(date),
        'Income $index',
        index % 50 == 5 ? 'salary' : 'living',
        'income',
        '',
        '',
        '${400000 + index % 15000}',
        'cash-${index % 20}',
        'general',
        createdAt,
      ],
      _ => [
        'synthetic-$index',
        _date(date),
        'Expense $index',
        index % 2 == 0 ? 'living' : 'fun',
        'expense',
        '${300 + (index % 40) * 700}',
        'cash-${index % 20}',
        '',
        '',
        'general',
        createdAt,
      ],
    };
    tables[GoogleSheetsRanges.transactions]!.add(row);
  }

  // Manual valuations roughly monthly for the valuation accounts.
  for (var day = 0; day < _days; day += 30) {
    final date = start.add(Duration(days: day));
    for (var index = 0; index < 5; index++) {
      tables[GoogleSheetsRanges.dailyManualValuations]!.add([
        '${_date(date)}-val-$index',
        _date(date),
        'val-$index',
        '${100000 + day * 10 + index * 100}',
      ]);
    }
  }

  final client = _MemorySheets(tables);
  final repository = GoogleSheetsAppDataRepository(client);
  final frankfurter = _frankfurterClient();
  try {
    final initial = await repository.load();
    final maintenance = DailyMaintenanceService(
      client: client,
      data: initial,
      httpClient: frankfurter,
    );
    try {
      await maintenance.rebuild(yesterday: end);
    } finally {
      maintenance.close();
    }
  } finally {
    frankfurter.close();
  }
  return (
    data: await GoogleSheetsAppDataRepository(client).load(),
    client: client,
    end: end,
    start: start,
  );
}

String _date(DateTime date) => date.toIso8601String().substring(0, 10);

class _MemorySheets extends SheetsTableClient {
  _MemorySheets(this.tables);

  final Map<String, List<List<String>>> tables;
  int writes = 0;

  /// Resolves ranges the way the Sheets API would: exact keys win, and a
  /// single-column 'Sheet!A:A' read returns that sheet's first column.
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
  ) async => {for (final range in ranges) range: _resolve(range)};

  @override
  Future<List<List<String>>> readRange(String range) async => _resolve(range);

  @override
  Future<void> appendRow(String range, List<String> values) async {
    writes++;
    tables[range]!.add(values);
  }

  @override
  Future<void> replaceRange(String range, List<List<String>> values) async {
    writes++;
    tables[range] = values;
  }
}
