import '../app_data_snapshot.dart';
import '../models/models.dart';

abstract interface class CurrencyRepository {
  Future<List<CurrencyDefinition>> load();
}

abstract interface class AccountRepository {
  Future<List<Account>> load({
    required Map<String, CurrencyDefinition> currencies,
  });
}

abstract interface class CategoryRepository {
  Future<List<Category>> load();
}

abstract interface class TagRepository {
  Future<List<Tag>> load();
}

abstract interface class TransactionRepository {
  Future<List<Transaction>> load({
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  });
}

abstract interface class ExchangeRateRepository {
  Future<List<ExchangeRate>> load();
}

abstract interface class DailyAccountBalanceRepository {
  Future<List<DailyAccountBalance>> load({
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  });
}

abstract interface class DailyNetWorthRepository {
  Future<List<DailyNetWorth>> load({
    required Map<String, CurrencyDefinition> currencies,
  });
}

abstract interface class ManualValuationRepository {
  Future<List<DailyManualValuation>> load({
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  });
}

abstract interface class AppDataRepository {
  Future<AppDataSnapshot> load();

  Future<AppDataSnapshot> reload();

  Future<AppDataSnapshot> addTransaction(Transaction transaction);
  Future<AppDataSnapshot> addTransactions(List<Transaction> transactions);

  Future<AppDataSnapshot> updateTransaction(Transaction transaction);
  Future<AppDataSnapshot> deleteTransactions(List<String> transactionIds);

  Future<AppDataSnapshot> addManualValuation(DailyManualValuation valuation);
  Future<AppDataSnapshot> addManualValuations(
    List<DailyManualValuation> valuations,
  );

  Future<AppDataSnapshot> saveDisplayPreferences(
    List<DisplayPreference> preferences,
  );

  Future<AppDataSnapshot> addIncomeAllocation(IncomeAllocation allocation);
  Future<AppDataSnapshot> addTransactionTemplate(TransactionTemplate template);
  Future<AppDataSnapshot> updateTransactionTemplate(
    TransactionTemplate template,
  );
  Future<AppDataSnapshot> deleteTransactionTemplate(String templateId);

  Future<AppDataSnapshot> updateAchievementEarned(
    String achievementId, {
    required bool earned,
  });
}
