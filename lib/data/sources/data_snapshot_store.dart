import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_data_snapshot.dart';
import '../csv/csv.dart';
import '../models/models.dart';
import '../repositories/display_preference_manager.dart';
import '../repositories/data_validation_failure.dart';
import '../repositories/account_closure_validator.dart';
import '../table_schema.dart';

/// The complete runtime dataset cached in browser storage, so startup can
/// paint the entire app instantly while Sheets syncs in the background.
///
/// The record stores every runtime table as CSV using exactly the row
/// formats the Sheets write paths produce, and parses back through the
/// same model parsers the CSV data source uses — so a cached round trip is
/// equivalent to a fresh read.
class DataSnapshotRecord {
  DataSnapshotRecord({
    required this.schemaVersion,
    required this.savedAt,
    required this.dataSource,
    required Map<String, String> tables,
  }) : tables = Map.unmodifiable(tables);

  static const currentSchemaVersion = 1;

  /// Every runtime table the Sheets data source loads. The record is only
  /// valid when all of them are present.
  static const tableNames = <String>{
    'Accounts',
    'Categories',
    'Currencies',
    'DailyAccountBalances',
    'DailyExchangeRates',
    'DailyNetWorth',
    'DailyManualValuations',
    'DisplayPreferences',
    'Tags',
    'Transactions',
    'TransactionTemplates',
    'IncomeAllocations',
    'Achievements',
    'Metadata',
  };

  final int schemaVersion;
  final DateTime savedAt;
  final String dataSource;
  final Map<String, String> tables;

  factory DataSnapshotRecord.fromData(
    AppDataSnapshot data, {
    required String dataSource,
    DateTime? savedAt,
  }) {
    final currencies = data.currenciesById;
    final accountCurrencies = {
      for (final account in data.accounts) account.id: account.currencyId,
    };
    final usd = currencies['USD']!;

    String date(DateTime value) => _dateString(value);

    final tables = <String, String>{
      RuntimeTableSchemas.currencies.name: csv.encode([
        RuntimeTableSchemas.currencies.headers,
        for (final currency in data.currencies)
          [currency.id, currency.symbol, currency.decimalPlaces],
      ]),
      RuntimeTableSchemas.accounts.name: csv.encode([
        RuntimeTableSchemas.accounts.headers,
        for (final account in data.accounts)
          [
            account.id,
            account.name,
            account.accountType,
            account.currencyId,
            account.openingBalance.toMajorUnitsString(
              currencies[account.currencyId]!,
            ),
            date(account.openingDate),
            account.closingDate == null ? '' : date(account.closingDate!),
            account.usesManualValuations.toString().toUpperCase(),
            account.parentAccountId ?? '',
          ],
      ]),
      RuntimeTableSchemas.categories.name: csv.encode([
        RuntimeTableSchemas.categories.headers,
        for (final category in data.categories)
          [
            category.id,
            category.name,
            category.allowedTransactionTypes
                .map((type) => type.wireValue)
                .join(','),
          ],
      ]),
      RuntimeTableSchemas.tags.name: csv.encode([
        RuntimeTableSchemas.tags.headers,
        for (final tag in data.tags) [tag.id, tag.name],
      ]),
      RuntimeTableSchemas.displayPreferences.name: csv.encode([
        RuntimeTableSchemas.displayPreferences.headers,
        for (final preference in data.displayPreferences)
          [
            preference.entityType,
            preference.entityId,
            preference.displayOrder,
            preference.showInApp.toString().toUpperCase(),
            preference.showInEntryForms.toString().toUpperCase(),
          ],
      ]),
      RuntimeTableSchemas.transactionTemplates.name: csv.encode([
        RuntimeTableSchemas.transactionTemplates.headers,
        for (final template in data.transactionTemplates)
          TransactionTemplateCodec.encodeRow(
            template,
            accounts: data.accountsById,
            currencies: currencies,
          ),
      ]),
      RuntimeTableSchemas.transactions.name: csv.encode([
        RuntimeTableSchemas.transactions.headers,
        for (final transaction in data.transactions)
          RuntimeTableSchemas.transactions.headers
              .map(
                (header) =>
                    transactionToRow(
                      transaction,
                      currencies,
                      accountCurrencies,
                    )[header] ??
                    '',
              )
              .toList(),
      ]),
      RuntimeTableSchemas.dailyExchangeRates.name: csv.encode([
        RuntimeTableSchemas.dailyExchangeRates.headers,
        for (final rate in data.exchangeRates)
          [
            rate.id,
            date(rate.date),
            rate.currencyId,
            rate.rateToUsd.toString(),
            date(rate.sourceRateDate),
            rate.retrievedAt.toUtc().toIso8601String(),
          ],
      ]),
      RuntimeTableSchemas.dailyAccountBalances.name: csv.encode([
        RuntimeTableSchemas.dailyAccountBalances.headers,
        for (final balance in data.dailyAccountBalances)
          [
            balance.id,
            date(balance.date),
            balance.accountId,
            balance.balance.toMajorUnitsString(
              currencies[balance.balance.currencyId]!,
            ),
            balance.retrievedAt.toUtc().toIso8601String(),
          ],
      ]),
      RuntimeTableSchemas.dailyNetWorth.name: csv.encode([
        RuntimeTableSchemas.dailyNetWorth.headers,
        for (final netWorth in data.dailyNetWorth)
          [
            netWorth.id,
            date(netWorth.date),
            netWorth.amount.toMajorUnitsString(usd),
            netWorth.retrievedAt.toUtc().toIso8601String(),
          ],
      ]),
      RuntimeTableSchemas.dailyManualValuations.name: csv.encode([
        RuntimeTableSchemas.dailyManualValuations.headers,
        for (final valuation in data.dailyManualValuations)
          [
            valuation.id,
            date(valuation.date),
            valuation.accountId,
            valuation.value.toMajorUnitsString(
              currencies[valuation.value.currencyId]!,
            ),
          ],
      ]),
      RuntimeTableSchemas.incomeAllocations.name: csv.encode([
        RuntimeTableSchemas.incomeAllocations.headers,
        for (final allocation in data.incomeAllocations)
          [
            allocation.id,
            allocation.name,
            allocation.incomeCategoryId,
            allocation.incomeAccountId,
            allocation.transferCategoryId,
            allocation.expectedAmountPerIncome.toMajorUnitsString(
              currencies[accountCurrencies[allocation.incomeAccountId]]!,
            ),
            date(allocation.startDate),
            allocation.endDate == null ? '' : date(allocation.endDate!),
            allocation.createdAt.toUtc().toIso8601String(),
            allocation.updatedAt.toUtc().toIso8601String(),
          ],
      ]),
      RuntimeTableSchemas.achievements.name: csv.encode([
        RuntimeTableSchemas.achievements.headers,
        for (final achievement in data.achievements)
          [
            achievement.id,
            achievement.name,
            achievement.target.toMajorUnitsString(usd),
            achievement.earned.toString().toUpperCase(),
          ],
      ]),
      RuntimeTableSchemas.metadata.name: csv.encode([
        RuntimeTableSchemas.metadata.headers,
        for (final key in data.metadata.keys.toList()..sort())
          [key, data.metadata[key] ?? ''],
      ]),
    };
    return DataSnapshotRecord(
      schemaVersion: currentSchemaVersion,
      savedAt: (savedAt ?? DateTime.now()).toUtc(),
      dataSource: dataSource,
      tables: tables,
    );
  }

