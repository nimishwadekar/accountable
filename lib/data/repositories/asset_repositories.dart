import 'package:csv/csv.dart';

import '../app_data_snapshot.dart';
import '../csv/csv.dart';
import '../models/models.dart';
import '../sources/asset_reader.dart';
import '../sources/local_dataset_store.dart';
import '../net_worth_achievement_calculator.dart';
import '../table_schema.dart';
import 'account_closure_validator.dart';
import 'data_load_exception.dart';
import 'display_preference_manager.dart';
import 'data_validation_failure.dart';
import 'transaction_write_validator.dart';
import 'manual_valuation_write_validator.dart';
import 'repositories.dart';

abstract final class DataAssetPaths {
  static final accounts = RuntimeTableSchemas.accounts.assetPath;
  static final categories = RuntimeTableSchemas.categories.assetPath;
  static final currencies = RuntimeTableSchemas.currencies.assetPath;
  static final dailyAccountBalances =
      RuntimeTableSchemas.dailyAccountBalances.assetPath;
  static final dailyExchangeRates =
      RuntimeTableSchemas.dailyExchangeRates.assetPath;
  static final dailyNetWorth = RuntimeTableSchemas.dailyNetWorth.assetPath;
  static final dailyManualValuations =
      RuntimeTableSchemas.dailyManualValuations.assetPath;
  static final displayPreferences =
      RuntimeTableSchemas.displayPreferences.assetPath;
  static final tags = RuntimeTableSchemas.tags.assetPath;
  static final transactions = RuntimeTableSchemas.transactions.assetPath;
  static final transactionsToMigrate =
      RuntimeTableSchemas.transactionsToMigrate.assetPath;
  static final transactionTemplates =
      RuntimeTableSchemas.transactionTemplates.assetPath;
  static final incomeAllocations =
      RuntimeTableSchemas.incomeAllocations.assetPath;
  static final achievements = RuntimeTableSchemas.achievements.assetPath;
  static final metadata = RuntimeTableSchemas.metadata.assetPath;
}

class AssetCurrencyRepository implements CurrencyRepository {
  const AssetCurrencyRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<CurrencyDefinition>> load() {
    return _loadTable(
      tableName: 'Currencies',
      action: () async => ModelParsers.parseCurrencies(
        await reader.readString(DataAssetPaths.currencies),
      ),
    );
  }
}

class AssetAccountRepository implements AccountRepository {
  const AssetAccountRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<Account>> load({
    required Map<String, CurrencyDefinition> currencies,
  }) {
    return _loadTable(
      tableName: 'Accounts',
      action: () async => ModelParsers.parseAccounts(
        await reader.readString(DataAssetPaths.accounts),
        currencies,
      ),
    );
  }
}

class AssetCategoryRepository implements CategoryRepository {
  const AssetCategoryRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<Category>> load() {
    return _loadTable(
      tableName: 'Categories',
      action: () async => ModelParsers.parseCategories(
        await reader.readString(DataAssetPaths.categories),
      ),
    );
  }
}

class AssetTagRepository implements TagRepository {
  const AssetTagRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<Tag>> load() {
    return _loadTable(
      tableName: 'Tags',
      action: () async =>
          ModelParsers.parseTags(await reader.readString(DataAssetPaths.tags)),
    );
  }
}

