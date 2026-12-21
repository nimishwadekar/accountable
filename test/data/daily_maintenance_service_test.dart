import 'dart:convert';
import 'dart:async';

import 'package:csv/csv.dart';
import 'package:decimal/decimal.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/data/data.dart';

String _dateString(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

DateTime _dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'vault reallocations leave USD net worth unchanged after rounding',
    () async {
      const inr = CurrencyDefinition(id: 'INR', symbol: '₹', decimalPlaces: 2);
      const usd = CurrencyDefinition(id: 'USD', symbol: r'$', decimalPlaces: 2);
      final day1 = DateTime.utc(2026, 1, 5);
      final day2 = DateTime.utc(2026, 1, 6);
      Account account(String id, {String? parentId}) => Account(
        id: id,
        name: id,
        accountType: 'cash',
        currencyId: 'INR',
        openingBalance: Money.zero(inr),
        openingDate: day1,
        closingDate: null,
        usesManualValuations: false,
        parentAccountId: parentId,
      );
      const half = Money(minorUnits: 1, currencyId: 'INR');
      final data = AppDataSnapshot(
        accounts: [
          account('savings'),
          account('travel', parentId: 'savings'),
        ],
        categories: const [],
        currencies: const [inr, usd],
        tags: const [],
        exchangeRates: const [],
        dailyAccountBalances: const [],
        dailyNetWorth: const [],
        dailyManualValuations: const [],
        dailyProcessedThrough: day1,
        transactions: [
          Transaction(
            id: 'deposit',
            createdAt: day1,
            date: day1,
            type: TransactionType.income,
            sourceAmount: null,
            sourceAccountId: null,
            destinationAmount: half + half,
            destinationAccountId: 'savings',
            categoryId: null,
            tagId: null,
            description: '',
          ),
          Transaction(
            id: 'move',
            createdAt: day2,
            date: day2,
            type: TransactionType.transfer,
            sourceAmount: half,
            sourceAccountId: 'savings',
            destinationAmount: half,
            destinationAccountId: 'travel',
            categoryId: null,
            tagId: null,
            description: '',
          ),
        ],
      );
      final client = _FakeSheetsClient({});
      await DailyMaintenanceService(
        client: client,
        data: data,
        httpClient: MockClient(
          (_) async => http.Response(
            '{"rates":{"2026-01-05":{"INR":2},"2026-01-06":{"INR":2}}}',
            200,
          ),
        ),
      ).rebuild(yesterday: day2);
      final worth = client.replacedRanges[GoogleSheetsRanges.dailyNetWorth]!
          .skip(1)
          .single;
      expect(worth[1], '2026-01-05');
      expect(worth[2], '0.01');
      final balances =
          client.replacedRanges[GoogleSheetsRanges.dailyAccountBalances]!;
      expect(
        balances.where((row) => row[1] == '2026-01-06').map((row) => row[3]),
        ['0.01', '0.01'],
      );
    },
  );

  test(
    'daily change rows preserve native account currency precision',
    () async {
      final data = await AssetAppDataRepository().load();
      final usd = data.currenciesById['USD']!;
      const expense = Money(minorUnits: 123, currencyId: 'USD');
      final day13Transaction = Transaction(
        id: 'tail-expense-001',
        createdAt: DateTime.utc(2026, 10, 13),
        date: DateTime.utc(2026, 10, 13),
        type: TransactionType.expense,
        sourceAmount: expense,
        sourceAccountId: 'chase_checking',
        destinationAmount: null,
        destinationAccountId: null,
        categoryId: 'food_drink',
        tagId: 'boston',
        description: 'Tail expense',
      );
      final changedData = _copySnapshot(
        data,
        transactions: [...data.transactions, day13Transaction],
      );
      final client = _FakeSheetsClient({
        'DailyExchangeRates!B:B': [
          ['rate_date'],
          ['2026-10-12'],
        ],
        'DailyAccountBalances!B:B': [
          ['balance_date'],
          ['2026-10-12'],
        ],
        'DailyNetWorth!B:B': [
          ['net_worth_date'],
          ['2026-10-12'],
        ],
      });
      final httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'rates': {'INR': 96.4},
          }),
          200,
        ),
      );

      await DailyMaintenanceService(
        client: client,
        data: changedData,
        httpClient: httpClient,
      ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

      final checkingBalance = client.appendedRows.firstWhere(
        (row) => row.isNotEmpty && row.first == '2026-10-13-chase_checking',
      );
      final expectedBalance = data.ledgerBalances['chase_checking']! - expense;
      expect(checkingBalance[3], expectedBalance.toMajorUnitsString(usd));
      expect(checkingBalance, hasLength(5));
      expect(
        client.appendedRows.any((row) => row.first == '2026-10-13-INR'),
        isTrue,
      );
      expect(
        client.appendedRows.any((row) => row.first == '2026-10-13-sbi_nro'),
        isFalse,
      );
      expect(
        client.appendedRows.any((row) => row.first == '2026-10-13-USD'),
        isFalse,
      );
    },
  );

  test(
    'rejects a zero provider FX quote instead of writing invalid history',
    () async {
      final source = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});
      final service = DailyMaintenanceService(
        client: client,
        data: _copySnapshot(source, exchangeRates: const []),
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'rates': {'INR': 0},
            }),
            200,
          ),
        ),
      );

      await expectLater(
        service.rebuild(yesterday: DateTime.utc(2026, 10, 12)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Frankfurter returned a zero rate for INR.'),
          ),
        ),
      );
      expect(client.replacedRanges, isEmpty);
    },
  );

  test(
    'rejects a currency the provider never quotes, naming it and the date',
    () async {
      final source = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});
      final service = DailyMaintenanceService(
        client: client,
        data: _copySnapshot(source, exchangeRates: const []),
        httpClient: MockClient(
          // The fixture holds INR accounts, but the provider's response omits
          // the currency entirely instead of quoting zero or failing.
          (_) async => http.Response(
            jsonEncode({
              'rates': {'EUR': 0.9},
            }),
            200,
          ),
        ),
      );

      await expectLater(
        service.rebuild(yesterday: DateTime.utc(2026, 10, 12)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('Frankfurter has no INR quote for'),
              matches(RegExp(r'for \d{4}-\d{2}-\d{2}\.')),
              contains('remove INR from the sheet'),
            ),
          ),
        ),
      );
      expect(client.replacedRanges, isEmpty);
    },
  );

  test(
    'rejects a malformed provider FX quote instead of crashing on parse',
    () async {
      final source = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});
      final service = DailyMaintenanceService(
        client: client,
        data: _copySnapshot(source, exchangeRates: const []),
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'rates': {'INR': null},
            }),
            200,
          ),
        ),
      );

      await expectLater(
        service.rebuild(yesterday: DateTime.utc(2026, 10, 12)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Frankfurter has no INR quote'),
          ),
        ),
      );
      expect(client.replacedRanges, isEmpty);
    },
  );

  test(
    'fails closed when historical FX remains unavailable through fallback',
    () async {
      final source = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});
      var requests = 0;
      final service = DailyMaintenanceService(
        client: client,
        data: _copySnapshot(source, exchangeRates: const []),
        httpClient: MockClient((_) async {
          requests++;
          return http.Response('', 404);
        }),
      );

      await expectLater(
        service.rebuild(yesterday: DateTime.utc(2026, 10, 12)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('No Frankfurter rate available for'),
          ),
        ),
      );
      expect(
        requests,
        32,
        reason: 'one range request plus the 31-day fallback',
      );
      expect(client.replacedRanges, isEmpty);
    },
  );

  test(
    'daily maintenance rate lookup carries the latest rate forward',
    () async {
      final data = await AssetAppDataRepository().load();
      final service = DailyMaintenanceService(
        client: _FakeSheetsClient({}),
        data: data,
      );
      final rate = service.rateFor(
        data.exchangeRates,
        'USD',
        DateTime.utc(2026, 10, 10, 1),
      );

      expect(rate.currencyId, 'USD');
      expect(rate.date, DateTime.utc(2026, 10, 10));
      final carriedRate = service.rateFor(
        data.exchangeRates,
        'INR',
        DateTime.utc(2026, 10, 14),
      );
      expect(carriedRate.date, DateTime.utc(2026, 10, 11));
      expect(carriedRate.currencyId, 'INR');
      expect(
        () => service.rateFor(
          data.exchangeRates,
          'INR',
          DateTime.utc(2026, 10, 9),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'catch-up errors when Metadata has no processed-through value',
    () async {
      final source = await AssetAppDataRepository().load();
      final withoutCheckpoint = _copySnapshot(
        source,
        clearProcessedThrough: true,
      );

      await expectLater(
        DailyMaintenanceService(
          client: _FakeSheetsClient({}),
          data: withoutCheckpoint,
        ).catchUp(yesterday: DateTime.utc(2026, 10, 13)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('daily_processed_through'),
          ),
        ),
      );
    },
  );

  test('history repair exception describes the saved transaction', () {
    const error = TransactionSavedHistoryRepairException('network failure');
    expect(
      error.toString(),
      'Transaction saved, but daily history repair could not be confirmed: '
      'network failure',
    );
  });

  test('maintenance closes its internally owned HTTP client', () {
    final data = AppDataSnapshot(
      accounts: const [],
      categories: const [],
      currencies: const [],
      tags: const [],
      transactions: const [],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: const [],
    );
    DailyMaintenanceService(client: _FakeSheetsClient({}), data: data).close();
  });

  test(
    'catch-up advances the checkpoint when there are no transactions',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = _copySnapshot(source, transactions: const []);
      final client = _FakeSheetsClient({});

      await DailyMaintenanceService(
        client: client,
        data: data,
      ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

      expect(client.appendedRows, isEmpty);
      expect(
        client.replacedRanges[GoogleSheetsRanges.metadata]!.any(
          (row) =>
              row[0] == dailyProcessedThroughMetadataKey &&
              row[1] == '2026-10-13',
        ),
        isTrue,
      );
    },
  );

  test(
    'catch-up advances the checkpoint before the first transaction date',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = _copySnapshot(
        source,
        dailyProcessedThrough: DateTime.utc(2026, 10, 8),
      );
      final client = _FakeSheetsClient({});

      await DailyMaintenanceService(
        client: client,
        data: data,
      ).catchUp(yesterday: DateTime.utc(2026, 10, 9));

      expect(client.appendedRows, isEmpty);
      expect(
        client.replacedRanges[GoogleSheetsRanges.metadata]!.any(
          (row) =>
              row[0] == dailyProcessedThroughMetadataKey &&
              row[1] == '2026-10-09',
        ),
        isTrue,
      );
    },
  );

  test(
    'catch-up advances the checkpoint with one batched metadata write',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = _copySnapshot(source, transactions: const []);
      final client = _FakeSheetsClient({});

      await DailyMaintenanceService(
        client: client,
        data: data,
      ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

      // The updated key set is always a superset of the loaded Metadata table
      // (catch-up requires the checkpoint key to exist), so the write is one
      // batched update — no read-first round trip, no full-table replace.
      expect(client.updateCalls, [GoogleSheetsRanges.metadata]);
      expect(
        client.updatedRanges[GoogleSheetsRanges.metadata]!
            .where((row) => row.first == dailyProcessedThroughMetadataKey)
            .single[1],
        '2026-10-13',
      );
    },
  );

  test(
    'net-worth rebuild is a no-op for an inverted default date window',
    () async {
      final data = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});

      await DailyMaintenanceService(
        client: client,
        data: data,
      ).rebuildNetWorth(startDate: DateTime.utc(9999, 1, 1));

      expect(client.replacedRanges, isEmpty);
    },
  );

  test(
    'reconciliation does not clear history when transactions are absent',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = _copySnapshot(source, transactions: const []);
      final client = _FakeSheetsClient({});

      expect(
        (await DailyMaintenanceService(
          client: client,
          data: data,
        ).reconcile()).changed,
        isFalse,
      );
      expect(client.replacedRanges, isEmpty);
    },
  );

  test(
    'manual rebuild clears derived tables when no transaction history exists',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = _copySnapshot(source, transactions: const []);
      final client = _FakeSheetsClient({});

      await DailyMaintenanceService(
        client: client,
        data: data,
      ).rebuild(yesterday: DateTime.utc(2026, 10, 12));

      expect(
        client.replacedRanges.keys,
        containsAll([
          GoogleSheetsRanges.dailyExchangeRates,
          GoogleSheetsRanges.dailyAccountBalances,
          GoogleSheetsRanges.dailyNetWorth,
          GoogleSheetsRanges.metadata,
        ]),
      );
    },
  );

  test(
    'reconciliation requires manual rebuild for missing daily history',
    () async {
      final source = await AssetAppDataRepository().load();
      final missingHistory = _copySnapshot(
        source,
        exchangeRates: const [],
        dailyAccountBalances: const [],
        dailyNetWorth: const [],
      );
      final client = _FakeSheetsClient({});

      await expectLater(
        DailyMaintenanceService(
          client: client,
          data: missingHistory,
        ).reconcile(yesterday: DateTime.utc(2026, 10, 12)),
        throwsA(
          isA<DailyHistoryRebuildRequiredException>().having(
            (error) => error.reason,
            'reason',
            contains('DailyNetWorth has no rows'),
          ),
        ),
      );
      expect(client.replacedRanges, isEmpty);
      expect(client.appendedRows, isEmpty);
    },
  );

  test(
    'does not replace history for an inverted net-worth date window',
    () async {
      final data = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});

      await DailyMaintenanceService(client: client, data: data).rebuildNetWorth(
        startDate: DateTime.utc(2026, 10, 14),
        yesterday: DateTime.utc(2026, 10, 13),
      );

      expect(client.replacedRanges, isEmpty);
    },
  );

  test('reuses successful provider dates within a rebuild only', () async {
    const usd = CurrencyDefinition(id: 'USD', symbol: r'$', decimalPlaces: 2);
    const eur = CurrencyDefinition(id: 'EUR', symbol: '€', decimalPlaces: 2);
    final account = Account(
      id: 'euro-cash',
      name: 'Euro cash',
      accountType: 'cash',
      currencyId: 'EUR',
      openingBalance: Money.fromMajorUnits(value: '100', currency: eur),
      openingDate: DateTime.utc(2026, 1, 1),
      closingDate: null,
      usesManualValuations: false,
    );
    final transaction = Transaction(
      id: 'first-euro-expense',
      createdAt: DateTime.utc(2026, 1, 2),
      date: DateTime.utc(2026, 1, 2),
      type: TransactionType.expense,
      sourceAmount: Money.fromMajorUnits(value: '1', currency: eur),
      sourceAccountId: account.id,
      destinationAmount: null,
      destinationAccountId: null,
      categoryId: null,
      tagId: null,
      description: 'Expense',
    );
    final data = AppDataSnapshot(
      accounts: [account],
      categories: const [],
      currencies: const [usd, eur],
      tags: const [],
      transactions: [transaction],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: const [],
      metadata: const {dailyProcessedThroughMetadataKey: '2026-01-01'},
      dailyProcessedThrough: DateTime.utc(2026, 1, 1),
    );
    final client = _FakeSheetsClient({});
    var requests = 0;
    final httpClient = MockClient((request) async {
      requests++;
      if (request.url.path.endsWith('2026-01-03') ||
          request.url.path.endsWith('2026-01-04')) {
        return http.Response('', 404);
      }
      return http.Response(
        jsonEncode({
          'rates': {'EUR': 0.9},
        }),
        200,
      );
    });
    final service = DailyMaintenanceService(
      client: client,
      data: data,
      httpClient: httpClient,
    );

    await service.rebuild(yesterday: DateTime.utc(2026, 1, 4));
    expect(
      requests,
      5,
      reason:
          'the failed range request falls back to per-date fetching that '
          'reuses the Friday response',
    );
    final rateRows =
        client.replacedRanges[GoogleSheetsRanges.dailyExchangeRates]!;
    expect(rateRows.skip(1).map((row) => row[4]), everyElement('2026-01-02'));

    await service.rebuild(yesterday: DateTime.utc(2026, 1, 4));
    expect(requests, 10, reason: 'a separate full rebuild fetches fresh rates');
  });

  test(
    'rebuild fetches the full history range in one provider request',
    () async {
      final source = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({});
      var requests = 0;
      final urls = <String>[];

      await DailyMaintenanceService(
        client: client,
        data: source,
        httpClient: MockClient((request) async {
          requests++;
          urls.add(request.url.toString());
          return http.Response(
            jsonEncode({
              'amount': 1,
              'base': 'USD',
              'start_date': '2026-10-09',
              'end_date': '2026-10-13',
              'rates': {
                '2026-10-09': {'INR': 90},
                '2026-10-12': {'INR': 90},
                '2026-10-13': {'INR': 96.4},
              },
            }),
            200,
          );
        }),
      ).rebuild(yesterday: DateTime.utc(2026, 10, 13));

      expect(requests, 1, reason: 'the whole span is fetched in one request');
      expect(
        urls.single,
        'https://api.frankfurter.dev/v1/2026-10-10..2026-10-13?base=USD',
      );
      final rateRows =
          client.replacedRanges[GoogleSheetsRanges.dailyExchangeRates]!;
      expect(rateRows.skip(1).map((row) => row[0]), [
        '2026-10-10-INR',
        '2026-10-10-USD',
        '2026-10-13-INR',
      ]);
      expect(rateRows.skip(1).map((row) => row[4]), [
        '2026-10-10',
        '2026-10-10',
        '2026-10-13',
      ]);
    },
  );

  test('historical rate requests have a finite configurable timeout', () async {
    final source = await AssetAppDataRepository().load();
    final withoutRates = _copySnapshot(source, exchangeRates: const []);
    final client = _FakeSheetsClient({});
    final pendingHttp = MockClient((_) => Completer<http.Response>().future);

    await expectLater(
      DailyMaintenanceService(
        client: client,
        data: withoutRates,
        httpClient: pendingHttp,
        httpRequestTimeout: const Duration(milliseconds: 1),
      ).rebuild(yesterday: DateTime.utc(2026, 10, 12)),
      throwsA(isA<TimeoutException>()),
    );
    expect(client.replacedRanges, isEmpty);
  });

  test('manual valuation changes replace an existing net-worth row', () async {
    final source = await AssetAppDataRepository().load();
    final targetDate = source.dailyNetWorth.first.date;
    final account = source.dailyManualValuations.first;
    final changed = DailyManualValuation(
      id: '${_dateString(targetDate)}-${account.accountId}',
      date: targetDate,
      accountId: account.accountId,
      value: Money(
        minorUnits: account.value.minorUnits + 100,
        currencyId: account.value.currencyId,
      ),
    );
    final data = AppDataSnapshot(
      accounts: source.accounts,
      categories: source.categories,
      currencies: source.currencies,
      tags: source.tags,
      transactions: source.transactions,
      exchangeRates: source.exchangeRates,
      dailyAccountBalances: source.dailyAccountBalances,
      dailyNetWorth: source.dailyNetWorth,
      dailyManualValuations: [...source.dailyManualValuations, changed],
      metadata: source.metadata,
      dailyProcessedThrough: source.dailyProcessedThrough,
    );
    final client = _FakeSheetsClient({});
    final usd = data.currenciesById['USD']!;
    final oldNetWorth = data
        .dailyNetWorthById['${_dateString(targetDate)}-net']
        ?.amount
        .toMajorUnitsString(usd);

    await DailyMaintenanceService(
      client: client,
      data: data,
    ).rebuildNetWorth(startDate: targetDate, yesterday: targetDate);

    final rows = client.replacedRanges[GoogleSheetsRanges.dailyNetWorth]!;
    final updated = rows.firstWhere(
      (row) => row.first == '${_dateString(targetDate)}-net',
    );
    expect(updated[2], isNot(oldNetWorth));
  });

  test(
    'partial catch-up does not count an existing tail balance twice',
    () async {
      final source = await AssetAppDataRepository().load();
      final day13 = DateTime.utc(2026, 10, 13);
      final checking = source.accountsById['chase_checking']!;
      final tailExpense = Transaction(
        id: 'partial-tail-expense',
        createdAt: day13,
        date: day13,
        type: TransactionType.expense,
        sourceAmount: const Money(minorUnits: 100, currencyId: 'USD'),
        sourceAccountId: checking.id,
        destinationAmount: null,
        destinationAccountId: null,
        categoryId: 'food_drink',
        tagId: 'boston',
        description: 'Partial tail expense',
      );
      final tailSource = _copySnapshot(
        source,
        transactions: [...source.transactions, tailExpense],
      );
      final rates = [
        ...source.exchangeRates.where((rate) => rate.date.isBefore(day13)),
        ExchangeRate(
          id: '2026-10-12-INR',
          date: DateTime.utc(2026, 10, 12),
          currencyId: 'INR',
          rateToUsd: Decimal.parse('0.01'),
          sourceRateDate: DateTime.utc(2026, 10, 12),
          retrievedAt: DateTime.utc(2026, 10, 14),
        ),
        ExchangeRate(
          id: '2026-10-13-USD',
          date: day13,
          currencyId: 'USD',
          rateToUsd: Decimal.one,
          sourceRateDate: day13,
          retrievedAt: DateTime.utc(2026, 10, 14),
        ),
        ExchangeRate(
          id: '2026-10-13-INR',
          date: day13,
          currencyId: 'INR',
          rateToUsd: Decimal.parse('0.01'),
          sourceRateDate: day13,
          retrievedAt: DateTime.utc(2026, 10, 14),
        ),
      ];
      final existingTailBalance = DailyAccountBalance(
        id: '2026-10-13-chase_checking',
        date: day13,
        accountId: 'chase_checking',
        balance: tailSource.ledgerBalances['chase_checking']!,
        retrievedAt: DateTime.utc(2026, 10, 14),
      );

      Future<String> rebuildExpectedAmount({
        required bool partialBalance,
      }) async {
        final data = _copySnapshot(
          tailSource,
          exchangeRates: rates,
          dailyAccountBalances: [
            ...tailSource.dailyAccountBalances,
            if (partialBalance) existingTailBalance,
          ],
        );
        final client = _FakeSheetsClient({
          'DailyExchangeRates!A:A': [
            ['rate_id'],
            for (final rate in rates) [rate.id],
          ],
          'DailyAccountBalances!A:A': [
            ['balance_id'],
            for (final balance in data.dailyAccountBalances) [balance.id],
          ],
          'DailyNetWorth!A:A': [
            ['net_worth_id'],
            for (final value in source.dailyNetWorth) [value.id],
          ],
        });
        await DailyMaintenanceService(
          client: client,
          data: data,
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'rates': {'INR': 100},
              }),
              200,
            ),
          ),
        ).catchUp(yesterday: day13);
        final row = client.appendedRows.singleWhere(
          (item) => item.first == '2026-10-13-net',
        );
        expect(
          client.appendedRows.any(
            (item) => item.first == existingTailBalance.id,
          ),
          !partialBalance,
        );
        return row[2];
      }

      final completeCalculation = await rebuildExpectedAmount(
        partialBalance: false,
      );
      final recoveredCalculation = await rebuildExpectedAmount(
        partialBalance: true,
      );
      expect(recoveredCalculation, completeCalculation);
    },
  );

  test(
    'reconciliation repairs edits and preserves history without transactions',
    () async {
      final source = await AssetAppDataRepository().load();
      final original = source.transactions.first;
      final edited = Transaction(
        id: original.id,
        createdAt: original.createdAt,
        date: original.date,
        type: original.type,
        sourceAmount: Money(
          minorUnits: original.sourceAmount!.minorUnits + 500,
          currencyId: original.sourceAmount!.currencyId,
        ),
        sourceAccountId: original.sourceAccountId,
        destinationAmount: original.destinationAmount,
        destinationAccountId: original.destinationAccountId,
        categoryId: original.categoryId,
        tagId: original.tagId,
        description: original.description,
      );
      final changedData = _copySnapshot(
        source,
        transactions: [edited, ...source.transactions.skip(1)],
      );
      final changedClient = _FakeSheetsClient({});
      var httpRequests = 0;
      final changed = await DailyMaintenanceService(
        client: changedClient,
        data: changedData,
        httpClient: MockClient((_) async {
          httpRequests++;
          return http.Response(
            jsonEncode({
              'rates': {'INR': 96.4},
            }),
            200,
          );
        }),
      ).reconcile(yesterday: DateTime.utc(2026, 10, 12));

      expect(changed.changed, isTrue);
      expect(
        httpRequests,
        0,
        reason: 'the missing INR date carries forward its latest stored rate',
      );
      expect(
        changedClient.replacedRanges.keys,
        containsAll([
          GoogleSheetsRanges.dailyAccountBalances,
          GoogleSheetsRanges.dailyNetWorth,
        ]),
      );

      final emptyLedger = _copySnapshot(source, transactions: const []);
      final clearedClient = _FakeSheetsClient({});
      await DailyMaintenanceService(
        client: clearedClient,
        data: emptyLedger,
      ).reconcile(yesterday: DateTime.utc(2026, 10, 12));

      expect(clearedClient.replacedRanges, isEmpty);
      expect(clearedClient.appendedRows, isEmpty);
    },
  );

  test('reconciliation repairs deletes: stale early rows drop and survivors update', () async {
    final source = await AssetAppDataRepository().load();
    // Derive the stored daily tables from the full ledger first, the way
    // maintenance would have left them.
    final rebuildClient = _FakeSheetsClient({});
    final ratesResponse = jsonEncode({
      'rates': {'INR': 96.4},
    });
    await DailyMaintenanceService(
      client: rebuildClient,
      data: source,
      httpClient: MockClient((_) async => http.Response(ratesResponse, 200)),
    ).rebuild(yesterday: DateTime.utc(2026, 10, 12));
    final storedRates = ModelParsers.parseExchangeRates(
      csv.encode(
        rebuildClient.replacedRanges[GoogleSheetsRanges.dailyExchangeRates]!,
      ),
    );
    final storedBalances = ModelParsers.parseDailyAccountBalances(
      csv.encode(
        rebuildClient.replacedRanges[GoogleSheetsRanges.dailyAccountBalances]!,
      ),
      accounts: source.accountsById,
      currencies: source.currenciesById,
    );
    final storedNetWorth = ModelParsers.parseDailyNetWorth(
      csv.encode(
        rebuildClient.replacedRanges[GoogleSheetsRanges.dailyNetWorth]!,
      ),
      source.currenciesById,
    );

    // Delete the only transaction dated 2026-10-10: the ledger now starts
    // a day later, and every later chase_checking balance is off by 40.
    final deleted = source.transactionsById['t001']!;
    final postDelete = _copySnapshot(
      source,
      transactions: source.transactions
          .where((transaction) => transaction.id != deleted.id)
          .toList(),
      exchangeRates: storedRates,
      dailyAccountBalances: storedBalances,
      dailyNetWorth: storedNetWorth,
    );
    final deleteClient = _FakeSheetsClient({});
    final repaired = await DailyMaintenanceService(
      client: deleteClient,
      data: postDelete,
      httpClient: MockClient((_) async => http.Response(ratesResponse, 200)),
    ).reconcile(yesterday: DateTime.utc(2026, 10, 12));

    // Stored rows before the new earliest transaction are dropped.
    expect(
      repaired.dailyAccountBalances.where(
        (balance) => balance.date.isBefore(DateTime.utc(2026, 10, 11)),
      ),
      isEmpty,
    );
    expect(
      repaired.dailyNetWorth.where(
        (value) => value.date.isBefore(DateTime.utc(2026, 10, 11)),
      ),
      isEmpty,
    );
    // Surviving rows reflect the deletion: chase_checking keeps the 40 it
    // no longer spends.
    Money storedOn(DateTime date, String accountId) => storedBalances
        .firstWhere(
          (balance) =>
              _dateOnly(balance.date) == date && balance.accountId == accountId,
        )
        .balance;
    Money repairedOn(DateTime date, String accountId) => repaired
        .dailyAccountBalances
        .firstWhere(
          (balance) =>
              _dateOnly(balance.date) == date && balance.accountId == accountId,
        )
        .balance;
    expect(
      repairedOn(DateTime.utc(2026, 10, 12), 'chase_checking').minorUnits,
      storedOn(DateTime.utc(2026, 10, 12), 'chase_checking').minorUnits +
          deleted.sourceAmount!.minorUnits,
    );
    expect(repaired.changed, isTrue);
    expect(
      deleteClient.replacedRanges.keys,
      containsAll([
        GoogleSheetsRanges.dailyAccountBalances,
        GoogleSheetsRanges.dailyNetWorth,
      ]),
    );
  });

  test(
    'reconciliation skips writes when stored derived values are current',
    () async {
      final source = await AssetAppDataRepository().load();
      final rebuildClient = _FakeSheetsClient({});
      await DailyMaintenanceService(
        client: rebuildClient,
        data: source,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'rates': {'INR': 96.4},
            }),
            200,
          ),
        ),
      ).rebuild(yesterday: DateTime.utc(2026, 10, 12));

      final currencies = source.currenciesById;
      final rates = ModelParsers.parseExchangeRates(
        csv.encode(
          rebuildClient.replacedRanges[GoogleSheetsRanges.dailyExchangeRates]!,
        ),
      );
      final balances = ModelParsers.parseDailyAccountBalances(
        csv.encode(
          rebuildClient.replacedRanges[GoogleSheetsRanges
              .dailyAccountBalances]!,
        ),
        accounts: source.accountsById,
        currencies: currencies,
      );
      final netWorth = ModelParsers.parseDailyNetWorth(
        csv.encode(
          rebuildClient.replacedRanges[GoogleSheetsRanges.dailyNetWorth]!,
        ),
        currencies,
      );
      final currentData = _copySnapshot(
        source,
        exchangeRates: rates,
        dailyAccountBalances: balances,
        dailyNetWorth: netWorth,
      );
      final reconcileClient = _FakeSheetsClient({});

      final changed = await DailyMaintenanceService(
        client: reconcileClient,
        data: currentData,
      ).reconcile(yesterday: DateTime.utc(2026, 10, 12));

      expect(changed.changed, isFalse);
      expect(reconcileClient.replacedRanges, isEmpty);
    },
  );

  test('idempotent catch-up skips rows whose IDs already exist', () async {
    final data = await AssetAppDataRepository().load();
    final client = _FakeSheetsClient({
      'DailyExchangeRates!A:A': [
        ['rate_id'],
        for (final date in [
          '2026-10-10',
          '2026-10-11',
          '2026-10-12',
          '2026-10-13',
        ]) ...[
          ['$date-USD'],
          ['$date-INR'],
        ],
      ],
      'DailyAccountBalances!A:A': [
        ['balance_id'],
        for (final date in ['2026-10-10', '2026-10-11']) ...[
          ['$date-chase_checking'],
          ['$date-sbi_nro'],
          ['$date-chase_freedom_rise'],
        ],
        for (final date in ['2026-10-12', '2026-10-13']) ...[
          ['$date-chase_checking'],
          ['$date-chase_freedom_rise'],
        ],
      ],
      'DailyNetWorth!A:A': [
        ['net_worth_id'],
        for (final date in [
          '2026-10-10',
          '2026-10-11',
          '2026-10-12',
          '2026-10-13',
        ])
          ['$date-net'],
      ],
      'DailyExchangeRates!B:B': [
        ['rate_date'],
        ['2026-10-13'],
      ],
      'DailyAccountBalances!B:B': [
        ['balance_date'],
        ['2026-10-13'],
      ],
      'DailyNetWorth!B:B': [
        ['net_worth_date'],
        ['2026-10-13'],
      ],
    });
    await DailyMaintenanceService(
      client: client,
      data: data,
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'rates': {'INR': 96.4},
          }),
          200,
        ),
      ),
    ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

    expect(client.appendedRows, isEmpty);
  });

  test(
    'treats omitted unchanged dates as sparse values, not a middle gap',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = _copySnapshot(
        source,
        dailyProcessedThrough: DateTime.utc(2026, 10, 11),
      );
      final client = _FakeSheetsClient({
        'DailyExchangeRates!A:A': [
          ['rate_id'],
          for (final rate in data.exchangeRates) [rate.id],
          ['2026-10-12-INR'],
        ],
        'DailyAccountBalances!A:A': [
          ['balance_id'],
          for (final balance in data.dailyAccountBalances) [balance.id],
        ],
        'DailyNetWorth!A:A': [
          ['net_worth_id'],
          for (final value in data.dailyNetWorth)
            if (value.date == DateTime.utc(2026, 10, 10) ||
                value.date == DateTime.utc(2026, 10, 11))
              [value.id],
        ],
      });

      await DailyMaintenanceService(
        client: client,
        data: data,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'rates': {'INR': 96.4},
            }),
            200,
          ),
        ),
      ).catchUp(yesterday: DateTime.utc(2026, 10, 12));

      expect(client.replacedRanges.keys, contains(GoogleSheetsRanges.metadata));
      expect(
        client.replacedRanges.keys,
        isNot(contains(GoogleSheetsRanges.dailyNetWorth)),
      );
      expect(
        client.appendedRows.any((row) => row.first == '2026-10-12-net'),
        isTrue,
      );
    },
  );

  test(
    'advances the checkpoint without writing unchanged tail values',
    () async {
      final data = await AssetAppDataRepository().load();
      final client = _FakeSheetsClient({
        'DailyExchangeRates!A:A': [
          ['rate_id'],
          for (final rate in data.exchangeRates) [rate.id],
        ],
        'DailyAccountBalances!A:A': [
          ['balance_id'],
          for (final balance in data.dailyAccountBalances) [balance.id],
        ],
        'DailyNetWorth!A:A': [
          ['net_worth_id'],
          for (final value in data.dailyNetWorth) [value.id],
        ],
      });

      await DailyMaintenanceService(
        client: client,
        data: data,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'rates': {'INR': 96.4},
            }),
            200,
          ),
        ),
      ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

      expect(client.replacedRanges.keys, contains(GoogleSheetsRanges.metadata));
      expect(
        client.replacedRanges.keys,
        isNot(contains(GoogleSheetsRanges.dailyAccountBalances)),
      );
      expect(client.appendedRows, isNotEmpty);
      expect(
        client.appendedRows.any(
          (row) => row.first == '2026-10-13-chase_checking',
        ),
        isFalse,
      );
    },
  );

  test('catch-up issues its table appends concurrently', () async {
    final data = _copySnapshotWithDay13Expense(
      await AssetAppDataRepository().load(),
    );
    final client = _GatedSheetsClient()
      ..gateAppend(GoogleSheetsRanges.dailyExchangeRates)
      ..gateAppend(GoogleSheetsRanges.dailyAccountBalances)
      ..gateAppend(GoogleSheetsRanges.dailyNetWorth);
    final pending = DailyMaintenanceService(
      client: client,
      data: data,
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'rates': {'INR': 96.4},
          }),
          200,
        ),
      ),
    ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

    // Let the provider prefetch, the ID scan, and the computations finish.
    // All three appends must then be recorded while their gates are still
    // closed: awaiting each append before issuing the next would leave only
    // the first call here.
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(
      client.appendCalls,
      containsAll([
        GoogleSheetsRanges.dailyExchangeRates,
        GoogleSheetsRanges.dailyAccountBalances,
        GoogleSheetsRanges.dailyNetWorth,
      ]),
      reason: 'All three table appends must be in flight at once.',
    );

    client.releaseAppends();
    await pending;
  });

  test(
    'catch-up fetches provider rates while scanning stored row IDs',
    () async {
      final data = _copySnapshotWithDay13Expense(
        await AssetAppDataRepository().load(),
      );
      final client = _GatedSheetsClient()..gateIdScan();
      final frankfurterRequests = <String>[];
      final pending = DailyMaintenanceService(
        client: client,
        data: data,
        httpClient: MockClient((request) {
          frankfurterRequests.add(request.url.toString());
          return Future.value(
            http.Response(
              jsonEncode({
                'rates': {'INR': 96.4},
              }),
              200,
            ),
          );
        }),
      ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      // The ID scan is still parked on its gate, so the provider request can
      // only have been issued concurrently with it. A sequential pass would
      // either still be waiting for the scan (no provider request) or would
      // not have started the scan at all (no scan call).
      expect(client.idScanCalls, 1);
      expect(client.idScanPending, isTrue);
      expect(frankfurterRequests, isNotEmpty);

      client.releaseIdScan();
      await pending;
    },
  );

  test('rebuild replaces all three derived tables', () async {
    final data = await AssetAppDataRepository().load();
    final client = _FakeSheetsClient({});
    final httpClient = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'rates': {'INR': 96.4},
        }),
        200,
      ),
    );

    final throughDay10 = _copySnapshot(
      data,
      dailyProcessedThrough: DateTime.utc(2026, 10, 10),
    );
    await DailyMaintenanceService(
      client: client,
      data: throughDay10,
      httpClient: httpClient,
    ).rebuild();

    expect(
      client.replacedRanges.keys,
      containsAll(<String>[
        GoogleSheetsRanges.dailyExchangeRates,
        GoogleSheetsRanges.dailyAccountBalances,
        GoogleSheetsRanges.dailyNetWorth,
      ]),
    );
  });

  test(
    'catch-up asks for an explicit rebuild when history lacks a baseline',
    () async {
      final source = await AssetAppDataRepository().load();
      final data = AppDataSnapshot(
        accounts: source.accounts,
        categories: source.categories,
        currencies: source.currencies,
        tags: source.tags,
        transactions: source.transactions,
        exchangeRates: source.exchangeRates
            .where((rate) => rate.date.isAfter(DateTime.utc(2026, 10, 10)))
            .toList(),
        dailyAccountBalances: source.dailyAccountBalances
            .where(
              (balance) => balance.date.isAfter(DateTime.utc(2026, 10, 10)),
            )
            .toList(),
        dailyNetWorth: source.dailyNetWorth
            .where((value) => value.date.isAfter(DateTime.utc(2026, 10, 10)))
            .toList(),
        dailyManualValuations: source.dailyManualValuations,
        metadata: source.metadata,
        dailyProcessedThrough: source.dailyProcessedThrough,
      );
      final client = _FakeSheetsClient({});
      await expectLater(
        DailyMaintenanceService(
          client: client,
          data: data,
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'rates': {'INR': 96.4},
              }),
              200,
            ),
          ),
        ).catchUp(yesterday: DateTime.utc(2026, 10, 13)),
        throwsA(
          isA<DailyHistoryRebuildRequiredException>().having(
            (error) => error.reason,
            'reason',
            contains('DailyNetWorth starts on 2026-10-11'),
          ),
        ),
      );
      expect(client.replacedRanges, isEmpty);
      expect(client.appendedRows, isEmpty);
    },
  );

  test(
    'catch-up still asks for a rebuild when the checkpoint is current',
    () async {
      // A steady-state launch must surface structural problems too: the
      // rebuild check runs before the "checkpoint is current" early return.
      final source = await AssetAppDataRepository().load();
      final data = AppDataSnapshot(
        accounts: source.accounts,
        categories: source.categories,
        currencies: source.currencies,
        tags: source.tags,
        transactions: source.transactions,
        exchangeRates: source.exchangeRates
            .where((rate) => rate.date.isAfter(DateTime.utc(2026, 10, 10)))
            .toList(),
        dailyAccountBalances: source.dailyAccountBalances
            .where(
              (balance) => balance.date.isAfter(DateTime.utc(2026, 10, 10)),
            )
            .toList(),
        dailyNetWorth: source.dailyNetWorth
            .where((value) => value.date.isAfter(DateTime.utc(2026, 10, 10)))
            .toList(),
        dailyManualValuations: source.dailyManualValuations,
        metadata: source.metadata,
        dailyProcessedThrough: source.dailyProcessedThrough,
      );
      final client = _FakeSheetsClient({});
      await expectLater(
        DailyMaintenanceService(
          client: client,
          data: data,
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'rates': {'INR': 96.4},
              }),
              200,
            ),
          ),
        ).catchUp(yesterday: DateTime.utc(2026, 10, 12)),
        throwsA(isA<DailyHistoryRebuildRequiredException>()),
      );
      expect(client.replacedRanges, isEmpty);
      expect(client.appendedRows, isEmpty);
    },
  );

  test('includes an account through its inclusive closing date', () async {
    final source = await AssetAppDataRepository().load();
    final data = _copySnapshot(
      source,
      dailyProcessedThrough: DateTime.utc(2026, 10, 10),
    );
    final client = _FakeSheetsClient({
      'DailyExchangeRates!B:B': [
        ['rate_date'],
        ['2026-10-10'],
      ],
      'DailyAccountBalances!B:B': [
        ['balance_date'],
        ['2026-10-10'],
      ],
      'DailyNetWorth!B:B': [
        ['net_worth_date'],
        ['2026-10-10'],
      ],
    });
    final httpClient = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'rates': {'INR': 96.4},
        }),
        200,
      ),
    );

    await DailyMaintenanceService(
      client: client,
      data: data,
      httpClient: httpClient,
    ).catchUp(yesterday: DateTime.utc(2026, 10, 11));

    expect(
      client.appendedRows.any((row) => row.first == '2026-10-11-INR'),
      isTrue,
    );
    expect(
      client.appendedRows.any((row) => row.first == '2026-10-11-sbi_nro'),
      isTrue,
    );
  });

  test(
    'catch-up resumes after a partial write without duplicate change rows',
    () async {
      final source = await AssetAppDataRepository().load();
      // The balances append fails mid-flight while the concurrent rates and
      // net-worth appends land — a deterministic partial tail, exactly what
      // a dropped request leaves behind in production.
      final client = _ResumableSheetsClient()
        ..failOnAppendRange = GoogleSheetsRanges.dailyAccountBalances;
      final httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'rates': {'INR': 96.4},
          }),
          200,
        ),
      );
      final day13 = DateTime.utc(2026, 10, 13);
      final checking = source.accountsById['chase_checking']!;
      final expense = Transaction(
        id: 'partial-recovery-expense',
        createdAt: day13,
        date: day13,
        type: TransactionType.expense,
        sourceAmount: Money(minorUnits: 100, currencyId: 'USD'),
        sourceAccountId: checking.id,
        destinationAmount: null,
        destinationAccountId: null,
        categoryId: 'food_drink',
        tagId: 'boston',
        description: 'Recovery test',
      );
      final data = _copySnapshot(
        source,
        transactions: [...source.transactions, expense],
      );
      final service = DailyMaintenanceService(
        client: client,
        data: data,
        httpClient: httpClient,
      );

      await expectLater(
        service.catchUp(yesterday: DateTime.utc(2026, 10, 13)),
        throwsStateError,
      );

      client.failOnAppendRange = null;
      final reloadedData = AppDataSnapshot(
        accounts: data.accounts,
        categories: data.categories,
        currencies: data.currencies,
        tags: data.tags,
        transactions: data.transactions,
        exchangeRates: [
          ...data.exchangeRates,
          ExchangeRate(
            id: '2026-10-13-USD',
            date: DateTime.utc(2026, 10, 13),
            currencyId: 'USD',
            rateToUsd: Decimal.one,
            sourceRateDate: DateTime.utc(2026, 10, 13),
            retrievedAt: DateTime.utc(2026, 10, 15),
          ),
          ExchangeRate(
            id: '2026-10-13-INR',
            date: DateTime.utc(2026, 10, 13),
            currencyId: 'INR',
            rateToUsd: Decimal.parse('0.01037344398'),
            sourceRateDate: DateTime.utc(2026, 10, 13),
            retrievedAt: DateTime.utc(2026, 10, 15),
          ),
        ],
        dailyAccountBalances: data.dailyAccountBalances,
        dailyNetWorth: data.dailyNetWorth,
        dailyManualValuations: data.dailyManualValuations,
        metadata: data.metadata,
        dailyProcessedThrough: data.dailyProcessedThrough,
      );
      await DailyMaintenanceService(
        client: client,
        data: reloadedData,
        httpClient: httpClient,
      ).catchUp(yesterday: DateTime.utc(2026, 10, 13));

      expect(
        client.appendedRows
            .where((row) => row.first == '2026-10-13-INR')
            .length,
        1,
      );
      expect(
        client.appendedRows
            .where((row) => row.first == '2026-10-13-chase_checking')
            .length,
        1,
      );
      expect(
        client.appendedRows
            .where((row) => row.first == '2026-10-13-net')
            .length,
        1,
      );
    },
  );
}

