import 'package:flutter_test/flutter_test.dart';

import 'package:accountable/app/app_shell.dart';
import 'package:accountable/data/data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('edit history repair considers both the old and the new date', () async {
    final source = await AssetAppDataRepository().load();
    final original = source.transactionsById['e2f4409d']!;
    Transaction movedTo(int day) => Transaction(
      id: original.id,
      createdAt: original.createdAt,
      date: DateTime.utc(2026, 10, day),
      type: original.type,
      sourceAmount: original.sourceAmount,
      sourceAccountId: original.sourceAccountId,
      destinationAmount: original.destinationAmount,
      destinationAccountId: original.destinationAccountId,
      categoryId: original.categoryId,
      tagId: original.tagId,
      description: original.description,
    );

    // Without a checkpoint nothing is known about derived history: repair.
    final unprocessed = _withCheckpoint(source, null);
    expect(needsHistoryRepairForEdit(unprocessed, original, original), isTrue);

    final data = _withCheckpoint(source, DateTime.utc(2026, 10, 11));
    // Both dates after the checkpoint: the cheap catch-up covers them.
    expect(needsHistoryRepairForEdit(data, movedTo(12), movedTo(13)), isFalse);
    // The old date is inside the processed range even when the new date is
    // not: rows at the old date are stale.
    expect(needsHistoryRepairForEdit(data, movedTo(10), movedTo(12)), isTrue);
    // The new date is inside the processed range even when the old date is
    // not: rows at the new date must reflect the new values.
    expect(needsHistoryRepairForEdit(data, movedTo(12), movedTo(10)), isTrue);
    expect(needsHistoryRepairForEdit(data, movedTo(10), movedTo(11)), isTrue);
  });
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