class AssetTransactionRepository implements TransactionRepository {
  const AssetTransactionRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<Transaction>> load({
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    return _loadTable(
      tableName: 'Transactions',
      action: () async => ModelParsers.parseTransactions(
        await reader.readString(DataAssetPaths.transactions),
        accounts: accounts,
        currencies: currencies,
      ),
    );
  }
}

class AssetExchangeRateRepository implements ExchangeRateRepository {
  const AssetExchangeRateRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<ExchangeRate>> load() {
    return _loadTable(
      tableName: 'DailyExchangeRates',
      action: () async => ModelParsers.parseExchangeRates(
        await reader.readString(DataAssetPaths.dailyExchangeRates),
      ),
    );
  }
}

class AssetDailyAccountBalanceRepository
    implements DailyAccountBalanceRepository {
  const AssetDailyAccountBalanceRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<DailyAccountBalance>> load({
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    return _loadTable(
      tableName: 'DailyAccountBalances',
      action: () async => ModelParsers.parseDailyAccountBalances(
        await reader.readString(DataAssetPaths.dailyAccountBalances),
        accounts: accounts,
        currencies: currencies,
      ),
    );
  }
}

class AssetManualValuationRepository implements ManualValuationRepository {
  const AssetManualValuationRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<DailyManualValuation>> load({
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    return _loadTable(
      tableName: 'DailyManualValuations',
      action: () async => ModelParsers.parseDailyManualValuations(
        await reader.readString(DataAssetPaths.dailyManualValuations),
        accounts: accounts,
        currencies: currencies,
      ),
    );
  }
}

class AssetDailyNetWorthRepository implements DailyNetWorthRepository {
  const AssetDailyNetWorthRepository(this.reader);

  final AssetReader reader;

  @override
  Future<List<DailyNetWorth>> load({
    required Map<String, CurrencyDefinition> currencies,
  }) {
    return _loadTable(
      tableName: 'DailyNetWorth',
      action: () async => ModelParsers.parseDailyNetWorth(
        await reader.readString(DataAssetPaths.dailyNetWorth),
        currencies,
      ),
    );
  }
}

class AssetAppDataRepository implements AppDataRepository {
  AssetAppDataRepository({
    AssetReader? reader,
    this.store,
    this.migrationAssistance = false,
  }) : reader = reader ?? const FlutterAssetReader();

  final AssetReader reader;
  final LocalDatasetStore? store;
  final bool migrationAssistance;

  AppDataSnapshot? _cachedSnapshot;

  @override
  Future<AppDataSnapshot> load() async {
    return _cachedSnapshot ??= await _loadFreshSnapshot();
  }

  @override
  Future<AppDataSnapshot> reload() async {
    final snapshot = await _loadFreshSnapshot();
    _cachedSnapshot = snapshot;
    return snapshot;
  }

  @override
  Future<AppDataSnapshot> addManualValuation(DailyManualValuation valuation) =>
      addManualValuations([valuation]);

  @override
  Future<AppDataSnapshot> addManualValuations(
    List<DailyManualValuation> valuations,
  ) async {
    final current = await load();
    final validationErrors = validateManualValuationsForWrite(
      valuations,
      current,
    );
    if (validationErrors.isNotEmpty) {
      throw StateError(validationErrors.join(' '));
    }
    if (store == null) throw StateError('This data source is read-only.');
    final tables = await _readDataset();
    Map<String, String> rowFor(DailyManualValuation valuation) {
      final currency = current.currenciesById[valuation.value.currencyId]!;
      return {
        'valuation_id': valuation.id,
        'date': _dateString(valuation.date),
        'account_id': valuation.accountId,
        'value': valuation.value.toMajorUnitsString(currency),
      };
    }

    tables[DataAssetPaths.dailyManualValuations] = _appendCsvRows(
      tables[DataAssetPaths.dailyManualValuations]!,
      valuations.map(rowFor),
    );
    await store!.write(tables);
    _cachedSnapshot = null;
    return reload();
  }

  @override
  Future<AppDataSnapshot> saveDisplayPreferences(
    List<DisplayPreference> preferences,
  ) async {
    final current = await load();
    final normalized = synchronizeDisplayPreferences(
      existing: preferences,
      accountIds: current.accounts.map((item) => item.id).toSet(),
      categoryIds: current.categories.map((item) => item.id).toSet(),
      tagIds: current.tags.map((item) => item.id).toSet(),
    );
    if (normalized.missing.isNotEmpty) {
      throw StateError('Display preferences must include every entity.');
    }
    if (store == null) throw StateError('This data source is read-only.');
    final tables = await _readDataset();
    tables[DataAssetPaths.displayPreferences] = _displayPreferencesCsv(
      normalized.preferences,
    );
    await store!.write(tables);
    _cachedSnapshot = null;
    return reload();
  }

  @override
  @override
  Future<AppDataSnapshot> addIncomeAllocation(IncomeAllocation allocation) =>
      throw StateError(
        'Income allocations are not implemented in local assets mode.',
      );

  @override
  Future<AppDataSnapshot> addTransactionTemplate(
    TransactionTemplate template,
  ) async {
    final current = await load();
    if (current.transactionTemplatesById.containsKey(template.id)) {
      throw StateError('Template ${template.id} already exists.');
    }
    _validateAssetTemplateName(template, current.transactionTemplates);
    return _saveTemplates([...current.transactionTemplates, template], current);
  }

  @override
  Future<AppDataSnapshot> updateTransactionTemplate(
    TransactionTemplate template,
  ) async {
    final current = await load();
    if (!current.transactionTemplatesById.containsKey(template.id)) {
      throw StateError('Template ${template.id} does not exist.');
    }
    _validateAssetTemplateName(template, current.transactionTemplates);
    return _saveTemplates([
      for (final existing in current.transactionTemplates)
        existing.id == template.id ? template : existing,
    ], current);
  }

  @override
  Future<AppDataSnapshot> deleteTransactionTemplate(String templateId) async {
    final current = await load();
    if (!current.transactionTemplatesById.containsKey(templateId)) {
      throw StateError('Template $templateId does not exist.');
    }
    return _saveTemplates(
      current.transactionTemplates
          .where((template) => template.id != templateId)
          .toList(),
      current,
    );
  }

  @override
  Future<AppDataSnapshot> updateAchievementEarned(
    String achievementId, {
    required bool earned,
  }) async {
    final current = await load();
    final achievement = current.achievementsById[achievementId];
    if (achievement == null) {
      throw StateError('Achievement $achievementId does not exist.');
    }
    if (achievement.earned == earned) return current;
    if (store == null) throw StateError('This data source is read-only.');

    final tables = await _readDataset();
    final rows = csv.decode(tables[DataAssetPaths.achievements]!);
    if (rows.isEmpty) {
      throw const FormatException('Achievements has no header.');
    }
    final headers = rows.first.map((value) => value.toString()).toList();
    final idColumn = headers.indexOf('achievement_id');
    final earnedColumn = headers.indexOf('earned');
    if (idColumn < 0 || earnedColumn < 0) {
      throw const FormatException('Achievements is missing required columns.');
    }
    var rowIndex = -1;
    for (var index = 1; index < rows.length; index++) {
      if (rows[index].length > idColumn &&
          rows[index][idColumn].toString() == achievementId) {
        rowIndex = index;
        break;
      }
    }
    if (rowIndex < 0) {
      throw StateError('Achievement $achievementId is missing from the Sheet.');
    }
    while (rows[rowIndex].length <= earnedColumn) {
      rows[rowIndex].add('');
    }
    rows[rowIndex][earnedColumn] = earned.toString().toUpperCase();
    tables[DataAssetPaths.achievements] = csv.encode(rows);
    await store!.write(tables);
    _cachedSnapshot = current.withAchievementEarned(achievementId, earned);
    return _cachedSnapshot!;
  }

  Future<AppDataSnapshot> _saveTemplates(
    List<TransactionTemplate> templates,
    AppDataSnapshot current,
  ) async {
    if (store == null) throw StateError('This data source is read-only.');
    final tables = await _readDataset();
    tables[DataAssetPaths.transactionTemplates] = csv.encode([
      RuntimeTableSchemas.transactionTemplates.headers,
      for (final template in templates)
        _assetTransactionTemplateRow(
          template,
          current.accountsById,
          current.currenciesById,
        ),
    ]);
    await store!.write(tables);
    _cachedSnapshot = null;
    return reload();
  }

  @override
  Future<AppDataSnapshot> addTransaction(Transaction transaction) =>
      addTransactions([transaction]);

  @override
  Future<AppDataSnapshot> addTransactions(
    List<Transaction> transactions,
  ) async {
    final current = await load();
    final validationErrors = validateTransactionsForWrite(
      transactions,
      current,
    );
    if (validationErrors.isNotEmpty) {
      throw StateError(validationErrors.join(' '));
    }
    final tables = await _readDataset();
    final accountCurrencies = {
      for (final account in current.accounts) account.id: account.currencyId,
    };
    tables[DataAssetPaths.transactions] = _appendCsvRows(
      tables[DataAssetPaths.transactions]!,
      [
        for (final transaction in transactions)
          transactionToRow(
            transaction,
            current.currenciesById,
            accountCurrencies,
          ),
      ],
    );
    if (store == null) {
      throw StateError('This data source is read-only.');
    }
    await store!.write(tables);
    _cachedSnapshot = null;
    return reload();
  }

  @override
  Future<AppDataSnapshot> updateTransaction(Transaction transaction) async {
    final current = await load();
    final original = current.transactionsById[transaction.id];
    if (original == null) {
      throw StateError('Transaction ${transaction.id} does not exist.');
    }
    if (_sameTransactionData(original, transaction, current)) {
      return current;
    }
    final validationErrors = validateTransactionEditForWrite(
      original,
      transaction,
      current,
    );
    if (validationErrors.isNotEmpty) {
      throw StateError(validationErrors.join(' '));
    }
    if (store == null) throw StateError('This data source is read-only.');
    final tables = await _readDataset();
    final accountCurrencies = {
      for (final account in current.accounts) account.id: account.currencyId,
    };
    tables[DataAssetPaths.transactions] = _replaceCsvRow(
      tables[DataAssetPaths.transactions]!,
      transaction.id,
      transactionToRow(transaction, current.currenciesById, accountCurrencies),
    );
    await store!.write(tables);
    _cachedSnapshot = null;
    return reload();
  }

  @override
  Future<AppDataSnapshot> deleteTransactions(
    List<String> transactionIds,
  ) async {
    final current = await load();
    if (transactionIds.isEmpty) return current;
    final removedIds = transactionIds.toSet();
    final removedTransactions = [
      for (final id in transactionIds)
        current.transactionsById[id] ??
            (throw StateError('Transaction $id does not exist.')),
    ];
    final validationErrors = validateTransactionDeletionForWrite(
      removedTransactions,
      current,
    );
    if (validationErrors.isNotEmpty) {
      throw StateError(validationErrors.join(' '));
    }
    if (store == null) throw StateError('This data source is read-only.');
    final tables = await _readDataset();
    tables[DataAssetPaths.transactions] = _removeCsvRows(
      tables[DataAssetPaths.transactions]!,
      removedIds,
    );
    await store!.write(tables);
    _cachedSnapshot = null;
    return reload();
  }

  /// Whether two transactions have the same canonical row contents, so an
  /// edit that changed nothing costs no write.
  static bool _sameTransactionData(
    Transaction first,
    Transaction second,
    AppDataSnapshot data,
  ) {
    final accountCurrencies = {
      for (final account in data.accounts) account.id: account.currencyId,
    };
    final firstRow = transactionToRow(
      first,
      data.currenciesById,
      accountCurrencies,
    );
    final secondRow = transactionToRow(
      second,
      data.currenciesById,
      accountCurrencies,
    );
    return firstRow.entries.every(
      (entry) => secondRow[entry.key] == entry.value,
    );
  }

  Future<AppDataSnapshot> _loadFreshSnapshot() async {
    final tables = await _readDataset();
    try {
      final currencyList = ModelParsers.parseCurrencies(
        tables[DataAssetPaths.currencies]!,
      );
      final currencyById = {
        for (final currency in currencyList) currency.id: currency,
      };
      final accountList = ModelParsers.parseAccounts(
        tables[DataAssetPaths.accounts]!,
        currencyById,
      );
      final accountById = {
        for (final account in accountList) account.id: account,
      };
      final categoryList = ModelParsers.parseCategories(
        tables[DataAssetPaths.categories]!,
      );
      final tagList = ModelParsers.parseTags(tables[DataAssetPaths.tags]!);
      final allocationList = ModelParsers.parseIncomeAllocations(
        tables[DataAssetPaths.incomeAllocations]!,
        accounts: accountById,
        currencies: currencyById,
        categories: {
          for (final category in categoryList) category.id: category,
        },
      );
      final achievementList = ModelParsers.parseAchievements(
        tables[DataAssetPaths.achievements]!,
        currencies: currencyById,
      );
      final metadata = ModelParsers.parseMetadata(
        tables[DataAssetPaths.metadata]!,
      );
      final achievementStartDate =
          ModelParsers.parseAchievementTrackingStartDate(metadata);
      final dailyProcessedThrough = ModelParsers.parseDailyProcessedThrough(
        metadata,
      );
      final templateList = ModelParsers.parseTransactionTemplates(
        tables[DataAssetPaths.transactionTemplates]!,
        accounts: accountById,
        currencies: currencyById,
        categories: {
          for (final category in categoryList) category.id: category,
        },
        tags: {for (final tag in tagList) tag.id: tag},
      );
      final preferenceList = ModelParsers.parseDisplayPreferences(
        tables[DataAssetPaths.displayPreferences]!,
      );
      final synchronizedPreferences = synchronizeDisplayPreferences(
        existing: preferenceList,
        accountIds: accountById.keys.toSet(),
        categoryIds: categoryList.map((item) => item.id).toSet(),
        tagIds: tagList.map((item) => item.id).toSet(),
      );
      if (synchronizedPreferences.missing.isNotEmpty && store != null) {
        tables[DataAssetPaths.displayPreferences] = _displayPreferencesCsv(
          synchronizedPreferences.preferences,
        );
        await store!.write(tables);
      }
      final transactionList = ModelParsers.parseTransactions(
        tables[DataAssetPaths.transactions]!,
        accounts: accountById,
        currencies: currencyById,
        categories: {
          for (final category in categoryList) category.id: category,
        },
        tags: {for (final tag in tagList) tag.id: tag},
      );
      final migrationTransactions = migrationAssistance
          ? ModelParsers.parseMigrationTransactions(
              tables[DataAssetPaths.transactionsToMigrate]!,
              accounts: accountById,
              currencies: currencyById,
              categories: {
                for (final category in categoryList) category.id: category,
              },
              tags: {for (final tag in tagList) tag.id: tag},
            )
          : const <Transaction>[];
      final exchangeRateList = ModelParsers.parseExchangeRates(
        tables[DataAssetPaths.dailyExchangeRates]!,
      );
      final dailyAccountBalanceList = ModelParsers.parseDailyAccountBalances(
        tables[DataAssetPaths.dailyAccountBalances]!,
        accounts: accountById,
        currencies: currencyById,
      );
      final dailyNetWorthList = ModelParsers.parseDailyNetWorth(
        tables[DataAssetPaths.dailyNetWorth]!,
        currencyById,
      );
      final dailyManualValuationList = ModelParsers.parseDailyManualValuations(
        tables[DataAssetPaths.dailyManualValuations]!,
        accounts: accountById,
        currencies: currencyById,
      );

      final snapshot = AppDataSnapshot(
        accounts: accountList,
        categories: categoryList,
        currencies: currencyList,
        tags: tagList,
        transactions: transactionList,
        transactionsToMigrate: migrationTransactions,
        exchangeRates: exchangeRateList,
        dailyAccountBalances: dailyAccountBalanceList,
        dailyNetWorth: dailyNetWorthList,
        dailyManualValuations: dailyManualValuationList,
        displayPreferences: synchronizedPreferences.preferences,
        transactionTemplates: templateList,
        incomeAllocations: allocationList,
        achievements: achievementList,
        achievementStartDate: achievementStartDate,
        metadata: metadata,
        dailyProcessedThrough: dailyProcessedThrough,
      );
      final closureIssues = validateAccountClosures(snapshot);
      if (closureIssues.isNotEmpty) throw DataValidationFailure(closureIssues);

      final achievementEvaluation = NetWorthAchievementCalculator.evaluate(
        dailyNetWorth: dailyNetWorthList,
        trackingStartDate: achievementStartDate,
        achievements: achievementList,
        processedThrough: dailyProcessedThrough,
      );
      if (achievementEvaluation.validationErrors.isNotEmpty) {
        throw DataValidationFailure([
          for (final message in achievementEvaluation.validationErrors)
            DataValidationIssue(table: 'Achievements', message: message),
        ]);
      }
      if (achievementEvaluation.earnedFlagsToReset.isEmpty) return snapshot;

      final resetIds = achievementEvaluation.earnedFlagsToReset.toSet();
      final updatedAchievements = [
        for (final achievement in achievementList)
          resetIds.contains(achievement.id)
              ? achievement.copyWith(earned: false)
              : achievement,
      ];
      tables[DataAssetPaths.achievements] = _achievementsCsv(
        updatedAchievements,
        currencyById['USD']!,
      );
      if (store != null) await store!.write(tables);
      return snapshot.withAchievements(updatedAchievements);
    } on DataValidationFailure {
      rethrow;
    } catch (error) {
      throw DataValidationFailure([issueFromError('Local dataset', error)]);
    }
  }

  Future<Map<String, String>> _readDataset() async {
    final stored = await store?.read();
    if (stored != null) {
      final tables = _migrateStoredDataset(stored);
      if (_storedDatasetMatchesSchema(
        tables,
        migrationAssistance,
        allowMissing: {DataAssetPaths.achievements},
      )) {
        for (final path in _runtimeAssetPaths(migrationAssistance)) {
          if (tables.containsKey(path)) continue;
          try {
            tables[path] = await reader.readString(path);
          } catch (error) {
            throw DataLoadException(
              tableName: _tableNameFromPath(path),
              message: error.toString(),
              cause: error,
            );
          }
        }
        if (store != null && !_sameTables(stored, tables)) {
          await store!.write(tables);
        }
        return tables;
      }
    }

    final tables = <String, String>{};
    for (final path in _runtimeAssetPaths(migrationAssistance)) {
      try {
        tables[path] = await reader.readString(path);
      } catch (error) {
        throw DataLoadException(
          tableName: _tableNameFromPath(path),
          message: error.toString(),
          cause: error,
        );
      }
    }
    if (store != null) await store!.write(tables);
    return tables;
  }

  static Map<String, String> _migrateStoredDataset(Map<String, String> stored) {
    final tables = Map.of(stored);
    final path = DataAssetPaths.transactionTemplates;
    final source = tables[path];
    if (source == null) return tables;
    final rows = csv.decode(source);
    final schema = RuntimeTableSchemas.transactionTemplates;
    final oldHeaders = schema.headers.take(schema.columnCount - 1).toList();
    if (rows.isEmpty ||
        rows.first.map((value) => value.toString()).toList().join(',') !=
            oldHeaders.join(',')) {
      return tables;
    }
    tables[path] = csv.encode([
      schema.headers,
      for (final rawRow in rows.skip(1))
        if (rawRow.any((value) => value.toString().trim().isNotEmpty))
          [
            ...rawRow
                .take(schema.columnCount - 1)
                .map((value) => value.toString()),
            for (
              var index = rawRow.length < schema.columnCount - 1
                  ? rawRow.length
                  : schema.columnCount - 1;
              index < schema.columnCount - 1;
              index++
            )
              '',
            'FALSE',
          ],
    ]);
    return tables;
  }

  static bool _storedDatasetMatchesSchema(
    Map<String, String> tables,
    bool migrationAssistance, {
    Set<String> allowMissing = const {},
  }) {
    for (final path in _runtimeAssetPaths(migrationAssistance)) {
      final source = tables[path];
      final headers = _runtimeHeaders[path]!;
      if (source == null) {
        if (allowMissing.contains(path)) continue;
        return false;
      }
      final rows = csv.decode(source);
      if (rows.isEmpty ||
          rows.first.map((value) => value.toString()).join(',') !=
              headers.join(',')) {
        return false;
      }
    }
    return true;
  }

  static bool _sameTables(
    Map<String, String> first,
    Map<String, String> second,
  ) {
    if (first.length != second.length) return false;
    return first.entries.every((entry) => second[entry.key] == entry.value);
  }

  static String _displayPreferencesCsv(List<DisplayPreference> preferences) {
    return csv.encode([
      _runtimeHeaders[DataAssetPaths.displayPreferences]!,
      for (final preference in preferences)
        [
          preference.entityType,
          preference.entityId,
          preference.displayOrder.toString(),
          preference.showInApp.toString().toUpperCase(),
          preference.showInEntryForms.toString().toUpperCase(),
        ],
    ]);
  }

  static String _achievementsCsv(
    List<NetWorthAchievement> achievements,
    CurrencyDefinition usd,
  ) => csv.encode([
    RuntimeTableSchemas.achievements.headers,
    for (final achievement in achievements)
      [
        achievement.id,
        achievement.name,
        achievement.target.toMajorUnitsString(usd),
        achievement.earned.toString().toUpperCase(),
      ],
  ]);

  static String _appendCsvRows(
    String source,
    Iterable<Map<String, String>> newRows,
  ) {
    final rows = csv.decode(source);
    if (rows.isEmpty) throw const FormatException('CSV has no header row.');
    final headers = rows.first.map((value) => value.toString()).toList();
    for (final row in newRows) {
      rows.add([for (final header in headers) row[header] ?? '']);
    }
    return csv.encode(rows);
  }

  /// Replaces the row whose transaction_id matches [id] with [updatedRow].
  static String _replaceCsvRow(
    String source,
    String id,
    Map<String, String> updatedRow,
  ) {
    final rows = csv.decode(source);
    if (rows.isEmpty) throw const FormatException('CSV has no header row.');
    final headers = rows.first.map((value) => value.toString()).toList();
    final idColumn = headers.indexOf('transaction_id');
    if (idColumn < 0) {
      throw const FormatException('The CSV has no transaction_id column.');
    }
    for (var index = 1; index < rows.length; index++) {
      final row = rows[index];
      final rowId = row.length > idColumn ? row[idColumn].toString() : '';
      if (rowId == id) {
        rows[index] = [for (final header in headers) updatedRow[header] ?? ''];
        return csv.encode(rows);
      }
    }
    throw StateError('Transaction $id is not in the transactions table.');
  }

  /// Removes every row whose transaction_id is in [removedIds], so the rows
  /// below move up.
  static String _removeCsvRows(String source, Set<String> removedIds) {
    final rows = csv.decode(source);
    if (rows.isEmpty) throw const FormatException('CSV has no header row.');
    final headers = rows.first.map((value) => value.toString()).toList();
    final idColumn = headers.indexOf('transaction_id');
    if (idColumn < 0) {
      throw const FormatException('The CSV has no transaction_id column.');
    }
    var removedCount = 0;
    final kept = <List<dynamic>>[rows.first];
    for (var index = 1; index < rows.length; index++) {
      final row = rows[index];
      final rowId = row.length > idColumn ? row[idColumn].toString() : '';
      if (removedIds.contains(rowId)) {
        removedCount++;
        continue;
      }
      kept.add(row);
    }
    if (removedCount != removedIds.length) {
      throw StateError(
        'Some transactions are not in the transactions table: '
        'removed $removedCount of ${removedIds.length}.',
      );
    }
    return csv.encode(kept);
  }
}

void _validateAssetTemplateName(
  TransactionTemplate template,
  Iterable<TransactionTemplate> existing,
) {
  final name = template.name.trim().toLowerCase();
  if (name.isEmpty) throw StateError('Template name cannot be empty.');
  if (existing.any(
    (item) => item.id != template.id && item.name.trim().toLowerCase() == name,
  )) {
    throw StateError('A template with this name already exists.');
  }
}

List<String> _assetTransactionTemplateRow(
  TransactionTemplate template,
  Map<String, Account> accounts,
  Map<String, CurrencyDefinition> currencies,
) => TransactionTemplateCodec.encodeRow(
  template,
  accounts: accounts,
  currencies: currencies,
);

String _tableNameFromPath(String path) {
  final fileName = path.split('/').last;
  return fileName.endsWith('.csv')
      ? fileName.substring(0, fileName.length - 4)
      : fileName;
}

final _runtimeHeaders = Map.unmodifiable({
  for (final schema in RuntimeTableSchemas.all)
    schema.assetPath: schema.headers,
});

List<String> _runtimeAssetPaths(bool migrationAssistance) => [
  for (final schema in RuntimeTableSchemas.all)
    if (schema != RuntimeTableSchemas.transactionsToMigrate) schema.assetPath,
  if (migrationAssistance) RuntimeTableSchemas.transactionsToMigrate.assetPath,
];

String _dateString(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

Future<T> _loadTable<T>({
  required String tableName,
  required Future<T> Function() action,
}) async {
  try {
    return await action();
  } on DataLoadException {
    rethrow;
  } catch (error) {
    throw DataLoadException(
      tableName: tableName,
      message: error.toString(),
      cause: error,
    );
  }
}