AppDataSnapshot _copySnapshot(
  AppDataSnapshot source, {
  List<Transaction>? transactions,
  List<ExchangeRate>? exchangeRates,
  List<DailyAccountBalance>? dailyAccountBalances,
  List<DailyNetWorth>? dailyNetWorth,
  DateTime? dailyProcessedThrough,
  bool clearProcessedThrough = false,
}) {
  final metadata = Map<String, String>.of(source.metadata);
  final processedThrough = clearProcessedThrough
      ? null
      : dailyProcessedThrough ?? source.dailyProcessedThrough;
  if (clearProcessedThrough) metadata.remove(dailyProcessedThroughMetadataKey);
  if (processedThrough != null) {
    metadata[dailyProcessedThroughMetadataKey] = _dateString(processedThrough);
  }
  return AppDataSnapshot(
    accounts: source.accounts,
    categories: source.categories,
    currencies: source.currencies,
    tags: source.tags,
    transactions: transactions ?? source.transactions,
    transactionsToMigrate: source.transactionsToMigrate,
    exchangeRates: exchangeRates ?? source.exchangeRates,
    dailyAccountBalances: dailyAccountBalances ?? source.dailyAccountBalances,
    dailyNetWorth: dailyNetWorth ?? source.dailyNetWorth,
    dailyManualValuations: source.dailyManualValuations,
    displayPreferences: source.displayPreferences,
    transactionTemplates: source.transactionTemplates,
    incomeAllocations: source.incomeAllocations,
    metadata: metadata,
    dailyProcessedThrough: processedThrough,
  );
}

