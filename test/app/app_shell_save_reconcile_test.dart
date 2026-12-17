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
    'saving, editing, and deleting transactions route through the repository and daily maintenance',
    (tester) async {
      // All scenarios run inside a single testWidgets on purpose. Every
      // cycle opens desktop-width barrier dialogs (the entry flow, the edit
      // form, delete confirmations), and this codebase has established —
      // see transaction_entry_dismiss_test.dart — that leaving a focused
      // dialog route mounted across a testWidgets boundary wedges
      // flutter_test's teardown: the binding disposes the FocusManager in
      // postTest but the tree only unmounts in the next test's first pump,
      // and no per-test timeout ever fires. One testWidgets, one lifecycle;
      // every cycle explicitly unmounts the app before the next one.
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final source = await AssetAppDataRepository().load();

      Widget shellApp(
        _RecordingRepository repository, {
        required List<bool> repairs,
        Future<AppDataSnapshot> Function()? onRebuildDailyTables,
      }) => MaterialApp(
        theme: AppTheme.light(),
        home: AppShell(
          dataRepository: repository,
          onReconcileDailyTables:
              ({forceReload = false, repairHistory = false}) async {
                repairs.add(repairHistory);
                return repository.snapshot;
              },
          onRebuildDailyTables: onRebuildDailyTables,
        ),
      );

      for (final (checkpoint, expectedRepair) in cases) {
        // Add: a plain save.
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

        // Edit: the details sheet opens the prefilled form, and saving runs
        // the edit through the repository and the reconcile decision.
        final editRepository = _RecordingRepository(
          _withCheckpoint(source, checkpoint),
        );
        final editRepairs = <bool>[];
        await tester.pumpWidget(shellApp(editRepository, repairs: editRepairs));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('reimbur'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('reimbur'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.widgetWithText(FilledButton, 'Edit'));
        await tester.tap(find.widgetWithText(FilledButton, 'Edit'));
        await tester.pumpAndSettle();

        final descriptionField = find.widgetWithText(TextFormField, 'reimbur');
        expect(descriptionField, findsOneWidget);
        await tester.enterText(descriptionField, 'reimbur, edited');
        await tester.ensureVisible(
          find.widgetWithText(FilledButton, 'Save Changes'),
        );
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
        await tester.pumpAndSettle();

        expect(
          editRepository.updatedTransactions,
          hasLength(1),
          reason: 'The edit must reach the repository.',
        );
        expect(
          editRepository.updatedTransactions.single.description,
          'reimbur, edited',
        );
        expect(
          editRepository.updatedTransactions.single.id,
          'e2f4409d',
          reason: 'Edits must keep the transaction ID.',
        );
        expect(editRepairs, [expectedRepair]);
        expect(find.text('Transaction updated.'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        // Delete: the sheet's Delete action asks for confirmation first.
        final deleteRepository = _RecordingRepository(
          _withCheckpoint(source, checkpoint),
        );
        final deleteRepairs = <bool>[];
        await tester.pumpWidget(
          shellApp(deleteRepository, repairs: deleteRepairs),
        );
        await tester.pumpAndSettle();

        // 'Lunch' is the oldest row, so the lazy list has not built it yet;
        // scroll it into existence before tapping.
        await tester.scrollUntilVisible(find.text('Lunch'), 200);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lunch'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.widgetWithText(OutlinedButton, 'Delete'),
        );
        await tester.tap(find.widgetWithText(OutlinedButton, 'Delete'));
        await tester.pumpAndSettle();
        // The confirmation dialog's Delete is a distinct button from the
        // sheet action that opened it.
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();

        expect(deleteRepository.deletedTransactionIds, ['t001']);
        expect(deleteRepairs, [expectedRepair]);
        expect(find.text('Transaction deleted.'), findsOneWidget);
        expect(find.text('Lunch'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }

      // Deleting the last remaining transaction routes to the rebuild pass:
      // reconcile cannot repair an empty ledger.
      final sole = Transaction(
        id: 'sole-expense',
        createdAt: DateTime.utc(2026, 10, 10, 9),
        date: DateTime.utc(2026, 10, 10),
        type: TransactionType.expense,
        sourceAmount: Money.fromMajorUnits(
          value: '5',
          currency: source.currenciesById['USD']!,
        ),
        sourceAccountId: 'chase_checking',
        destinationAmount: null,
        destinationAccountId: null,
        categoryId: 'groceries',
        tagId: 'boston',
        description: 'Sole expense',
      );
      final soleRepository = _RecordingRepository(
        _withCheckpoint(
          source,
          DateTime.utc(2026, 10, 12),
          transactions: [sole],
        ),
      );
      final soleRepairs = <bool>[];
      var rebuilds = 0;
      await tester.pumpWidget(
        shellApp(
          soleRepository,
          repairs: soleRepairs,
          onRebuildDailyTables: () async {
            rebuilds++;
            return soleRepository.snapshot;
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Sole expense'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sole expense'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Delete'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(soleRepository.deletedTransactionIds, ['sole-expense']);
      expect(rebuilds, 1);
      expect(soleRepairs, isEmpty);
      expect(find.text('Transaction deleted.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

AppDataSnapshot _withCheckpoint(
  AppDataSnapshot source,
  DateTime? checkpoint, {
  List<Transaction>? transactions,
}) => AppDataSnapshot(
  accounts: source.accounts,
  categories: source.categories,
  currencies: source.currencies,
  tags: source.tags,
  transactions: transactions ?? source.transactions,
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
  final List<Transaction> updatedTransactions = [];
  final List<String> deletedTransactionIds = [];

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
  Future<AppDataSnapshot> updateTransaction(Transaction transaction) {
    updatedTransactions.add(transaction);
    snapshot = snapshot.withReplacedTransaction(transaction);
    return Future.value(snapshot);
  }

  @override
  Future<AppDataSnapshot> deleteTransactions(List<String> transactionIds) {
    deletedTransactionIds.addAll(transactionIds);
    snapshot = snapshot.withoutTransactions(transactionIds.toSet());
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
