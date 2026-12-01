import 'package:decimal/decimal.dart';

import '../models/models.dart';
import '../account_relationships.dart';
import '../repositories/data_validation_failure.dart';
import 'csv_table.dart';
import 'model_parse_result.dart';
import 'parse_helpers.dart';

class ModelParsers {
  const ModelParsers._();

  static ModelParseResult<T> _parseRows<T>(
    String source, {
    required String tableName,
    required T Function(Map<String, String> row) parseRow,
    T Function(Map<String, String> row, int rowNumber)? parseRowWithRowNumber,
    required Iterable<String> Function(T value) keysOf,
    String? requiredHeader,
  }) {
    final table = CsvTable.parse(source, tableName: tableName);
    if (requiredHeader != null && !table.headers.contains(requiredHeader)) {
      throw FormatException(
        '$tableName is missing the $requiredHeader column.',
      );
    }
    final values = <T>[];
    final issues = <DataValidationIssue>[];
    final firstRowByKey = <String, int>{};
    for (var index = 0; index < table.rows.length; index++) {
      try {
        final value = parseRowWithRowNumber == null
            ? parseRow(table.rows[index])
            : parseRowWithRowNumber(table.rows[index], table.rowNumbers[index]);
        for (final key in keysOf(value)) {
          final firstRow = firstRowByKey[key];
          if (firstRow != null) {
            issues.add(
              DataValidationIssue(
                table: tableName,
                row: table.rowNumbers[index],
                field: 'key',
                message: 'Duplicate key in $tableName: $key.',
                technicalDetails:
                    'Duplicate key "$key" on rows $firstRow and ${table.rowNumbers[index]}.',
              ),
            );
          } else {
            firstRowByKey[key] = table.rowNumbers[index];
          }
        }
        values.add(value);
      } catch (error) {
        issues.add(
          DataValidationIssue(
            table: tableName,
            row: table.rowNumbers[index],
            message: _friendlyParseMessage(error),
            technicalDetails: error.toString(),
          ),
        );
      }
    }
    return ModelParseResult(values: values, issues: issues);
  }

  static String _friendlyParseMessage(Object error) {
    final message = error.toString();
    final separator = message.indexOf(': ');
    return separator < 0 ? message : message.substring(separator + 2);
  }

  static ModelParseResult<CurrencyDefinition> parseCurrenciesWithIssues(
    String source,
  ) => _parseRows(
    source,
    tableName: 'Currencies',
    parseRow: CurrencyDefinition.fromRow,
    keysOf: (value) => ['id:${value.id}'],
  );

  static ModelParseResult<Account> parseAccountsWithIssues(
    String source,
    Map<String, CurrencyDefinition> currencies,
  ) {
    final result = _parseRows(
      source,
      tableName: 'Accounts',
      parseRow: (row) => _parseAccountRow(row, currencies),
      keysOf: (value) => ['id:${value.id}'],
      requiredHeader: 'parent_account_id',
    );
    if (result.issues.isNotEmpty) return result;
    return ModelParseResult(
      values: result.values,
      issues: [
        for (final message in _accountRelationshipErrors(result.values))
          DataValidationIssue(
            table: 'Accounts',
            field: 'parent_account_id',
            message: message,
          ),
      ],
    );
  }

  static ModelParseResult<Category> parseCategoriesWithIssues(String source) =>
      _parseRows(
        source,
        tableName: 'Categories',
        parseRow: _parseCategoryRow,
        keysOf: (value) => ['id:${value.id}'],
      );

  static ModelParseResult<Tag> parseTagsWithIssues(String source) => _parseRows(
    source,
    tableName: 'Tags',
    parseRow: _parseTagRow,
    keysOf: (value) => ['id:${value.id}'],
  );

  static ModelParseResult<DisplayPreference> parseDisplayPreferencesWithIssues(
    String source,
  ) => _parseRows(
    source,
    tableName: 'DisplayPreferences',
    parseRow: _parseDisplayPreferenceRow,
    keysOf: (value) => ['${value.entityType}:${value.entityId}'],
  );