/// A snapshot with one expense on 2026-10-13 and the checkpoint at
/// 2026-10-12, so a catch-up through 2026-10-13 has exactly one pending day
/// that produces rate, balance, and net-worth appends.
AppDataSnapshot _copySnapshotWithDay13Expense(AppDataSnapshot source) {
  final day13 = DateTime.utc(2026, 10, 13);
  final checking = source.accountsById['chase_checking']!;
  final expense = Transaction(
    id: 'day13-expense',
    createdAt: day13,
    date: day13,
    type: TransactionType.expense,
    sourceAmount: const Money(minorUnits: 100, currencyId: 'USD'),
    sourceAccountId: checking.id,
    destinationAmount: null,
    destinationAccountId: null,
    categoryId: 'food_drink',
    tagId: 'boston',
    description: 'Day 13 expense',
  );
  return _copySnapshot(
    source,
    transactions: [...source.transactions, expense],
    dailyProcessedThrough: DateTime.utc(2026, 10, 12),
  );
}

class _ResumableSheetsClient extends SheetsTableClient {
  final Map<String, List<List<String>>> tables = {
    'DailyExchangeRates!A:A': [
      ['rate_id'],
      for (final date in ['2026-10-10', '2026-10-11', '2026-10-12']) ...[
        ['$date-USD'],
        ['$date-INR'],
      ],
    ],
    'DailyExchangeRates!B:B': [
      ['rate_date'],
      ['2026-10-12'],
    ],
    'DailyAccountBalances!A:A': [
      ['balance_id'],
      for (final date in ['2026-10-10', '2026-10-11']) ...[
        ['$date-chase_checking'],
        ['$date-sbi_nro'],
        ['$date-chase_freedom_rise'],
      ],
      ['2026-10-12-chase_checking'],
      ['2026-10-12-chase_freedom_rise'],
    ],
    'DailyAccountBalances!B:B': [
      ['balance_date'],
      ['2026-10-12'],
    ],
    'DailyNetWorth!A:A': [
      ['net_worth_id'],
      ['2026-10-10-net'],
      ['2026-10-11-net'],
      ['2026-10-12-net'],
    ],
    'DailyNetWorth!B:B': [
      ['net_worth_date'],
      ['2026-10-12'],
    ],
  };

