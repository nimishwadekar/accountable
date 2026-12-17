import 'account_balance_calculator.dart';
import 'models/models.dart';

class AppDataSnapshot {
  AppDataSnapshot({
    required List<Account> accounts,
    required List<Category> categories,
    required List<CurrencyDefinition> currencies,
    required List<Tag> tags,
    required List<Transaction> transactions,
    List<Transaction> transactionsToMigrate = const [],
    required List<ExchangeRate> exchangeRates,
    required List<DailyAccountBalance> dailyAccountBalances,
    required List<DailyNetWorth> dailyNetWorth,
    required List<DailyManualValuation> dailyManualValuations,
    List<DisplayPreference> displayPreferences = const [],
    List<TransactionTemplate> transactionTemplates = const [],
    List<IncomeAllocation> incomeAllocations = const [],
    List<NetWorthAchievement> achievements = const [],
    this.achievementStartDate,
    Map<String, String> metadata = const {},
    this.dailyProcessedThrough,
  }) : accounts = List.unmodifiable(accounts),
       categories = List.unmodifiable(categories),
       currencies = List.unmodifiable(currencies),
       tags = List.unmodifiable(tags),
       transactions = List.unmodifiable(transactions),
       transactionsByDate = _indexTransactions(
         transactions,
         (date) => DateTime.utc(date.year, date.month, date.day),
       ),
       transactionsByMonth = _indexTransactions(
         transactions,
         (date) => DateTime.utc(date.year, date.month),
       ),
       earliestTransactionDate = _earliestTransactionDate(transactions),
       transactionsToMigrate = List.unmodifiable(transactionsToMigrate),
       exchangeRates = List.unmodifiable(exchangeRates),
       dailyAccountBalances = List.unmodifiable(dailyAccountBalances),
       dailyNetWorth = List.unmodifiable(dailyNetWorth),
       dailyManualValuations = List.unmodifiable(dailyManualValuations),
       accountsById = _indexById(accounts, (account) => account.id),
       categoriesById = _indexById(categories, (category) => category.id),
       currenciesById = _indexById(currencies, (currency) => currency.id),
       tagsById = _indexById(tags, (tag) => tag.id),
       transactionsById = _indexById(
         transactions,
         (transaction) => transaction.id,
       ),
       exchangeRatesById = _indexById(exchangeRates, (rate) => rate.id),
       dailyNetWorthById = _indexById(dailyNetWorth, (netWorth) => netWorth.id),
       dailyNetWorthByDate = _indexByDate(
         dailyNetWorth,
         (netWorth) => netWorth.date,
       ),
       dailyAccountBalancesById = _indexById(
         dailyAccountBalances,
         (balance) => balance.id,
       ),
       dailyBalancesByAccountId = _groupAndSort(
         dailyAccountBalances,
         (balance) => balance.accountId,
         (balance) => balance.date,
       ),
       dailyManualValuationsById = _indexById(
         dailyManualValuations,
         (valuation) => valuation.id,
       ),
       manualValuationsByAccountId = _groupAndSort(
         dailyManualValuations,
         (valuation) => valuation.accountId,
         (valuation) => valuation.date,
       ),
       exchangeRatesByCurrencyId = _groupAndSort(
         exchangeRates,
         (rate) => rate.currencyId,
         (rate) => rate.date,
       ),
       displayPreferences = List.unmodifiable(displayPreferences),
       displayPreferencesByKey = Map.unmodifiable({
         for (final preference in displayPreferences)
           _preferenceKey(preference.entityType, preference.entityId):
               preference,
       }),
       transactionTemplates = List.unmodifiable(transactionTemplates),
       transactionTemplatesById = _indexById(
         transactionTemplates,
         (template) => template.id,
       ),
       incomeAllocations = List.unmodifiable(incomeAllocations),
       incomeAllocationsById = _indexById(
         incomeAllocations,
         (allocation) => allocation.id,
       ),
       achievements = List.unmodifiable(achievements),
       achievementsById = _indexById(
         achievements,
         (achievement) => achievement.id,
       ),
       metadata = Map.unmodifiable(metadata) {
    final ledgerOrder = _sortTransactionsChronologically(this.transactions);
    transactionsInLedgerOrder = List.unmodifiable(ledgerOrder);
    transactionsByDisplayOrder = List.unmodifiable(ledgerOrder.reversed);
  }

