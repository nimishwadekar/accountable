// Verifies the pull-to-refresh failure path: when the reconcile pass reports
// that daily history needs a rebuild, the app keeps its data and offers the
// rebuild dialog — the same repair startup offers — instead of replacing the
// app with an error page.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/app_shell.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'refresh offers the rebuild dialog when history needs a rebuild',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final source = await AssetAppDataRepository().load();
      final repository = _RefreshRepository(source);
      var rebuildCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AppShell(
            dataRepository: repository,
            onReconcileDailyTables:
                ({forceReload = false, repairHistory = false}) async {
                  throw const DailyHistoryRebuildRequiredException(
                    'DailyNetWorth has no rows.',
                  );
                },
            onRebuildDailyTables: () async {
              rebuildCalls++;
              // Mirrors the gate's rebuild: the repaired tables are adopted
              // into the repository, so a later load sees them.
              return repository.rebuild(
                source.withAdditionalTransactions([
                  Transaction(
                    id: 'post-rebuild-marker',
                    createdAt: DateTime.utc(2026, 10, 20),
                    date: DateTime.utc(2026, 10, 20),
                    type: TransactionType.expense,
                    sourceAmount: const Money(
                      minorUnits: 100,
                      currencyId: 'USD',
                    ),
                    sourceAccountId: source.accountsById.keys.first,
                    destinationAmount: null,
                    destinationAccountId: null,
                    categoryId: null,
                    tagId: null,
                    description: 'Post rebuild marker expense',
                  ),
                ]),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pull-to-refresh from the top of the transactions list. The refresh
      // spinner animates for as long as the dialog keeps the refresh future
      // pending, so this test pumps fixed durations instead of settling
      // until the rebuild has finished.
      await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // The app keeps its content; the rebuild dialog appears on top of it.
      expect(find.text('Add transaction'), findsOneWidget);
      expect(find.text('Daily history needs a rebuild'), findsOneWidget);
      expect(find.textContaining('DailyNetWorth has no rows'), findsOneWidget);

      await tester.tap(find.text('Rebuild daily tables'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(rebuildCalls, 1);
      expect(find.text('Daily history needs a rebuild'), findsNothing);
      // The rebuilt snapshot is what the app lands on, and it never degraded
      // into the error page.
      expect(find.text('Post rebuild marker expense'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Add transaction'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

/// A repository whose "spreadsheet" can be repaired by a rebuild, mirroring
/// how the gate's rebuild closure adopts its result into the cache.
class _RefreshRepository implements AppDataRepository {
  _RefreshRepository(this.snapshot);

  AppDataSnapshot snapshot;

  AppDataSnapshot rebuild(AppDataSnapshot next) => snapshot = next;

  @override
  Future<AppDataSnapshot> load() async => snapshot;

  @override
  Future<AppDataSnapshot> reload() async => snapshot;

  @override
  Future<AppDataSnapshot> addTransaction(Transaction transaction) =>
      addTransactions([transaction]);

  @override
  Future<AppDataSnapshot> addTransactions(List<Transaction> transactions) =>
      Future.value(
        snapshot = snapshot.withAdditionalTransactions(transactions),
      );

  @override
  Future<AppDataSnapshot> updateTransaction(Transaction transaction) =>
      Future.value(snapshot);

  @override
  Future<AppDataSnapshot> deleteTransactions(List<String> transactionIds) =>
      Future.value(snapshot);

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
