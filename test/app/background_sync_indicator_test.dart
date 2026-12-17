import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:accountable/app/app_shell.dart';
import 'package:accountable/app/session_ui_preferences.dart';
import 'package:accountable/app/theme/app_theme.dart';
import 'package:accountable/data/data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  late final AssetAppDataRepository repository;

  setUpAll(() async {
    repository = AssetAppDataRepository();
    await repository.load();
  });

  Future<void> pumpShell(
    WidgetTester tester, {
    AppDataRepository? dataRepository,
    bool backgroundSyncing = false,
  }) async {
    await SessionUiPreferences.instance.startSession();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppShell(
          dataRepository: dataRepository ?? repository,
          backgroundSyncing: backgroundSyncing,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('shows the progress bar and Syncing indicator while '
      'background syncing', (tester) async {
    await pumpShell(tester, backgroundSyncing: true);

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Syncing…'), findsOneWidget);
  });

  testWidgets('hides the syncing indicator when no sync is running', (
    tester,
  ) async {
    await pumpShell(tester);

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Syncing…'), findsNothing);
  });

  testWidgets('shows the same indicator during a swipe-down refresh', (
    tester,
  ) async {
    final reload = Completer<AppDataSnapshot>();
    final slowRepository = _SlowRepository(
      await repository.load(),
      reload.future,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AppShell(dataRepository: slowRepository),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Syncing…'), findsNothing);

    // Pull-to-refresh from the top of the transactions list, mirroring the
    // app_shell_refresh_test gesture.
    await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Syncing…'), findsOneWidget);

    reload.complete(await slowRepository.load());
    await tester.pumpAndSettle();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Syncing…'), findsNothing);
  });
}

class _SlowRepository implements AppDataRepository {
  _SlowRepository(this.snapshot, this.reloadFuture);

  final AppDataSnapshot snapshot;
  final Future<AppDataSnapshot> reloadFuture;

  @override
  Future<AppDataSnapshot> load() async => snapshot;

  @override
  Future<AppDataSnapshot> reload() => reloadFuture;

  @override
  Future<AppDataSnapshot> addTransaction(Transaction transaction) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> addTransactions(List<Transaction> transactions) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> updateTransaction(Transaction transaction) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> deleteTransactions(List<String> transactionIds) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> addManualValuation(DailyManualValuation valuation) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> addManualValuations(
    List<DailyManualValuation> valuations,
  ) => throw UnimplementedError();

  @override
  Future<AppDataSnapshot> saveDisplayPreferences(
    List<DisplayPreference> preferences,
  ) => throw UnimplementedError();

  @override
  Future<AppDataSnapshot> addIncomeAllocation(IncomeAllocation allocation) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> addTransactionTemplate(
    TransactionTemplate template,
  ) => throw UnimplementedError();

  @override
  Future<AppDataSnapshot> updateTransactionTemplate(
    TransactionTemplate template,
  ) => throw UnimplementedError();

  @override
  Future<AppDataSnapshot> deleteTransactionTemplate(String templateId) =>
      throw UnimplementedError();

  @override
  Future<AppDataSnapshot> updateAchievementEarned(
    String achievementId, {
    required bool earned,
  }) => throw UnimplementedError();
}
