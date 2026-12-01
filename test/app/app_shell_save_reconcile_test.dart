import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/app_shell.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The entry form defaults the transaction date to today, so the checkpoint
  // decides whether the save counts as backdated: a checkpoint in the past
  // leaves the save future-dated (cheap catch-up), while one in the future
  // makes the same save backdated (full history repair).
  final cases = [
    (DateTime.utc(2001, 1, 1), false),
    (DateTime.utc(2099, 1, 1), true),
  ];

  testWidgets(
    'saving picks cheap maintenance for future-dated writes and repair for backdated ones',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final source = await AssetAppDataRepository().load();

      for (final (checkpoint, expectedRepair) in cases) {
        final data = _withCheckpoint(source, checkpoint);
        final repository = _RecordingRepository(data);
        final repairs = <bool>[];
        final reloadsBeforeSave = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: AppShell(
              dataRepository: repository,
              onReconcileDailyTables:
                  ({forceReload = false, repairHistory = false}) async {
                    repairs.add(repairHistory);
                    return repository.snapshot;
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();
        reloadsBeforeSave.add(repository.reloadCount);

        // AppShell opens on the transactions section.
        await tester.tap(find.text('Add transaction'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'New Transaction'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Expense'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Description'),
          'Wiring test expense',
        );
        await tester.tap(find.text('Select account'));
        await tester.pumpAndSettle();
        // Scope the pick to the sheet's ListTile: the same account name also
        // appears in the transaction list behind the modal barrier.
        await tester.tap(find.widgetWithText(ListTile, 'Chase Checking'));
        await tester.pumpAndSettle();
        expect(
          find.text('Select account'),
          findsNothing,
          reason: 'The account pick must register in the form field.',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount'),
          '12.34',
        );
        await tester.tap(find.text('Select category'));
        await tester.pumpAndSettle();
        // Exact match: the transaction list behind the sheet shows
        // 'Food & Drinks · Boston', a different string.
        await tester.tap(find.text('Food & Drinks'));
        await tester.pumpAndSettle();
        expect(
          find.text('Select category'),
          findsNothing,
          reason: 'The category pick must register in the form field.',
        );
        // The tag dropdown is required and holds the fixture's single tag.
        await tester.tap(find.byType(DropdownButtonFormField<String?>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Boston').last);
        await tester.pumpAndSettle();
        // The submit button sits at the bottom of the dialog's scroll view;
        // a tap on an offscreen widget is silently ignored.
        await tester.ensureVisible(
          find.widgetWithText(FilledButton, 'Add Transaction'),
        );
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Add Transaction'));
        await tester.pumpAndSettle();

        expect(
          repository.addedTransactions,
          hasLength(1),
          reason: 'The form must deliver the transaction to the repository.',
        );
        expect(repairs, [expectedRepair]);
        expect(
          repository.reloadCount,
          reloadsBeforeSave.first,
          reason: 'Saving must not re-read the whole spreadsheet.',
        );
        expect(
          repository.addedTransactions.single.sourceAmount!.minorUnits,
          1234,
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );
}

AppDataSnapshot _withCheckpoint(AppDataSnapshot source, DateTime checkpoint) =>
    AppDataSnapshot(
      accounts: source.accounts,
      categories: source.categories,
      currencies: source.currencies,
      tags: source.tags,
      transactions: source.transactions,
      exchangeRates: source.exchangeRates,
      dailyAccountBalances: source.dailyAccountBalances,
      dailyNetWorth: source.dailyNetWorth,
      dailyManualValuations: source.dailyManualValuations,
      displayPreferences: source.displayPreferences,
      achievements: source.achievements,
      achievementStartDate: source.achievementStartDate,
      metadata: source.metadata,
      dailyProcessedThrough: checkpoint,
    );

class _RecordingRepository implements AppDataRepository {
  _RecordingRepository(this.snapshot);

  AppDataSnapshot snapshot;
  int reloadCount = 0;
  final List<Transaction> addedTransactions = [];

  @override
  Future<AppDataSnapshot> load() async => snapshot;

  @override
  Future<AppDataSnapshot> reload() async {
    reloadCount++;
    return snapshot;
  }

  @override
  Future<AppDataSnapshot> addTransaction(Transaction transaction) =>
      addTransactions([transaction]);

  @override
  Future<AppDataSnapshot> addTransactions(List<Transaction> transactions) {
    addedTransactions.addAll(transactions);
    snapshot = snapshot.withAdditionalTransactions(transactions);
    return Future.value(snapshot);
  }

  @override
  Future<AppDataSnapshot> addManualValuation(DailyManualValuation valuation) =>
      addManualValuations([valuation]);

  @override
  Future<AppDataSnapshot> addManualValuations(
    List<DailyManualValuation> valuations,
  ) => Future.value(snapshot);

  @override
  Future<AppDataSnapshot> saveDisplayPreferences(
    List<DisplayPreference> preferences,
  ) => Future.value(snapshot);

  @override
  Future<AppDataSnapshot> addIncomeAllocation(IncomeAllocation allocation) =>
      Future.value(snapshot);

  @override
  Future<AppDataSnapshot> addTransactionTemplate(
    TransactionTemplate template,
  ) => Future.value(snapshot);

  @override
  Future<AppDataSnapshot> updateTransactionTemplate(
    TransactionTemplate template,
  ) => Future.value(snapshot);

  @override
  Future<AppDataSnapshot> deleteTransactionTemplate(String templateId) =>
      Future.value(snapshot);

  @override
  Future<AppDataSnapshot> updateAchievementEarned(
    String achievementId, {
    required bool earned,
  }) => Future.value(snapshot);
}