  final List<Account> accounts;
  final List<Category> categories;
  final List<CurrencyDefinition> currencies;
  final List<Tag> tags;
  final List<Transaction> transactions;
  late final List<Transaction> transactionsInLedgerOrder;
  late final List<Transaction> transactionsByDisplayOrder;
  final Map<DateTime, List<Transaction>> transactionsByDate;
  final Map<DateTime, List<Transaction>> transactionsByMonth;
  final DateTime? earliestTransactionDate;
  final List<Transaction> transactionsToMigrate;
  final List<ExchangeRate> exchangeRates;
  final List<DailyAccountBalance> dailyAccountBalances;
  final List<DailyNetWorth> dailyNetWorth;
  final List<DailyManualValuation> dailyManualValuations;
  final List<DisplayPreference> displayPreferences;
  final List<TransactionTemplate> transactionTemplates;
  final List<IncomeAllocation> incomeAllocations;
  final List<NetWorthAchievement> achievements;
  final DateTime? achievementStartDate;
  final Map<String, String> metadata;
  final DateTime? dailyProcessedThrough;

  final Map<String, Account> accountsById;
  late final Map<String, List<Account>> vaultsByParentId = Map.unmodifiable({
    for (final entry in _groupVaults(orderedAccounts).entries)
      entry.key: List<Account>.unmodifiable(entry.value),
  });

  static Map<String, List<Account>> _groupVaults(Iterable<Account> accounts) {
    final groups = <String, List<Account>>{};
    for (final account in accounts) {
      final parentId = account.parentAccountId;
      if (parentId != null) (groups[parentId] ??= []).add(account);
    }
    return groups;
  }

  List<Account> vaultsFor(String accountId) =>
      vaultsByParentId[accountId] ?? const [];

  Set<String> accountFilterIds(String id) => {
    id,
    for (final vault in vaultsFor(id)) vault.id,
  };

  /// Groups the supplied (already filtered and ordered) accounts without
  /// hiding an eligible vault whose parent isn't in the list.
  Iterable<Account> groupedAccounts(Iterable<Account> accounts) sync* {
    final ids = accounts.map((account) => account.id).toSet();
    final children = _groupVaults(accounts);
    for (final account in accounts) {
      if (ids.contains(account.parentAccountId)) continue;
      yield account;
      yield* children[account.id] ?? const [];
    }
  }

