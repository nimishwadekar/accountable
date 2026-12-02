import 'models/models.dart';

/// Applies [transaction]'s source debit and destination credit to [balances]
/// in place, returning the IDs of the accounts the transaction touched.
///
/// This is the single ledger arithmetic shared by the snapshot indexes, the
/// daily maintenance passes, and [AccountBalanceCalculator]; do not
/// re-implement it elsewhere. Throws a [StateError] naming the account when
/// a leg references an account [balances] does not hold, so a broken
/// transaction surfaces with a usable message.
Set<String> applyTransactionToBalances(
  Map<String, Money> balances,
  Transaction transaction,
) {
  final touched = <String>{};
  final sourceAccountId = transaction.sourceAccountId;
  final sourceAmount = transaction.sourceAmount;
  if (sourceAccountId != null && sourceAmount != null) {
    final balance = balances[sourceAccountId];
    if (balance == null) {
      throw StateError('Unknown source account: $sourceAccountId.');
    }
    balances[sourceAccountId] = balance - sourceAmount;
    touched.add(sourceAccountId);
  }
  final destinationAccountId = transaction.destinationAccountId;
  final destinationAmount = transaction.destinationAmount;
  if (destinationAccountId != null && destinationAmount != null) {
    final balance = balances[destinationAccountId];
    if (balance == null) {
      throw StateError('Unknown destination account: $destinationAccountId.');
    }
    balances[destinationAccountId] = balance + destinationAmount;
    touched.add(destinationAccountId);
  }
  return touched;
}

/// Opening balances with every transaction's debit and credit applied in
/// order: the canonical ledger balance for each account.
class AccountBalanceCalculator {
  const AccountBalanceCalculator();

  Map<String, Money> calculate({
    required Iterable<Account> accounts,
    required Iterable<Transaction> transactions,
  }) {
    final balances = <String, Money>{
      for (final account in accounts) account.id: account.openingBalance,
    };

    for (final transaction in transactions) {
      applyTransactionToBalances(balances, transaction);
    }

    return Map.unmodifiable(balances);
  }
}