  static ModelParseResult<Transaction> parseTransactionsWithIssues(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    Map<String, Category>? categories,
    Map<String, Tag>? tags,
  }) => _parseRows(
    source,
    tableName: 'Transactions',
    parseRow: (row) => _parseTransactionRow(
      row,
      accounts: accounts,
      currencies: currencies,
      categories: categories,
      tags: tags,
    ),
    keysOf: (value) => ['id:${value.id}'],
  );

  static ModelParseResult<Transaction> parseMigrationTransactionsWithIssues(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    Map<String, Category>? categories,
    Map<String, Tag>? tags,
  }) => _parseRows(
    source,
    tableName: 'TransactionsToMigrate',
    parseRow: (row) => _parseTransactionRow(
      row,
      accounts: accounts,
      currencies: currencies,
      categories: categories,
      tags: tags,
      tableName: 'TransactionsToMigrate',
      migrationRowNumber: 1,
    ),
    parseRowWithRowNumber: (row, rowNumber) => _parseTransactionRow(
      row,
      accounts: accounts,
      currencies: currencies,
      categories: categories,
      tags: tags,
      tableName: 'TransactionsToMigrate',
      migrationRowNumber: rowNumber,
    ),
    keysOf: (value) => ['id:${value.id}'],
  );

  static List<Transaction> parseMigrationTransactions(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    Map<String, Category>? categories,
    Map<String, Tag>? tags,
  }) {
    final table = CsvTable.parse(source, tableName: 'TransactionsToMigrate');
    return [
      for (var index = 0; index < table.rows.length; index++)
        _parseTransactionRow(
          table.rows[index],
          accounts: accounts,
          currencies: currencies,
          categories: categories,
          tags: tags,
          tableName: 'TransactionsToMigrate',
          migrationRowNumber: table.rowNumbers[index],
        ),
    ];
  }

  static ModelParseResult<ExchangeRate> parseExchangeRatesWithIssues(
    String source,
  ) => _parseRows(
    source,
    tableName: 'DailyExchangeRates',
    parseRow: _parseExchangeRateRow,
    keysOf: (value) => ['id:${value.id}'],
  );

  static ModelParseResult<DailyAccountBalance>
  parseDailyAccountBalancesWithIssues(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) => _parseRows(
    source,
    tableName: 'DailyAccountBalances',
    parseRow: (row) => _parseDailyAccountBalanceRow(
      row,
      accounts: accounts,
      currencies: currencies,
    ),
    keysOf: (value) => ['id:${value.id}'],
  );

  static ModelParseResult<DailyNetWorth> parseDailyNetWorthWithIssues(
    String source,
    Map<String, CurrencyDefinition> currencies,
  ) => _parseRows(
    source,
    tableName: 'DailyNetWorth',
    parseRow: (row) => _parseDailyNetWorthRow(row, currencies),
    keysOf: (value) => ['id:${value.id}'],
  );

  static ModelParseResult<DailyManualValuation>
  parseDailyManualValuationsWithIssues(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) => _parseRows(
    source,
    tableName: 'DailyManualValuations',
    parseRow: (row) => _parseDailyManualValuationRow(
      row,
      accounts: accounts,
      currencies: currencies,
    ),
    keysOf: (value) => [
      'id:${value.id}',
      'account-date:${value.accountId}:${_dateString(value.date)}',
    ],
  );

  static List<CurrencyDefinition> parseCurrencies(String source) {
    final table = CsvTable.parse(source, tableName: 'Currencies');
    return _uniqueById(
      table.rows.map(CurrencyDefinition.fromRow),
      (currency) => currency.id,
      table.tableName,
    );
  }

  static List<Account> parseAccounts(
    String source,
    Map<String, CurrencyDefinition> currencies,
  ) {
    final table = CsvTable.parse(source, tableName: 'Accounts');
    if (!table.headers.contains('parent_account_id')) {
      throw const FormatException(
        'Accounts is missing the parent_account_id column.',
      );
    }
    final accounts = _uniqueById(
      table.rows.map((row) => _parseAccountRow(row, currencies)),
      (account) => account.id,
      table.tableName,
    );
    final errors = _accountRelationshipErrors(accounts).toList();
    if (errors.isNotEmpty) throw FormatException(errors.join(' '));
    return accounts;
  }

  static Iterable<String> _accountRelationshipErrors(
    List<Account> accounts,
  ) sync* {
    final byId = {for (final account in accounts) account.id: account};
    for (final vault in accounts) {
      final parentId = vault.parentAccountId;
      if (parentId == null) continue;
      final parent = byId[parentId];
      final label = 'Vault ${vault.id}';
      if (parent == null) {
        yield '$label references unknown parent account $parentId.';
      } else if (parent.parentAccountId != null) {
        yield '$label must have a physical parent account (no nesting or self-parenting).';
      } else if (!vault.isLedgerAccount || !parent.isLedgerAccount) {
        yield '$label and its parent must both be ledger accounts.';
      } else if (vault.currencyId != parent.currencyId ||
          vault.accountTypeKind != parent.accountTypeKind) {
        yield '$label must match its parent’s currency and account type.';
      } else if (vault.openingDate.isBefore(parent.openingDate) ||
          (parent.closingDate != null &&
              (vault.closingDate == null ||
                  vault.closingDate!.isAfter(parent.closingDate!)))) {
        yield '$label must open and close within its parent’s lifetime.';
      } else if (vault.openingBalance.minorUnits != 0) {
        yield '$label must have opening_balance 0; fund it with a transfer.';
      }
    }
  }

  static List<Category> parseCategories(String source) {
    final table = CsvTable.parse(source, tableName: 'Categories');
    return _uniqueById(
      table.rows.map((row) {
        return _parseCategoryRow(row);
      }),
      (category) => category.id,
      table.tableName,
    );
  }

  static List<Tag> parseTags(String source) {
    final table = CsvTable.parse(source, tableName: 'Tags');
    return _uniqueById(
      table.rows.map(_parseTagRow),
      (tag) => tag.id,
      table.tableName,
    );
  }

  static List<DisplayPreference> parseDisplayPreferences(String source) {
    final table = CsvTable.parse(source, tableName: 'DisplayPreferences');
    return table.rows.map(_parseDisplayPreferenceRow).toList();
  }

  static List<IncomeAllocation> parseIncomeAllocations(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    required Map<String, Category> categories,
  }) {
    final table = CsvTable.parse(source, tableName: 'IncomeAllocations');
    final allocations = table.rows.map((row) {
      final incomeAccountId = requiredValue(row, 'income_account_id');
      final transferCategoryId = requiredValue(row, 'transfer_category_id');
      final incomeAccount = accounts[incomeAccountId];
      if (incomeAccount == null) {
        throw FormatException(
          'Income allocation references an unknown income account.',
        );
      }
      final incomeCategory =
          categories[requiredValue(row, 'income_category_id')];
      if (incomeCategory == null ||
          !incomeCategory.allowedTransactionTypes.contains(
            TransactionType.income,
          )) {
        throw FormatException(
          'Income allocation income category must allow income.',
        );
      }
      final transferCategory = categories[transferCategoryId];
      if (transferCategory == null ||
          !transferCategory.allowedTransactionTypes.contains(
            TransactionType.transfer,
          )) {
        throw FormatException(
          'Income allocation transfer category must allow transfers.',
        );
      }
      return IncomeAllocation(
        id: requiredValue(row, 'allocation_id'),
        name: requiredValue(row, 'name'),
        incomeCategoryId: requiredValue(row, 'income_category_id'),
        incomeAccountId: incomeAccountId,
        transferCategoryId: transferCategoryId,
        expectedAmountPerIncome: Money.fromMajorUnits(
          value: requiredValue(row, 'expected_amount_per_income'),
          currency: _currency(currencies, incomeAccount.currencyId),
        ),
        startDate: parseDateOnly(
          requiredValue(row, 'start_date'),
          fieldName: 'start_date',
        ),
        endDate: _optionalDate(row, 'end_date'),
        createdAt: parseUtcTimestamp(
          requiredValue(row, 'created_at'),
          fieldName: 'created_at',
        ),
        updatedAt: parseUtcTimestamp(
          requiredValue(row, 'updated_at'),
          fieldName: 'updated_at',
        ),
      );
    }).toList();
    final keys = <String>{};
    for (final allocation in allocations) {
      final key =
          '${allocation.incomeCategoryId}:${allocation.incomeAccountId}:${allocation.transferCategoryId}';
      if (!keys.add(key)) {
        throw FormatException(
          'Duplicate income allocation transfer category for $key.',
        );
      }
    }
    return _uniqueById(
      allocations,
      (allocation) => allocation.id,
      table.tableName,
    );
  }

  static ModelParseResult<NetWorthAchievement> parseAchievementsWithIssues(
    String source, {
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final table = CsvTable.parse(source, tableName: 'Achievements');
    final result = _parseRows(
      source,
      tableName: 'Achievements',
      parseRow: (row) => _parseAchievementRow(row, currencies),
      keysOf: (achievement) => [
        'id:${achievement.id}',
        'target:${achievement.target.minorUnits}',
      ],
    );
    final issues = [...result.issues];
    int? previousTarget;
    for (var index = 0; index < table.rows.length; index++) {
      final row = table.rows[index];
      final rawTarget = optionalValue(row, 'target_usd');
      final parsedTarget = rawTarget == null ? null : num.tryParse(rawTarget);
      if (parsedTarget == null) continue;
      try {
        final target = Money.fromMajorUnits(
          value: rawTarget!,
          currency: _currency(currencies, 'USD'),
        );
        if (previousTarget != null && target.minorUnits <= previousTarget) {
          issues.add(
            DataValidationIssue(
              table: 'Achievements',
              row: table.rowNumbers[index],
              field: 'target_usd',
              message: 'Achievement targets must be unique and ascending.',
            ),
          );
        }
        previousTarget = target.minorUnits;
      } on FormatException {
        // The row-level parse result already contains the precise parse issue.
      }
    }
    return ModelParseResult(values: result.values, issues: issues);
  }

  static List<NetWorthAchievement> parseAchievements(
    String source, {
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final result = parseAchievementsWithIssues(source, currencies: currencies);
    if (result.issues.isNotEmpty) {
      throw FormatException(
        result.issues.map((issue) => issue.message).join(' '),
      );
    }
    return result.values;
  }

  static Map<String, String> parseMetadata(String source) {
    final table = CsvTable.parse(source, tableName: 'Metadata');
    if (table.headers.length != 2 ||
        table.headers[0] != 'metadata_key' ||
        table.headers[1] != 'metadata_value') {
      throw const FormatException(
        'Metadata must have metadata_key and metadata_value headers.',
      );
    }
    final values = <String, String>{};
    for (final row in table.rows) {
      final key = requiredValue(row, 'metadata_key');
      if (values.containsKey(key)) {
        throw FormatException('Metadata contains duplicate key: $key.');
      }
      final value = optionalValue(row, 'metadata_value') ?? '';
      if ((key == dailyProcessedThroughMetadataKey ||
              key == achievementTrackingStartDateMetadataKey) &&
          value.isNotEmpty) {
        parseDateOnly(value, fieldName: key);
      }
      values[key] = value;
    }
    return Map.unmodifiable(values);
  }

  static DateTime? parseDailyProcessedThrough(Map<String, String> metadata) {
    final value = metadata[dailyProcessedThroughMetadataKey]?.trim();
    if (value == null || value.isEmpty) return null;
    return parseDateOnly(value, fieldName: dailyProcessedThroughMetadataKey);
  }

  static DateTime parseAchievementTrackingStartDate(
    Map<String, String> metadata,
  ) {
    final value = metadata[achievementTrackingStartDateMetadataKey]?.trim();
    if (value == null || value.isEmpty) {
      throw const FormatException(
        'Metadata is missing $achievementTrackingStartDateMetadataKey.',
      );
    }
    return parseDateOnly(
      value,
      fieldName: achievementTrackingStartDateMetadataKey,
    );
  }

  static NetWorthAchievement _parseAchievementRow(
    Map<String, String> row,
    Map<String, CurrencyDefinition> currencies,
  ) => NetWorthAchievement(
    id: requiredValue(row, 'achievement_id'),
    name: requiredValue(row, 'name'),
    target: Money.fromMajorUnits(
      value: requiredValue(row, 'target_usd'),
      currency: _currency(currencies, 'USD'),
    ),
    earned: _parseBoolean(requiredValue(row, 'earned'), fieldName: 'earned'),
  );

  static List<TransactionTemplate> parseTransactionTemplates(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    Map<String, Category>? categories,
    Map<String, Tag>? tags,
  }) {
    final table = CsvTable.parse(source, tableName: 'TransactionTemplates');
    return _uniqueById(
      table.rows.map((row) {
        List<TemplateOption<T>> parseValues<T>(
          String field,
          T Function(String value) parseValue,
        ) => [
          for (final option in parseTemplateOptions(
            optionalValue(row, field) ?? '',
            fieldName: field,
          ))
            TemplateOption(
              value: parseValue(option.value),
              isDefault: option.isDefault,
            ),
        ];

        List<TemplateOption<String>> parseIds(String field) =>
            parseValues(field, (value) => value);

        final dateOptions = parseValues(
          'date',
          (value) => parseDateOnly(value, fieldName: 'date'),
        );
        final descriptionOptions =
            TransactionTemplateCodec.parseDescriptionOptions(
              optionalValue(row, 'description'),
            );
        final categoryOptions = parseIds('category');
        final tagOptions = parseIds('tag');
        final sourceAccountOptions = parseIds('source_account_id');
        final destinationAccountOptions = parseIds('dest_account_id');
        for (final option in [
          ...sourceAccountOptions,
          ...destinationAccountOptions,
        ]) {
          if (!accounts.containsKey(option.value)) {
            throw FormatException(
              'Template references unknown account: ${option.value}.',
            );
          }
        }

        final type = TransactionTypeWireValue.parse(
          requiredValue(row, 'transaction_type'),
        );
        if (categories != null) {
          for (final option in categoryOptions) {
            final category = categories[option.value];
            if (category == null ||
                !category.allowedTransactionTypes.contains(type)) {
              throw FormatException(
                'Template category is missing or incompatible: ${option.value}.',
              );
            }
          }
        }
        if (tags != null) {
          for (final option in tagOptions) {
            if (!tags.containsKey(option.value)) {
              throw FormatException(
                'Template references unknown tag: ${option.value}.',
              );
            }
          }
        }

        final sourceAmountOptions = parseIds('source_amount');
        final destinationAmountOptions = parseIds('dest_amount');
        final typeRules = transactionTypeRules[type]!;
        if (!typeRules.sourceRequired &&
            (sourceAccountOptions.isNotEmpty ||
                sourceAmountOptions.isNotEmpty)) {
          throw FormatException(
            '${type.wireValue} templates cannot contain source account or amount options.',
          );
        }
        if (!typeRules.destinationRequired &&
            (destinationAccountOptions.isNotEmpty ||
                destinationAmountOptions.isNotEmpty)) {
          throw FormatException(
            '${type.wireValue} templates cannot contain destination account or amount options.',
          );
        }
        final allAccountOptions = [
          ...sourceAccountOptions,
          ...destinationAccountOptions,
        ];
        for (final amountOption in [
          ...sourceAmountOptions,
          ...destinationAmountOptions,
        ]) {
          final decimal = Decimal.tryParse(amountOption.value);
          if (decimal == null || decimal < Decimal.zero) {
            throw FormatException(
              'Invalid template amount: ${amountOption.value}.',
            );
          }
          for (final accountOption in allAccountOptions) {
            final account = accounts[accountOption.value]!;
            Money.fromMajorUnits(
              value: amountOption.value,
              currency: _currency(currencies, account.currencyId),
            );
          }
        }

        final sourceAccountId = defaultOrOnlyTemplateOption(
          sourceAccountOptions,
        );
        final destinationAccountId = defaultOrOnlyTemplateOption(
          destinationAccountOptions,
        );
        Money? amountFor(
          List<TemplateOption<String>> options,
          String? accountId,
        ) {
          final value = defaultOrOnlyTemplateOption(options);
          if (value == null || accountId == null) return null;
          final account = accounts[accountId]!;
          return Money.fromMajorUnits(
            value: value,
            currency: _currency(currencies, account.currencyId),
          );
        }

        final createdAt = parseUtcTimestamp(
          requiredValue(row, 'created_at'),
          fieldName: 'created_at',
        );
        return TransactionTemplate(
          id: requiredValue(row, 'template_id'),
          name: requiredValue(row, 'name'),
          type: type,
          date: defaultOrOnlyTemplateOption(dateOptions),
          dateOptions: dateOptions,
          description: defaultOrOnlyTemplateOption(descriptionOptions),
          descriptionOptions: descriptionOptions,
          categoryId: defaultOrOnlyTemplateOption(categoryOptions),
          categoryOptions: categoryOptions,
          tagId: defaultOrOnlyTemplateOption(tagOptions),
          tagOptions: tagOptions,
          sourceAccountId: sourceAccountId,
          sourceAccountOptions: sourceAccountOptions,
          sourceAmount: amountFor(sourceAmountOptions, sourceAccountId),
          sourceAmountOptions: sourceAmountOptions,
          destinationAccountId: destinationAccountId,
          destinationAccountOptions: destinationAccountOptions,
          destinationAmount: amountFor(
            destinationAmountOptions,
            destinationAccountId,
          ),
          destinationAmountOptions: destinationAmountOptions,
          isFavorite: optionalValue(row, 'is_favorite') == null
              ? false
              : _parseBoolean(
                  requiredValue(row, 'is_favorite'),
                  fieldName: 'is_favorite',
                ),
          createdAt: createdAt,
          updatedAt: parseUtcTimestamp(
            requiredValue(row, 'updated_at'),
            fieldName: 'updated_at',
          ),
        );
      }),
      (template) => template.id,
      table.tableName,
    );
  }

  static List<Transaction> parseTransactions(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    Map<String, Category>? categories,
    Map<String, Tag>? tags,
    String tableName = 'Transactions',
    int migrationRowNumber = 0,
  }) {
    final table = CsvTable.parse(source, tableName: tableName);
    return _uniqueById(
      table.rows.map(
        (row) => _parseTransactionRow(
          row,
          accounts: accounts,
          currencies: currencies,
          categories: categories,
          tags: tags,
          tableName: tableName,
          migrationRowNumber: migrationRowNumber,
        ),
      ),
      (transaction) => transaction.id,
      table.tableName,
    );
  }

  static List<ExchangeRate> parseExchangeRates(String source) {
    final table = CsvTable.parse(source, tableName: 'DailyExchangeRates');
    return _uniqueById(
      table.rows.map(_parseExchangeRateRow),
      (rate) => rate.id,
      table.tableName,
    );
  }

  static List<DailyAccountBalance> parseDailyAccountBalances(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final table = CsvTable.parse(source, tableName: 'DailyAccountBalances');
    return _uniqueById(
      table.rows.map(
        (row) => _parseDailyAccountBalanceRow(
          row,
          accounts: accounts,
          currencies: currencies,
        ),
      ),
      (balance) => balance.id,
      table.tableName,
    );
  }

  static List<DailyManualValuation> parseDailyManualValuations(
    String source, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final table = CsvTable.parse(source, tableName: 'DailyManualValuations');
    final valuations = table.rows
        .map(
          (row) => _parseDailyManualValuationRow(
            row,
            accounts: accounts,
            currencies: currencies,
          ),
        )
        .toList();
    final accountDates = <String>{};
    for (final valuation in valuations) {
      final key = '${valuation.accountId}:${_dateString(valuation.date)}';
      if (!accountDates.add(key)) {
        throw FormatException(
          'Duplicate valuation for ${valuation.accountId} on '
          '${_dateString(valuation.date)}.',
        );
      }
    }
    return _uniqueById(
      valuations,
      (valuation) => valuation.id,
      table.tableName,
    );
  }

  static List<DailyNetWorth> parseDailyNetWorth(
    String source,
    Map<String, CurrencyDefinition> currencies,
  ) {
    final table = CsvTable.parse(source, tableName: 'DailyNetWorth');
    return _uniqueById(
      table.rows.map((row) => _parseDailyNetWorthRow(row, currencies)),
      (netWorth) => netWorth.id,
      table.tableName,
    );
  }

  static Account _parseAccountRow(
    Map<String, String> row,
    Map<String, CurrencyDefinition> currencies,
  ) {
    final currencyId = requiredValue(row, 'currency');
    final currency = _currency(currencies, currencyId);
    final accountType = requiredValue(row, 'account_type');
    final accountTypeKind = AccountType.parse(accountType);
    final usesManualValuations = _parseBoolean(
      requiredValue(row, 'uses_manual_valuations'),
      fieldName: 'uses_manual_valuations',
    );
    if (usesManualValuations &&
        accountTypeKind != AccountType.asset &&
        accountTypeKind != AccountType.liability) {
      throw FormatException(
        'Only asset and liability accounts can use manual valuations.',
      );
    }
    final openingBalance = Money.fromMajorUnits(
      value: requiredValue(row, 'opening_balance'),
      currency: currency,
    );
    final openingDate = parseDateOnly(
      requiredValue(row, 'opening_date'),
      fieldName: 'opening_date',
    );
    final closingDate = _optionalDate(row, 'closing_date');
    if (closingDate != null && closingDate.isBefore(openingDate)) {
      throw FormatException('closing_date cannot be before opening_date.');
    }
    if (usesManualValuations && openingBalance.minorUnits != 0) {
      throw FormatException(
        'Manual valuation accounts must have opening_balance 0.',
      );
    }
    return Account(
      id: requiredValue(row, 'account_id'),
      name: requiredValue(row, 'name'),
      accountType: accountType,
      currencyId: currencyId,
      openingBalance: openingBalance,
      openingDate: openingDate,
      closingDate: closingDate,
      usesManualValuations: usesManualValuations,
      parentAccountId: optionalValue(row, 'parent_account_id'),
    );
  }

  static Category _parseCategoryRow(Map<String, String> row) {
    final rawTypes = optionalValue(row, 'allowed_transaction_types');
    final types = rawTypes == null
        ? <TransactionType>{}
        : rawTypes
              .split(',')
              .where((value) => value.trim().isNotEmpty)
              .map(TransactionTypeWireValue.parse)
              .toSet();
    return Category(
      id: requiredValue(row, 'category_id'),
      name: requiredValue(row, 'category_name'),
      allowedTransactionTypes: Set.unmodifiable(types),
    );
  }

  static Tag _parseTagRow(Map<String, String> row) => Tag(
    id: requiredValue(row, 'tag_id'),
    name: requiredValue(row, 'tag_name'),
  );

  static DisplayPreference _parseDisplayPreferenceRow(Map<String, String> row) {
    final showInApp = _parseBoolean(
      requiredValue(row, 'show_in_app'),
      fieldName: 'show_in_app',
    );
    final showInEntryForms = _parseBoolean(
      requiredValue(row, 'show_in_entry_forms'),
      fieldName: 'show_in_entry_forms',
    );
    if (!showInApp && showInEntryForms) {
      throw FormatException(
        'show_in_entry_forms cannot be TRUE when show_in_app is FALSE.',
      );
    }
    final entityType = requiredValue(row, 'entity_type');
    if (!const {'account', 'category', 'tag'}.contains(entityType)) {
      throw FormatException('Unsupported entity_type: $entityType.');
    }
    return DisplayPreference(
      entityType: entityType,
      entityId: requiredValue(row, 'entity_id'),
      displayOrder: int.parse(requiredValue(row, 'display_order')),
      showInApp: showInApp,
      showInEntryForms: showInEntryForms,
    );
  }

  static Transaction _parseTransactionRow(
    Map<String, String> row, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
    Map<String, Category>? categories,
    Map<String, Tag>? tags,
    String tableName = 'Transactions',
    int migrationRowNumber = 0,
  }) {
    final sourceAccountId = optionalValue(row, 'source_account_id');
    final destinationAccountId = optionalValue(row, 'dest_account_id');
    final sourceAmount = _optionalAmount(
      row,
      amountField: 'source_amount',
      accountId: sourceAccountId,
      accounts: accounts,
      currencies: currencies,
    );
    final destinationAmount = _optionalAmount(
      row,
      amountField: 'dest_amount',
      accountId: destinationAccountId,
      accounts: accounts,
      currencies: currencies,
    );
    final date = parseDateOnly(requiredValue(row, 'date'), fieldName: 'date');
    final optionalId = optionalValue(row, 'transaction_id');
    final optionalCreatedAt = optionalValue(row, 'created_at');
    final migrationRow = tableName == 'TransactionsToMigrate';
    final transaction = Transaction(
      id:
          optionalId ??
          (migrationRow
              ? 'migration-pending-$migrationRowNumber'
              : requiredValue(row, 'transaction_id')),
      createdAt: optionalCreatedAt == null && migrationRow
          ? date.add(Duration(microseconds: migrationRowNumber))
          : parseUtcTimestamp(
              optionalCreatedAt ?? requiredValue(row, 'created_at'),
              fieldName: 'created_at',
            ),
      date: date,
      type: TransactionTypeWireValue.parse(
        requiredValue(row, 'transaction_type'),
      ),
      sourceAmount: sourceAmount,
      sourceAccountId: sourceAccountId,
      destinationAmount: destinationAmount,
      destinationAccountId: destinationAccountId,
      categoryId: optionalValue(row, 'category'),
      tagId: optionalValue(row, 'tag'),
      description: optionalValue(row, 'description') ?? '',
    );
    final validationErrors = transaction.validate();
    final internalTransferError = validateInternalTransfer(
      transaction,
      accounts,
    );
    if (internalTransferError != null) {
      validationErrors.add(internalTransferError);
    }
    if (categories != null && transaction.categoryId != null) {
      final category = categories[transaction.categoryId];
      if (category == null) {
        validationErrors.add('Unknown category: ${transaction.categoryId}.');
      } else if (!category.allowedTransactionTypes.contains(transaction.type)) {
        validationErrors.add(
          'Category ${transaction.categoryId} is not allowed for '
          '${transaction.type.wireValue} transactions.',
        );
      }
    }
    if (tags != null &&
        transaction.tagId != null &&
        !tags.containsKey(transaction.tagId)) {
      validationErrors.add('Unknown tag: ${transaction.tagId}.');
    }
    for (final accountId in [
      transaction.sourceAccountId,
      transaction.destinationAccountId,
    ]) {
      if (accountId == null) continue;
      final account = accounts[accountId];
      if (account != null && !_accountIsActiveOn(account, transaction.date)) {
        validationErrors.add(
          'Transaction date is outside account $accountId lifetime.',
        );
      }
    }
    if (validationErrors.isNotEmpty) {
      throw FormatException(
        'Invalid transaction ${transaction.id}: ${validationErrors.join(' ')}',
      );
    }
    return transaction;
  }

  static ExchangeRate _parseExchangeRateRow(Map<String, String> row) =>
      ExchangeRate(
        id: requiredValue(row, 'rate_id'),
        date: parseDateOnly(
          requiredValue(row, 'rate_date'),
          fieldName: 'rate_date',
        ),
        currencyId: requiredValue(row, 'currency'),
        rateToUsd: Decimal.parse(requiredValue(row, 'rate_to_usd')),
        sourceRateDate: parseDateOnly(
          optionalValue(row, 'source_rate_date') ??
              requiredValue(row, 'rate_date'),
          fieldName: 'source_rate_date',
        ),
        retrievedAt: parseUtcTimestamp(
          requiredValue(row, 'retrieved_at'),
          fieldName: 'retrieved_at',
        ),
      );

  static DailyAccountBalance _parseDailyAccountBalanceRow(
    Map<String, String> row, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final accountId = requiredValue(row, 'account_id');
    final account = accounts[accountId];
    if (account == null) {
      throw FormatException(
        'DailyAccountBalances references unknown account: $accountId.',
      );
    }
    return DailyAccountBalance(
      id: requiredValue(row, 'balance_id'),
      date: parseDateOnly(
        requiredValue(row, 'balance_date'),
        fieldName: 'balance_date',
      ),
      accountId: accountId,
      balance: Money.fromMajorUnits(
        value: requiredValue(row, 'balance'),
        currency: _currency(currencies, account.currencyId),
      ),
      retrievedAt: parseUtcTimestamp(
        requiredValue(row, 'retrieved_at'),
        fieldName: 'retrieved_at',
      ),
    );
  }

  static DailyManualValuation _parseDailyManualValuationRow(
    Map<String, String> row, {
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final accountId = requiredValue(row, 'account_id');
    final account = accounts[accountId];
    if (account == null) {
      throw FormatException(
        'DailyManualValuations references unknown account: $accountId.',
      );
    }
    if (!account.isValuationAccount) {
      throw FormatException(
        'DailyManualValuations references non-valuation account: $accountId.',
      );
    }
    return DailyManualValuation(
      id: requiredValue(row, 'valuation_id'),
      date: parseDateOnly(requiredValue(row, 'date'), fieldName: 'date'),
      accountId: accountId,
      value: Money.fromMajorUnits(
        value: requiredValue(row, 'value'),
        currency: _currency(currencies, account.currencyId),
      ),
    );
  }

  static DailyNetWorth _parseDailyNetWorthRow(
    Map<String, String> row,
    Map<String, CurrencyDefinition> currencies,
  ) => DailyNetWorth(
    id: requiredValue(row, 'net_worth_id'),
    date: parseDateOnly(
      requiredValue(row, 'net_worth_date'),
      fieldName: 'net_worth_date',
    ),
    amount: Money.fromMajorUnits(
      value: requiredValue(row, 'amount'),
      currency: _currency(currencies, 'USD'),
    ),
    retrievedAt: parseUtcTimestamp(
      requiredValue(row, 'retrieved_at'),
      fieldName: 'retrieved_at',
    ),
  );

  static Money? _optionalAmount(
    Map<String, String> row, {
    required String amountField,
    required String? accountId,
    required Map<String, Account> accounts,
    required Map<String, CurrencyDefinition> currencies,
  }) {
    final rawAmount = optionalValue(row, amountField);
    if (rawAmount == null && accountId == null) {
      return null;
    }
    if (rawAmount == null || accountId == null) {
      throw FormatException(
        '$amountField and its account must either both be present or both be empty.',
      );
    }

    final account = accounts[accountId];
    if (account == null) {
      throw FormatException(
        'Transaction references unknown account: $accountId.',
      );
    }
    return Money.fromMajorUnits(
      value: rawAmount,
      currency: _currency(currencies, account.currencyId),
    );
  }

  static String _dateString(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static bool _accountIsActiveOn(Account account, DateTime date) {
    final transactionDate = DateTime.utc(date.year, date.month, date.day);
    final openingDate = DateTime.utc(
      account.openingDate.year,
      account.openingDate.month,
      account.openingDate.day,
    );
    final closingDate = account.closingDate == null
        ? null
        : DateTime.utc(
            account.closingDate!.year,
            account.closingDate!.month,
            account.closingDate!.day,
          );
    return !transactionDate.isBefore(openingDate) &&
        (closingDate == null || !transactionDate.isAfter(closingDate));
  }

  static bool _parseBoolean(String value, {required String fieldName}) {
    switch (value.trim().toUpperCase()) {
      case 'TRUE':
        return true;
      case 'FALSE':
        return false;
      default:
        throw FormatException('Invalid boolean in $fieldName: $value.');
    }
  }

  static DateTime? _optionalDate(Map<String, String> row, String fieldName) {
    final value = optionalValue(row, fieldName);
    return value == null ? null : parseDateOnly(value, fieldName: fieldName);
  }

  static CurrencyDefinition _currency(
    Map<String, CurrencyDefinition> currencies,
    String id,
  ) {
    final currency = currencies[id];
    if (currency == null) {
      throw FormatException('Unknown currency: $id.');
    }
    return currency;
  }

  static List<T> _uniqueById<T>(
    Iterable<T> values,
    String Function(T) idOf,
    String tableName,
  ) {
    final result = <T>[];
    final ids = <String>{};
    for (final value in values) {
      final id = idOf(value);
      if (!ids.add(id)) {
        throw FormatException('Duplicate ID in $tableName: $id.');
      }
      result.add(value);
    }
    return List.unmodifiable(result);
  }
}