  final List<List<String>> appendedRows = [];
  final Map<String, List<List<String>>> replacedRanges = {};

  /// The table whose append fails, simulating a request that never landed.
  /// The whole table's append throws before any of its rows is recorded,
  /// matching the one-request-per-table granularity of the real client —
  /// and keeping the partial state deterministic under the concurrent
  /// appends, where per-row failure injection would interleave.
  String? failOnAppendRange;

  @override
  Future<void> appendRow(String range, List<String> values) async {
    appendedRows.add(values);
    final dateRange = switch (range) {
      'DailyExchangeRates!A:F' => 'DailyExchangeRates!B:B',
      'DailyAccountBalances!A:E' => 'DailyAccountBalances!B:B',
      'DailyNetWorth!A:D' => 'DailyNetWorth!B:B',
      _ => null,
    };
    if (dateRange != null) {
      tables[dateRange]!.add([values[1]]);
    }
    final idRange = switch (range) {
      'DailyExchangeRates!A:F' => 'DailyExchangeRates!A:A',
      'DailyAccountBalances!A:E' => 'DailyAccountBalances!A:A',
      'DailyNetWorth!A:D' => 'DailyNetWorth!A:A',
      _ => null,
    };
    if (idRange != null) tables[idRange]!.add([values.first]);
  }

