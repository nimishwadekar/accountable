import 'package:accountable/app/pages/app_pages.dart';
import 'package:accountable/app/pages/transaction_form_selectors.dart';
import 'package:accountable/app/pages/transactions_page.dart';
import 'package:accountable/app/session_ui_preferences.dart';
import 'package:accountable/data/data.dart';
import 'package:accountable/data/repositories/account_closure_validator.dart';
import 'package:accountable/features/analysis/analysis_calculator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _usd = CurrencyDefinition(id: 'USD', symbol: r'$', decimalPlaces: 2);
const _inr = CurrencyDefinition(id: 'INR', symbol: '₹', decimalPlaces: 2);
const _header =
    'account_id,name,account_type,currency,opening_balance,opening_date,closing_date,uses_manual_valuations,parent_account_id';
const _parent = 'savings,Savings,cash,USD,1000,2026-01-01,,FALSE,';
const _vault = 'travel,Travel,cash,USD,0,2026-01-02,,FALSE,savings';
const _checking = 'checking,Checking,cash,USD,20,2026-01-01,,FALSE,';
const _currencyMap = {'USD': _usd, 'INR': _inr};

DateTime _day(int day) => DateTime.utc(2026, 1, day);
Money _money(int units) => Money(minorUnits: units, currencyId: 'USD');

Transaction _expense(String id, String account, int amount) => Transaction(
  id: id,
  createdAt: _day(3),
  date: _day(3),
  type: TransactionType.expense,
  sourceAccountId: account,
  sourceAmount: _money(amount),
  destinationAccountId: null,
  destinationAmount: null,
  categoryId: 'general',
  tagId: 'tag',
  description: id,
);

AppDataSnapshot _data({
  List<String> rows = const [_parent, _vault, _checking],
  List<Transaction> transactions = const [],
  List<DailyAccountBalance> balances = const [],
  List<DailyManualValuation> valuations = const [],
  List<DisplayPreference> preferences = const [],
}) => AppDataSnapshot(
  accounts: ModelParsers.parseAccounts(
    [_header, ...rows].join('\n'),
    _currencyMap,
  ),
  categories: [
    const Category(
      id: 'general',
      name: 'General',
      allowedTransactionTypes: {
        TransactionType.transfer,
        TransactionType.expense,
      },
    ),
  ],
  currencies: const [_usd, _inr],
  tags: const [Tag(id: 'tag', name: 'Tag')],
  transactions: transactions,
  exchangeRates: const [],
  dailyAccountBalances: balances,
  dailyNetWorth: const [],
  dailyManualValuations: valuations,
  dailyProcessedThrough: _day(5),
  displayPreferences: preferences,
);

Transaction _move(
  String id,
  int amount, {
  int? destinationAmount,
  int day = 2,
  String from = 'savings',
  String to = 'travel',
}) => Transaction(
  id: id,
  createdAt: _day(day),
  date: _day(day),
  type: TransactionType.transfer,
  sourceAmount: _money(amount),
  sourceAccountId: from,
  destinationAmount: _money(destinationAmount ?? amount),
  destinationAccountId: to,
  categoryId: 'general',
  tagId: 'tag',
  description: id,
);

DailyAccountBalance _balance(String id, int day, int amount) =>
    DailyAccountBalance(
      id: '$day-$id',
      date: _day(day),
      accountId: id,
      balance: _money(amount),
      retrievedAt: _day(day),
    );

