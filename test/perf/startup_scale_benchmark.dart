import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:accountable/app/pages/transactions_page.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

/// A quick scale benchmark: startup data load and first-frame render of the
/// transactions page (the app's landing page) with 100 vs 7000 transactions.
///
/// Run with:
///   flutter test test/perf/startup_scale_benchmark.dart --reporter expanded
///
/// Widget-test timings use the Ahem font and the test canvas, so absolute
/// numbers understate real-world row costs; the comparison between counts is
/// what matters. Data-layer numbers run the real CSV parse pipeline.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  const transactionCounts = [100, 7000];

  Map<String, String> fixtureTables() => {
    DataAssetPaths.accounts: File('test_sheets/Accounts.csv').readAsStringSync(),
    DataAssetPaths.categories: File('test_sheets/Categories.csv').readAsStringSync(),
    DataAssetPaths.currencies: File('test_sheets/Currencies.csv').readAsStringSync(),
    DataAssetPaths.dailyAccountBalances: File('test_sheets/DailyAccountBalances.csv').readAsStringSync(),
    DataAssetPaths.dailyExchangeRates: File('test_sheets/DailyExchangeRates.csv').readAsStringSync(),
    DataAssetPaths.dailyNetWorth: File('test_sheets/DailyNetWorth.csv').readAsStringSync(),
    DataAssetPaths.dailyManualValuations: File('test_sheets/DailyManualValuations.csv').readAsStringSync(),
    DataAssetPaths.displayPreferences: File('test_sheets/DisplayPreferences.csv').readAsStringSync(),
    DataAssetPaths.tags: File('test_sheets/Tags.csv').readAsStringSync(),
    DataAssetPaths.transactions: '',
    DataAssetPaths.transactionTemplates: File('test_sheets/TransactionTemplates.csv').readAsStringSync(),
    DataAssetPaths.incomeAllocations: File('test_sheets/IncomeAllocations.csv').readAsStringSync(),
    DataAssetPaths.achievements: File('test_sheets/Achievements.csv').readAsStringSync(),
    DataAssetPaths.metadata: File('test_sheets/Metadata.csv').readAsStringSync(),
  };

  String generatedTransactionsCsv(int count) {
    // Keep the fixture's own transactions — they zero out sbi_nro before
    // its closing date, which the closing-balance validation requires —
    // and append generated rows on top to reach the requested count.
    final fixture = File('test_sheets/Transactions.csv').readAsStringSync();
    final originalRows = csv.decode(fixture);
    final generatedCount = count - (originalRows.length - 1);
    const dates = ['2026-10-10', '2026-10-11', '2026-10-12'];
    const categories = ['groceries', 'transport', 'food_drink', 'bills'];
    return csv.encode([
      ...originalRows,
      for (var index = 0; index < generatedCount; index++)
        [
          'b${index.toString().padLeft(6, '0')}',
          dates[index % dates.length],
          'Benchmark expense $index',
          categories[index % categories.length],
          'expense',
          (5 + index % 90).toString(),
          'chase_checking',
          '',
          '',
          '',
          '2026-10-12 12:00:00',
        ],
    ]);
  }

  AssetAppDataRepository repositoryFor(int count) => AssetAppDataRepository(
    reader: _MapAssetReader({
      ...fixtureTables(),
      DataAssetPaths.transactions: generatedTransactionsCsv(count),
    }),
  );

  test('data load and lazy sort scale with transaction count', () async {
    for (final count in transactionCounts) {
      final csvText = generatedTransactionsCsv(count);
      final loadMs = <int>[];
      final sortMs = <int>[];
      final csvBytes = utf8LengthOf(csvText);
      for (var run = 0; run < 3; run++) {
        final repository = repositoryFor(count);
        final loadWatch = Stopwatch()..start();
        final snapshot = await repository.load();
        loadWatch.stop();
        loadMs.add(loadWatch.elapsedMilliseconds);

        // transactionsByDisplayOrder is a late-final sorted copy; time its
        // first (and only) materialization.
        final sortWatch = Stopwatch()..start();
        snapshot.transactionsByDisplayOrder.length;
        sortWatch.stop();
        sortMs.add(sortWatch.elapsedMilliseconds);
      }
      _report(
        '$count transactions: CSV bytes=$csvBytes, '
        'load=${_summary(loadMs)} ms, '
        'display-order sort=${_summary(sortMs)} ms',
      );
    }
  });

  testWidgets('transactions page first frame and scroll scale with count', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final count in transactionCounts) {
      final snapshot = await repositoryFor(count).load();
      // Materialize the sorted list outside the timed section so the frame
      // measurement covers rendering, not the one-time sort.
      snapshot.transactionsByDisplayOrder.length;

      final firstFrameMs = <int>[];
      final secondFrameMs = <int>[];
      final scrollMs = <int>[];
      for (var run = 0; run < 3; run++) {
        final firstWatch = Stopwatch()..start();
        await tester.pumpWidget(_appWith(snapshot));
        firstWatch.stop();
        firstFrameMs.add(firstWatch.elapsedMilliseconds);

        final secondWatch = Stopwatch()..start();
        await tester.pump();
        secondWatch.stop();
        secondFrameMs.add(secondWatch.elapsedMilliseconds);
        await tester.pumpAndSettle();

        final scrollWatch = Stopwatch()..start();
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -600),
        );
        await tester.pump();
        scrollWatch.stop();
        scrollMs.add(scrollWatch.elapsedMilliseconds);
        await tester.pumpAndSettle();
      }
      _report(
        '$count transactions: first frame=${_summary(firstFrameMs)} ms, '
        'second frame=${_summary(secondFrameMs)} ms, '
        'scroll frame=${_summary(scrollMs)} ms',
      );
    }
  });
}

Widget _appWith(AppDataSnapshot snapshot) => MaterialApp(
  theme: AppTheme.light(),
  home: TransactionsPage(
    data: snapshot,
    onTransactionAdded: (_) async {},
    onTransactionsAdded: (_) async {},
    onTemplateAdded: (_) async {},
    onTemplateUpdated: (_) async {},
  ),
);

int utf8LengthOf(String text) => text.codeUnits.length;

String _summary(List<int> values) {
  final sorted = [...values]..sort();
  final median = sorted[sorted.length ~/ 2];
  return '$median (runs: ${sorted.join('/')})';
}

void _report(String message) {
  // ignore: avoid_print
  print('[benchmark] $message');
}

class _MapAssetReader implements AssetReader {
  _MapAssetReader(this.tables);

  final Map<String, String> tables;

  @override
  Future<String> readString(String assetPath) async => tables[assetPath]!;
}