  @override
  Future<void> appendRows(String range, List<List<String>> values) async {
    if (range == failOnAppendRange) {
      throw StateError('Injected partial-write failure.');
    }
    for (final value in values) {
      await appendRow(range, value);
    }
  }

  @override
  Future<Map<String, List<List<String>>>> batchReadRanges(
    List<String> ranges,
  ) async {
    return {for (final range in ranges) range: tables[range] ?? const []};
  }

  @override
  Future<List<List<String>>> readRange(String range) async =>
      tables[range] ?? [];

  @override
  Future<void> replaceRange(String range, List<List<String>> values) async {
    replacedRanges[range] = values;
  }

  @override
  Future<void> updateRanges(Map<String, List<List<String>>> ranges) async {
    for (final entry in ranges.entries) {
      replacedRanges[entry.key] = entry.value;
    }
  }
}

/// A Sheets client whose stored-ID scan and table appends can be parked
/// mid-flight, for asserting that independent catch-up requests run
/// concurrently instead of one-after-the-other.
class _GatedSheetsClient extends SheetsTableClient {
  Completer<void>? _idScanGate;
  final Map<String, Completer<void>> _appendGates = {};
  final List<String> appendCalls = [];
  int idScanCalls = 0;

  void gateIdScan() => _idScanGate = Completer<void>();
  bool get idScanPending => !(_idScanGate?.isCompleted ?? true);
  void releaseIdScan() => _idScanGate?.complete();