  Money physicalLedgerBalance(String accountId) => vaultsFor(accountId).fold(
    ledgerBalances[accountId]!,
    (total, vault) => total + ledgerBalances[vault.id]!,
  );
  final Map<String, Category> categoriesById;
  final Map<String, CurrencyDefinition> currenciesById;
  final Map<String, Tag> tagsById;
  final Map<String, Transaction> transactionsById;
  final Map<String, ExchangeRate> exchangeRatesById;
  final Map<String, DailyAccountBalance> dailyAccountBalancesById;
  final Map<DateTime, DailyNetWorth> dailyNetWorthByDate;
  final Map<String, DailyNetWorth> dailyNetWorthById;
  final Map<String, List<DailyAccountBalance>> dailyBalancesByAccountId;
  final Map<String, DailyManualValuation> dailyManualValuationsById;
  final Map<String, List<DailyManualValuation>> manualValuationsByAccountId;
  final Map<String, List<ExchangeRate>> exchangeRatesByCurrencyId;
  DateTime? get dailyHistoryThrough {
    final checkpoint = dailyProcessedThrough;
    if (checkpoint != null) return _dateOnly(checkpoint);
    final dates = [
      ...dailyNetWorth.map((value) => _dateOnly(value.date)),
      ...dailyAccountBalances.map((value) => _dateOnly(value.date)),
      ...exchangeRates.map((value) => _dateOnly(value.date)),
    ];
    if (dates.isEmpty) return null;
    return dates.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  /// Expands sparse net-worth change points into daily values through the
  /// processed-through date. Dates before the first saved value remain absent.
  List<DailyNetWorth> materializedDailyNetWorth({DateTime? through}) {
    final historyEnd = dailyHistoryThrough;
    if (historyEnd == null || dailyNetWorth.isEmpty) return const [];
    final requestedEnd = through == null ? historyEnd : _dateOnly(through);
    final end = requestedEnd.isAfter(historyEnd) ? historyEnd : requestedEnd;
    final rows =
        dailyNetWorth
            .where((value) => !_dateOnly(value.date).isAfter(end))
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    if (rows.isEmpty) return const [];

    final values = <DailyNetWorth>[];
    var rowIndex = 0;
    DailyNetWorth? latest;
    for (
      var date = _dateOnly(rows.first.date);
      !date.isAfter(end);
      date = date.add(const Duration(days: 1))
    ) {
      while (rowIndex < rows.length &&
          !_dateOnly(rows[rowIndex].date).isAfter(date)) {
        latest = rows[rowIndex++];
      }
      if (latest == null) continue;
      values.add(
        DailyNetWorth(
          id: '${_dateString(date)}-net',
          date: date,
          amount: latest.amount,
          retrievedAt: latest.retrievedAt,
        ),
      );
    }
    return List.unmodifiable(values);
  }

  static DateTime _dateOnly(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  static String _dateString(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  late final Map<String, Money> ledgerBalances = AccountBalanceCalculator()
      .calculate(accounts: accounts, transactions: transactions);
  late final Map<String, Map<String, Money>>
  balancesAfterTransactionByAccountId = _calculateBalancesAfterTransactions(
    accounts,
    transactionsInLedgerOrder,
  );
  final Map<String, DisplayPreference> displayPreferencesByKey;
  final Map<String, TransactionTemplate> transactionTemplatesById;
  final Map<String, IncomeAllocation> incomeAllocationsById;
  final Map<String, NetWorthAchievement> achievementsById;

  /// Copies this snapshot with the provided fields replaced; omitted (or
  /// null) arguments keep the current value. Nullable fields such as
  /// [dailyProcessedThrough] therefore cannot be cleared through this
  /// method. Derived indexes and sorted views are recomputed for the new
  /// values, so every copy stays consistent by construction.
  AppDataSnapshot copyWith({
    List<Account>? accounts,
    List<Category>? categories,
    List<CurrencyDefinition>? currencies,
    List<Tag>? tags,
    List<Transaction>? transactions,
    List<Transaction>? transactionsToMigrate,
    List<ExchangeRate>? exchangeRates,
    List<DailyAccountBalance>? dailyAccountBalances,
    List<DailyNetWorth>? dailyNetWorth,
    List<DailyManualValuation>? dailyManualValuations,
    List<DisplayPreference>? displayPreferences,
    List<TransactionTemplate>? transactionTemplates,
    List<IncomeAllocation>? incomeAllocations,
    List<NetWorthAchievement>? achievements,
    DateTime? achievementStartDate,
    Map<String, String>? metadata,
    DateTime? dailyProcessedThrough,
  }) => AppDataSnapshot(
    accounts: accounts ?? this.accounts,
    categories: categories ?? this.categories,
    currencies: currencies ?? this.currencies,
    tags: tags ?? this.tags,
    transactions: transactions ?? this.transactions,
    transactionsToMigrate: transactionsToMigrate ?? this.transactionsToMigrate,
    exchangeRates: exchangeRates ?? this.exchangeRates,
    dailyAccountBalances: dailyAccountBalances ?? this.dailyAccountBalances,
    dailyNetWorth: dailyNetWorth ?? this.dailyNetWorth,
    dailyManualValuations: dailyManualValuations ?? this.dailyManualValuations,
    displayPreferences: displayPreferences ?? this.displayPreferences,
    transactionTemplates: transactionTemplates ?? this.transactionTemplates,
    incomeAllocations: incomeAllocations ?? this.incomeAllocations,
    achievements: achievements ?? this.achievements,
    achievementStartDate: achievementStartDate ?? this.achievementStartDate,
    metadata: metadata ?? this.metadata,
    dailyProcessedThrough: dailyProcessedThrough ?? this.dailyProcessedThrough,
  );

  AppDataSnapshot withAchievementEarned(String achievementId, bool earned) =>
      withAchievements([
        for (final achievement in achievements)
          achievement.id == achievementId
              ? achievement.copyWith(earned: earned)
              : achievement,
      ]);

  AppDataSnapshot withAchievements(List<NetWorthAchievement> value) =>
      copyWith(achievements: value);

  AppDataSnapshot withAdditionalTransactions(List<Transaction> additional) =>
      copyWith(transactions: [...transactions, ...additional]);

  /// Adopts an edited transaction without re-reading the spreadsheet. The
  /// transaction keeps its ID, so this replaces one row in place; every
  /// derived index is recomputed by [copyWith].
  AppDataSnapshot withReplacedTransaction(Transaction updated) => copyWith(
    transactions: [
      for (final transaction in transactions)
        transaction.id == updated.id ? updated : transaction,
    ],
  );

  /// Adopts deleted transactions without re-reading the spreadsheet. Used
  /// by the delete write path the way [withAdditionalTransactions] is used
  /// by the append path.
  AppDataSnapshot withoutTransactions(Set<String> removedIds) => copyWith(
    transactions: [
      for (final transaction in transactions)
        if (!removedIds.contains(transaction.id)) transaction,
    ],
  );

  /// Adopts appended valuation rows without re-reading the spreadsheet. The
  /// per-account indexes re-sort by date on construction, so append order
  /// does not matter.
  AppDataSnapshot withAdditionalManualValuations(
    List<DailyManualValuation> additional,
  ) => copyWith(
    dailyManualValuations: [...dailyManualValuations, ...additional],
  );

  /// Adopts the final derived-table state from a daily maintenance pass
  /// without re-reading the spreadsheet. Mirrors
  /// [withAdditionalTransactions]: the lists replace the fields wholesale.
  AppDataSnapshot withDailyHistory({
    List<ExchangeRate>? exchangeRates,
    List<DailyAccountBalance>? dailyAccountBalances,
    List<DailyNetWorth>? dailyNetWorth,
    Map<String, String>? metadata,
    DateTime? dailyProcessedThrough,
  }) => copyWith(
    exchangeRates: exchangeRates,
    dailyAccountBalances: dailyAccountBalances,
    dailyNetWorth: dailyNetWorth,
    metadata: metadata,
    dailyProcessedThrough: dailyProcessedThrough,
  );

  DisplayPreference? displayPreferenceFor(String entityType, String entityId) =>
      displayPreferencesByKey[_preferenceKey(entityType, entityId)];

  Money? balanceAfterTransaction(String accountId, String transactionId) =>
      balancesAfterTransactionByAccountId[accountId]?[transactionId];

  late final List<Account> _orderedAccounts = _ordered(
    accounts,
    entityType: 'account',
    idOf: (account) => account.id,
  );
  late final List<Category> _orderedCategories = _ordered(
    categories,
    entityType: 'category',
    idOf: (category) => category.id,
  );
  late final List<Tag> _orderedTags = _ordered(
    tags,
    entityType: 'tag',
    idOf: (tag) => tag.id,
  );

  List<Account> get orderedAccounts => _orderedAccounts;

  List<Category> get orderedCategories => _orderedCategories;

  List<Tag> get orderedTags => _orderedTags;

  late final List<Account> _visibleAccounts = orderedAccounts
      .where(
        (account) =>
            displayPreferenceFor('account', account.id)?.showInApp ?? true,
      )
      .toList(growable: false);
  late final List<Category> _visibleCategories = orderedCategories
      .where(
        (category) =>
            displayPreferenceFor('category', category.id)?.showInApp ?? true,
      )
      .toList(growable: false);
  late final List<Tag> _visibleTags = orderedTags
      .where((tag) => displayPreferenceFor('tag', tag.id)?.showInApp ?? true)
      .toList(growable: false);

  List<Account> get visibleAccounts => _visibleAccounts;

  List<Category> get visibleCategories => _visibleCategories;

  List<Tag> get visibleTags => _visibleTags;

  late final List<Account> _entryFormAccounts = orderedAccounts
      .where(
        (account) =>
            displayPreferenceFor('account', account.id)?.showInEntryForms ??
            true,
      )
      .toList(growable: false);
  late final List<Category> _entryFormCategories = orderedCategories
      .where(
        (category) =>
            displayPreferenceFor('category', category.id)?.showInEntryForms ??
            true,
      )
      .toList(growable: false);
  late final List<Tag> _entryFormTags = orderedTags
      .where(
        (tag) => displayPreferenceFor('tag', tag.id)?.showInEntryForms ?? true,
      )
      .toList(growable: false);

  List<Account> get entryFormAccounts => _entryFormAccounts;

  List<Category> get entryFormCategories => _entryFormCategories;

  List<Tag> get entryFormTags => _entryFormTags;

  List<T> _ordered<T>(
    List<T> values, {
    required String entityType,
    required String Function(T) idOf,
  }) {
    final indexed = values.asMap().entries.toList();
    indexed.sort((a, b) {
      final aPreference = displayPreferenceFor(entityType, idOf(a.value));
      final bPreference = displayPreferenceFor(entityType, idOf(b.value));
      final aOrder = aPreference?.displayOrder ?? 1 << 30;
      final bOrder = bPreference?.displayOrder ?? 1 << 30;
      return aOrder == bOrder
          ? a.key.compareTo(b.key)
          : aOrder.compareTo(bOrder);
    });
    return [for (final entry in indexed) entry.value];
  }

  static Map<String, Map<String, Money>> _calculateBalancesAfterTransactions(
    Iterable<Account> accounts,
    Iterable<Transaction> orderedTransactions,
  ) {
    final balances = <String, Money>{
      for (final account in accounts) account.id: account.openingBalance,
    };
    final result = <String, Map<String, Money>>{};
    for (final transaction in orderedTransactions) {
      final touchedAccounts = applyTransactionToBalances(balances, transaction);
      for (final accountId in touchedAccounts) {
        result.putIfAbsent(accountId, () => {})[transaction.id] =
            balances[accountId]!;
      }
    }
    return Map.unmodifiable({
      for (final entry in result.entries)
        entry.key: Map<String, Money>.unmodifiable(entry.value),
    });
  }

  static List<Transaction> _sortTransactionsChronologically(
    Iterable<Transaction> values,
  ) {
    final sorted = [...values]
      ..sort((a, b) {
        final yearComparison = a.date.year.compareTo(b.date.year);
        if (yearComparison != 0) return yearComparison;
        final monthComparison = a.date.month.compareTo(b.date.month);
        if (monthComparison != 0) return monthComparison;
        final dateComparison = a.date.day.compareTo(b.date.day);
        if (dateComparison != 0) return dateComparison;
        final createdAtComparison = a.createdAt.compareTo(b.createdAt);
        return createdAtComparison == 0
            ? a.id.compareTo(b.id)
            : createdAtComparison;
      });
    return sorted;
  }

  static Map<DateTime, List<Transaction>> _indexTransactions(
    Iterable<Transaction> values,
    DateTime Function(DateTime) keyOf,
  ) {
    final grouped = <DateTime, List<Transaction>>{};
    for (final transaction in values) {
      grouped.putIfAbsent(keyOf(transaction.date), () => []).add(transaction);
    }
    return Map<DateTime, List<Transaction>>.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: List<Transaction>.unmodifiable(entry.value),
    });
  }

  static DateTime? _earliestTransactionDate(Iterable<Transaction> values) {
    DateTime? earliest;
    for (final transaction in values) {
      final date = DateTime.utc(
        transaction.date.year,
        transaction.date.month,
        transaction.date.day,
      );
      if (earliest == null || date.isBefore(earliest)) earliest = date;
    }
    return earliest;
  }

  static String _preferenceKey(String entityType, String entityId) =>
      '$entityType:$entityId';

  static Map<DateTime, T> _indexByDate<T>(
    Iterable<T> values,
    DateTime Function(T) dateOf,
  ) {
    return Map.unmodifiable({
      for (final value in values)
        DateTime.utc(
          dateOf(value).year,
          dateOf(value).month,
          dateOf(value).day,
        ): value,
    });
  }

  static Map<String, List<T>> _groupAndSort<T>(
    Iterable<T> values,
    String Function(T) keyOf,
    DateTime Function(T) dateOf,
  ) {
    final grouped = <String, List<T>>{};
    for (final value in values) {
      grouped.putIfAbsent(keyOf(value), () => []).add(value);
    }
    for (final valuesForKey in grouped.values) {
      valuesForKey.sort((a, b) => dateOf(a).compareTo(dateOf(b)));
    }
    return Map.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: List<T>.unmodifiable(entry.value),
    });
  }

  static Map<String, T> _indexById<T>(
    Iterable<T> values,
    String Function(T) idOf,
  ) {
    return Map.unmodifiable({for (final value in values) idOf(value): value});
  }
}
