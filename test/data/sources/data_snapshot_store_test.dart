import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:accountable/data/data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  late final AppDataSnapshot fixture;

  setUpAll(() async {
    fixture = await AssetAppDataRepository().load();
  });

  test('round-trips the full dataset through encode and parse', () {
    final record = DataSnapshotRecord.fromData(fixture, dataSource: 'sheets');
    final reparsed = record.toDataSnapshot();
    final reencoded = DataSnapshotRecord.fromData(
      reparsed,
      dataSource: 'sheets',
    );

    // A canonical round-trip: encoding the reparsed snapshot reproduces the
    // exact cached tables.
    expect(reencoded.tables, record.tables);
    expect(reparsed.transactions, hasLength(fixture.transactions.length));
    expect(reparsed.exchangeRates, hasLength(fixture.exchangeRates.length));
    expect(
      reparsed.dailyAccountBalances,
      hasLength(fixture.dailyAccountBalances.length),
    );
    expect(reparsed.dailyNetWorth, hasLength(fixture.dailyNetWorth.length));
    expect(
      reparsed.dailyManualValuations,
      hasLength(fixture.dailyManualValuations.length),
    );
    expect(reparsed.accounts, hasLength(fixture.accounts.length));
    expect(
      reparsed.transactionTemplates,
      hasLength(fixture.transactionTemplates.length),
    );
    expect(
      reparsed.incomeAllocations,
      hasLength(fixture.incomeAllocations.length),
    );
    expect(reparsed.achievements, hasLength(fixture.achievements.length));
    expect(reparsed.metadata, fixture.metadata);
    expect(reparsed.dailyProcessedThrough, fixture.dailyProcessedThrough);
    expect(reparsed.achievementStartDate, fixture.achievementStartDate);
  });

  test('persists through browser storage under a versioned record', () async {
    final record = DataSnapshotRecord.fromData(fixture, dataSource: 'sheets');
    await SharedPreferencesDataSnapshotStore().write(record);

    final restored = await SharedPreferencesDataSnapshotStore().read();

    expect(restored?.tables, record.tables);
    expect(restored?.savedAt, record.savedAt);
    expect(restored?.dataSource, 'sheets');
  });

  test('reads nothing when no record is stored', () async {
    expect(await SharedPreferencesDataSnapshotStore().read(), isNull);
  });

  test('reads nothing for corrupt JSON', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesDataSnapshotStore.storageKey,
      '{not json',
    );

    expect(await SharedPreferencesDataSnapshotStore().read(), isNull);
  });

  test('reads nothing for a mismatched schema version', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesDataSnapshotStore.storageKey,
      '{"schema_version":99,"saved_at":"2026-01-01T00:00:00Z",'
      '"data_source":"sheets","tables":{}}',
    );

    expect(await SharedPreferencesDataSnapshotStore().read(), isNull);
  });

  test('reads nothing for a record missing tables', () async {
    final preferences = SharedPreferencesAsync();
    await preferences.setString(
      SharedPreferencesDataSnapshotStore.storageKey,
      jsonEncode({
        'schema_version': DataSnapshotRecord.currentSchemaVersion,
        'saved_at': '2026-01-01T00:00:00Z',
        'data_source': 'sheets',
        'tables': {
          'Accounts': 'account_id\na1',
          'Categories': 'category_id\nc1',
        },
      }),
    );

    expect(await SharedPreferencesDataSnapshotStore().read(), isNull);
  });

  test('clear removes the stored record', () async {
    final store = SharedPreferencesDataSnapshotStore();
    await store.write(
      DataSnapshotRecord.fromData(fixture, dataSource: 'sheets'),
    );

    await store.clear();

    expect(await store.read(), isNull);
  });

  test('a full-ledger startup repository validates account closures', () async {
    final outbox = MemoryTransactionOutboxStore();
    final reference = fixture.transactions.first;
    final expense = Transaction(
      id: 'closure-violating-expense',
      createdAt: reference.createdAt,
      date: DateTime.utc(2026, 10, 10),
      type: TransactionType.expense,
      // sbi_nro closes on 2026-10-11 with a zero end-of-day balance in the
      // fixture; this expense would leave it non-zero.
      sourceAmount: Money(minorUnits: 50000, currencyId: 'INR'),
      sourceAccountId: 'sbi_nro',
      destinationAmount: null,
      destinationAccountId: null,
      categoryId: 'groceries',
      tagId: 'boston',
      description: 'Spending from a closing account',
    );

    final fullLedger = StartupDataRepository(
      snapshot: fixture,
      outbox: outbox,
      hasFullLedger: true,
    );
    await expectLater(fullLedger.addTransactions([expense]), throwsStateError);
    expect(await outbox.read(), isEmpty);

    final formOnly = StartupDataRepository(
      snapshot: fixture,
      outbox: outbox,
      hasFullLedger: false,
    );
    await formOnly.addTransactions([expense]);
    expect(await outbox.read(), isNotEmpty);
  });
}