  /// Parses the cached tables back into a snapshot through the same
  /// pipeline the CSV data source uses. Throws when the cache is invalid;
  /// callers treat that as "no cache" and fall back.
  AppDataSnapshot toDataSnapshot() {
    String table(String name) => tables[name]!;

    final currencyList = ModelParsers.parseCurrencies(table('Currencies'));
    final currencyById = {
      for (final currency in currencyList) currency.id: currency,
    };
    final accountList = ModelParsers.parseAccounts(
      table('Accounts'),
      currencyById,
    );
    final accountById = {
      for (final account in accountList) account.id: account,
    };
    final categoryList = ModelParsers.parseCategories(table('Categories'));
    final categoryById = {
      for (final category in categoryList) category.id: category,
    };
    final tagList = ModelParsers.parseTags(table('Tags'));
    final tagById = {for (final tag in tagList) tag.id: tag};
    final transactionList = ModelParsers.parseTransactions(
      table('Transactions'),
      accounts: accountById,
      currencies: currencyById,
      categories: categoryById,
      tags: tagById,
    );
    final exchangeRateList = ModelParsers.parseExchangeRates(
      table('DailyExchangeRates'),
    );
    final dailyAccountBalanceList = ModelParsers.parseDailyAccountBalances(
      table('DailyAccountBalances'),
      accounts: accountById,
      currencies: currencyById,
    );
    final dailyNetWorthList = ModelParsers.parseDailyNetWorth(
      table('DailyNetWorth'),
      currencyById,
    );
    final dailyManualValuationList = ModelParsers.parseDailyManualValuations(
      table('DailyManualValuations'),
      accounts: accountById,
      currencies: currencyById,
    );
    final templateList = ModelParsers.parseTransactionTemplates(
      table('TransactionTemplates'),
      accounts: accountById,
      currencies: currencyById,
      categories: categoryById,
      tags: tagById,
    );
    final preferenceList = ModelParsers.parseDisplayPreferences(
      table('DisplayPreferences'),
    );
    final synchronizedPreferences = synchronizeDisplayPreferences(
      existing: preferenceList,
      accountIds: accountById.keys.toSet(),
      categoryIds: categoryById.keys.toSet(),
      tagIds: tagById.keys.toSet(),
    );
    final allocationList = ModelParsers.parseIncomeAllocations(
      table('IncomeAllocations'),
      accounts: accountById,
      currencies: currencyById,
      categories: categoryById,
    );
    final achievementList = ModelParsers.parseAchievements(
      table('Achievements'),
      currencies: currencyById,
    );
    final metadata = ModelParsers.parseMetadata(table('Metadata'));

    final snapshot = AppDataSnapshot(
      accounts: accountList,
      categories: categoryList,
      currencies: currencyList,
      tags: tagList,
      transactions: transactionList,
      exchangeRates: exchangeRateList,
      dailyAccountBalances: dailyAccountBalanceList,
      dailyNetWorth: dailyNetWorthList,
      dailyManualValuations: dailyManualValuationList,
      displayPreferences: synchronizedPreferences.preferences,
      transactionTemplates: templateList,
      incomeAllocations: allocationList,
      achievements: achievementList,
      achievementStartDate: ModelParsers.parseAchievementTrackingStartDate(
        metadata,
      ),
      metadata: metadata,
      dailyProcessedThrough: ModelParsers.parseDailyProcessedThrough(metadata),
    );
    final closureIssues = validateAccountClosures(snapshot);
    if (closureIssues.isNotEmpty) throw DataValidationFailure(closureIssues);
    return snapshot;
  }