  void gateAppend(String range) => _appendGates[range] = Completer<void>();
  void releaseAppends() {
    for (final gate in _appendGates.values) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  @override
  Future<void> appendRow(String range, List<String> values) async {}

  @override
  Future<void> appendRows(String range, List<List<String>> values) {
    appendCalls.add(range);
    final gate = _appendGates[range] ?? (Completer<void>()..complete());
    return gate.future;
  }

  @override
  Future<Map<String, List<List<String>>>> batchReadRanges(List<String> ranges) {
    idScanCalls++;
    final empty = {for (final range in ranges) range: const <List<String>>[]};
    final gate = _idScanGate;
    if (gate == null) return Future.value(empty);
    return gate.future.then((_) => empty);
  }

  @override
  Future<List<List<String>>> readRange(String range) async => const [];

  @override
  Future<void> replaceRange(String range, List<List<String>> values) async {}

  @override
  Future<void> updateRanges(Map<String, List<List<String>>> ranges) async {}
}

class _FakeSheetsClient extends SheetsTableClient {
  _FakeSheetsClient(this.tables);

  final Map<String, List<List<String>>> tables;
  final List<List<String>> appendedRows = [];
  final Map<String, List<List<String>>> replacedRanges = {};

  /// Ranges written through batched updates, in call order — distinguished
  /// from [replacedRanges] so tests can assert a write skipped the
  /// read-first full-replace path.
  final List<String> updateCalls = [];
  final Map<String, List<List<String>>> updatedRanges = {};

  @override
  Future<void> appendRow(String range, List<String> values) async {
    appendedRows.add(values);
  }

  @override
  Future<Map<String, List<List<String>>>> batchReadRanges(
    List<String> ranges,
  ) async {
    return {for (final range in ranges) range: tables[range] ?? const []};
  }

  @override
  Future<List<List<String>>> readRange(String range) async =>
      tables[range] ?? [];

  @override
  Future<void> replaceRange(String range, List<List<String>> values) async {
    tables[range] = values;
    replacedRanges[range] = values;
  }

  @override
  Future<void> updateRanges(Map<String, List<List<String>>> ranges) async {
    for (final entry in ranges.entries) {
      updateCalls.add(entry.key);
      tables[entry.key] = entry.value;
      replacedRanges[entry.key] = entry.value;
      updatedRanges[entry.key] = entry.value;
    }
  }
}
