import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/pages/assets_liabilities_page.dart';
import 'package:accountable/data/data.dart';

void main() {
  final account = Account(
    id: 'loan',
    name: 'Loan',
    accountType: 'liability',
    currencyId: 'USD',
    openingBalance: Money.zero(
      const CurrencyDefinition(id: 'USD', symbol: r'$', decimalPlaces: 2),
    ),
    openingDate: DateTime.utc(2026, 1, 10),
    closingDate: DateTime.utc(2026, 1, 20),
    usesManualValuations: true,
  );

  test('default daily valuation date is yesterday', () {
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    expect(
      defaultManualValuationDate(),
      DateTime.utc(yesterday.year, yesterday.month, yesterday.day),
    );
  });

  test('manual valuation IDs use date and account ID', () {
    expect(
      manualValuationId(DateTime.utc(2026, 1, 15), 'brokerage'),
      '2026-01-15-brokerage',
    );
  });

  test('daily form excludes accounts already valued on the selected date', () {
    final usd = const CurrencyDefinition(
      id: 'USD',
      symbol: r'$',
      decimalPlaces: 2,
    );
    final second = Account(
      id: 'brokerage',
      name: 'Brokerage',
      accountType: 'asset',
      currencyId: 'USD',
      openingBalance: Money.zero(usd),
      openingDate: DateTime.utc(2026, 1, 1),
      closingDate: null,
      usesManualValuations: true,
    );
    final data = AppDataSnapshot(
      accounts: [account, second],
      categories: const [],
      currencies: [usd],
      tags: const [],
      transactions: const [],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: [
        DailyManualValuation(
          id: 'v',
          date: DateTime.utc(2026, 1, 15),
          accountId: account.id,
          value: Money.zero(usd),
        ),
      ],
    );

    expect(eligibleManualValuationAccounts(data, DateTime.utc(2026, 1, 15)), [
      second,
    ]);
  });

  test('allows opening and closing dates inclusively', () {
    expect(
      isManualValuationDateAllowed(
        date: DateTime.utc(2026, 1, 10),
        account: account,
        existing: const [],
      ),
      isTrue,
    );
    expect(
      isManualValuationDateAllowed(
        date: DateTime.utc(2026, 1, 20),
        account: account,
        existing: const [],
      ),
      isTrue,
    );
  });

  test('rejects dates outside account lifetime and duplicates', () {
    final existing = [
      DailyManualValuation(
        id: 'v1',
        date: DateTime.utc(2026, 1, 15),
        accountId: account.id,
        value: Money.fromMajorUnits(
          value: '100',
          currency: const CurrencyDefinition(
            id: 'USD',
            symbol: r'$',
            decimalPlaces: 2,
          ),
        ),
      ),
    ];

    expect(
      isManualValuationDateAllowed(
        date: DateTime.utc(2026, 1, 9),
        account: account,
        existing: existing,
      ),
      isFalse,
    );
    expect(
      isManualValuationDateAllowed(
        date: DateTime.utc(2026, 1, 21),
        account: account,
        existing: existing,
      ),
      isFalse,
    );
    expect(
      isManualValuationDateAllowed(
        date: DateTime.utc(2026, 1, 15),
        account: account,
        existing: existing,
      ),
      isFalse,
    );
  });

  test('the empty state explains why no account is eligible', () {
    final usd = const CurrencyDefinition(
      id: 'USD',
      symbol: r'$',
      decimalPlaces: 2,
    );
    Account valuationAccount({required String id, DateTime? closingDate}) =>
        Account(
          id: id,
          name: id,
          accountType: 'asset',
          currencyId: 'USD',
          openingBalance: Money.zero(usd),
          openingDate: DateTime.utc(2026, 1, 1),
          closingDate: closingDate,
          usesManualValuations: true,
        );
    AppDataSnapshot snapshotFor(
      List<Account> accounts, [
      List<DailyManualValuation> valuations = const [],
    ]) => AppDataSnapshot(
      accounts: accounts,
      categories: const [],
      currencies: [usd],
      tags: const [],
      transactions: const [],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: valuations,
    );

    // No valuation accounts at all: the only visible account is a ledger
    // account.
    expect(
      manualValuationEmptyStateMessage(
        snapshotFor([
          Account(
            id: 'checking',
            name: 'Checking',
            accountType: 'cash',
            currencyId: 'USD',
            openingBalance: Money.zero(usd),
            openingDate: DateTime.utc(2026, 1, 1),
            closingDate: null,
            usesManualValuations: false,
          ),
        ]),
        DateTime.utc(2026, 1, 15),
      ),
      'No accounts use manual valuations.',
    );
    // Valuation accounts exist, but none was open on the date.
    expect(
      manualValuationEmptyStateMessage(
        snapshotFor([valuationAccount(id: 'a'), valuationAccount(id: 'b')]),
        DateTime.utc(2025, 6, 1),
      ),
      'No valuation account was open on 2025-06-01.',
    );
    // Accounts were open, but every one already has a value on the date.
    expect(
      manualValuationEmptyStateMessage(
        snapshotFor(
          [valuationAccount(id: 'a'), valuationAccount(id: 'b')],
          [
            DailyManualValuation(
              id: 'v1',
              date: DateTime.utc(2026, 1, 15),
              accountId: 'a',
              value: Money.zero(usd),
            ),
            DailyManualValuation(
              id: 'v2',
              date: DateTime.utc(2026, 1, 15),
              accountId: 'b',
              value: Money.zero(usd),
            ),
          ],
        ),
        DateTime.utc(2026, 1, 15),
      ),
      'Every open valuation account already has a value on 2026-01-15.',
    );
  });
}