  Map<String, dynamic> toJson() => {
    'schema_version': schemaVersion,
    'saved_at': savedAt.toUtc().toIso8601String(),
    'data_source': dataSource,
    'tables': tables,
  };

  factory DataSnapshotRecord.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['schema_version'];
    final savedAt = json['saved_at'];
    final dataSource = json['data_source'];
    final rawTables = json['tables'];
    if (schemaVersion is! int ||
        savedAt is! String ||
        dataSource is! String ||
        rawTables is! Map) {
      throw const FormatException('The data snapshot metadata is invalid.');
    }
    final tables = <String, String>{};
    for (final entry in rawTables.entries) {
      if (!tableNames.contains(entry.key.toString()) ||
          entry.value is! String) {
        throw const FormatException(
          'The data snapshot contains invalid tables.',
        );
      }
      tables[entry.key.toString()] = entry.value as String;
    }
    if (!tableNames.every(tables.containsKey)) {
      throw const FormatException('The data snapshot is missing tables.');
    }
    return DataSnapshotRecord(
      schemaVersion: schemaVersion,
      savedAt: DateTime.parse(savedAt).toUtc(),
      dataSource: dataSource,
      tables: tables,
    );
  }

  static String _dateString(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}

abstract interface class DataSnapshotStore {
  Future<DataSnapshotRecord?> read();

  Future<void> write(DataSnapshotRecord record);

  Future<void> clear();
}

class SharedPreferencesDataSnapshotStore implements DataSnapshotStore {
  SharedPreferencesDataSnapshotStore({this.preferences});

  static const storageKey = 'accountable.data_snapshot.v1';
  final SharedPreferencesAsync? preferences;

  SharedPreferencesAsync get _preferences =>
      preferences ?? SharedPreferencesAsync();

  @override
  Future<DataSnapshotRecord?> read() async {
    try {
      final encoded = await _preferences.getString(storageKey);
      if (encoded == null) return null;
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) return null;
      final record = DataSnapshotRecord.fromJson(
        decoded.cast<String, dynamic>(),
      );
      return record.schemaVersion == DataSnapshotRecord.currentSchemaVersion
          ? record
          : null;
    } on StateError {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(DataSnapshotRecord record) async {
    try {
      await _preferences.setString(storageKey, jsonEncode(record.toJson()));
    } on StateError {
      // Browser storage is unavailable in Flutter's non-browser test VM.
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _preferences.remove(storageKey);
    } on StateError {
      // Browser storage is unavailable in Flutter's non-browser test VM.
    }
  }
}