void main() {
  test('rejects a missing column and invalid parent relationships', () {
    expect(
      () => ModelParsers.parseAccounts(
        _header.split(',').take(8).join(','),
        _currencyMap,
      ),
      throwsFormatException,
    );
    final invalid = {
      'travel,Travel,cash,USD,0,2026-01-02,,FALSE,missing': 'unknown parent',
      'travel,Travel,cash,USD,0,2026-01-02,,FALSE,travel': 'no nesting',
      'travel,Travel,cash,INR,0,2026-01-02,,FALSE,savings':
          'currency and account type',
      'travel,Travel,liability,USD,0,2026-01-02,,FALSE,savings':
          'currency and account type',
      'travel,Travel,asset,USD,0,2026-01-02,,TRUE,savings': 'ledger accounts',
      'travel,Travel,cash,USD,0,2025-01-02,,FALSE,savings': 'lifetime',
      'travel,Travel,cash,USD,1,2026-01-02,,FALSE,savings': 'opening_balance 0',
    };
    for (final scenario in invalid.entries) {
      final source = '$_header\n$_parent\n${scenario.key}';
      expect(
        ModelParsers.parseAccountsWithIssues(
          source,
          _currencyMap,
        ).issues.single.message,
        contains(scenario.value),
      );
      expect(
        () => ModelParsers.parseAccounts(source, _currencyMap),
        throwsFormatException,
      );
    }
    final closedParent = _parent.replaceFirst(
      '2026-01-01,,',
      '2026-01-01,2026-01-04,',
    );
    expect(() => _data(rows: [closedParent, _vault]), throwsFormatException);
    expect(
      () => _data(
        rows: [
          _parent,
          _vault,
          _checking.replaceFirst(RegExp(r',$'), ',travel'),
        ],
      ),
      throwsFormatException,
    );
  });

  test('keeps vaults as accounts and derives the family total from ledger balances', () {
    final data = _data(
      rows: [_vault, _parent, _checking],
      transactions: [
        _move('fund', 25000),
        _move('spend', 5000, from: 'travel', to: 'checking'),
      ],
    );
    expect(data.groupedAccounts(data.orderedAccounts).map((a) => a.id), [
      'savings',
      'travel',
      'checking',
    ]);
    expect(
      data.groupedAccounts([data.accountsById['travel']!]).single.id,
      'travel',
    );
    expect(data.accountFilterIds('savings'), {'savings', 'travel'});
    expect(data.accountFilterIds('travel'), {'travel'});
    expect(data.ledgerBalances['savings']!.minorUnits, 75000);
    expect(data.ledgerBalances['travel']!.minorUnits, 20000);
    expect(data.physicalLedgerBalance('savings').minorUnits, 95000);
    final restored = FormSnapshot.fromData(
      data,
      dataSource: 'sheets',
    ).toDataSnapshot();
    expect(restored.accountsById['travel']!.parentAccountId, 'savings');
    expect(restored.displayPreferenceFor('account', 'travel'), isNotNull);
  });

  test('rejects unequal same-family transfer legs in Sheet rows and app writes', () {
    final data = _data();
    final bad = _move('bad', 110, destinationAmount: 109);
    expect(
      validateTransactionsForWrite([bad], data).single,
      contains('equal amounts'),
    );
    expect(validateTransactionsForWrite([_move('valid', 110)], data), isEmpty);
    const csv =
        'transaction_id,date,description,category,transaction_type,source_amount,source_account_id,dest_amount,dest_account_id,tag,created_at\n'
        'bad,2026-01-02,Bad,general,transfer,1.10,savings,1.09,travel,tag,2026-01-02T00:00:00Z';
    expect(
      ModelParsers.parseTransactionsWithIssues(
        csv,
        accounts: data.accountsById,
        currencies: _currencyMap,
      ).issues.single.message,
      contains('equal amounts'),
    );
  });

  test(
    'closure checks each ledger balance after the entire inclusive closing day',
    () {
      final data = _data(
        rows: [
          _parent.replaceFirst('2026-01-01,,', '2026-01-01,2026-01-04,'),
          _vault.replaceFirst('2026-01-02,,', '2026-01-02,2026-01-04,'),
          _checking,
        ],
        transactions: [
          _move('fund', 25000),
          _move('drain', 100000, day: 4, to: 'checking'),
        ],
      );
      final issues = validateAccountClosures(data);
      expect(issues.map((issue) => issue.message), [
        contains('Savings (savings)'),
        contains('250 USD'),
      ]);
      final sweep = _move(
        'sweep',
        25000,
        day: 4,
        from: 'travel',
        to: 'savings',
      );
      expect(validateTransactionsForWrite([sweep], data), isEmpty);
      expect(
        validateAccountClosures(data.withAdditionalTransactions([sweep])),
        isEmpty,
      );
      expect(
        validateTransactionsForWrite([
          _move('backdated', 1),
        ], data.withAdditionalTransactions([sweep])),
        hasLength(2),
      );
    },
  );

  test(
    'closure uses the latest manual valuation, including a zero on closing day',
    () {
      DailyManualValuation value(int day, int minorUnits) =>
          DailyManualValuation(
            id: 'v$day',
            date: _day(day),
            accountId: 'manual',
            value: _money(minorUnits),
          );
      const rows = ['manual,Manual,asset,USD,0,2026-01-01,2026-01-04,TRUE,'];
      final data = _data(rows: rows, valuations: [value(1, 100)]);
      expect(validateAccountClosures(data).single.message, contains('1 USD'));
      expect(validateManualValuationsForWrite([value(4, 0)], data), isEmpty);
      expect(
        validateManualValuationsForWrite([value(3, 75)], _data(rows: rows)),
        hasLength(1),
      );
    },
  );

  test('historical total carries sparse vault balances only within the vault lifetime', () {
    final data = _data(
      rows: [
        _parent,
        _vault.replaceFirst('2026-01-02,,', '2026-01-02,2026-01-04,'),
      ],
      balances: [
        _balance('savings', 1, 100000),
        _balance('savings', 2, 75000),
        _balance('travel', 3, 25000),
        _balance('travel', 4, 0),
        _balance('savings', 4, 99000),
      ],
    );
    final result = AnalysisCalculator(data).accountBalanceSeries(
      accountId: 'savings',
      range: DateTimeRange(start: _day(1), end: _day(6)),
    );
    expect(result.missingDates, [_day(2), _day(6)]);
    expect(result.points.map((p) => (p.date, p.nativeAmount.minorUnits)), [
      (_day(1), 100000),
      (_day(3), 100000),
      (_day(4), 99000),
      (_day(5), 99000),
    ]);
  });

  testWidgets(
    'hides the whole vault breakdown without changing the total when no vault is visible',
    (tester) async {
      final data = _data(
        transactions: [_move('fund', 25000)],
        preferences: const [
          DisplayPreference(
            entityType: 'account',
            entityId: 'travel',
            displayOrder: 1004,
            showInApp: false,
            showInEntryForms: false,
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CashAccountsSection(data: data)),
        ),
      );
      expect(find.text('Savings'), findsOneWidget);
      expect(find.text('Checking'), findsOneWidget);
      expect(find.text('Travel'), findsNothing);
      expect(find.text('Unallocated'), findsNothing);
      expect(find.text(r'$ 750.00'), findsNothing);
      expect(find.byKey(const ValueKey('account-tree-guide')), findsNothing);
      expect(find.text(r'$ 1,000.00'), findsOneWidget);
    },
  );

  testWidgets(
    'draws thinner vault child rows under the parent with Unallocated last',
    (tester) async {
      final data = _data(transactions: [_move('fund', 25000)]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CashAccountsSection(data: data)),
        ),
      );
      expect(find.text('Savings'), findsOneWidget);
      expect(find.text(r'$ 1,000.00'), findsOneWidget);
      expect(find.text('Travel'), findsOneWidget);
      expect(find.text(r'$ 250.00'), findsOneWidget);
      expect(find.text('Unallocated'), findsOneWidget);
      expect(find.text(r'$ 750.00'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-tree-guide')),
        findsNWidgets(2),
      );

      final parent = tester.getRect(
        find.byKey(const ValueKey('account-group-parent-savings')),
      );
      final travel = tester.getRect(
        find.byKey(const ValueKey('account-group-child-travel')),
      );
      final unallocated = tester.getRect(
        find.byKey(const ValueKey('account-group-child-savings')),
      );
      expect(travel.top, greaterThanOrEqualTo(parent.bottom));
      expect(unallocated.top, greaterThanOrEqualTo(travel.bottom));
      expect(travel.height, lessThan(parent.height));
      expect(unallocated.height, lessThan(parent.height));
      expect(travel.left, greaterThan(parent.left));
    },
  );

  testWidgets('hides a zero Unallocated row and keeps the vault breakdown', (
    tester,
  ) async {
    // The vault holds the entire savings balance, so the parent's own
    // ledger bucket is zero.
    final data = _data(transactions: [_move('fund', 100000)]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CashAccountsSection(data: data)),
      ),
    );
    expect(find.text('Savings'), findsOneWidget);
    expect(find.text('Travel'), findsOneWidget);
    // The parent total and the vault row both show the full balance.
    expect(find.text(r'$ 1,000.00'), findsNWidgets(2));
    expect(find.text('Unallocated'), findsNothing);
    expect(find.text(r'$ 0.00'), findsNothing);
    expect(
      find.byKey(const ValueKey('account-tree-guide')),
      findsOneWidget,
      reason: 'The lone vault row takes the corner guide.',
    );
    expect(
      find.byKey(const ValueKey('account-group-child-savings')),
      findsNothing,
    );
  });

  testWidgets(
    'entry picker indents vaults and labels only the parent Unallocated',
    (tester) async {
      final data = _data();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TransactionAccountSelector(
              label: 'Source',
              value: null,
              accounts: data.entryFormAccounts,
              data: data,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('Select account'));
      await tester.pumpAndSettle();
      expect(find.text('Checking'), findsOneWidget);
      expect(find.text('Savings · Unallocated'), findsOneWidget);
      expect(find.byKey(const ValueKey('account-tree-guide')), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Travel')).dx,
        greaterThan(tester.getTopLeft(find.text('Savings · Unallocated')).dx),
      );
      expect(
        tester.getTopLeft(find.text('Travel')).dy,
        greaterThan(tester.getTopLeft(find.text('Savings · Unallocated')).dy),
        reason: 'The vault renders as a child row inside the parent card.',
      );
    },
  );

  testWidgets(
    'entry account picker shows balances while selecting and after selection',
    (tester) async {
      final data = _data(transactions: [_move('fund', 25000)]);
      String? selectedId = 'checking';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => TransactionAccountSelector(
                label: 'Source',
                value: selectedId,
                accounts: data.entryFormAccounts,
                data: data,
                onChanged: (value) => setState(() => selectedId = value),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Checking'), findsOneWidget);
      expect(find.text(r'$ 20.00'), findsOneWidget);

      await tester.tap(find.text('Checking'));
      await tester.pumpAndSettle();
      expect(find.text('Savings · Unallocated'), findsOneWidget);
      expect(find.text(r'$ 750.00'), findsOneWidget);
      expect(find.text(r'$ 250.00'), findsOneWidget);
      // Once on the picker tile and once in the summary chip behind the sheet.
      expect(find.text(r'$ 20.00'), findsNWidgets(2));

      await tester.tap(find.text('Travel'));
      await tester.pumpAndSettle();
      expect(find.text('Travel · Savings'), findsOneWidget);
      expect(find.text(r'$ 250.00'), findsOneWidget);
      expect(find.text('Select account'), findsNothing);
    },
  );

  testWidgets(
    'parent transaction filter includes direct vault entries and shows transfers once',
    (tester) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      SessionUiPreferences.instance.startSession();
      final data = _data(
        transactions: [
          _move('Fund travel', 25000),
          _expense('Book airfare', 'travel', 8500),
          _expense('Other purchase', 'checking', 100),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TransactionsPage(
              data: data,
              onTransactionAdded: (_) async {},
              onTransactionsAdded: (_) async {},
              onTemplateAdded: (_) async {},
              onTemplateUpdated: (_) async {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('All Accounts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Savings').last);
      await tester.pumpAndSettle();
      expect(find.text('Book airfare'), findsOneWidget);
      expect(find.text('Fund travel'), findsOneWidget);
      expect(find.text('Other purchase'), findsNothing);
      expect(find.textContaining('Unallocated'), findsNothing);
    },
  );
}
