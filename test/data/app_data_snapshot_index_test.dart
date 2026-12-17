import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/data/data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('builds transaction and daily indexes from one snapshot', () async {
    final data = await AssetAppDataRepository().load();

    final expectedTransactions = [...data.transactions]
      ..sort((a, b) {
        final dateComparison = b.date.compareTo(a.date);
        if (dateComparison != 0) return dateComparison;
        final createdAtComparison = b.createdAt.compareTo(a.createdAt);
        return createdAtComparison == 0
            ? b.id.compareTo(a.id)
            : createdAtComparison;
      });

    expect(data.transactionsByDisplayOrder, expectedTransactions);
    expect(data.earliestTransactionDate, DateTime.utc(2026, 10, 10));
    expect(
      data.transactionsByDate.values.expand((items) => items),
      containsAll(data.transactions),
    );
    expect(
      data.transactionsByMonth[DateTime.utc(2026, 10)]?.length,
      data.transactions.length,
    );
    expect(
      data.dailyNetWorthByDate[DateTime.utc(2026, 10, 10)]?.amount,
      isNotNull,
    );
    expect(data.dailyBalancesByAccountId['chase_checking'], isNotEmpty);
    expect(
      data.manualValuationsByAccountId.keys,
      containsAll(data.dailyManualValuations.map((value) => value.accountId)),
    );
    expect(
      data.exchangeRatesByCurrencyId.keys,
      containsAll(data.exchangeRates.map((value) => value.currencyId).toSet()),
    );
  });

  test(
    'withReplacedTransaction swaps one row and rebuilds the indexes',
    () async {
      final data = await AssetAppDataRepository().load();
      final original = data.transactionsById['t001']!;
      final updated = Transaction(
        id: original.id,
        createdAt: original.createdAt,
        date: DateTime.utc(2026, 10, 15),
        type: original.type,
        sourceAmount: original.sourceAmount,
        sourceAccountId: original.sourceAccountId,
        destinationAmount: original.destinationAmount,
        destinationAccountId: original.destinationAccountId,
        categoryId: original.categoryId,
        tagId: 'boston',
        description: 'Moved lunch',
      );

      final next = data.withReplacedTransaction(updated);

      expect(next.transactions, hasLength(data.transactions.length));
      expect(next.transactionsById[original.id]!.description, 'Moved lunch');
      expect(
        next.transactionsByDate[DateTime.utc(2026, 10, 15)]?.map(
          (transaction) => transaction.id,
        ),
        contains(original.id),
      );
      expect(
        next.transactionsByDate[DateTime.utc(2026, 10, 10)] ?? const [],
        everyElement(isNot(predicate<Transaction>((t) => t.id == original.id))),
      );
      // The original snapshot is untouched.
      expect(data.transactionsById[original.id]!.description, 'Lunch');
    },
  );

  test(
    'withoutTransactions drops rows and recomputes the earliest date',
    () async {
      final data = await AssetAppDataRepository().load();
      final earliest = data.transactions.reduce(
        (a, b) => a.date.isBefore(b.date) ? a : b,
      );

      final next = data.withoutTransactions({earliest.id, 'not-an-id'});

      expect(next.transactionsById.containsKey(earliest.id), isFalse);
      expect(next.transactions, hasLength(data.transactions.length - 1));
      expect(
        next.earliestTransactionDate,
        isNot(earliest.date),
        reason: 'The earliest date must follow the surviving rows.',
      );
      // The original snapshot is untouched.
      expect(data.transactionsById.containsKey(earliest.id), isTrue);
    },
  );

  test('caches immutable display collections and ledger balances', () async {
    final data = await AssetAppDataRepository().load();

    expect(identical(data.orderedAccounts, data.orderedAccounts), isTrue);
    expect(identical(data.visibleAccounts, data.visibleAccounts), isTrue);
    expect(identical(data.visibleCategories, data.visibleCategories), isTrue);
    expect(identical(data.visibleTags, data.visibleTags), isTrue);

    final expectedBalances = const AccountBalanceCalculator().calculate(
      accounts: data.accounts,
      transactions: data.transactions,
    );
    for (final entry in expectedBalances.entries) {
      expect(
        data.ledgerBalances[entry.key]?.minorUnits,
        entry.value.minorUnits,
      );
      expect(
        data.ledgerBalances[entry.key]?.currencyId,
        entry.value.currencyId,
      );
    }
  });

  test('indexes account balances immediately after each transaction', () {
    const usd = CurrencyDefinition(id: 'USD', symbol: r'$', decimalPlaces: 2);
    final checking = Account(
      id: 'checking',
      name: 'Checking',
      accountType: 'cash',
      currencyId: usd.id,
      openingBalance: Money.fromMajorUnits(value: '1000', currency: usd),
      openingDate: DateTime.utc(2026, 1, 1),
      closingDate: null,
      usesManualValuations: false,
    );
    Transaction expense(String id, DateTime date, String amount) => Transaction(
      id: id,
      createdAt: date,
      date: date,
      type: TransactionType.expense,
      sourceAmount: Money.fromMajorUnits(value: amount, currency: usd),
      sourceAccountId: checking.id,
      destinationAmount: null,
      destinationAccountId: null,
      categoryId: null,
      tagId: null,
      description: id,
    );
    final later = expense('later', DateTime.utc(2026, 1, 2), '20');
    final earlier = expense('earlier', DateTime.utc(2026, 1, 1), '10');
    final data = AppDataSnapshot(
      accounts: [checking],
      categories: const [],
      currencies: [usd],
      tags: const [],
      transactions: [later, earlier],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: const [],
    );

    expect(
      data.balanceAfterTransaction(checking.id, earlier.id)?.minorUnits,
      99000,
    );
    expect(
      data.balanceAfterTransaction(checking.id, later.id)?.minorUnits,
      97000,
    );
  });
}
