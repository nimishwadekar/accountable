import '../account_relationships.dart';
import '../app_data_snapshot.dart';
import '../models/models.dart';
import 'account_closure_validator.dart';

List<String> validateTransactionForWrite(
  Transaction transaction,
  AppDataSnapshot data,
) {
  final errors = [...transaction.validateForEntry()];
  final transferError = validateInternalTransfer(
    transaction,
    data.accountsById,
  );
  if (transferError != null) errors.add(transferError);

  void validateSide({
    required String side,
    required String? accountId,
    required Money? amount,
  }) {
    if (accountId == null) return;
    final account = data.accountsById[accountId];
    if (account == null) {
      errors.add('Unknown $side account: $accountId.');
      return;
    }
    if (amount != null && amount.currencyId != account.currencyId) {
      errors.add(
        '$side amount currency ${amount.currencyId} does not match '
        'account currency ${account.currencyId}.',
      );
    }
    if (amount != null && amount.minorUnits < 0) {
      errors.add('$side amount cannot be negative.');
    }
    if (!_accountIsActiveOn(account, transaction.date)) {
      errors.add('Transaction date is outside account ${account.id} lifetime.');
    }
  }

  validateSide(
    side: 'source',
    accountId: transaction.sourceAccountId,
    amount: transaction.sourceAmount,
  );
  validateSide(
    side: 'destination',
    accountId: transaction.destinationAccountId,
    amount: transaction.destinationAmount,
  );

  if (transaction.categoryId != null) {
    final category = data.categoriesById[transaction.categoryId];
    if (category == null) {
      errors.add('Unknown category: ${transaction.categoryId}.');
    } else if (!category.allowedTransactionTypes.contains(transaction.type)) {
      errors.add(
        'Category ${transaction.categoryId} is not allowed for '
        '${transaction.type.wireValue} transactions.',
      );
    }
  }
  if (transaction.tagId != null &&
      !data.tagsById.containsKey(transaction.tagId)) {
    errors.add('Unknown tag: ${transaction.tagId}.');
  }

  return errors;
}

bool _accountIsActiveOn(Account account, DateTime date) {
  final transactionDate = _dateOnly(date);
  final openingDate = _dateOnly(account.openingDate);
  final closingDate = account.closingDate == null
      ? null
      : _dateOnly(account.closingDate!);
  return !transactionDate.isBefore(openingDate) &&
      (closingDate == null || !transactionDate.isAfter(closingDate));
}

DateTime _dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

List<String> validateTransactionsForWrite(
  Iterable<Transaction> transactions,
  AppDataSnapshot data, {
  bool hasFullLedger = true,
}) {
  final errors = <String>[];
  final knownIds = data.transactionsById.keys.toSet();
  final touchedAccountIds = <String>{};
  for (final transaction in transactions) {
    if (!knownIds.add(transaction.id)) {
      errors.add('Duplicate transaction ID: ${transaction.id}.');
    }
    errors.addAll(validateTransactionForWrite(transaction, data));
    if (transaction.sourceAccountId case final String id) {
      touchedAccountIds.add(id);
    }
    if (transaction.destinationAccountId case final String id) {
      touchedAccountIds.add(id);
    }
  }
  if (errors.isEmpty && hasFullLedger) {
    errors.addAll(
      validateAccountClosures(
        data,
        additionalTransactions: transactions,
        accountIds: touchedAccountIds,
      ).map((issue) => issue.message),
    );
  }
  return errors;
}

/// Validates an edit that replaces the stored transaction [original] with
/// [updated] — the row's ID and created_at are preserved, so this checks the
/// transaction itself plus the ledger the edit leaves behind. The edited ID
/// is already part of the snapshot, so the duplicate-ID check does not
/// apply; the account-closure rule runs against the mutated ledger.
List<String> validateTransactionEditForWrite(
  Transaction original,
  Transaction updated,
  AppDataSnapshot data, {
  bool hasFullLedger = true,
}) {
  final errors = [...validateTransactionForWrite(updated, data)];
  if (errors.isEmpty && hasFullLedger) {
    final touchedAccountIds = <String?>{
      original.sourceAccountId,
      original.destinationAccountId,
      updated.sourceAccountId,
      updated.destinationAccountId,
    }.whereType<String>().toSet();
    errors.addAll(
      validateAccountClosures(
        data.withReplacedTransaction(updated),
        accountIds: touchedAccountIds,
      ).map((issue) => issue.message),
    );
  }
  return errors;
}

/// Validates deleting [transactions] from [data]. Deleting a row changes
/// end-of-day balances just like adding one, so the closing-balance rule
/// runs against the ledger that remains.
List<String> validateTransactionDeletionForWrite(
  Iterable<Transaction> transactions,
  AppDataSnapshot data, {
  bool hasFullLedger = true,
}) {
  if (!hasFullLedger) return const [];
  final removedIds = {for (final transaction in transactions) transaction.id};
  final touchedAccountIds = <String>{
    for (final transaction in transactions) ...[
      if (transaction.sourceAccountId case final String id) id,
      if (transaction.destinationAccountId case final String id) id,
    ],
  };
  return validateAccountClosures(
    data.withoutTransactions(removedIds),
    accountIds: touchedAccountIds,
  ).map((issue) => issue.message).toList();
}
