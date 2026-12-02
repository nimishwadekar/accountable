import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/pages/assets_liabilities_page.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

void main() {
  testWidgets('shows valuation accounts and add form in order', (tester) async {
    final usd = const CurrencyDefinition(
      id: 'USD',
      symbol: r'$',
      decimalPlaces: 2,
    );
    final account = Account(
      id: 'brokerage',
      name: 'Brokerage',
      accountType: 'asset',
      currencyId: 'USD',
      openingBalance: Money.zero(usd),
      openingDate: DateTime.utc(2026, 1, 1),
      closingDate: null,
      usesManualValuations: true,
    );
    final secondAccount = Account(
      id: 'property',
      name: 'Property',
      accountType: 'asset',
      currencyId: 'USD',
      openingBalance: Money.zero(usd),
      openingDate: DateTime.utc(2026, 1, 1),
      closingDate: null,
      usesManualValuations: true,
    );
    final data = AppDataSnapshot(
      accounts: [account, secondAccount],
      categories: const [],
      currencies: [usd],
      tags: const [],
      transactions: const [],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: const [],
    );
    List<DailyManualValuation>? savedValuations;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: AccountsPage(
            data: data,
            onValuationsAdded: (valuations) async {
              savedValuations = valuations;
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Brokerage'), findsOneWidget);
    expect(find.text('Cash Accounts'), findsOneWidget);
    expect(find.text('Assets & Liabilities'), findsOneWidget);
    await tester.tap(find.text('Add valuation'));
    await tester.pumpAndSettle();

    expect(find.text('Add Daily Valuations'), findsOneWidget);
    expect(find.text('Brokerage'), findsWidgets);
    expect(find.text('Property'), findsWidgets);
    expect(find.text('Save entered valuations'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, '1234.56');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();

    expect(savedValuations, hasLength(1));
    expect(savedValuations!.single.accountId, 'brokerage');
    expect(savedValuations!.single.value.minorUnits, 123456);
  });

  testWidgets('valuation action wraps below its heading on a narrow page', (
    tester,
  ) async {
    const size = Size(320, 740);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = await AssetAppDataRepository().load();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: size),
          child: Scaffold(
            body: AccountsPage(data: data, onValuationsAdded: (_) async {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Assets & Liabilities'), findsOneWidget);
    expect(find.text('Add valuation'), findsOneWidget);
    expect(
      tester.getRect(find.text('Add valuation')).top,
      greaterThanOrEqualTo(
        tester.getRect(find.text('Assets & Liabilities')).bottom,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the valuation form explains a fully valued default date', (
    tester,
  ) async {
    const size = Size(900, 900);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final usd = const CurrencyDefinition(
      id: 'USD',
      symbol: r'$',
      decimalPlaces: 2,
    );
    Account valuationAccount(String id) => Account(
      id: id,
      name: id == 'brokerage' ? 'Brokerage' : 'Property',
      accountType: 'asset',
      currencyId: 'USD',
      openingBalance: Money.zero(usd),
      // Opened long before any run date, so the yesterday default always
      // falls inside the account's lifetime.
      openingDate: DateTime.utc(2000, 1, 1),
      closingDate: null,
      usesManualValuations: true,
    );
    final defaultDate = defaultManualValuationDate();
    final data = AppDataSnapshot(
      accounts: [valuationAccount('brokerage'), valuationAccount('property')],
      categories: const [],
      currencies: [usd],
      tags: const [],
      transactions: const [],
      exchangeRates: const [],
      dailyAccountBalances: const [],
      dailyNetWorth: const [],
      dailyManualValuations: [
        for (final id in ['brokerage', 'property'])
          DailyManualValuation(
            id: manualValuationId(defaultDate, id),
            date: defaultDate,
            accountId: id,
            value: Money.zero(usd),
          ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: size),
          child: Scaffold(
            body: AccountsPage(data: data, onValuationsAdded: (_) async {}),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Add valuation'));
    await tester.pumpAndSettle();

    expect(find.text('Add Daily Valuations'), findsOneWidget);
    expect(
      find.textContaining('Every open valuation account already has a value'),
      findsOneWidget,
    );
    expect(find.text('Save entered valuations'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
